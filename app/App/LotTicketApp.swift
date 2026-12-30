import SwiftUI

@main
struct LotTicketApp: App {
    var body: some Scene { WindowGroup { RootView() } }
}

enum Sheet: String, Identifiable { case start, settings, check, history; var id: String { rawValue } }

struct RootView: View {
    @StateObject private var runner = ShowRunner.shared
    @StateObject private var printer = Printer.shared
    @StateObject private var settings = AppSettings.shared
    @StateObject private var history = HistoryStore.shared
    @State private var historyTab = HistorySheet.Tab.shows
    @Environment(\.scenePhase) private var phase
    @State private var sheet: Sheet?
    @State private var picked: Entry?
    @State private var confirmEnd = false

    private var theme: Theme { Theme.of(settings.values.look, runner.health.level) }
    var body: some View {
        VStack(spacing: 0) {
            topBar
            if let note = runner.notice {
                HStack(alignment: .top) {
                    Text(note).font(.subheadline)
                    Spacer()
                    Button { runner.notice = nil } label: { Image(systemName: "xmark").frame(width: 32, height: 32) }.accessibilityLabel("Dismiss")
                }.padding(.leading, 14).padding(6).background(theme.card, in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal, 16).padding(.bottom, 8)
            }
            Group {
                switch settings.values.look {
                case .desk: DeskView(theme: theme, pick: { picked = $0 }, open: { sheet = $0 })
                case .roll: RollView(theme: theme, pick: { picked = $0 }, open: { sheet = $0 })
                case .board: BoardView(theme: theme, pick: { picked = $0 }, open: { sheet = $0 })
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(theme.text)
        .background(theme.background.ignoresSafeArea())
        .animation(.easeOut(duration: 0.25), value: runner.health.level)
        .preferredColorScheme(theme.dark ? .dark : .light)
        .sheet(item: $sheet) { which in
            Group {
                switch which {
                case .start: StartSheet()
                case .settings: SettingsSheet()
                case .check: CheckSheet()
                case .history: HistorySheet(first: historyTab)
                }
            }.environmentObject(history).environmentObject(runner).environmentObject(printer).environmentObject(settings)
        }
        .sheet(item: $picked) { SaleSheet(id: $0.id).environmentObject(runner).environmentObject(history).presentationDetents([.medium, .large]) }
        .confirmationDialog(runner.practice ? "End the practice show?" : "End the show?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End", role: .destructive) {
                let show = runner.practice ? nil : runner.journal.session?.showID
                runner.end()
                if let show, !show.isEmpty { history.focus = show; sheet = .history }
            }
        } message: { Text(runner.practice ? "Your real lot numbers haven't changed." : "New sales will stop printing. Tickets already queued will still print.") }
        .onChange(of: phase) { _, now in
            runner.setForeground(now != .background)
            if now == .active, !runner.live { Task { await history.syncIfOld() } }
        }
        .task {
            // Catches up when the app opens, then every 10 minutes while it's open between shows.
            while !Task.isCancelled {
                if phase != .background, !runner.live { await history.syncIfOld() }
                try? await Task.sleep(nanoseconds: 600_000_000_000)
            }
        }
        .environmentObject(history).environmentObject(runner).environmentObject(printer).environmentObject(settings)
        .onAppear(perform: demo)
    }
    private var topBar: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline).lineLimit(1)
                if runner.practice { Text(runner.savePaper ? "Practice, not using paper" : "Practice, printing real tickets").font(.caption).foregroundStyle(theme.quiet) }
            }
            Spacer(minLength: 8)
            if runner.live {
                Button("End") { confirmEnd = true }.font(.subheadline.weight(.semibold)).frame(minWidth: 52, minHeight: 44)
            } else if runner.practice {
                Button("Close practice") { runner.leavePractice() }.font(.subheadline.weight(.semibold)).frame(minHeight: 44).disabled(runner.busy)
            }
            Button { historyTab = .shows; sheet = .history } label: { Image(systemName: "chart.bar.xaxis").frame(width: 44, height: 44) }.accessibilityLabel("History and statistics")
            Button { sheet = .check } label: { Image(systemName: "checklist").frame(width: 44, height: 44) }.accessibilityLabel("Pre-show check")
            Button { sheet = .settings } label: { Image(systemName: "gearshape").frame(width: 44, height: 44) }.accessibilityLabel("Settings")
        }.font(.title3).buttonStyle(.plain).padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 4)
    }
    private var title: String {
        guard let s = runner.journal.session else { return "Lot Ticket" }
        return s.title.isEmpty ? "Live, any show" : s.title
    }
    private func demo() {
        #if targetEnvironment(simulator)
        // Used only for the automatic screenshots.
        let d = UserDefaults.standard
        if let look = d.string(forKey: "LTLook").flatMap(Look.init(rawValue:)) { settings.values.look = look }
        switch d.string(forKey: "LTDemo") {
        case "practice": runner.startPractice(savePaper: true, began: Date().addingTimeInterval(-75))
        case "trouble": runner.startPractice(savePaper: false, began: Date().addingTimeInterval(-30))
        case "start": sheet = .start
        case "settings": sheet = .settings
        case "check": sheet = .check
        case "history": history.loadSample(); sheet = .history
        case "stats": history.loadSample(); historyTab = .stats; sheet = .history
        case "buyers": history.loadSample(); historyTab = .buyers; sheet = .history
        case "show", "packing", "money": history.loadSample(); history.focus = d.string(forKey: "LTDemo") == "show" ? "s3" : "s2"; sheet = .history
        case "badge": history.loadSample(); runner.startPractice(savePaper: true, began: Date().addingTimeInterval(-75))
        case "sale":
            runner.startPractice(savePaper: true, began: Date().addingTimeInterval(-40))
            Task { try? await Task.sleep(nanoseconds: 5_000_000_000); picked = runner.journal.entries.first }
        default: break
        }
        #endif
    }
}

struct Theme {
    var dark: Bool
    var background: Color, card: Color, text: Color, quiet: Color, accent: Color, onAccent: Color, warn: Color, line: Color

    static func of(_ look: Look, _ level: Health.Level) -> Theme {
        switch look {
        case .desk:
            return Theme(dark: true, background: .hex(0x0F1217), card: .hex(0x1B2028), text: .hex(0xF1F3F5), quiet: .hex(0xA9B2BD),
                         accent: .hex(0xBDFA57), onAccent: .hex(0x1C2B05), warn: .hex(0xFFC26B), line: .hex(0x2A323D))
        case .roll:
            return Theme(dark: false, background: .hex(0xDFE6EA), card: .white, text: .hex(0x16252E), quiet: .hex(0x4D606B),
                         accent: .hex(0x16252E), onAccent: .white, warn: .hex(0x8A4B00), line: .hex(0x9AABB5))
        case .board:
            let colour: Color
            switch level {
            case .good: colour = .hex(0x0B6E4F)
            case .attention: colour = .hex(0x8A4B00)
            case .stopped: colour = .hex(0xA31621)
            case .idle: colour = .hex(0x26323B)
            }
            return Theme(dark: true, background: colour, card: .black.opacity(0.28), text: .white, quiet: .white.opacity(0.85),
                         accent: .white, onAccent: .hex(0x14201B), warn: .hex(0xFFE1A8), line: .white.opacity(0.28))
        }
    }
}
extension Color {
    static func hex(_ v: UInt32) -> Color { Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }
}
