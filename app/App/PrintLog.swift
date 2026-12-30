import Foundation
import Combine

/// What the printer did and when, so a bad ticket can be explained. No buyer details.
@MainActor
final class PrintLog: ObservableObject {
    static let shared = PrintLog()
    @Published private(set) var lines: [String]
    private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("printer-log.txt")
    private let clock: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "d MMM HH:mm:ss"; return f
    }()
    private init() { lines = ((try? String(contentsOf: Self.file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
    func add(_ text: String) {
        lines = Array((lines + ["\(clock.string(from: Date()))  \(text)"]).suffix(400))
        try? text.write(to: Self.file, atomically: true, encoding: .utf8)
    }
    var text: String { lines.joined(separator: "\n") }
}
