import Foundation

/// Where sales come from: Whatnot, or the practice show.
protocol SaleSource {
    func now() async throws -> Date
    func orders(cursor: String?) async throws -> OrderPage
    func order(_ id: String) async throws -> SaleOrder
    func items(_ orderID: String) async throws -> [OrderItem]
}

/// Made-up sales that behave like a real show: auctions, Buy It Now, slow payments, a giveaway and a cancellation.
struct PracticeSource: SaleSource {
    let began: Date
    let every: Double
    let clock: () -> Date
    static let showID = "practice"
    static let total = 60
    init(began: Date, every: Double = 8, clock: @escaping () -> Date = Date.init) { self.began = began; self.every = every; self.clock = clock }

    private static let buyers = ["speedyjay", "dan_c", "mo.cars", "tinywheels", "northgarage", "kay22", "boxedonly", "rolling.thunder", "lena_collects", "pitlane7"]
    private static let cars = ["Orange street coupe 1:24", "Green import coupe 1:32", "Black muscle car 1:24", "Silver GT 1:24", "Blue rally hatch 1:32",
                               "White drift saloon 1:24, boxed with display stand", "Red roadster 1:32", "Yellow pickup 1:24"]
    static func car(_ n: Int) -> String { cars[n % cars.count] }
    func sale(_ n: Int, at time: Date) -> SaleOrder {
        let sold = began.addingTimeInterval(Double(n) * every)
        let age = time.timeIntervalSince(sold)
        var type = n % 4 == 0 ? "buy_it_now" : "auction"
        var status = "pending_fulfillment"
        if n % 7 == 0 { type = "giveaway" }
        if n % 5 == 0, age < 15 { status = "pending" }
        if n % 11 == 0, age > 20 { status = "cancelled" }
        let price = type == "giveaway" ? 0 : Double(5 + (n * 7) % 28) + (n % 2 == 0 ? 0.5 : 0)
        return SaleOrder(id: String(900_000 + n), showID: Self.showID, created: sold, type: type, status: status,
                         buyer: Self.buyers[(n * 3) % Self.buyers.count], subtotal: Money(amount: price, currency: "GBP"))
    }
    func now() async throws -> Date { clock() }
    func orders(cursor: String?) async throws -> OrderPage {
        let time = clock()
        let count = min(Self.total, max(0, Int(time.timeIntervalSince(began) / every)))
        let top = cursor.flatMap(Int.init) ?? count
        guard top >= 1 else { return OrderPage(data: [], nextCursor: nil) }
        let bottom = max(1, top - 49)
        return OrderPage(data: stride(from: top, through: bottom, by: -1).map { sale($0, at: time) }, nextCursor: bottom > 1 ? String(bottom - 1) : nil)
    }
    func order(_ id: String) async throws -> SaleOrder { sale((Int(id) ?? 900_001) - 900_000, at: clock()) }
    func items(_ orderID: String) async throws -> [OrderItem] {
        let n = (Int(orderID) ?? 900_001) - 900_000
        let quantity = n % 6 == 0 ? 2 : 1
        let total = sale(n, at: clock()).subtotal?.amount ?? 0
        return [OrderItem(title: Self.cars[n % Self.cars.count], quantity: quantity, price: Money(amount: total / Double(quantity), currency: "GBP"))]
    }
}
