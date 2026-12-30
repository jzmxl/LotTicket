import Foundation

/// One answer to "is it working?", used by every look.
struct Health: Equatable {
    enum Level: Int { case idle, good, attention, stopped }
    var level: Level
    var title: String
    var detail: String

    struct Input {
        var live = false
        var printerReady = false
        var bluetoothOff = false
        var secondsWithoutPrinter: Double = 0
        var whatnotError: String?
        var tokenRejected = false
        var failedChecks = 0
        var secondsSinceCheck: Double?
        var queued = 0
        var problems = 0
        var unreadable = 0
    }
    static func judge(_ i: Input) -> Health {
        if i.live {
            if i.tokenRejected { return Health(level: .stopped, title: "Whatnot stopped", detail: i.whatnotError ?? "Whatnot refused the token.") }
            if !i.printerReady {
                let waiting = i.queued == 0 ? "Sales will queue until it's back." : "\(i.queued) \(i.queued == 1 ? "ticket is" : "tickets are") queued."
                if i.bluetoothOff { return Health(level: .stopped, title: "Bluetooth is off", detail: "Turn Bluetooth on. " + waiting) }
                if i.secondsWithoutPrinter >= 5 { return Health(level: .stopped, title: "Printer lost", detail: "Reconnecting. Check it's switched on. " + waiting) }
                return Health(level: .attention, title: "Reconnecting printer", detail: waiting)
            }
            if i.failedChecks >= 3 || (i.secondsSinceCheck ?? 0) > 45 {
                return Health(level: .stopped, title: "Can't reach Whatnot", detail: (i.whatnotError ?? "Check the internet connection.") + " Still trying.")
            }
        }
        if i.problems > 0 {
            return Health(level: .attention, title: i.problems == 1 ? "1 ticket to check" : "\(i.problems) tickets to check", detail: "Everything else is still printing.")
        }
        if i.live, i.failedChecks > 0 { return Health(level: .attention, title: "Whatnot is slow", detail: i.whatnotError ?? "Trying again.") }
        if i.live, i.unreadable > 0 { return Health(level: .attention, title: "Unreadable sale", detail: "Whatnot sent \(i.unreadable) this app can't read. Check your orders.") }
        if i.live { return Health(level: .good, title: i.queued > 0 ? "Printing" : "Watching for sales", detail: i.queued > 0 ? "\(i.queued) to go" : "Ready for the next one") }
        return Health(level: .idle, title: "Not live", detail: i.printerReady ? "Printer ready" : "Printer not connected")
    }
}
