import Foundation

struct Entry: Codable, Identifiable, Equatable {
    enum State: String, Codable { case waiting, queued, printing, printed, check, failed, skipped }
    var id: String
    var manual = false
    var number: Int?
    var state: State
    var reason: Reason?
    var buyer: String?
    var item: ItemSummary?
    var itemLooked = false
    var total: Money?
    var type: String?
    var showTitle: String?
    var soldAt: Date
    var printedAt: Date?
    var attempts = 0
    var wantsCopy = false
    var cancelledAfterPrint = false
    var numberOnly: Bool?        // optional, so lists saved by 3.0 still load
    var lastTry: Bool { attempts >= Journal.maxAttempts }
    var needsYou: Bool { state == .check || state == .failed }
    var price: Money? { total ?? item?.price }
}

struct ShowSession: Codable, Equatable {
    var showID: String
    var title: String
    var since: Date
    var startedAt: Date
}

/// Everything the app must remember. Saved after each change, so closing the app loses nothing.
struct Journal: Codable {
    static let limit = 999_999
    static let keep = 1500
    static let maxAttempts = 3
    private(set) var next = 1
    private(set) var entries: [Entry] = []        // oldest first
    private(set) var done: [String: Int] = [:]    // sales printed before, including by version 2
    private(set) var session: ShowSession?
    /// Orders with no date that already existed when the show started.
    private(set) var undatedBefore: Set<String>?

    init() {}
    /// Carries on from version 2: same next number, and no old sale prints twice.
    init(version2 data: Data) throws {
        struct Old: Decodable { let next: Int; let saleTickets: [String: Int]?; let pending: Int?; let pendingSaleID: String? }
        let old = try JSONDecoder().decode(Old.self, from: data)
        next = min(max(1, old.next), Self.limit)
        done = old.saleTickets ?? [:]
    }

    // MARK: Show
    mutating func start(_ value: ShowSession) {
        archive(all: true)
        session = value
        undatedBefore = nil
    }
    mutating func end() { session = nil }

    // MARK: Sales coming in
    mutating func ingest(_ orders: [SaleOrder], rules: SaleRules) {
        guard let session else { return }
        if undatedBefore == nil {
            undatedBefore = Set(orders.filter { $0.created == nil }.map(\.id))
        }
        for order in orders {
            if done[order.id] != nil || undatedBefore?.contains(order.id) == true { continue }
            let decision = rules.decide(order, show: session.showID)
            if let i = index(order.id) { update(i, order, decision) }
            else {
                var entry = Entry(id: order.id, state: .waiting, buyer: order.buyer, total: order.subtotal,
                                  type: order.type, showTitle: session.title.isEmpty ? nil : session.title,
                                  soldAt: order.created ?? Date())
                switch decision {
                case .print: entry.state = .queued; entry.number = takeNumber()
                case .wait(let why): entry.reason = why
                case .skip(let why): entry.state = .skipped; entry.reason = why
                }
                if entry.state == .queued, entry.number == nil { entry.state = .failed }
                entries.append(entry)
            }
        }
    }
    private mutating func update(_ i: Int, _ order: SaleOrder, _ decision: SaleRules.Decision) {
        if entries[i].buyer == nil { entries[i].buyer = order.buyer }
        if entries[i].total == nil { entries[i].total = order.subtotal }
        let dead = order.status == "cancelled" || order.status == "failed"
        switch entries[i].state {
        case .printed, .check, .printing: entries[i].cancelledAfterPrint = dead
        case .queued, .failed:
            if dead { entries[i].state = .skipped; entries[i].reason = order.status == "failed" ? .paymentFailed : .cancelled }
        case .waiting:
            switch decision {
            case .print: queue(i)
            case .wait(let why): entries[i].reason = why
            case .skip(let why): entries[i].state = .skipped; entries[i].reason = why
            }
        case .skipped:
            // A failed payment can be retried by the buyer. Other skips stay skipped.
            if entries[i].reason == .paymentFailed || entries[i].reason == .cancelled, decision == .print { queue(i) }
        }
    }
    private mutating func queue(_ i: Int) {
        if entries[i].number == nil { entries[i].number = takeNumber() }
        entries[i].attempts = 0
        entries[i].reason = nil
        entries[i].state = entries[i].number == nil ? .failed : .queued
    }
    private mutating func takeNumber() -> Int? {
        guard next <= Self.limit else { return nil }
        defer { next += 1 }
        return next
    }

    // MARK: Printing
    /// Reprints first, then lot numbers in order.
    var upNext: Entry? {
        if let copy = entries.first(where: { $0.wantsCopy }) { return copy }
        return entries.filter { $0.state == .queued }.min { ($0.number ?? 0) < ($1.number ?? 0) }
    }
    mutating func setItem(_ id: String, _ item: ItemSummary?) {
        guard let i = index(id) else { return }
        entries[i].item = item
        entries[i].itemLooked = true
    }
    mutating func begin(_ id: String) {
        guard let i = index(id) else { return }
        entries[i].attempts += 1
        if !entries[i].wantsCopy { entries[i].state = .printing }
    }
    enum Outcome { case sent, partial, uncertain }
    mutating func finish(_ id: String, _ outcome: Outcome, numberOnly: Bool = false, at time: Date = Date()) {
        guard let i = index(id) else { return }
        let copy = entries[i].wantsCopy
        switch outcome {
        case .sent:
            entries[i].numberOnly = numberOnly
            entries[i].state = .printed; entries[i].reason = nil
            entries[i].printedAt = time; entries[i].wantsCopy = false; entries[i].attempts = 0
        case .uncertain:
            entries[i].state = .check; entries[i].reason = .checkPaper
            entries[i].printedAt = time; entries[i].wantsCopy = false; entries[i].attempts = 0
        case .partial:
            if entries[i].attempts >= Self.maxAttempts {
                entries[i].wantsCopy = false; entries[i].attempts = 0
                entries[i].state = copy ? .check : .failed
                entries[i].reason = copy ? .copyFailed : .halfSent
            } else if !copy { entries[i].state = .queued }
        }
    }
    /// The app was closed part way through a ticket. Flag it, and carry on with the rest.
    mutating func recover() {
        for i in entries.indices where entries[i].state == .printing {
            entries[i].state = .check; entries[i].reason = .closedMidPrint; entries[i].attempts = 0
        }
    }

    // MARK: Buttons
    @discardableResult mutating func addManual(at time: Date = Date()) -> Entry? {
        guard let number = takeNumber() else { return nil }
        let entry = Entry(id: "manual-" + UUID().uuidString, manual: true, number: number, state: .queued, itemLooked: true,
                          showTitle: session?.title, soldAt: time)
        entries.append(entry)
        return entry
    }
    /// Print a skipped or waiting sale, retry a failed one, or make another copy.
    mutating func printAgain(_ id: String) {
        guard let i = index(id) else { return }
        switch entries[i].state {
        case .skipped, .waiting, .failed: queue(i)
        case .printed, .check: entries[i].wantsCopy = true; entries[i].attempts = 0
        case .queued, .printing: break
        }
    }
    mutating func itPrinted(_ id: String) {
        guard let i = index(id), entries[i].needsYou else { return }
        entries[i].state = .printed; entries[i].reason = nil
        if entries[i].printedAt == nil { entries[i].printedAt = Date() }
    }
    mutating func skip(_ id: String) {
        guard let i = index(id), [.waiting, .queued, .failed].contains(entries[i].state) else { return }
        entries[i].state = .skipped; entries[i].reason = .byYou
    }
    mutating func setNext(_ number: Int) {
        guard (1...Self.limit).contains(number) else { return }
        next = number
    }

    // MARK: History
    /// Lot numbers by order, for every sale that has had one.
    var lots: [String: Int] {
        var all = done
        for e in entries where !e.manual && e.state != .skipped { if let n = e.number { all[e.id] = n } }
        return all
    }
    /// Queues tickets for sales from a show that was missed. Anything that already had a ticket is left out.
    mutating func addPast(_ sales: [Sale], showTitle: String) {
        for s in sales where s.counts && done[s.id] == nil {
            if let i = index(s.id) {
                if entries[i].state == .skipped || entries[i].state == .waiting { queue(i) }
                continue
            }
            guard let number = takeNumber() else { return }
            entries.append(Entry(id: s.id, number: number, state: .queued, buyer: s.buyer, item: s.item, itemLooked: s.item != nil,
                                 total: s.amount, type: s.type, showTitle: showTitle, soldAt: s.soldAt ?? Date()))
        }
    }

    // MARK: Totals
    var newestFirst: [Entry] { entries.reversed() }
    var lastPrinted: Entry? { entries.filter { $0.printedAt != nil }.max { $0.printedAt! < $1.printedAt! } }
    var queuedCount: Int { entries.lazy.filter { $0.state == .queued || $0.state == .printing || $0.wantsCopy }.count }
    var waitingCount: Int { entries.lazy.filter { $0.state == .waiting }.count }
    var printedCount: Int { entries.lazy.filter { $0.state == .printed || $0.state == .check }.count }
    var problems: [Entry] { entries.filter(\.needsYou) }
    var waitingIDs: [String] { entries.filter { $0.state == .waiting }.map(\.id) }
    func entry(_ id: String) -> Entry? { index(id).map { entries[$0] } }
    private func index(_ id: String) -> Int? { entries.lastIndex { $0.id == id } }

    /// Starting a show clears the list but remembers which sales already had a ticket.
    private mutating func archive(all: Bool) {
        done = lots
        // Tickets still waiting to print carry over, so starting a show can't lose them.
        if all { entries = entries.filter { $0.state == .queued || $0.state == .printing || $0.wantsCopy } }
        for e in entries { done[e.id] = nil }
        if done.count > 20_000 { done = Dictionary(uniqueKeysWithValues: done.sorted { $0.value > $1.value }.prefix(10_000).map { ($0.key, $0.value) }) }
    }
}
