import SwiftUI

// MARK: One sale

struct SaleSheet: View {
    var id: String
    @Environment(\.dismiss) private var dismiss
    var body: some View { NavigationStack { SaleDetail(id: id).toolbar { Button("Done") { dismiss() } } } }
}
struct SaleDetail: View {
    @EnvironmentObject var runner: ShowRunner
    @ObservedObject private var history = HistoryStore.shared
    var id: String
    var body: some View {
        if let e = runner.journal.entry(id) {
            List {
                Section {
                    LabeledContent("Status", value: e.statusText)
                    if !e.manual { LabeledContent("Buyer", value: e.headline) }
                    if !runner.practice, let b = e.buyer.flatMap(history.buyer) {
                        let n = history.boughtBefore(e.buyer, notIn: runner.journal.session?.showID ?? "")
                        if n > 0 { LabeledContent("Bought before", value: "\(n) times, \(b.totals.money.text) in all") }
                    }
                    if let t = e.item?.title { LabeledContent("Item", value: t) }
                    if let q = e.item?.quantity, q > 1 { LabeledContent("Quantity", value: String(q)) }
                    if let p = e.price { LabeledContent("Price", value: p.text) }
                    if let t = SaleType.text(e.type) { LabeledContent("Type", value: t) }
                    LabeledContent(e.manual ? "Added" : "Sold", value: e.soldAt.formatted(date: .abbreviated, time: .shortened))
                    if !e.manual { LabeledContent("Order", value: e.id) }
                }
                Section {
                    if e.needsYou { Button("The ticket is fine") { runner.itPrinted(id) } }
                    if e.state != .queued, e.state != .printing, !e.wantsCopy {
                        Button(e.state == .printed || e.state == .check ? "Reprint" : e.state == .failed ? "Try again" : "Print now") { runner.printAgain(id) }
                    }
                    if [.queued, .waiting, .failed].contains(e.state) { Button("Skip", role: .destructive) { runner.skip(id) } }
                }
            }.navigationTitle(e.number.map { "Lot \($0)" } ?? "No ticket").navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: Start a show

struct StartSheet: View {
    @EnvironmentObject var runner: ShowRunner
    @EnvironmentObject var printer: Printer
    @Environment(\.dismiss) private var dismiss
    @State private var shows: [Show] = []
    @State private var loading = true
    @State private var problem: String?
    @State private var chosen = ""
    @State private var earlier = false
    @State private var restart = false
    @State private var first = "1"

    private var number: Int? { restart ? Int(first) : nil }
    private var valid: Bool { !restart || (number.map { (1...Journal.limit).contains($0) } ?? false) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Show", selection: $chosen) {
                        Text("Any show").tag("")
                        ForEach(shows) { s in Text(s.status == "live" ? "Live: \(s.title)" : s.title).tag(s.id) }
                    }.pickerStyle(.navigationLink)
                    if loading { HStack { ProgressView(); Text("Finding your shows").foregroundStyle(.secondary) } }
                    if let problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
                    Toggle("Include sales already made", isOn: $earlier).disabled(chosen.isEmpty)
                } footer: {
                    Text(chosen.isEmpty ? "Every new show sale will print. Choose a show if you want to include sales already made." :
                         earlier ? "Sales from this show in the last 24 hours will print too. Any sale this device has already printed is left out." : "Only sales made after you tap Start will print.")
                }
                Section {
                    Toggle("Change the first lot number", isOn: $restart)
                    if restart { TextField("First lot number", text: $first).keyboardType(.numberPad) }
                } footer: { Text(!valid ? "Enter a number from 1 to 999999." : restart ? "Numbering starts at \(first)." : "Numbering carries on at \(runner.journal.next).") }
                Section {
                    Button {
                        Task { await runner.start(show: shows.first { $0.id == chosen }, includeEarlier: earlier && !chosen.isEmpty, firstNumber: number); dismiss() }
                    } label: { Text(runner.starting ? "Starting" : "Start show").font(.headline).frame(maxWidth: .infinity) }.disabled(!valid || runner.starting || !runner.linked)
                } footer: {
                    Text(!runner.linked ? "Add your Whatnot token in Settings first." : printer.connected ? "Keep Lot Ticket open on this device during the show." : "The printer isn't connected. You can start anyway, and tickets will queue until it is.")
                }
            }
            .navigationTitle("Start a show").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { await load() }
        }
    }
    private func load() async {
        defer { loading = false }
        guard let api = runner.api() else { return }
        do {
            let live = try await api.shows("live")
            let next = try await api.shows("scheduled")
            shows = live + next
            if live.count == 1 { chosen = live[0].id }
        } catch let e as WhatnotError where e.rejected {
            problem = "Your token can't list shows. To pick a show and put its name on tickets, make a token that can also read shows. Any show still works."
        } catch { problem = error.localizedDescription }
    }
}

// MARK: Pre-show check and practice

struct CheckSheet: View {
    @EnvironmentObject var runner: ShowRunner
    @EnvironmentObject var printer: Printer
    @Environment(\.dismiss) private var dismiss
    enum Mark { case good, bad, note, busy, todo }
    @State private var orders: (Mark, String) = (.busy, "Checking")
    @State private var names: (Mark, String) = (.busy, "Checking")
    @State private var shows: (Mark, String) = (.busy, "Checking")
    @State private var paperGood = false
    @State private var useFakePrinter = true
    @State private var battery: (Mark, String) = (.busy, "Checking")

    var body: some View {
        NavigationStack {
            List {
                Section("Printer") {
                    line(printer.connected ? .good : .bad, "Connection", printer.status)
                    line(paperGood ? .good : .todo, "Paper and print", paperGood ? "You checked it" : runner.testPrinted ? "Is the test ticket clear?" : "Print a test ticket and look at it")
                    if runner.testPrinted, !paperGood { Button("Yes, it's clear") { paperGood = true } }
                    Button(runner.busy ? "Printing" : "Print a test ticket") { Task { await runner.testPrint() } }.disabled(!printer.connected || runner.busy)
                }
                Section("Whatnot") {
                    line(orders.0, "Sales", orders.1)
                    line(names.0, "Buyer names", names.1)
                    line(shows.0, "Show names", shows.1)
                }
                Section("This device") { line(battery.0, "Battery", battery.1) }
                Section {
                    Toggle("Save paper", isOn: $useFakePrinter)
                    Button("Start a practice show") { runner.startPractice(savePaper: useFakePrinter); dismiss() }
                        .disabled(runner.live || runner.busy || (!useFakePrinter && !printer.connected))
                } header: { Text("Practice show") } footer: {
                    Text(useFakePrinter ? "Made-up sales arrive every 8 seconds and nothing prints. Your real lot numbers don't change." :
                         "Made-up sales arrive every 8 seconds and print real tickets marked PRACTICE. Turn the printer off and on during it to see it recover.")
                }
            }
            .navigationTitle("Pre-show check").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task { await run() }
        }
    }
    private func line(_ mark: Mark, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Group {
                switch mark {
                case .good: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .bad: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                case .note: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .todo: Image(systemName: "circle").foregroundStyle(.secondary)
                case .busy: ProgressView()
                }
            }.frame(width: 24)
            VStack(alignment: .leading, spacing: 2) { Text(title); Text(detail).font(.footnote).foregroundStyle(.secondary) }
        }.accessibilityElement(children: .combine)
    }
    private func run() async {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel, plugged = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
        battery = level < 0 ? (.note, "Couldn't read it") : plugged ? (.good, "Plugged in") : (level < 0.5 ? .note : .good, "\(Int(level * 100))%. The screen stays on during a show, so plug it in if you can.")
        guard let api = runner.api() else {
            orders = (.bad, "Add your Whatnot token in Settings"); names = (.todo, "Needs the token"); shows = (.todo, "Needs the token"); return
        }
        do {
            let page = try await api.orders(cursor: nil)
            orders = page.unreadable > 0 ? (.note, "Connected, but \(page.unreadable) couldn't be read") : (.good, "Connected")
            names = page.data.isEmpty ? (.note, "No orders yet to check") : page.data.contains { $0.buyer != nil } ? (.good, "Will be on tickets") : (.note, "Missing. The token needs permission to read customers.")
        } catch { orders = (.bad, error.localizedDescription); names = (.todo, "Couldn't check") }
        do { _ = try await api.shows("live"); shows = (.good, "Will be on tickets when you choose a show") }
        catch let e as WhatnotError where e.rejected { shows = (.note, "The token needs permission to read shows. Sales still print without it.") }
        catch { shows = (.bad, error.localizedDescription) }
    }
}

// MARK: Printer log

struct LogView: View {
    @ObservedObject private var log = PrintLog.shared
    var body: some View {
        List(Array(log.lines.enumerated().reversed()), id: \.offset) { Text($0.element).font(.footnote).monospacedDigit() }
            .overlay { if log.lines.isEmpty { Text("Nothing printed yet").foregroundStyle(.secondary) } }
            .navigationTitle("Printer log").navigationBarTitleDisplayMode(.inline)
            .toolbar { ShareLink(item: log.text).disabled(log.lines.isEmpty) }
    }
}

// MARK: Settings

struct SettingsSheet: View {
    @EnvironmentObject var runner: ShowRunner
    @EnvironmentObject var printer: Printer
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var replacing = false
    @State private var linking = false
    @State private var linkProblem: String?
    @State private var next = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Look") {
                    Picker("Look", selection: $settings.values.look) { ForEach(Look.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                }
                Section {
                    if runner.linked, !replacing {
                        LabeledContent("Token", value: "Saved")
                        Button("Replace token") { replacing = true }
                        Button("Remove token", role: .destructive) { runner.unlink() }.disabled(runner.live && !runner.practice)
                    } else {
                        SecureField("Paste your seller token", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button(linking ? "Checking" : "Save token") {
                            linking = true
                            Task { linkProblem = await runner.link(token); linking = false; if linkProblem == nil { token = ""; replacing = false } }
                        }.disabled(token.isEmpty || linking)
                        if let linkProblem { Text(linkProblem).font(.footnote).foregroundStyle(.red) }
                    }
                } header: { Text("Whatnot") } footer: { Text("Make the token in your Whatnot developer dashboard. Let it read orders, customers and shows. It's stored only in this device's Keychain.") }
                Section {
                    if let image = TicketRenderer.image(TicketContent(ShowRunner.sampleEntry, fields: settings.values.fields)) {
                        Image(uiImage: image).resizable().interpolation(.high).scaledToFit().frame(maxWidth: 210).padding(10).background(.white)
                            .overlay(Rectangle().stroke(.gray.opacity(0.4))).frame(maxWidth: .infinity).accessibilityLabel("Ticket preview")
                    }
                    Toggle("Buyer", isOn: $settings.values.fields.buyer)
                    Toggle("Item", isOn: $settings.values.fields.item)
                    Toggle("Price", isOn: $settings.values.fields.price)
                    Toggle("Date and time", isOn: $settings.values.fields.time)
                    Toggle("Auction or Buy It Now", isOn: $settings.values.fields.type)
                    Toggle("Show name", isOn: $settings.values.fields.show)
                    Toggle("Order number", isOn: $settings.values.fields.order)
                } header: { Text("Ticket") } footer: { Text("Fewer lines print faster and use less paper.") }
                Section {
                    Toggle("Giveaways", isOn: $settings.values.rules.giveaways)
                    Toggle("Sales still waiting for payment", isOn: $settings.values.rules.beforePayment)
                } header: { Text("Also print") } footer: { Text("When these are off, the sales still appear in the list and you can print them by hand.") }
                Section("Lot numbers") {
                    HStack {
                        TextField("Next is \(runner.journal.next)", text: $next).keyboardType(.numberPad)
                        Button("Set") { if let n = Int(next) { runner.setNext(n); next = "" } }.disabled(!(Int(next).map { (1...Journal.limit).contains($0) } ?? false))
                    }
                }
                Section {
                    LabeledContent("Status", value: printer.status)
                    ForEach(printer.devices, id: \.identifier) { d in if !printer.connected { Button("Connect \(d.name ?? "X6h")") { printer.choose(d) } } }
                    if printer.hasSavedPrinter { Button("Use a different printer") { printer.forget() }.disabled(runner.busy) }
                    Stepper("Darkness \(settings.values.density) of 7", value: $settings.values.density, in: 1...7)
                    Button("Print a test ticket") { Task { await runner.testPrint() } }.disabled(!printer.connected || runner.busy)
                    Button("Feed paper") { Task { await runner.feed() } }.disabled(!printer.connected || runner.busy)
                    NavigationLink("Printer log") { LogView() }
                    Toggle("Try to keep the printer awake", isOn: $settings.values.nudge)
                } header: { Text("Printer") } footer: { Text("Turn on keep awake only if your printer switches itself off between sales. It's untested on the X6h, so try it before a real show.") }
                Section { Toggle("Sound when something stops", isOn: $settings.values.sound) } footer: { Text("Your viewers may hear it if this device is near your microphone.") }
                Section { LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
