import Foundation

/// Made-up history for the automatic screenshots and tests. Never used on a real device.
extension Ledger {
    static func sample(now: Date) -> Ledger {
        var l = Ledger()
        let shows = [("s1", "First show", 14, 19), ("s2", "Christmas special", 11, 56), ("s3", "Sunday bargains", 3, 24), ("s4", "Friday clear-out", 0, 41)]
        var id = 900_000, lots: [String: Int] = [:], next = 1
        for (show, title, ago, count) in shows {
            let began = now.addingTimeInterval(-Double(ago) * 86_400 - 7200)
            l.note(show: show, title: title, starts: began)
            let source = PracticeSource(began: began, every: 160)
            var orders: [SaleOrder] = []
            for n in 1...count {
                var o = source.sale(n, at: now)
                id += 1; o.id = String(id); o.showID = show
                orders.append(o)
                if show != "s3", o.status == "pending_fulfillment", o.type != "giveaway" { lots[o.id] = next; next += 1 }
            }
            l.merge(orders)
        }
        l.setLots(lots)
        for s in l.sales.values { l.setItem(s.id, ItemSummary([OrderItem(title: PracticeSource.car(Int(s.id)!), quantity: 1, price: nil)])) }
        l.costs["s2"] = Costs(stock: 180, postage: 42.5, fees: 96, other: nil)
        l.imported = true; l.lastSync = now; l.lastDeepSync = now
        return l
    }
}
