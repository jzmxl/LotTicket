import UIKit
import Combine
import AudioToolbox

/// Checks Whatnot for sales, keeps the queue, and prints it. Checking and printing run separately,
/// so a printer problem never stops sales being recorded, and a Whatnot problem never stops printing.
@MainActor
final class ShowRunner: ObservableObject {
    static let shared = ShowRunner()
    private let printer = Printer.shared
    private let settings = AppSettings.shared

    @Published private var real: Journal
    @Published private var rehearsal = Journal()
    @Published private(set) var practice = false
    @Published private(set) var savePaper = true
    @Published private(set) var health = Health(level: .idle, title: "Not live", detail: "")
    @Published private(set) var linked = TokenStore.load() != nil
    @Published private(set) var busy = false
    @Published private(set) var starting = false
    @Published private(set) var lastCheck: Date?
    @Published private(set) var testPrinted = false
    @Published var notice: String?

    var journal: Journal { practice ? rehearsal : real }
    var live: Bool { journal.session != nil }
    var printerReady: Bool { (practice && savePaper) || printer.connected }

    private var poller: Task<Void, Never>?
    private var worker: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var source: SaleSource?
    private var foreground = true
    private var liveSince = Date()
    private var failedChecks = 0
    private var whatnotError: String?
    private var tokenRejected = false
    private var unreadable = 0

    // MARK: Saving
    private static let file: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("journal-v3.json")
    }()
    private static func loadJournal() -> (Journal, String?) {
        if let data = try? Data(contentsOf: file) {
            if let saved = try? JSONDecoder().decode(Journal.self, from: data) { return (saved, nil) }
            try? data.write(to: file.appendingPathExtension("damaged"))
            return (Journal(), "The saved list couldn't be read, so numbering starts at 1. Set the next number before your show.")
        }
        if let old = UserDefaults.standard.data(forKey: "lotTicket.counter.v1"), let carried = try? Journal(version2: old) { return (carried, nil) }
        return (Journal(), nil)
    }
    private func change(_ practice: Bool, _ edit: (inout Journal) -> Void) {
        if practice { edit(&rehearsal); return }
        edit(&real)
        do { try JSONEncoder().encode(real).write(to: Self.file, options: .atomic) }
        catch { notice = "This device couldn't save the list. Free up some storage." }
    }

    private init() {
        let (saved, problem) = Self.loadJournal()
        real = saved
        notice = problem
        real.recover()
        if let session = real.session {
            if Date().timeIntervalSince(session.startedAt) > 86_400 { real.end() } else { resume() }
        }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    // MARK: Whatnot token
    func link(_ text: String) async -> String? {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.count > 12 else { return "That doesn't look like a Whatnot token." }
        do {
            _ = try await WhatnotAPI(token: token).orders(cursor: nil)
            try TokenStore.save(token)
            linked = true; tokenRejected = false
            if live, !practice { resume() }
            return nil
        } catch { return error.localizedDescription }
    }
    func unlink() { guard !live || practice else { return }; TokenStore.delete(); linked = false }
    func api() -> WhatnotAPI? { TokenStore.load().map(WhatnotAPI.init(token:)) }

    // MARK: Shows
    func start(show: Show?, includeEarlier: Bool, firstNumber: Int?) async {
        guard !live, !starting, let api = api() else { return }
        starting = true
        defer { starting = false }
        let clock = (try? await api.now()) ?? Date()
        let since = includeEarlier ? clock.addingTimeInterval(-86_400) : clock
        change(false) {
            if let firstNumber { $0.setNext(firstNumber) }
            let old = $0.lots
            HistoryStore.shared.change { $0.setLots(old) }
            $0.start(ShowSession(showID: show?.id ?? "", title: show?.title ?? "", since: since, startedAt: Date()))
        }
        resume()
    }
    func startPractice(savePaper: Bool, began: Date = Date()) {
        guard !live, !busy else { return }
        practice = true
        self.savePaper = savePaper
        rehearsal = Journal()
        rehearsal.start(ShowSession(showID: PracticeSource.showID, title: "Practice show", since: began, startedAt: Date()))
        begin(PracticeSource(began: began))
    }
    func end() {
        let ended = practice ? nil : journal.session
        poller?.cancel(); poller = nil; source = nil
        change(practice) { $0.end() }
        UIApplication.shared.isIdleTimerDisabled = false
        tick()
        if let ended {
            let history = HistoryStore.shared
            history.change { $0.note(show: ended.showID, title: ended.title, starts: nil) }
            Task { await history.sync() }
        }
    }
    func leavePractice() {
        guard practice, !live, !busy else { return }
        practice = false
        rehearsal = Journal()
        tick()
    }
    private func resume() {
        guard let api = api() else { linked = false; tokenRejected = true; whatnotError = "Add your Whatnot token in Settings."; return }
        begin(api)
    }
    private func begin(_ source: SaleSource) {
        poller?.cancel()
        self.source = source
        failedChecks = 0; whatnotError = nil; tokenRejected = false; unreadable = 0; lastCheck = nil
        liveSince = Date()
        UIApplication.shared.isIdleTimerDisabled = true
        let practice = self.practice
        poller = Task { [weak self] in await self?.poll(source, practice) }
        tick()
    }
    func setForeground(_ value: Bool) {
        guard foreground != value else { return }
        foreground = value
        if live { PrintLog.shared.add(value ? "App back on screen" : "App left the screen") }
        if value { liveSince = Date(); if live { UIApplication.shared.isIdleTimerDisabled = true }; tick() }
    }

    private func poll(_ source: SaleSource, _ practice: Bool) async {
        var seen: Set<String> = []
        var lastFull = Date.distantPast
        while !Task.isCancelled, self.practice == practice, let session = journal.session {
            guard foreground else { try? await Task.sleep(nanoseconds: 500_000_000); continue }
            var pause = 3.0
            do {
                let full = seen.isEmpty || Date().timeIntervalSince(lastFull) > 120
                let scan = try await SaleScanner.scan(since: session.since, known: seen, full: full) { try await source.orders(cursor: $0) }
                var orders = scan.orders
                let got = Set(orders.map(\.id))
                for id in journal.waitingIDs.filter({ !got.contains($0) }).shuffled().prefix(5) {
                    if let fresh = try? await source.order(id) { orders.append(fresh) }
                }
                guard !Task.isCancelled, self.practice == practice else { return }
                let before = journal.entries, rules = settings.values.rules
                var next = journal
                next.ingest(orders, rules: rules)
                if next.entries != before || next.undatedBefore != journal.undatedBefore { change(practice) { $0 = next } }
                seen.formUnion(got)
                if full { lastFull = Date(); unreadable = scan.unreadable } else { unreadable = max(unreadable, scan.unreadable) }
                if scan.truncated { notice = "This show has more sales than the app can check. Compare the list with your Whatnot orders." }
                lastCheck = Date(); failedChecks = 0; whatnotError = nil; tokenRejected = false
                tick()
            } catch {
                if Task.isCancelled { return }
                failedChecks += 1
                let problem = error as? WhatnotError
                whatnotError = problem?.text ?? error.localizedDescription
                tokenRejected = problem?.rejected ?? false
                pause = problem?.retryAfter ?? min(15, 3 * pow(2, Double(failedChecks - 1)))
            }
            try? await Task.sleep(nanoseconds: UInt64(min(60, max(1, pause)) * 1_000_000_000))
        }
    }

    // MARK: Printing
    private func pump() {
        guard worker == nil, !busy, printerReady, journal.upNext != nil else { return }
        worker = Task { [weak self] in
            guard let self else { return }
            self.busy = true
            while self.printerReady, let entry = self.journal.upNext {
                await self.print(entry, practice: self.practice)
            }
            self.busy = false
            self.worker = nil
        }
    }
    private func print(_ waiting: Entry, practice: Bool) async {
        if !waiting.itemLooked, settings.values.fields.item || waiting.price == nil, let source = source ?? (practice ? nil : api()) {
            var items = try? await source.items(waiting.id)
            if items == nil { items = try? await source.items(waiting.id) }
            change(practice) { $0.setItem(waiting.id, ItemSummary(items ?? [])) }
        }
        // It may have been skipped or cancelled while the details loaded.
        guard let entry = journal.upNext, entry.id == waiting.id else { return }
        change(practice) { $0.begin(entry.id) }
        var outcome = Journal.Outcome.sent
        var numberOnly = false
        if practice, savePaper {
            try? await Task.sleep(nanoseconds: 700_000_000)
        } else {
            do {
                // Second try goes slower. The last try is the lot number alone, because any ticket beats none.
                let attempt = journal.entry(entry.id)?.attempts ?? 1
                numberOnly = attempt >= Journal.maxAttempts
                let ticket = numberOnly ? TicketContent(number: entry.number ?? 0) : TicketContent(entry, fields: settings.values.fields, practice: practice)
                var frames = X6Protocol.job(rows: TicketRenderer.rows(ticket), density: settings.values.density)
                if attempt > 1 { frames.insert(X6Protocol.feed(60), at: 0) }   // keeps a cut-off ticket apart from the new one
                try await printer.send(frames, pace: attempt == 1 ? .normal : .slow, label: "Ticket \(ticket.number), try \(attempt)")
            } catch PrintFailure.uncertain { outcome = .uncertain }
            catch { outcome = .partial }
        }
        change(practice) { $0.finish(entry.id, outcome, numberOnly: numberOnly) }
        tick()
        if outcome == .partial { try? await Task.sleep(nanoseconds: 1_500_000_000) }
    }
    func testPrint() async {
        guard !busy, worker == nil else { return }
        busy = true
        defer { busy = false }
        do {
            try await printer.send(X6Protocol.job(rows: TicketRenderer.rows(Self.sample), density: settings.values.density), label: "Test ticket")
            testPrinted = true
        } catch { notice = error.localizedDescription }
    }
    func feed() async {
        guard !busy, worker == nil else { return }
        busy = true
        defer { busy = false }
        do { try await printer.send([X6Protocol.feed(100)], label: "Feed") } catch { notice = error.localizedDescription }
    }
    static var sampleEntry: Entry {
        var e = Entry(id: "1234567890", number: 88, state: .printed, total: Money(amount: 18, currency: "GBP"), type: "auction", showTitle: "Your show", soldAt: Date())
        e.buyer = "buyername"
        e.item = ItemSummary([OrderItem(title: "Item name goes here", quantity: 1, price: nil)])
        return e
    }
    static var sample: TicketContent {
        var t = TicketContent(sampleEntry, fields: AppSettings.shared.values.fields)
        t.banner = "TEST"
        return t
    }

    // MARK: History
    /// Lot numbers of real sales, for the history.
    var ticketed: [String: Int] { real.lots }
    func printPast(_ sales: [Sale], title: String) {
        guard !live, !practice else { return }
        change(false) { $0.addPast(sales, showTitle: title) }
        HistoryStore.shared.change { $0.setLots(self.ticketed) }
        tick()
    }
    /// Prints slips one after another. Stops at the first one that won't print, and says how far it got.
    func printSheets(_ sheets: [(id: String, content: TicketContent)], printed: (String) -> Void) async {
        guard !live, !practice, !busy, worker == nil else { return }
        busy = true
        defer { busy = false }
        for (i, sheet) in sheets.enumerated() {
            let frames = X6Protocol.job(rows: TicketRenderer.rows(sheet.content), density: settings.values.density)
            for attempt in 1...2 {
                do {
                    try await printer.send((attempt > 1 ? [X6Protocol.feed(60)] : []) + frames, pace: attempt == 1 ? .normal : .slow, label: "Slip \(i + 1), try \(attempt)")
                    printed(sheet.id)
                    break
                } catch PrintFailure.uncertain {
                    printed(sheet.id)
                    notice = "The printer dropped out. Check slip \(i + 1) of \(sheets.count)."
                    return
                } catch {
                    if attempt == 2 { notice = "Slip \(i + 1) of \(sheets.count) didn't print: \(error.localizedDescription)."; return }
                    try? await printer.waitForPrinter(seconds: 15)
                }
            }
        }
    }

    // MARK: Buttons
    func printByHand() { change(practice) { $0.addManual() }; tick() }
    func printAgain(_ id: String) { change(practice) { $0.printAgain(id) }; tick() }
    func itPrinted(_ id: String) { change(practice) { $0.itPrinted(id) }; tick() }
    func skip(_ id: String) { change(practice) { $0.skip(id) }; tick() }
    func setNext(_ n: Int) { change(practice) { $0.setNext(n) } }

    /// For the Action Button and Shortcuts.
    func shortcutPrint(reprint: Bool) async throws -> Int {
        try await printer.waitForPrinter(seconds: 12)
        let id: String
        if reprint {
            guard let last = journal.lastPrinted else { throw PrintFailure.message("Nothing has printed yet.") }
            id = last.id
            printAgain(id)
        } else {
            var added: Entry?
            change(practice) { added = $0.addManual() }
            guard let added else { throw PrintFailure.message("Reset the lot number first.") }
            id = added.id
        }
        pump()
        for _ in 0..<200 {
            guard let e = journal.entry(id) else { break }
            if e.needsYou { throw PrintFailure.message("Ticket \(e.number ?? 0): \(e.reason?.text ?? "check the paper")") }
            if e.state == .printed, !e.wantsCopy { return e.number ?? 0 }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw PrintFailure.message("Still in the queue. Open Lot Ticket to see it.")
    }

    // MARK: Every second
    private func tick() {
        let j = journal
        var i = Health.Input()
        i.live = live
        i.printerReady = printerReady
        i.bluetoothOff = printer.bluetoothOff
        i.secondsWithoutPrinter = printer.lostSince.map { -max($0, liveSince).timeIntervalSinceNow } ?? 0
        i.whatnotError = whatnotError
        i.tokenRejected = tokenRejected
        i.failedChecks = failedChecks
        i.secondsSinceCheck = -max(lastCheck ?? liveSince, liveSince).timeIntervalSinceNow
        i.queued = j.queuedCount
        i.problems = j.problems.count
        i.unreadable = unreadable
        let now = Health.judge(i)
        if now != health {
            if now.level == .stopped, health.level != .stopped {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                if settings.values.sound { AudioServicesPlaySystemSound(1005) }
            }
            health = now
        }
        if live, settings.values.nudge, !(practice && savePaper) { printer.nudge() }
        pump()
    }
}
