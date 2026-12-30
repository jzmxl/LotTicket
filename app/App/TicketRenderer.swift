import UIKit

/// Draws a ticket at the printer's own resolution: 384 dots across, 8 dots to the millimetre.
enum TicketRenderer {
    private static let width = X6Protocol.width
    private static let margin: CGFloat = 8

    static func rows(_ ticket: TicketContent) -> [[UInt8]] {
        let inner = CGFloat(width) - margin * 2
        var draws: [(CGContext) -> Void] = []
        var y: CGFloat = 8

        if let banner = ticket.banner {
            let text = NSAttributedString(string: banner, attributes: [.font: UIFont.systemFont(ofSize: 30, weight: .heavy), .foregroundColor: UIColor.white, .kern: 3])
            let top = y, size = text.size()
            draws.append { c in
                c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: top, width: CGFloat(width), height: 42))
                text.draw(at: CGPoint(x: (CGFloat(width) - size.width) / 2, y: top + (42 - size.height) / 2))
            }
            y += 54
        }

        // The lot number: as large as fits. Packing slips and summaries don't have one.
        if !ticket.number.isEmpty {
        var font = UIFont.monospacedDigitSystemFont(ofSize: 236, weight: .black)
        let natural = (ticket.number as NSString).size(withAttributes: [.font: font]).width
        if natural > inner { font = .monospacedDigitSystemFont(ofSize: 236 * inner / natural, weight: .black) }
        let number = NSAttributedString(string: ticket.number, attributes: [.font: font, .foregroundColor: UIColor.black])
        let numberTop = y, numberWidth = number.size().width
        draws.append { _ in number.draw(at: CGPoint(x: (CGFloat(width) - numberWidth) / 2, y: numberTop + font.capHeight - font.ascender)) }
        y += font.capHeight + 20
        }

        for line in ticket.lines {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = line.left ? .left : .center
            var size: CGFloat, weight: UIFont.Weight
            switch line.style {
            case .strong: size = 42; weight = .bold
            case .normal: size = 31; weight = .semibold
            case .small: size = 23; weight = .semibold
            }
            if line.maxLines == 1 {
                let w = (line.text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight)]).width
                if w > inner { size = max(20, size * inner / w * 0.99) }
            }
            let lineFont = UIFont.systemFont(ofSize: size, weight: weight)
            paragraph.lineBreakMode = .byWordWrapping
            let text = NSAttributedString(string: line.text, attributes: [.font: lineFont, .foregroundColor: UIColor.black, .paragraphStyle: paragraph])
            let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
            let limit = ceil(lineFont.lineHeight) * CGFloat(line.maxLines) + 2
            let height = min(limit, ceil(text.boundingRect(with: CGSize(width: inner, height: 1000), options: options, context: nil).height))
            let top = y
            draws.append { _ in text.draw(with: CGRect(x: margin, y: top, width: inner, height: height), options: options, context: nil) }
            y += height + 3
        }

        let height = Int(ceil(y)) + 6
        var gray = [UInt8](repeating: 255, count: width * height)
        gray.withUnsafeMutableBytes { bytes in
            guard let c = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            c.translateBy(x: 0, y: CGFloat(height)); c.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(c)
            draws.forEach { $0(c) }
            UIGraphicsPopContext()
        }
        return Raster.rows(gray: gray, width: width, height: height)
    }

    /// The exact dots that will be printed, for the on-screen preview.
    static func image(_ ticket: TicketContent) -> UIImage? {
        let rows = rows(ticket)
        var gray = rows.flatMap { row in (0..<width).map { x -> UInt8 in row[x / 8] & UInt8(1 << (x % 8)) != 0 ? 0 : 255 } }
        return gray.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: width, height: rows.count, bitsPerComponent: 8, bytesPerRow: width,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage().map(UIImage.init(cgImage:))
        }
    }
}
