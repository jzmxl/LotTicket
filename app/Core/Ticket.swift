import Foundation

struct TicketFields: Codable, Equatable {
    var buyer = true, item = true, price = true, type = true, show = true, time = true, order = true
}

struct TicketLine: Equatable {
    enum Style { case strong, normal, small }
    var text: String
    var style: Style
    var maxLines = 1
    var left = false
}

struct TicketContent: Equatable {
    var number: String
    var lines: [TicketLine]
    var banner: String?

    init(number: Int, lines: [TicketLine] = [], banner: String? = nil) { self.number = String(number); self.lines = lines; self.banner = banner }

    init(_ e: Entry, fields: TicketFields, practice: Bool = false, timeZone: TimeZone = .current) {
        number = String(e.number ?? 0)
        banner = practice ? "PRACTICE" : (e.type == "giveaway" ? "GIVEAWAY" : nil)
        lines = []
        if fields.buyer, let buyer = e.buyer, !buyer.isEmpty { lines.append(TicketLine(text: "@" + buyer, style: .strong)) }
        let quantity = e.item?.quantity ?? 1
        if fields.item, let title = e.item?.title, !title.isEmpty {
            lines.append(TicketLine(text: title, style: .normal, maxLines: 2))
        }
        var money: [String] = []
        if fields.price, let price = e.price { money.append(price.text) }
        if quantity > 1 { money.append("x\(quantity)") }
        if !money.isEmpty { lines.append(TicketLine(text: money.joined(separator: "  "), style: .strong)) }
        var facts: [String] = []
        if fields.time {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_GB"); f.timeZone = timeZone; f.dateFormat = "d MMM yyyy HH:mm"
            facts.append(f.string(from: e.soldAt))
        }
        if fields.type, let type = SaleType.text(e.type), e.type != "giveaway" { facts.append(type) }
        if !facts.isEmpty { lines.append(TicketLine(text: facts.joined(separator: "  "), style: .small)) }
        if fields.show, let show = e.showTitle, !show.isEmpty { lines.append(TicketLine(text: show, style: .small)) }
        if fields.order, !e.manual { lines.append(TicketLine(text: "Order " + e.id, style: .small)) }
    }
}

/// Turns a greyscale picture into printer rows: 48 bytes each, leftmost dot in the lowest bit.
enum Raster {
    static func rows(gray: [UInt8], width: Int, height: Int, threshold: UInt8 = 140) -> [[UInt8]] {
        precondition(width == X6Protocol.width && gray.count >= width * height)
        var rows = [[UInt8]](repeating: [UInt8](repeating: 0, count: width / 8), count: height)
        for y in 0..<height {
            for x in 0..<width where gray[y * width + x] < threshold { rows[y][x / 8] |= UInt8(1 << (x % 8)) }
        }
        while let last = rows.last, last.allSatisfy({ $0 == 0 }) { rows.removeLast() }
        // The first row must be blank or the X6h prints a stray line.
        let blank = [UInt8](repeating: 0, count: width / 8)
        return [blank] + rows + [[UInt8]](repeating: blank, count: 4)
    }
}
