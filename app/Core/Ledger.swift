import Foundation

/// One order from Whatnot, kept for history.
struct Sale: Codable, Identifiable, Equatable {
    var id: String
    var showID: String?
    var soldAt: Date?
    var type: String?
    var status: String
    var buyer: String?
    var amount: Money?
    var lot: Int?
    var item: ItemSummary?

    var giveaway: Bool { type == "giveaway" }
    var confirmed: Bool { status == "pending_fulfillment" || status == "completed" }
    /// Money really made: paid for, not cancelled, not a giveaway.
    var counts: Bool { confirmed && !giveaway }
    /// Has to be posted. Giveaways do too.
    var toPack: Bool { confirmed }
    var statusText: String {
        switch status {
        case "pending_fulfillment": return "Paid"
        case "completed": return "Completed"
        case "pending": return "Waiting for payment"
        case "cancelled": return "Cancelled"
        case "failed": return "Payment failed"
        default: return "Unconfirmed"
        }
    }
}

struct Costs: Codable, Equatable {
    var stock: Double?, postage: Double?, fees: Double?, other: Double?
    var entered: Bool { stock != nil || postage != nil || fees != nil || other != nil }
    var total: Double { (stock ?? 0) + (postage ?? 0) + (fees ?? 0) + (other ?? 0) }
}

/// Every sale the app knows about. Filled from Whatnot, so a missed show appears by itself.
struct Ledger: Codable, Equatable {
    struct ShowInfo: Codable, Equatable { var title: String; var starts: Date? }
    private(set) var sales: [String: Sale] = [:]
    private(set) var shows: [String: ShowInfo] = [:]
    var costs: [String: Costs] = [:]
    /// Parcel key to the number of orders in it when it was packed, so a late extra order un-ticks it.
    private(set) var packed: [String: Int] = [:]
    var lastSync: Date?
    var lastDeepSync: Date?
    var imported = false              // the first read of all past orders has finished
    var importCursor: String?

    init() {}
    private enum Keys: String, CodingKey { case sales, shows, costs, packed, lastSync, lastDeepSync, imported, importCursor }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        sales = try c.decode([String: Sale].self, forKey: .sales)
        shows = try c.decodeIfPresent([String: ShowInfo].self, forKey: .shows) ?? [:]
        costs = try c.decodeIfPresent([String: Costs].self, forKey: .costs) ?? [:]
        packed = try c.decodeIfPresent([String: Int].self, forKey: .packed) ?? [:]
        lastSync = try c.decodeIfPresent(Date.self, forKey: .lastSync)
        lastDeepSync = try c.decodeIfPresent(Date.self, forKey: .lastDeepSync)
        imported = try c.decodeIfPresent(Bool.self, forKey: .imported) ?? false
        importCursor = try c.decodeIfPresent(String.self, forKey: .importCursor)
    }

    mutating func merge(_ orders: [SaleOrder]) {
        for o in orders {
            var s = sales[o.id] ?? Sale(id: o.id, status: o.status)
            s.status = o.status
            s.showID = o.showID ?? s.showID
            s.soldAt = o.created ?? s.soldAt
            s.type = o.type ?? s.type
            s.buyer = o.buyer ?? s.buyer
            s.amount = o.subtotal ?? s.amount
            sales[o.id] = s
        }
    }
    mutating func note(show id: String, title: String, starts: Date?) {
        guard !id.isEmpty, !title.isEmpty else { return }
        shows[id] = ShowInfo(title: title, starts: starts ?? shows[id]?.starts)
    }
    mutating func setLots(_ lots: [String: Int]) { for (id, n) in lots where sales[id] != nil && sales[id]?.lot != n { sales[id]?.lot = n } }
    mutating func setItem(_ id: String, _ item: ItemSummary?) { sales[id]?.item = item }
    mutating func setPacked(_ parcel: Parcel, _ value: Bool) { packed[parcel.id] = value ? parcel.sales.count : nil }
    func isPacked(_ p: Parcel) -> Bool { packed[p.id] == p.sales.count }
}

struct Parcel: Identifiable, Equatable {
    var id: String
    var buyer: String?
    var sales: [Sale]
    var lots: [Int] { sales.compactMap(\.lot).sorted() }
    var name: String { buyer.map { "@" + $0 } ?? "Unknown buyer" }
    var lotText: String {
        let gifts = sales.filter { $0.giveaway && $0.lot == nil }.count, missing = sales.count - lots.count - gifts
        var parts: [String] = []
        if !lots.isEmpty { parts.append((lots.count == 1 ? "Lot " : "Lots ") + lots.map(String.init).joined(separator: ", ")) }
        if missing > 0 { parts.append("\(missing) without a ticket") }
        if gifts > 0 { parts.append("\(gifts) \(gifts == 1 ? "giveaway" : "giveaways")") }
        return parts.joined(separator: ", plus ")
    }
    var total: Money? { Totals(sales).money }
}

/// Adds up money in the main currency. Never mixes currencies.
struct Totals: Equatable {
    var amount = 0.0
    var currency = ""
    var mixed = false
    init(_ sales: [Sale]) {
        var by: [String: (Double, Int)] = [:]
        for s in sales where s.counts { if let m = s.amount { let k = m.currency.uppercased(); by[k, default: (0, 0)].0 += m.amount; by[k]!.1 += 1 } }
        mixed = by.count > 1
        if let main = by.max(by: { ($0.value.1, $0.key) < ($1.value.1, $1.key) }) { currency = main.key; amount = main.value.0 }
    }
    var money: Money { Money(amount: amount, currency: currency) }
}

struct ShowSummary: Identifiable, Equatable {
    static let shop = "shop"
    var id: String
    var title: String
    var date: Date?
    var sales: [Sale]                 // oldest first
    var costs = Costs()

    var sold: [Sale] { sales.filter(\.counts) }
    var totals: Totals { Totals(sales) }
    var average: Money? { sold.isEmpty ? nil : Money(amount: totals.amount / Double(sold.count), currency: totals.currency) }
    var buyers: Int { Set(sold.compactMap(\.buyer)).count }
    var cancelled: Int { sales.filter { $0.status == "cancelled" }.count }
    var giveaways: Int { sales.filter { $0.giveaway && $0.confirmed }.count }
    var pending: Int { sales.filter { !$0.confirmed && $0.status != "cancelled" && $0.status != "failed" }.count }
    var withoutTickets: [Sale] { id == Self.shop ? [] : sold.filter { $0.lot == nil } }
    var profit: Money? { costs.entered ? Money(amount: totals.amount - costs.total, currency: totals.currency) : nil }
    /// In lot order, so the parcels follow the pile.
    var parcels: [Parcel] {
        var by: [String: Parcel] = [:]
        for s in sales where s.toPack {
            let key = id + "|" + (s.buyer ?? "order " + s.id)
            by[key, default: Parcel(id: key, buyer: s.buyer, sales: [])].sales.append(s)
        }
        return by.values.sorted { ($0.lots.first ?? .max, $0.name) < ($1.lots.first ?? .max, $1.name) }
    }
    var topBuyer: (name: String, total: Money)? {
        parcels.filter { $0.buyer != nil }.max { ($0.total?.amount ?? 0, $1.name) < ($1.total?.amount ?? 0, $0.name) }.flatMap { p in p.total.map { (p.name, $0) } }
    }
}

struct BuyerSummary: Identifiable, Equatable {
    var id: String                    // username
    var sales: [Sale]                 // newest first
    var shows: Int
    var totals: Totals
    var last: Date?
}

extension Ledger {
    func showSummaries(calendar: Calendar = .current) -> [ShowSummary] {
        let groups = Dictionary(grouping: sales.values) { s in s.showID.flatMap { $0.isEmpty ? nil : $0 } ?? ShowSummary.shop }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB"); f.timeZone = calendar.timeZone; f.dateFormat = "d MMMM"
        return groups.map { id, list in
            let sorted = list.sorted { ($0.soldAt ?? .distantPast, $0.id) < ($1.soldAt ?? .distantPast, $1.id) }
            let date = id == ShowSummary.shop ? sorted.last?.soldAt : sorted.compactMap(\.soldAt).first ?? shows[id]?.starts
            let title = id == ShowSummary.shop ? "Shop orders" : shows[id]?.title ?? date.map { "Show on " + f.string(from: $0) } ?? "Show"
            return ShowSummary(id: id, title: title, date: date, sales: sorted, costs: costs[id] ?? Costs())
        }.sorted { ($0.date ?? .distantPast, $0.id) > ($1.date ?? .distantPast, $1.id) }
    }
    func buyerSummaries() -> [BuyerSummary] {
        Dictionary(grouping: sales.values.filter { $0.counts && $0.buyer != nil }) { $0.buyer! }.map { name, list in
            let sorted = list.sorted { ($0.soldAt ?? .distantPast, $0.id) > ($1.soldAt ?? .distantPast, $1.id) }
            return BuyerSummary(id: name, sales: sorted, shows: Set(list.compactMap(\.showID)).count, totals: Totals(list), last: sorted.first?.soldAt)
        }.sorted { ($0.totals.amount, $1.id) > ($1.totals.amount, $0.id) }
    }
    func search(_ text: String) -> [Sale] {
        var q = text.trimmingCharacters(in: .whitespaces).lowercased()
        if q.hasPrefix("@") { q.removeFirst() }
        guard !q.isEmpty else { return [] }
        let lot = Int(q.replacingOccurrences(of: "lot ", with: ""))
        return sales.values.filter { s in
            (lot != nil && s.lot == lot) || s.buyer?.lowercased().contains(q) == true || (q.count >= 4 && s.id.lowercased().contains(q)) || s.item?.title?.lowercased().contains(q) == true
        }.sorted { ($0.soldAt ?? .distantPast, $0.id) > ($1.soldAt ?? .distantPast, $1.id) }
    }
}

// MARK: Statistics

enum Period: String, CaseIterable, Identifiable {
    case week, month, all
    var id: String { rawValue }
    var title: String { self == .week ? "7 days" : self == .month ? "30 days" : "All" }
    var days: Int? { self == .week ? 7 : self == .month ? 30 : nil }
}

struct Stats: Equatable {
    struct Bar: Equatable, Identifiable { var id: Date { start }; var start: Date; var amount: Double }
    var totals = Totals([])
    var count = 0
    var average: Money?
    var change: Money?                // against the period before, when there is one
    var perHour: Double?
    var buyers = 0
    var repeatShare: Double?          // buyers who have bought in more than one show
    var cancelled = 0
    var auctions = 0, buyNow = 0
    var bestShow: String?
    var bestHour: Int?
    var profit: Money?
    var profitShows = 0, soldShows = 0
    var bars: [Bar] = []
    var barsAreMonths = false

    init(_ ledger: Ledger, _ period: Period, now: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let from = period.days.map { calendar.date(byAdding: .day, value: -($0 - 1), to: today)! }
        let inside = ledger.sales.values.filter { s in from.map { (s.soldAt ?? .distantPast) >= $0 } ?? true }
        let sold = inside.filter(\.counts)
        totals = Totals(inside)
        count = sold.count
        average = sold.isEmpty ? nil : Money(amount: totals.amount / Double(sold.count), currency: totals.currency)
        cancelled = inside.filter { $0.status == "cancelled" }.count
        auctions = sold.filter { $0.type == "auction" }.count
        buyNow = sold.filter { $0.type == "buy_it_now" }.count

        if let days = period.days, let from {
            let before = calendar.date(byAdding: .day, value: -days, to: from)!
            let earliest = ledger.sales.values.compactMap(\.soldAt).min() ?? now
            if earliest < before {
                let old = Totals(ledger.sales.values.filter { ($0.soldAt ?? .distantPast) >= before && ($0.soldAt ?? .distantPast) < from })
                if old.currency == totals.currency || old.currency.isEmpty || totals.currency.isEmpty {
                    change = Money(amount: totals.amount - old.amount, currency: totals.currency.isEmpty ? old.currency : totals.currency)
                }
            }
        }

        // Pace while live: time from the first sale to the last, over shows long enough to judge.
        var sales = 0.0, hours = 0.0
        for (_, list) in Dictionary(grouping: sold.filter { $0.showID?.isEmpty == false }, by: { $0.showID! }) {
            let times = list.compactMap(\.soldAt)
            guard times.count > 1, let a = times.min(), let b = times.max(), b.timeIntervalSince(a) >= 600 else { continue }
            sales += Double(times.count - 1); hours += b.timeIntervalSince(a) / 3600
        }
        perHour = hours > 0 ? sales / hours : nil

        let names = Set(sold.compactMap(\.buyer))
        buyers = names.count
        if !names.isEmpty {
            var seen: [String: Set<String>] = [:]
            for s in ledger.sales.values where s.counts { if let b = s.buyer, names.contains(b), let show = s.showID, !show.isEmpty { seen[b, default: []].insert(show) } }
            repeatShare = Double(seen.values.filter { $0.count > 1 }.count) / Double(names.count)
        }

        var byHour: [Int: Double] = [:]
        for s in sold { if let t = s.soldAt, let m = s.amount, m.currency.uppercased() == totals.currency { byHour[calendar.component(.hour, from: t), default: 0] += m.amount } }
        bestHour = byHour.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key

        let ids = Set(sold.compactMap(\.showID))
        let shows = ledger.showSummaries(calendar: calendar).filter { $0.id != ShowSummary.shop && ids.contains($0.id) }
        bestShow = shows.max { $0.totals.amount < $1.totals.amount }?.title
        soldShows = shows.count
        let costed = shows.filter { $0.profit != nil && $0.totals.currency == totals.currency }
        profitShows = costed.count
        if !costed.isEmpty { profit = Money(amount: costed.reduce(0) { $0 + ($1.profit?.amount ?? 0) }, currency: totals.currency) }

        barsAreMonths = period == .all
        var sums: [Date: Double] = [:]
        for s in sold {
            guard let t = s.soldAt, let m = s.amount, m.currency.uppercased() == totals.currency else { continue }
            let key = barsAreMonths ? calendar.date(from: calendar.dateComponents([.year, .month], from: t))! : calendar.startOfDay(for: t)
            sums[key, default: 0] += m.amount
        }
        if let from, let days = period.days { for d in 0..<days { sums[calendar.date(byAdding: .day, value: d, to: from)!, default: 0] += 0 } }
        bars = sums.map { Bar(start: $0.key, amount: $0.value) }.sorted { $0.start < $1.start }
    }
}

// MARK: Reading history from Whatnot

enum HistorySync {
    /// Newest first until everything on a page is already known. A deep read also goes back to `deepSince`, to pick up late cancellations.
    /// Returns nothing until it has finished, so a dropped connection can't leave a hidden gap.
    static func newest(known: (String) -> Bool, deepSince: Date?, maxPages: Int = 400, fetch: (String?) async throws -> OrderPage) async throws -> [SaleOrder] {
        var out: [SaleOrder] = [], cursor: String?, used: Set<String> = []
        for _ in 0..<maxPages {
            let page = try await fetch(cursor)
            out += page.data
            let allKnown = !page.data.isEmpty && page.data.allSatisfy { known($0.id) }
            let deepEnough = deepSince.map { d in page.data.contains { ($0.created ?? .distantFuture) < d } } ?? true
            if allKnown && deepEnough { break }
            guard let next = page.nextCursor, !next.isEmpty, used.insert(next).inserted else { break }
            cursor = next
        }
        return out
    }
    /// The first read of everything. Each page is kept as it arrives and the place is saved, so it can carry on later.
    static func importAll(from start: String?, fetch: (String?) async throws -> OrderPage, keep: (OrderPage) async -> Void) async throws {
        var cursor = start, used: Set<String> = []
        while true {
            var page = try await fetch(cursor)
            if let next = page.nextCursor, next.isEmpty || !used.insert(next).inserted { page.nextCursor = nil }
            await keep(page)
            guard let next = page.nextCursor else { return }
            cursor = next
        }
    }
}

// MARK: Paper and spreadsheets

extension TicketContent {
    /// A slip to put in a buyer's parcel.
    static func slip(_ p: Parcel, show: ShowSummary, timeZone: TimeZone = .current) -> TicketContent {
        var t = TicketContent(number: 0)
        t.number = ""
        t.banner = "PACKING SLIP"
        t.lines = [TicketLine(text: p.name, style: .strong)]
        if !p.lots.isEmpty { t.lines.append(TicketLine(text: (p.lots.count == 1 ? "Lot " : "Lots ") + p.lots.map(String.init).joined(separator: ", "), style: .strong, maxLines: 5)) }
        for s in p.sales.sorted(by: { ($0.lot ?? .max, $0.id) < ($1.lot ?? .max, $1.id) }) {
            var parts = [s.lot.map { "\($0)." } ?? "-", s.item?.title ?? "Item"]
            if let q = s.item?.quantity, q > 1 { parts.append("x\(q)") }
            parts.append(s.giveaway ? "(giveaway)" : s.amount?.text ?? "")
            t.lines.append(TicketLine(text: parts.filter { !$0.isEmpty }.joined(separator: " "), style: .small, maxLines: 2, left: true))
        }
        t.lines.append(TicketLine(text: "\(p.sales.count) \(p.sales.count == 1 ? "item" : "items")  \(p.total?.text ?? "")", style: .strong))
        t.lines.append(TicketLine(text: show.title, style: .small, maxLines: 2))
        if let d = show.date { t.lines.append(TicketLine(text: day(d, timeZone), style: .small)) }
        return t
    }
    static func summary(_ s: ShowSummary, timeZone: TimeZone = .current) -> TicketContent {
        var t = TicketContent(number: 0)
        t.number = ""
        t.banner = "SHOW SUMMARY"
        t.lines = [TicketLine(text: s.title, style: .normal, maxLines: 2)]
        if let d = s.date { t.lines.append(TicketLine(text: day(d, timeZone), style: .small)) }
        t.lines.append(TicketLine(text: s.totals.money.text, style: .strong))
        func add(_ label: String, _ value: String) { t.lines.append(TicketLine(text: label + ": " + value, style: .normal, left: true)) }
        add("Sales", String(s.sold.count))
        add("Buyers", String(s.buyers))
        if let a = s.average { add("Average", a.text) }
        if let b = s.topBuyer { add("Top buyer", b.name) }
        if s.giveaways > 0 { add("Giveaways", String(s.giveaways)) }
        if s.cancelled > 0 { add("Cancelled", String(s.cancelled)) }
        if s.pending > 0 { add("Not paid yet", String(s.pending)) }
        if let p = s.profit { add("Costs", Money(amount: s.costs.total, currency: s.totals.currency).text); add("Profit", p.text) }
        return t
    }
    private static func day(_ d: Date, _ zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB"); f.timeZone = zone; f.dateFormat = "d MMM yyyy"
        return f.string(from: d)
    }
}

enum CSV {
    static func text(_ shows: [ShowSummary], timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB"); f.timeZone = timeZone; f.dateFormat = "yyyy-MM-dd,HH:mm"
        var rows = ["Show,Date,Time,Lot,Buyer,Item,Quantity,Price,Currency,Type,Status,Order"]
        for show in shows {
            for s in show.sales {
                rows.append([cell(show.title), s.soldAt.map(f.string(from:)) ?? ",", s.lot.map(String.init) ?? "", cell(s.buyer ?? ""), cell(s.item?.title ?? ""),
                             s.item.map { String($0.quantity) } ?? "", s.amount.map { String(format: "%.2f", $0.amount) } ?? "", cell(s.amount?.currency ?? ""),
                             cell(SaleType.text(s.type) ?? ""), cell(s.statusText), cell(s.id)].joined(separator: ","))
            }
        }
        return "\u{FEFF}" + rows.joined(separator: "\r\n") + "\r\n"
    }
    /// Quotes text, and stops a name like "=1+1" from running as a formula.
    static func cell(_ text: String) -> String {
        var t = text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        if let first = t.first, "=+-@\t".contains(first) { t = "'" + t }
        return t.contains(",") || t.contains("\"") ? "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : t
    }
}
