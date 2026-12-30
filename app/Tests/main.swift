import Foundation

var checks = 0
func check(_ ok: @autoclosure () throws -> Bool, _ what: String) {
    checks += 1
    if (try? ok()) != true { print("FAILED: \(what)"); exit(1) }
}
let t0 = Date(timeIntervalSince1970: 1_798_000_000)
func order(_ n: Int, _ status: String = "pending_fulfillment", type: String? = "auction", show: String? = "S", at: Double? = nil) -> SaleOrder {
    SaleOrder(id: String(n), showID: show, created: t0.addingTimeInterval(at ?? Double(n)), type: type, status: status, buyer: "b\(n)", subtotal: Money(amount: 9.5, currency: "GBP"))
}
func live(_ show: String = "S") -> Journal {
    var j = Journal(); j.start(ShowSession(showID: show, title: "Friday", since: t0, startedAt: t0)); j.ingest([], rules: SaleRules()); return j
}

// Printer protocol: unchanged from the version that prints on the real X6h.
check(X6Protocol.crc([0x35]) == 0x8b, "quality CRC")
check(X6Protocol.feed(100) == Data([0x51,0x78,0xa1,0,2,0,0x64,0,0xa1,0xff]), "feed packet")
let frames = X6Protocol.ticket(888)
check(frames[0] == X6Protocol.frame(0xbd, [16]) && frames[1] == X6Protocol.frame(0xaf, [0xc0,0x5d]) && frames[2] == X6Protocol.frame(0xbe, [1]), "setup")
check(frames[3].count == 56 && Array(frames[3])[6..<54].allSatisfy { $0 == 0 } && frames.last == X6Protocol.feed(64), "rows and feed")
var parser = StatusParser()
check(parser.consume(Data([0x51,0x78,0xae,1])).isEmpty && parser.consume(Data([1,0,0x10,0x70,0xff,0x51,0x78,0xae,1,1,0,0,0,0xff])) == [true,false], "split notifications")

// Raster
var gray = [UInt8](repeating: 255, count: 384 * 10)
gray[384 * 2] = 0; gray[384 * 2 + 9] = 0
let rows = Raster.rows(gray: gray, width: 384, height: 10)
check(rows.count == 8 && rows[0].allSatisfy { $0 == 0 } && rows[3][0] == 1 && rows[3][1] == 2, "raster trims, blank lead, bit order")

// Reading Whatnot
let json = """
{"data":[{"id":"12","show_id":"a-b","created_at":"2026-12-16T20:00:00.123Z","transaction_type":"auction","status":"pending_fulfillment","buyer":{"id":"1","username":"dan","display_name":"Dan"},"amounts":{"subtotal":{"amount":"18.00","currency":"GBP"},"total":{"amount":"20.00","currency":"GBP"}}},
{"id":13,"show_id":null,"created_at":null,"transaction_type":null,"status":"pending","buyer":null,"amounts":{"subtotal":"odd"}},
{"nope":true}],"next_cursor":"c"}
"""
let page = try JSONDecoder().decode(OrderPage.self, from: Data(json.utf8))
check(page.data.count == 2 && page.unreadable == 1 && page.nextCursor == "c", "one bad record doesn't lose the page")
check(page.data[0].buyer == "dan" && page.data[0].subtotal?.text == "£18.00" && page.data[0].created != nil, "order fields")
check(page.data[1].id == "13" && page.data[1].created == nil, "number ID and no date")
let items = try JSONDecoder().decode(LossyPage<OrderItem>.self, from: Data(#"{"data":[{"id":"1","order_id":"12","purchased_item":{"title":"Supra","sku":null},"quantity":2,"unit_price":{"amount":"4.50","currency":"GBP"}},{"purchased_item":{"title":"Eclipse"},"quantity":1,"unit_price":{"amount":"1.00","currency":"GBP"}}]}"#.utf8))
let summary = ItemSummary(items.data)!
check(summary.title == "Supra + 1 more" && summary.quantity == 3 && summary.price?.text == "£10.00", "item summary")

// Rules: every sale gets an answer.
let r = SaleRules()
check(r.decide(order(1), show: "") == .print && r.decide(order(1, "completed", type: "buy_it_now"), show: "S") == .print, "sales print")
check(r.decide(order(1, type: nil), show: "S") == .print && r.decide(order(1, type: "other"), show: "S") == .print, "unlabelled show sales still print")
check(r.decide(order(1, "pending"), show: "S") == .wait(.payment), "pending waits")
check(SaleRules(giveaways: false, beforePayment: true).decide(order(1, "pending"), show: "S") == .print, "pending prints if chosen")
check(r.decide(order(1, type: "giveaway"), show: "S") == .skip(.giveaway) && SaleRules(giveaways: true).decide(order(1, type: "giveaway"), show: "S") == .print, "giveaways")
check(r.decide(order(1, show: nil), show: "") == .skip(.shop) && r.decide(order(1), show: "other") == .skip(.otherShow), "shop and other shows")
check(r.decide(order(1, "surprise"), show: "S") == .wait(.unknownStatus), "new status is shown, not dropped")

// Queue
var j = live()
j.ingest([order(1), order(2, type: "giveaway"), order(3, "pending"), order(4)], rules: r)
check(j.entry("1")?.number == 1 && j.entry("4")?.number == 2 && j.next == 3, "numbers in sale order with no gaps")
check(j.queuedCount == 2 && j.waitingCount == 1 && j.entry("2")?.reason == .giveaway, "states")
j.ingest([order(1), order(4)], rules: r)
check(j.entries.count == 4 && j.next == 3, "seeing a sale again changes nothing")
j.begin("1"); j.finish("1", .sent)
check(j.upNext?.id == "4" && j.lastPrinted?.id == "1", "next in line")
j.begin("4"); j.finish("4", .partial)
check(j.upNext?.id == "4" && j.upNext?.number == 2, "half-sent ticket goes again with the same number")
j.ingest([order(3)], rules: r)
j.begin("4"); j.finish("4", .partial); j.begin("4"); j.finish("4", .partial)
check(j.entry("4")?.state == .failed && j.upNext?.id == "3" && j.entry("3")?.number == 3, "after 3 tries the rest carry on")
j.printAgain("4")
check(j.upNext?.id == "4", "retry button")
j.begin("4"); j.finish("4", .uncertain)
check(j.entry("4")?.state == .check && j.problems.count == 1 && j.upNext?.id == "3", "uncertain ticket is flagged, not blocking")
j.itPrinted("4"); check(j.problems.isEmpty, "confirm printed")
j.printAgain("1"); check(j.upNext?.id == "1" && j.entry("1")?.state == .printed, "reprint jumps the queue")
j.begin("1"); j.finish("1", .sent); check(j.upNext?.id == "3" && j.next == 4, "reprint keeps the numbers")
j.printAgain("2"); check(j.entry("2")?.number == 4, "print a skipped sale")
j.ingest([order(1, "cancelled"), order(3, "cancelled")], rules: r)
check(j.entry("1")?.cancelledAfterPrint == true && j.entry("3")?.state == .skipped, "cancellations")
j.skip("2"); j.ingest([order(2)], rules: r); check(j.entry("2")?.state == .skipped, "your skip sticks")
var pay = live(); pay.ingest([order(1, "failed")], rules: r); pay.ingest([order(1)], rules: r)
check(pay.entry("1")?.state == .queued, "failed payment that later clears prints")
let manual = j.addManual()!; check(manual.number == 5 && j.upNext?.id == manual.id, "print by hand")

// Closing the app mid-ticket
j.begin(manual.id)
var back = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(j)); back.recover()
check(back.entry(manual.id)?.reason == .closedMidPrint && back.session?.showID == "S" && back.next == 6, "recovers after closing")
back.start(ShowSession(showID: "S", title: "", since: t0, startedAt: t0)); back.ingest([order(1), order(9)], rules: r)
check(back.entries.map(\.id) == ["9"], "a new show never reprints an old sale")

// No date on the order
var u = Journal(); u.start(ShowSession(showID: "S", title: "", since: t0, startedAt: t0))
let undated = SaleOrder(id: "77", showID: "S", created: nil, type: "auction", status: "completed")
u.ingest([undated], rules: r); check(u.entries.isEmpty, "undated order from before the show is ignored")
var undatedNew = undated; undatedNew.id = "78"
u.ingest([undated, undatedNew], rules: r); check(u.entries.map(\.id) == ["78"], "undated order during the show prints")

// Version 2 carries over
let old = try Journal(version2: Data(#"{"next":8,"last":7,"saleTickets":{"o1":7}}"#.utf8))
check(old.next == 8 && old.done["o1"] == 7, "version 2 counter")

// Scanner
let all = (1...230).map { order($0) }
var calls = 0
func fetch(_ cursor: String?) async throws -> OrderPage {
    calls += 1
    let top = cursor.flatMap(Int.init) ?? 230, low = max(1, top - 49)
    return OrderPage(data: stride(from: top, through: low, by: -1).map { all[$0 - 1] }, nextCursor: low > 1 ? String(low - 1) : nil)
}
let full = try await SaleScanner.scan(since: t0, known: [], full: false, fetch: fetch)
check(full.orders.count == 230 && calls == 5 && full.orders.first?.id == "1", "first scan reads the whole show, oldest first")
calls = 0
let quick = try await SaleScanner.scan(since: t0, known: Set(full.orders.dropLast(3).map(\.id)), full: false, fetch: fetch)
check(calls == 1 && quick.orders.contains { $0.id == "230" }, "quick scan reads one page")
calls = 0
_ = try await SaleScanner.scan(since: t0.addingTimeInterval(200), known: [], full: true, fetch: fetch)
check(calls == 1, "stops at the start of the show")
calls = 0
let loop = try await SaleScanner.scan(since: t0, known: [], full: true) { _ in calls += 1; return OrderPage(data: [order(1)], nextCursor: "same") }
check(calls == 2 && loop.orders.count == 1, "a repeating cursor can't loop forever")

// Practice show end to end
var clock = t0
let practice = PracticeSource(began: t0, every: 8, clock: { clock })
var pj = Journal(); pj.start(ShowSession(showID: PracticeSource.showID, title: "Practice", since: t0, startedAt: t0)); pj.ingest([], rules: r)
var printed: [Int] = []
for _ in 0..<120 {
    clock += 5
    let s = try await SaleScanner.scan(since: t0, known: [], full: true) { try await practice.orders(cursor: $0) }
    pj.ingest(s.orders, rules: r)
    while let e = pj.upNext { pj.begin(e.id); pj.finish(e.id, .sent); printed.append(e.number!) }
}
check(printed == Array(1...printed.count) && printed.count > 40 && pj.entries.count == 60, "practice show prints 1, 2, 3 with no gaps or repeats")
check(pj.waitingCount == 0 && pj.entries.contains { $0.cancelledAfterPrint }, "practice show covers payments and cancellations")

// Tickets
var e = Entry(id: "12345", number: 47, state: .queued, buyer: "dan", type: "auction", showTitle: "Friday", soldAt: Date(timeIntervalSince1970: 1_798_056_840))
e.item = summary; e.total = Money(amount: 18, currency: "GBP")
let c = TicketContent(e, fields: TicketFields(), timeZone: TimeZone(identifier: "Europe/London")!)
check(c.number == "47" && c.lines.map(\.text) == ["@dan", "Supra + 1 more", "£18.00  x3", "23 Dec 2026 20:14  Auction", "Friday", "Order 12345"], "ticket lines: \(c.lines.map(\.text))")
var none = TicketFields(); none.buyer = false; none.item = false; none.price = false; none.type = false; none.show = false; none.time = false; none.order = false
e.item = nil
check(TicketContent(e, fields: none).lines.isEmpty, "number-only ticket")

// Health
var h = Health.Input(); check(Health.judge(h).level == .idle, "idle")
h.live = true; h.printerReady = true; h.secondsSinceCheck = 2; check(Health.judge(h).level == .good, "good")
h.problems = 1; check(Health.judge(h).level == .attention, "attention")
h.failedChecks = 3; check(Health.judge(h).title == "Can't reach Whatnot", "network")
h.printerReady = false; h.secondsWithoutPrinter = 9; h.queued = 2; check(Health.judge(h).title == "Printer lost" && Health.judge(h).detail.contains("2 tickets are"), "printer")
h.tokenRejected = true; check(Health.judge(h).title == "Whatnot stopped", "token")

// ---- Tickets cut short in the live show on 30 December 2026
// A "ready" message must survive a damaged or unknown message arriving just before it.
let readyFrame = Data([0x51,0x78,0xae,1,1,0,0,0,0xff]), fullFrame = Data([0x51,0x78,0xae,1,1,0,0x10,0x70,0xff])
var broken = StatusParser()
check(broken.consume(fullFrame.prefix(7) + readyFrame) == [false], "ready after a cut-off message")
var unknown = StatusParser()
check(unknown.consume(Data([0x51,0x78,0xa3,1,0x40,0,1,2]) + readyFrame) == [false], "ready after an unknown long message")

/// A pretend X6h: a small buffer that empties at printing speed, and faults to order.
@MainActor final class FakePrinter: PrinterLink {
    var clock = 0.0, linkID = 1, isUp = true, isFull = false, canWrite = true
    var buffer = 0.0, rows = 0, overflow = 0, fulls = 0
    var loseReady = false, dropAt: Int?, sleepJumpAt: Int?, stuck = false
    let capacity = 120.0, speed = 45.0
    func now() -> Double { clock }
    func sleep(_ s: Double) async { advance(s); if sleepJumpAt == rows { sleepJumpAt = nil; advance(90) } }
    private func advance(_ s: Double) {
        clock += s
        if !stuck { buffer = max(0, buffer - speed * s) }
        if isFull, buffer < 40, !loseReady { isFull = false }
    }
    func assumeReady() { isFull = false }
    func write(_ chunk: Data) async throws {
        if dropAt == rows { linkID += 1; isUp = false; return }
        if buffer >= capacity + 60 { overflow += 1 } else { buffer += 1; rows += 1 }
        if buffer > capacity, !isFull { isFull = true; fulls += 1 }
    }
}
let long = X6Protocol.job(rows: [[UInt8]](repeating: [UInt8](repeating: 0xff, count: 48), count: 480), density: 3)
var fake = FakePrinter()
var sent = try await Transmitter.send(long, to: fake, chunk: 182, pace: .normal)
check(fake.rows == long.count && fake.overflow == 0, "long ticket fits a small buffer")
fake = FakePrinter(); fake.loseReady = true
sent = try await Transmitter.send(long, to: fake, chunk: 182, pace: .fast)
check(fake.rows == long.count && fake.overflow == 0 && sent.missedReady > 0, "a lost ready message no longer cuts the ticket")
fake = FakePrinter(); fake.sleepJumpAt = 200
sent = try await Transmitter.send(long, to: fake, chunk: 182, pace: .fast)
check(fake.rows == long.count, "the app being paused by iOS no longer cuts the ticket")
fake = FakePrinter(); fake.dropAt = 100
do { _ = try await Transmitter.send(long, to: fake, chunk: 182, pace: .normal); check(false, "a drop must fail") }
catch let stop as SendStopped { check(stop.sent == 100 && stop.why == .dropped, "a real drop is reported with the row") }
fake = FakePrinter(); fake.stuck = true
do { _ = try await Transmitter.send(long, to: fake, chunk: 182, pace: .normal); check(false, "a jam must fail") }
catch let stop as SendStopped { check(stop.why == .stayedBusy && fake.clock < 60, "a jammed printer gives up in under a minute") }

// Last try falls back to the number alone, and an update mid-show keeps the 3.0 list.
var tries = live(); tries.ingest([order(1)], rules: r)
tries.begin("1"); tries.finish("1", .partial); tries.begin("1"); tries.finish("1", .partial); tries.begin("1")
check(tries.entry("1")?.lastTry == true, "third try is the last")
tries.finish("1", .sent, numberOnly: true)
check(tries.entry("1")?.state == .printed && tries.entry("1")?.numberOnly == true, "number-only ticket is recorded")
let from30 = #"{"next":22,"done":{"5":3},"session":{"showID":"S","title":"Mums Attic","since":820000000,"startedAt":820000000},"undatedBefore":[],"entries":[{"id":"1","manual":false,"number":14,"state":"failed","reason":"halfSent","buyer":"b","itemLooked":false,"total":{"amount":2,"currency":"GBP"},"soldAt":820000000,"attempts":0,"wantsCopy":false,"cancelledAfterPrint":false}]}"#
let updated = try JSONDecoder().decode(Journal.self, from: Data(from30.utf8))
check(updated.next == 22 && updated.entry("1")?.number == 14 && updated.session?.title == "Mums Attic", "3.0 list survives the update")
// ---- History
var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/London")!
let day0 = cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 21))!
func past(_ n: Int, show: String? = "A", daysAgo: Double = 0, minutes: Double = 0, _ amount: Double = 10, buyer: String? = "dan", type: String = "auction", status: String = "completed", currency: String = "GBP") -> SaleOrder {
    SaleOrder(id: String(n), showID: show, created: day0.addingTimeInterval(-daysAgo * 86_400 + minutes * 60), type: type, status: status, buyer: buyer, subtotal: Money(amount: amount, currency: currency))
}
var led = Ledger()
led.note(show: "A", title: "Mums Attic", starts: nil)
led.merge([past(1, minutes: -60, 10), past(2, minutes: -30, 4, buyer: "cla"), past(3, 6), past(4, 0, type: "giveaway"), past(5, 99, status: "cancelled"), past(6, 50, status: "pending"),
           past(7, show: "B", daysAgo: 3, 20), past(8, show: nil, daysAgo: 2, 5, buyer: nil), past(9, show: "C", daysAgo: 9, 7, buyer: "eve"), past(10, show: "C", daysAgo: 20, 1, buyer: "eve")])
let sums = led.showSummaries(calendar: cal)
check(sums.map(\.title) == ["Mums Attic", "Shop orders", "Show on 27 December", "Show on 10 December"], "shows newest first, unnamed ones dated: \(sums.map(\.title))")
let a = sums[0]
check(a.sold.count == 3 && a.totals.money.text == "£20.00" && a.buyers == 2 && a.cancelled == 1 && a.giveaways == 1 && a.pending == 1, "giveaways, cancelled and unpaid aren't counted as money")
check(a.withoutTickets.count == 3 && a.average?.text == "£6.67" && a.topBuyer?.name == "@dan", "missed tickets, average, top buyer")
led.setLots(["1": 15, "3": 16, "4": 17]); led.costs["A"] = Costs(stock: 5, postage: nil, fees: 2.5, other: nil)
let a2 = led.showSummaries(calendar: cal)[0]
check(a2.profit?.text == "£12.50" && a2.withoutTickets.map(\.id) == ["2"], "profit and partial tickets")
let dan = a2.parcels.first { $0.buyer == "dan" }!
check(a2.parcels.count == 2 && dan.lots == [15, 16, 17] && dan.total?.text == "£16.00", "one parcel per buyer, giveaway included, cancelled left out")
led.setPacked(dan, true); check(led.isPacked(dan), "packed")
led.merge([past(11, 3)])
check(!led.isPacked(led.showSummaries(calendar: cal)[0].parcels.first { $0.buyer == "dan" }!), "a late extra order un-ticks the parcel")
led.merge([past(1, minutes: -60, 10, status: "cancelled")])
check(led.sales["1"]?.lot == 15 && led.sales["1"]?.status == "cancelled", "updates keep the lot number")
let slip = TicketContent.slip(dan, show: a2, timeZone: cal.timeZone)
check(slip.number.isEmpty && slip.lines[0].text == "@dan" && slip.lines[1].text == "Lots 15, 16, 17" && slip.lines.contains { $0.text.contains("(giveaway)") }, "packing slip")
check(TicketContent.summary(a2, timeZone: cal.timeZone).lines.contains { $0.text == "Profit: £12.50" }, "summary slip")
check(led.search("@CLA").map(\.id) == ["2"] && led.search("lot 16").map(\.id) == ["3"] && led.search(" ").isEmpty, "search")
led.setItem("2", ItemSummary([OrderItem(title: "Car, \"boxed\"", quantity: 1, price: nil)]))
let csv = CSV.text(led.showSummaries(calendar: cal), timeZone: cal.timeZone)
check(csv.contains("Mums Attic,2026-12-30,20:30,,cla,\"Car, \"\"boxed\"\"\",1,4.00,GBP,Auction,Completed,2") && CSV.cell("=1+1") == "'=1+1", "spreadsheet")
check(try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(led)) == led, "history saves and loads")
check((try? JSONDecoder().decode(Ledger.self, from: Data(#"{"sales":{}}"#.utf8))) != nil, "older history files load")

// ---- Statistics
var st = Ledger()
st.merge([past(1, minutes: -60, 10), past(2, minutes: -30, 4, buyer: "cla"), past(3, 6), past(7, show: "B", daysAgo: 3, 20), past(9, show: "C", daysAgo: 9, 7, buyer: "eve"), past(10, show: "D", daysAgo: 40, 1, buyer: "eve"), past(12, 99, status: "cancelled")])
let week = Stats(st, .week, now: day0, calendar: cal)
check(week.count == 4 && week.totals.money.text == "£40.00" && week.average?.text == "£10.00" && week.cancelled == 1, "week totals")
check(week.change?.amount == 33 && week.bars.count == 7 && week.bars.last?.amount == 20, "change on the week before, a bar for every day")
check(week.perHour == 2 && week.buyers == 2 && week.repeatShare == 0.5, "pace and repeat buyers")
check(week.bestHour == 21 && week.bestShow == "Show on 30 December" || week.bestShow == "Show on 27 December", "best hour and show")
check(Stats(st, .month, now: day0, calendar: cal).change == nil && Stats(st, .all, now: day0, calendar: cal).bars.count == 2, "no comparison without enough history, months for all time")
check(Stats(Ledger(), .all, now: day0, calendar: cal).average == nil, "empty history")
var two = Ledger(); two.merge([past(1), past(2), past(3, 500, currency: "USD")])
check(Totals(Array(two.sales.values)).money.text == "£20.00" && Totals(Array(two.sales.values)).mixed, "currencies are never added together")

// ---- Reading history
let hist = (1...230).map { past($0, minutes: Double($0)) }
var reads = 0
func histPage(_ cursor: String?) async throws -> OrderPage {
    reads += 1
    let top = cursor.flatMap(Int.init) ?? hist.count, low = max(1, top - 49)
    return OrderPage(data: stride(from: top, through: low, by: -1).map { hist[$0 - 1] }, nextCursor: low > 1 ? String(low - 1) : nil)
}
struct Lost: Error {}
var imp = Ledger(), pagesLeft = 2
do { try await HistorySync.importAll(from: nil, fetch: { c in if pagesLeft == 0 { throw Lost() }; pagesLeft -= 1; return try await histPage(c) }, keep: { p in imp.merge(p.data); imp.importCursor = p.nextCursor }) } catch {}
check(imp.sales.count == 100 && imp.importCursor == "130", "import keeps its place when the connection drops")
try await HistorySync.importAll(from: imp.importCursor, fetch: histPage, keep: { p in imp.merge(p.data); imp.importCursor = p.nextCursor; imp.imported = p.nextCursor == nil })
check(imp.sales.count == 230 && imp.imported, "import finishes later with nothing missing")
var missed = Ledger(); missed.merge(Array(hist.prefix(100)))
let caught = try await HistorySync.newest(known: { missed.sales[$0] != nil }, deepSince: nil, fetch: histPage)
missed.merge(caught); check(missed.sales.count == 230, "a missed show is filled in")
reads = 0; _ = try await HistorySync.newest(known: { missed.sales[$0] != nil }, deepSince: nil, fetch: histPage); check(reads == 1, "nothing new costs one request")
reads = 0; _ = try await HistorySync.newest(known: { missed.sales[$0] != nil }, deepSince: day0.addingTimeInterval(120 * 60), fetch: histPage); check(reads == 3, "a deep read goes back far enough")

// ---- Tickets for a missed show
var mj = Journal(); mj.setNext(48)
let missedShow = [past(1), past(2, type: "giveaway"), past(3, status: "cancelled"), past(4)]
var ml = Ledger(); ml.merge(missedShow)
let list = ml.showSummaries(calendar: cal)[0].withoutTickets
mj.addPast(list, showTitle: "Sunday"); mj.addPast(list, showTitle: "Sunday")
check(mj.entries.map(\.number) == [48, 49] && mj.next == 50, "missed show gets the next numbers, once")
mj.begin("1"); mj.finish("1", .sent)
mj.start(ShowSession(showID: "Z", title: "", since: t0, startedAt: t0))
check(mj.entries.map(\.id) == ["4"] && mj.upNext?.number == 49 && mj.lots == ["1": 48, "4": 49], "starting a show keeps tickets still to print")
mj.addPast(list, showTitle: "Sunday"); check(mj.next == 50, "never tickets a sale twice")
check(Money(amount: 1675.5, currency: "GBP").text == "£1,675.50" && Money(amount: 1234567, currency: "GBP").text == "£1,234,567.00" && Money(amount: -12.5, currency: "GBP").text == "-£12.50" && Money(amount: 999.99, currency: "USD").text == "$999.99", "money text")
check(dan.lotText == "Lots 15, 16, 17", "parcel text")
let demo = Ledger.sample(now: day0); check(demo.sales.count == 140 && demo.showSummaries(calendar: cal).count == 4, "sample history")
print("All \(checks) checks passed.")
