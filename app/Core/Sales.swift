import Foundation

/// Whatnot sends IDs as text today. Accept numbers too, so a format change can't hide a sale.
struct FlexibleID: Codable, Equatable {
    let value: String
    init(_ value: String) { self.value = value }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s } else { value = String(try c.decode(Int64.self)) }
    }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(value) }
}

struct Money: Codable, Equatable {
    let amount: Double
    let currency: String
    init(amount: Double, currency: String) { self.amount = amount; self.currency = currency }
    enum CodingKeys: String, CodingKey { case amount, currency }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currency = (try? c.decode(String.self, forKey: .currency)) ?? ""
        if let text = try? c.decode(String.self, forKey: .amount), let number = Double(text) { amount = number }
        else { amount = try c.decode(Double.self, forKey: .amount) }
    }
    var text: String {
        var number = String(format: "%.2f", abs(amount))
        var i = number.count - 6
        while i > 0 { number.insert(",", at: number.index(number.startIndex, offsetBy: i)); i -= 3 }
        if amount <= -0.005 { return "-" + Money.symbol(number, currency) }
        return Money.symbol(number, currency)
    }
    private static func symbol(_ number: String, _ currency: String) -> String {
        switch currency.uppercased() {
        case "GBP": return "£" + number
        case "EUR": return "€" + number
        case "USD": return "$" + number
        case "": return number
        default: return number + " " + currency.uppercased()
        }
    }
}

struct SaleOrder: Decodable, Equatable {
    var id: String
    var showID: String?
    var created: Date?
    var type: String?
    var status: String
    var buyer: String?
    var subtotal: Money?

    init(id: String, showID: String?, created: Date?, type: String?, status: String, buyer: String? = nil, subtotal: Money? = nil) {
        self.id = id; self.showID = showID; self.created = created; self.type = type
        self.status = status; self.buyer = buyer; self.subtotal = subtotal
    }
    private enum Keys: String, CodingKey { case id, show_id, created_at, transaction_type, status, buyer, amounts }
    private struct Buyer: Decodable { let username: String?; let display_name: String? }
    private struct Amounts: Decodable { let subtotal: Money? }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(FlexibleID.self, forKey: .id).value
        showID = (try? c.decodeIfPresent(FlexibleID.self, forKey: .show_id))?.value
        created = ((try? c.decodeIfPresent(String.self, forKey: .created_at)) ?? nil).flatMap(SaleOrder.date)
        type = (try? c.decodeIfPresent(String.self, forKey: .transaction_type)) ?? nil
        status = ((try? c.decodeIfPresent(String.self, forKey: .status)) ?? nil) ?? "missing"
        let who = (try? c.decodeIfPresent(Buyer.self, forKey: .buyer)) ?? nil
        buyer = who?.username ?? who?.display_name
        subtotal = ((try? c.decodeIfPresent(Amounts.self, forKey: .amounts)) ?? nil)?.subtotal
    }
    static func date(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: text) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)
    }
}

/// One unreadable record must not lose the rest of the page. It is counted instead.
struct LossyPage<Element: Decodable>: Decodable {
    var data: [Element]
    var nextCursor: String?
    var unreadable: Int
    init(data: [Element], nextCursor: String?, unreadable: Int = 0) {
        self.data = data; self.nextCursor = nextCursor; self.unreadable = unreadable
    }
    private enum Keys: String, CodingKey { case data, next_cursor }
    private struct Maybe: Decodable {
        let value: Element?
        init(from decoder: Decoder) throws { value = try? Element(from: decoder) }
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let all = try c.decode([Maybe].self, forKey: .data)
        data = all.compactMap(\.value)
        unreadable = all.count - data.count
        nextCursor = (try? c.decodeIfPresent(String.self, forKey: .next_cursor)) ?? nil
    }
}
typealias OrderPage = LossyPage<SaleOrder>

struct OrderItem: Decodable, Equatable {
    var title: String?
    var quantity: Int
    var price: Money?
    init(title: String?, quantity: Int, price: Money?) { self.title = title; self.quantity = quantity; self.price = price }
    private enum Keys: String, CodingKey { case purchased_item, quantity, unit_price }
    private struct Purchased: Decodable { let title: String? }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        title = ((try? c.decodeIfPresent(Purchased.self, forKey: .purchased_item)) ?? nil)?.title
        quantity = ((try? c.decodeIfPresent(Int.self, forKey: .quantity)) ?? nil) ?? 1
        price = (try? c.decodeIfPresent(Money.self, forKey: .unit_price)) ?? nil
    }
}
struct ItemSummary: Codable, Equatable {
    var title: String?
    var quantity: Int
    var price: Money?
    init?(_ items: [OrderItem]) {
        guard let first = items.first else { return nil }
        title = first.title
        if items.count > 1, let name = first.title { title = "\(name) + \(items.count - 1) more" }
        quantity = items.reduce(0) { $0 + max(1, $1.quantity) }
        let prices = items.compactMap { i in i.price.map { ($0.amount * Double(max(1, i.quantity)), $0.currency) } }
        if prices.count == items.count, let currency = prices.first?.1 {
            price = Money(amount: prices.reduce(0) { $0 + $1.0 }, currency: currency)
        }
    }
}

struct Show: Decodable, Equatable, Identifiable {
    var id: String
    var title: String
    var status: String
    var starts: Date?
    init(id: String, title: String, status: String, starts: Date?) { self.id = id; self.title = title; self.status = status; self.starts = starts }
    private enum Keys: String, CodingKey { case id, title, status, scheduled_start_at }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(FlexibleID.self, forKey: .id).value
        title = ((try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil) ?? "Untitled show"
        status = ((try? c.decodeIfPresent(String.self, forKey: .status)) ?? nil) ?? ""
        starts = ((try? c.decodeIfPresent(String.self, forKey: .scheduled_start_at)) ?? nil).flatMap(SaleOrder.date)
    }
}

enum Reason: String, Codable {
    case payment, unknownStatus                         // waiting
    case giveaway, shop, otherShow, cancelled, paymentFailed, byYou   // skipped
    case halfSent, checkPaper, closedMidPrint, copyFailed             // printing trouble
    var text: String {
        switch self {
        case .payment: return "Waiting for payment"
        case .unknownStatus: return "Whatnot hasn't confirmed it"
        case .giveaway: return "Giveaway"
        case .shop: return "Shop order, not from a show"
        case .otherShow: return "From a different show"
        case .cancelled: return "Cancelled"
        case .paymentFailed: return "Payment failed"
        case .byYou: return "Skipped by you"
        case .halfSent: return "Didn't finish after 3 tries"
        case .checkPaper: return "Printer dropped out at the end. Check the paper"
        case .closedMidPrint: return "App closed while printing. Check the paper"
        case .copyFailed: return "Reprint didn't finish"
        }
    }
}

struct SaleRules: Codable, Equatable {
    var giveaways = false
    var beforePayment = false

    enum Decision: Equatable { case print, wait(Reason), skip(Reason) }
    func decide(_ order: SaleOrder, show: String) -> Decision {
        guard let from = order.showID, !from.isEmpty else { return .skip(.shop) }
        if !show.isEmpty, from != show { return .skip(.otherShow) }
        switch order.status {
        case "cancelled": return .skip(.cancelled)
        case "failed": return .skip(.paymentFailed)
        default: break
        }
        if order.type == "giveaway", !giveaways { return .skip(.giveaway) }
        switch order.status {
        case "pending_fulfillment", "completed": return .print
        case "pending": return beforePayment ? .print : .wait(.payment)
        default: return .wait(.unknownStatus)
        }
    }
}

enum SaleType {
    static func text(_ type: String?) -> String? {
        switch type {
        case "auction": return "Auction"
        case "buy_it_now": return "Buy It Now"
        case "giveaway": return "Giveaway"
        default: return nil
        }
    }
}
