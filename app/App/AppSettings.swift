import Foundation
import Combine

enum Look: String, Codable, CaseIterable, Identifiable {
    case desk, roll, board
    var id: String { rawValue }
    var title: String { self == .desk ? "Control desk" : self == .roll ? "Ticket roll" : "Big board" }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    struct Values: Codable, Equatable {
        var look = Look.desk
        var fields = TicketFields()
        var rules = SaleRules()
        var density = 3
        var sound = true
        var nudge = false
    }
    @Published var values: Values {
        didSet { if values != oldValue, let data = try? JSONEncoder().encode(values) { UserDefaults.standard.set(data, forKey: "settings.v3") } }
    }
    private init() {
        if let data = UserDefaults.standard.data(forKey: "settings.v3"), let saved = try? JSONDecoder().decode(Values.self, from: data) { values = saved }
        else {
            var fresh = Values()
            fresh.density = UserDefaults.standard.object(forKey: "density") as? Int ?? 3
            values = fresh
        }
    }
}
