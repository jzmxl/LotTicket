import Foundation

/// Original implementation of the documented X6h raw raster protocol.
enum X6Protocol {
    static let width = 384
    static func crc(_ bytes: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0
        for byte in bytes {
            crc ^= byte
            for _ in 0..<8 { crc = (crc & 0x80 != 0) ? (crc << 1) ^ 0x07 : crc << 1 }
        }
        return crc
    }
    static func frame(_ command: UInt8, _ payload: [UInt8]) -> Data {
        precondition(payload.count <= 65535)
        return Data([0x51, 0x78, command, 0, UInt8(payload.count & 255), UInt8(payload.count >> 8)]
                    + payload + [crc(payload), 0xff])
    }
    static func littleEndian(_ value: UInt16) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value), UInt8(value >> 8)]
    }
    static func feed(_ pixels: UInt16) -> Data { frame(0xa1, littleEndian(pixels)) }
    // 5x7 block typeface. Numbers are intentionally bold and easy to identify.
    static let digits: [[String]] = [
        ["01110","11011","11011","11011","11011","11011","01110"],
        ["00100","01100","00100","00100","00100","00100","01110"],
        ["01110","11011","00011","00110","01100","11000","11111"],
        ["11110","00011","00011","01110","00011","00011","11110"],
        ["11011","11011","11011","11111","00011","00011","00011"],
        ["11111","11000","11000","11110","00011","00011","11110"],
        ["01110","11000","11000","11110","11011","11011","01110"],
        ["11111","00011","00110","00110","01100","01100","01100"],
        ["01110","11011","11011","01110","11011","11011","01110"],
        ["01110","11011","11011","01111","00011","00011","01110"]
    ]
    static func raster(number: Int) -> [[UInt8]] {
        precondition((1...999999).contains(number))
        let chars = String(number).compactMap { $0.wholeNumberValue }
        let units = chars.count * 6 - 1
        let scale = min(16, 344 / units)
        let left = (width - units * scale) / 2
        var rows = Array(repeating: Array(repeating: UInt8(0), count: 48), count: 7 * scale + 16)
        for (i, digit) in chars.enumerated() {
            for y in 0..<7 {
                for (x, pixel) in digits[digit][y].enumerated() where pixel == "1" {
                    for dy in 0..<scale { for dx in 0..<scale {
                        let px = left + (i * 6 + x) * scale + dx
                        rows[8 + y * scale + dy][px / 8] |= UInt8(1 << (px % 8))
                    }}
                }
            }
        }
        return rows
    }
    static func ticket(_ number: Int, density: Int = 3) -> [Data] { job(rows: raster(number: number), density: density) }
    static func job(rows: [[UInt8]], density: Int) -> [Data] {
        let d = max(1, min(7, density))
        let setup = [frame(0xbd, [UInt8(8 + 4 * (d - 1))]),
                     frame(0xaf, littleEndian(UInt16(12000 + 6000 * (d - 1)))),
                     frame(0xbe, [1])]
        return setup + rows.map { frame(0xa2, $0) } + [feed(64)]
    }
    /// Asks for the device state. The answer isn't documented for the X6h, so it is only used to keep the link busy.
    static let askState = frame(0xa3, [0])
}

/// AE02 may split or combine notifications. Keep partial frames until complete.
struct StatusParser {
    private var bytes: [UInt8] = []
    mutating func consume(_ data: Data) -> [Bool] {
        bytes += data
        var result: [Bool] = []
        while bytes.count >= 8 {
            if bytes[0] != 0x51 || bytes[1] != 0x78 { bytes.removeFirst(); continue }
            let length = Int(bytes[4]) | (Int(bytes[5]) << 8)
            if length > 1024 { bytes.removeFirst(); continue }
            let count = length + 8
            guard bytes.count >= count else { break }
            let payload = Array(bytes[6..<(6 + length)])
            if bytes[count - 1] == 0xff && X6Protocol.crc(payload) == bytes[count - 2]
                && bytes[2] == 0xae && bytes[3] == 1 && length == 1 {
                if payload[0] == 0x10 { result.append(true) }
                if payload[0] == 0 { result.append(false) }
            }
            bytes.removeFirst(count)
        }
        return result
    }
}
