import Foundation

struct ScanResult: Equatable {
    var orders: [SaleOrder] = []      // oldest first
    var unreadable = 0
    var truncated = false
}

/// Reads orders newest first. A quick scan stops at the first sale already handled;
/// a full scan goes back to the start of the show, which also picks up late changes.
enum SaleScanner {
    static func scan(since: Date, known: Set<String>, full: Bool, maxPages: Int = 100,
                     fetch: (String?) async throws -> OrderPage) async throws -> ScanResult {
        var found: [String: SaleOrder] = [:]
        var result = ScanResult()
        var cursor: String?
        var used: Set<String> = []
        for index in 0..<maxPages {
            let page = try await fetch(cursor)
            result.unreadable += page.unreadable
            for order in page.data where order.created.map({ $0 >= since }) ?? true { found[order.id] = order }
            let reachedStart = page.data.contains { $0.created.map { $0 < since } ?? false }
            let reachedKnown = !full && page.data.contains { known.contains($0.id) }
            guard !reachedStart, !reachedKnown, let next = page.nextCursor, !next.isEmpty,
                  used.insert(next).inserted, !(page.data.isEmpty && page.unreadable == 0) else { break }
            if index == maxPages - 1 { result.truncated = true }
            cursor = next
        }
        result.orders = found.values.sorted {
            let a = $0.created ?? .distantFuture, b = $1.created ?? .distantFuture
            return a == b ? ($0.id.count, $0.id) < ($1.id.count, $1.id) : a < b
        }
        return result
    }
}
