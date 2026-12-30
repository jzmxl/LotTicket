import Foundation

@MainActor protocol PrinterLink: AnyObject {
    var linkID: Int { get }       // changes whenever the connection drops
    var isUp: Bool { get }
    var isFull: Bool { get }      // the printer said its memory is full
    var canWrite: Bool { get }
    func assumeReady()
    func write(_ chunk: Data) async throws
    func now() -> Double
    func sleep(_ seconds: Double) async
}

struct SendReport: Equatable { var sent = 0, total = 0, fulls = 0, missedReady = 0; var longestWait = 0.0 }

struct SendStopped: Error {
    enum Why: String { case dropped = "the printer disconnected", stayedBusy = "the printer stayed busy", blocked = "Bluetooth stopped accepting data", refused = "the printer refused data" }
    var why: Why
    var report: SendReport
    var sent: Int { report.sent }
}

/// Sends a ticket without outrunning the printer.
/// Version 3.0 gave up if the printer said "full" and its "ready" message went missing, which cut tickets short.
@MainActor enum Transmitter {
    enum Pace { case fast, normal, slow
        /// Seconds between rows. The first rows fill the printer's memory, the rest keep pace with the paper.
        func gap(_ row: Int) -> Double {
            switch self { case .fast: return 0.012; case .normal: return row < 96 ? 0.012 : 0.02; case .slow: return 0.035 }
        }
    }
    static let readyWait = 5.0, maxMissed = 5

    static func send(_ frames: [Data], to link: PrinterLink, chunk size: Int, pace: Pace) async throws -> SendReport {
        var report = SendReport(total: frames.count)
        let current = link.linkID
        var careful = 0
        func stop(_ why: SendStopped.Why) -> SendStopped { SendStopped(why: why, report: report) }
        func checkLink() throws { guard link.linkID == current, link.isUp else { throw stop(.dropped) } }

        /// Counts only time the app was really running. iOS can freeze it for a while, and that isn't the printer's fault.
        func wait(_ limit: Double, until ready: () -> Bool) async throws -> Bool {
            var waited = 0.0
            while !ready() {
                try checkLink()
                if waited >= limit { return false }
                let before = link.now()
                await link.sleep(0.02)
                waited += min(0.25, max(0, link.now() - before))
                report.longestWait = max(report.longestWait, waited)
            }
            return true
        }
        for (row, frame) in frames.enumerated() {
            if link.isFull {
                report.fulls += 1
                if try await !wait(readyWait, until: { !link.isFull }) {
                    // By now it has printed what it was holding. Carry on slowly instead of cutting the ticket.
                    report.missedReady += 1
                    guard report.missedReady < maxMissed else { throw stop(.stayedBusy) }
                    link.assumeReady()
                    careful = 40
                }
            }
            var offset = 0
            while offset < frame.count {
                try checkLink()
                guard try await wait(10, until: { link.canWrite }) else { throw stop(.blocked) }
                let end = min(offset + size, frame.count)
                do { try await link.write(frame.subdata(in: offset..<end)) } catch { throw stop(.refused) }
                offset = end
                await link.sleep(careful > 0 ? max(0.03, pace.gap(row)) : pace.gap(row))
            }
            try checkLink()
            careful = max(0, careful - 1)
            report.sent += 1
        }
        return report
    }
}
