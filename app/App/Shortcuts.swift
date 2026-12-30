import AppIntents

struct PrintNextIntent: AppIntent {
    static var title: LocalizedStringResource = "Print Next Ticket"
    static var description = IntentDescription("Print the next lot number on your X6h.")
    static var openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let n = try await ShowRunner.shared.shortcutPrint(reprint: false)
        return .result(dialog: "Ticket \(n) sent.")
    }
}

struct ReprintLastIntent: AppIntent {
    static var title: LocalizedStringResource = "Reprint Last Ticket"
    static var description = IntentDescription("Print the last ticket again with the same number.")
    static var openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let n = try await ShowRunner.shared.shortcutPrint(reprint: true)
        return .result(dialog: "Ticket \(n) sent again.")
    }
}

struct PrintNextForegroundIntent: AppIntent {
    static var title: LocalizedStringResource = "Open and Print Next Ticket"
    static var description = IntentDescription("Open Lot Ticket and print the next lot number.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let n = try await ShowRunner.shared.shortcutPrint(reprint: false)
        return .result(dialog: "Ticket \(n) sent.")
    }
}

struct LotTicketShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PrintNextIntent(), phrases: ["Print next ticket with \(.applicationName)"], shortTitle: "Print Next Ticket", systemImageName: "printer")
        AppShortcut(intent: ReprintLastIntent(), phrases: ["Reprint last ticket with \(.applicationName)"], shortTitle: "Reprint Last Ticket", systemImageName: "arrow.counterclockwise")
        AppShortcut(intent: PrintNextForegroundIntent(), phrases: ["Open and print with \(.applicationName)"], shortTitle: "Open and Print", systemImageName: "printer.fill")
    }
}
