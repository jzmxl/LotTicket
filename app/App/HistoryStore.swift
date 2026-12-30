import Foundation
import Combine

/// Keeps the sales history up to date from Whatnot. Separate from printing, so it can't hold up a live show.
@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()
    @Published private(set) var ledger: Ledger { didSet { rebuild() } }
    @Published private(set) var shows: [ShowSummary] = []
    @Published private(set) var buyers: [BuyerSummary] = []
    @Published private(set) var syncing = false
    @Published private(set) var problem: String?
    @Published private(set) var showNamesBlocked = false
    /// The show to open when History appears.
    @Published var focus: String?
    private var byBuyer: [String: BuyerSummary] = [:]
    private var loadingItems: Set<String> = []

    private static let file: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("history-v1.json")
    }()
    private init() {
        ledger = Ledger()
        if let data = try? Data(contentsOf: Self.file) {
            if let saved = try? JSONDecoder().decode(Ledger.self, from: data) { ledger = saved }
            else { try? data.write(to: Self.file.appendingPathExtension("damaged")) }
        }
        rebuild()
    }
    private func rebuild() {
        shows = ledger.showSummaries()
        buyers = ledger.buyerSummaries()
        byBuyer = Dictionary(uniqueKeysWithValues: buyers.map { ($0.id, $0) })
    }
    private func save() {
        do { try JSONEncoder().encode(ledger).write(to: Self.file, options: .atomic) }
        catch { problem = "This device couldn't save the history. Free up some storage." }
    }
    func change(_ edit: (inout Ledger) -> Void) {
        var next = ledger
        edit(&next)
        guard next != ledger else { return }
        ledger = next
        save()
    }
    func show(_ id: String) -> ShowSummary? { shows.first { $0.id == id } }
    func buyer(_ id: String) -> BuyerSummary? { byBuyer[id] }
    /// Paid purchases before the show that's on now.
    func boughtBefore(_ buyer: String?, notIn show: String) -> Int {
        guard let buyer, let b = byBuyer[buyer] else { return 0 }
        return show.isEmpty ? b.sales.count : b.sales.lazy.filter { $0.showID != show }.count
    }

    // MARK: Updating
    func syncIfOld(_ seconds: Double = 120) async {
        if let last = ledger.lastSync, Date().timeIntervalSince(last) < seconds { return }
        await sync()
    }
    func sync() async {
        guard !syncing, let token = TokenStore.load() else { return }
        syncing = true
        defer { syncing = false }
        let api = WhatnotAPI(token: token)
        do {
            if !ledger.imported { try await importAll(api) }
            let deep = Date().timeIntervalSince(ledger.lastDeepSync ?? .distantPast) > 43_200
            let have = ledger.sales
            let orders = try await HistorySync.newest(known: { have[$0] != nil }, deepSince: deep ? Date().addingTimeInterval(-30 * 86_400) : nil) { try await Self.patient(api, $0) }
            let names = await showNames(api)
            let lots = ShowRunner.shared.ticketed
            change {
                $0.merge(orders)
                for s in names { $0.note(show: s.id, title: s.title, starts: s.starts) }
                $0.setLots(lots)
                $0.lastSync = Date()
                if deep { $0.lastDeepSync = Date() }
            }
            problem = nil
        } catch {
            problem = error.localizedDescription
            // A saved place can go stale. Start the import again next time rather than getting stuck.
            if (error as? WhatnotError)?.code == 422 { change { $0.importCursor = nil } }
        }
    }
    private func importAll(_ api: WhatnotAPI) async throws {
        var pages = 0
        try await HistorySync.importAll(from: ledger.importCursor) { try await Self.patient(api, $0) } keep: { page in
            pages += 1
            var next = self.ledger
            next.merge(page.data)
            next.importCursor = page.nextCursor
            next.imported = page.nextCursor == nil
            self.ledger = next
            if pages % 5 == 0 || next.imported { self.save() }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }
    /// Waits and tries again if Whatnot asks the app to slow down.
    private static func patient(_ api: WhatnotAPI, _ cursor: String?) async throws -> OrderPage {
        for _ in 0..<4 {
            do { return try await api.orders(cursor: cursor) }
            catch let e as WhatnotError where e.code == 429 { try await Task.sleep(nanoseconds: UInt64(min(60, max(2, e.retryAfter ?? 5)) * 1_000_000_000)) }
        }
        return try await api.orders(cursor: cursor)
    }
    private func showNames(_ api: WhatnotAPI) async -> [Show] {
        var out: [Show] = []
        do {
            for status in ["live", "ended", "stopped"] {
                var cursor: String?
                for _ in 0..<20 {
                    let page = try await api.showPage(status, cursor: cursor)
                    out += page.data
                    // Newest first, so a page of names it already has means the rest are known too.
                    if page.data.allSatisfy({ ledger.shows[$0.id] != nil }) { break }
                    guard let next = page.nextCursor, !next.isEmpty, next != cursor else { break }
                    cursor = next
                }
            }
            showNamesBlocked = false
        } catch let e as WhatnotError where e.rejected { showNamesBlocked = true } catch {}
        return out
    }
    /// Item names need a request each, so they load only for a show someone opens.
    func loadItems(for show: ShowSummary) async {
        guard !loadingItems.contains(show.id), let token = TokenStore.load() else { return }
        loadingItems.insert(show.id)
        defer { loadingItems.remove(show.id) }
        let api = WhatnotAPI(token: token)
        var found: [String: ItemSummary] = [:]
        for s in show.sales where s.item == nil {
            guard !Task.isCancelled, let items = try? await api.items(s.id) else { break }
            found[s.id] = ItemSummary(items)
            if found.count >= 15 { let batch = found; found = [:]; change { l in for (id, i) in batch { l.setItem(id, i) } } }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        change { l in for (id, i) in found { l.setItem(id, i) } }
    }
    #if targetEnvironment(simulator)
    func loadSample() { ledger = Ledger.sample(now: Date()) }
    #endif
}
