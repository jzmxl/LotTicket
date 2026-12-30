import SwiftUI
import Charts
import UniformTypeIdentifiers

struct HistorySheet: View {
    @EnvironmentObject var store: HistoryStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    enum Tab: String, CaseIterable { case shows = "Shows", stats = "Statistics", buyers = "Buyers" }
    enum Place: Hashable { case show(String), buyer(String) }
    var first: Tab = .shows
    @State private var tab = Tab.shows
    @State private var path: [Place] = []
    @State private var query = ""

    private var theme: Theme { .sheet(settings.values.look) }
    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Picker("View", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).labelsHidden()
                    status
                }.listRowBackground(Color.clear).listRowSeparator(.hidden)
                if !query.trimmingCharacters(in: .whitespaces).isEmpty { results } else {
                    switch tab {
                    case .shows: showList
                    case .stats: StatsSections(theme: theme)
                    case .buyers: buyerList
                    }
                }
            }
            .themed(theme)
            .searchable(text: $query, prompt: "Buyer, lot, item or order")
            .refreshable { await store.sync() }
            .navigationTitle("History").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    ShareLink(item: Spreadsheet(name: "Lot Ticket sales", shows: store.shows), preview: SharePreview("All sales")) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share all sales as a spreadsheet").disabled(store.shows.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(for: Place.self) { place in
                switch place {
                case .show(let id): ShowDetail(id: id)
                case .buyer(let id): BuyerDetail(id: id)
                }
            }
        }
        .tint(theme.dark ? theme.accent : .hex(0x0A5C8A))
        .preferredColorScheme(theme.dark ? .dark : .light)
        .roomy()
        .onAppear {
            tab = first
            if let id = store.focus { path = [.show(id)]; store.focus = nil }
        }
        .task { await store.syncIfOld(30) }
    }
    private var status: some View {
        VStack(alignment: .leading, spacing: 4) {
            if store.syncing { HStack(spacing: 8) { ProgressView(); Text(store.ledger.imported ? "Updating" : "Reading your past sales, \(store.ledger.sales.count) so far") } }
            else if let last = store.ledger.lastSync { Text("Updated \(last.formatted(.relative(presentation: .named)))") }
            else if TokenStore.load() == nil { Text("Add your Whatnot token in Settings to fill in your history.") }
            if let p = store.problem, !store.syncing { Text(p + " Pull down to try again.").foregroundStyle(theme.warn) }
            if store.showNamesBlocked { Text("Your token can't read show names, so shows are listed by date.") }
        }.font(.footnote).foregroundStyle(theme.quiet)
    }
    @ViewBuilder private var showList: some View {
        Section {
            if store.shows.isEmpty, !store.syncing { Text("No sales yet").foregroundStyle(theme.quiet) }
            ForEach(store.shows) { s in
                NavigationLink(value: Place.show(s.id)) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(s.title).font(.headline).lineLimit(1)
                            Spacer()
                            Text(s.totals.money.text).font(.headline).monospacedDigit().foregroundStyle(theme.dark ? theme.accent : theme.text)
                        }
                        HStack(alignment: .firstTextBaseline) {
                            Text([s.id == ShowSummary.shop ? "Sold outside a show" : s.date.map(Self.day), "\(s.sold.count) \(s.sold.count == 1 ? "sale" : "sales")"].compactMap { $0 }.joined(separator: ", ")).foregroundStyle(theme.quiet)
                            Spacer()
                            let missing = s.withoutTickets.count
                            if missing > 0 { Text(missing == s.sold.count ? "No tickets" : "\(missing) without tickets").foregroundStyle(theme.warn) }
                            else { Text("\(s.buyers) \(s.buyers == 1 ? "buyer" : "buyers")").foregroundStyle(theme.quiet) }
                        }.font(.subheadline)
                    }.padding(.vertical, 3)
                }
            }
        }.listRowBackground(theme.card)
    }
    @ViewBuilder private var buyerList: some View {
        Section {
            if store.buyers.isEmpty { Text(store.shows.isEmpty ? "No buyers yet" : "Your token can't read buyer names. Let it read customers on Whatnot.").foregroundStyle(theme.quiet) }
            ForEach(store.buyers.prefix(500)) { b in
                NavigationLink(value: Place.buyer(b.id)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("@" + b.id).font(.headline).lineLimit(1)
                            Text("\(b.sales.count) \(b.sales.count == 1 ? "sale" : "sales")" + (b.shows > 1 ? " over \(b.shows) shows" : "")).font(.subheadline).foregroundStyle(theme.quiet)
                        }
                        Spacer()
                        Text(b.totals.money.text).font(.headline).monospacedDigit()
                    }
                }
            }
        }.listRowBackground(theme.card)
    }
    @ViewBuilder private var results: some View {
        let found = store.ledger.search(query)
        Section {
            if found.isEmpty { Text("Nothing found").foregroundStyle(theme.quiet) }
            ForEach(found.prefix(200)) { s in
                NavigationLink(value: Place.show(s.showID.flatMap { $0.isEmpty ? nil : $0 } ?? ShowSummary.shop)) { PastSaleRow(sale: s, theme: theme, dated: true) }
            }
        } footer: { if found.count > 200 { Text("Showing the newest 200 of \(found.count).") } }.listRowBackground(theme.card)
    }
    static func day(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
}

extension Theme {
    /// History uses the dark or light version of the chosen look.
    static func sheet(_ look: Look) -> Theme { .of(look == .roll ? .roll : .desk, .good) }
}
extension View {
    /// A larger sheet on iPad.
    @ViewBuilder func roomy() -> some View { if #available(iOS 18.0, *) { presentationSizing(.page) } else { self } }
    func themed(_ t: Theme) -> some View { scrollContentBackground(.hidden).background(t.background.ignoresSafeArea()).foregroundStyle(t.text).listSectionSpacing(14) }
}

struct PastSaleRow: View {
    var sale: Sale, theme: Theme
    var dated = false
    var body: some View {
        HStack(spacing: 10) {
            Text(sale.lot.map(String.init) ?? "–").font(.title3.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).frame(width: 50, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(sale.buyer.map { "@" + $0 } ?? "Sale").font(.subheadline.weight(.semibold)).lineLimit(1)
                Text([sale.item?.title, dated ? sale.soldAt.map(HistorySheet.day) : sale.soldAt?.formatted(date: .omitted, time: .shortened), sale.giveaway ? "Giveaway" : nil].compactMap { $0 }.joined(separator: ", "))
                    .font(.footnote).foregroundStyle(theme.quiet).lineLimit(1)
                if !sale.confirmed { Text(sale.statusText).font(.footnote).foregroundStyle(theme.warn) }
            }
            Spacer(minLength: 4)
            if let m = sale.amount { Text(m.text).font(.subheadline).monospacedDigit().strikethrough(sale.status == "cancelled" || sale.status == "failed").foregroundStyle(sale.counts ? theme.text : theme.quiet) }
        }.accessibilityElement(children: .combine)
    }
}

// MARK: Statistics

struct StatsSections: View {
    @EnvironmentObject var store: HistoryStore
    var theme: Theme
    @AppStorage("statsPeriod") private var period = Period.month
    var body: some View {
        let s = Stats(store.ledger, period)
        Section {
            Picker("Period", selection: $period) { ForEach(Period.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden()
        }.listRowBackground(Color.clear).listRowSeparator(.hidden)
        if s.count == 0 {
            Section { Text(period == .all ? "No sales yet" : "No sales in the last \(period.title)").foregroundStyle(theme.quiet) }.listRowBackground(theme.card)
        } else {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.totals.money.text).font(.system(size: 40, weight: .bold)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1).foregroundStyle(theme.dark ? theme.accent : theme.text)
                    Text("\(s.count) \(s.count == 1 ? "sale" : "sales")" + (s.change.map { change($0) } ?? "")).font(.subheadline).foregroundStyle(theme.quiet)
                    Chart(s.bars) { b in
                        BarMark(x: .value("Date", b.start, unit: s.barsAreMonths ? .month : .day), y: .value("Sales", b.amount)).foregroundStyle(theme.accent).cornerRadius(3)
                    }
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: s.barsAreMonths ? .dateTime.month(.abbreviated) : .dateTime.day().month(.defaultDigits)).foregroundStyle(theme.quiet) } }
                    .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(theme.line); AxisValueLabel().foregroundStyle(theme.quiet) } }
                    .frame(height: 170).padding(.top, 10)
                }.padding(.vertical, 6)
            } footer: { Text("Item sales before postage and Whatnot's fees. Giveaways, unpaid and cancelled orders aren't counted." + (s.totals.mixed ? " Sales in other currencies are left out." : "")) }.listRowBackground(theme.card)
            Section {
                if let a = s.average { LabeledContent("Average sale", value: a.text) }
                if let p = s.perHour { LabeledContent("Sales an hour while live", value: p.formatted(.number.precision(.fractionLength(p < 10 ? 1 : 0)))) }
                LabeledContent("Buyers", value: String(s.buyers))
                if let r = s.repeatShare { LabeledContent("Bought in more than one show", value: r.formatted(.percent.precision(.fractionLength(0)))) }
                if s.auctions + s.buyNow > 0 { LabeledContent("Auction / Buy It Now", value: "\(s.auctions) / \(s.buyNow)") }
                LabeledContent("Cancelled", value: String(s.cancelled))
            }.listRowBackground(theme.card)
            Section {
                if let b = s.bestShow { LabeledContent("Best show", value: b) }
                if let h = s.bestHour { LabeledContent("Best hour", value: hour(h)) }
                if let p = s.profit { LabeledContent("Profit", value: p.text) }
            } footer: {
                if s.soldShows > 0 { Text(s.profitShows == 0 ? "Open a show and add its costs to see profit here." : s.profitShows < s.soldShows ? "Profit covers the \(s.profitShows) of \(s.soldShows) shows with costs entered." : "") }
            }.listRowBackground(theme.card)
        }
    }
    private func change(_ m: Money) -> String {
        let size = Money(amount: abs(m.amount), currency: m.currency).text
        return abs(m.amount) < 0.005 ? ", same as the \(period.title) before" : ", \(m.amount > 0 ? "up" : "down") \(size) on the \(period.title) before"
    }
    private func hour(_ h: Int) -> String {
        func t(_ x: Int) -> String { let y = x % 24; return "\(y % 12 == 0 ? 12 : y % 12)\(y < 12 ? "am" : "pm")" }
        return "\(t(h)) to \(t(h + 1))"
    }
}

// MARK: One show

struct ShowDetail: View {
    @EnvironmentObject var store: HistoryStore
    @EnvironmentObject var runner: ShowRunner
    @EnvironmentObject var printer: Printer
    @EnvironmentObject var settings: AppSettings
    var id: String
    enum Page: String, CaseIterable { case sales = "Sales", packing = "Packing", money = "Money" }
    @State var page = Page.sales
    @State private var confirmTickets = false
    @State private var confirmSlips = false
    @State private var printedSlips: Set<String> = []

    private var theme: Theme { .sheet(settings.values.look) }
    private var canPrint: Bool { printer.connected && !runner.live && !runner.practice && !runner.busy }
    private var why: String { runner.live || runner.practice ? "You can print from here once the show has ended." : runner.busy ? "The printer is busy." : "Connect the printer first." }
    var body: some View {
        if let s = store.show(id) {
            List {
                Section {
                    HStack(alignment: .firstTextBaseline) {
                        Text(s.totals.money.text).font(.largeTitle.weight(.bold)).monospacedDigit().foregroundStyle(theme.dark ? theme.accent : theme.text)
                        Spacer()
                        VStack(alignment: .trailing) {
                            if let d = s.date { Text(HistorySheet.day(d)) }
                            Text("\(s.sold.count) sales, \(s.buyers) buyers")
                        }.font(.subheadline).foregroundStyle(theme.quiet)
                    }
                    Picker("Page", selection: $page) { ForEach(Page.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).labelsHidden()
                }.listRowBackground(Color.clear).listRowSeparator(.hidden)
                switch page {
                case .sales: sales(s)
                case .packing: packing(s)
                case .money: money(s)
                }
            }
            .themed(theme)
            .navigationTitle(s.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ShareLink(item: Spreadsheet(name: s.title, shows: [s]), preview: SharePreview(s.title)) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share as a spreadsheet")
            }
            .refreshable { await store.sync() }
            .task(id: s.sales.count) { await store.loadItems(for: s) }
            .onAppear {
                #if targetEnvironment(simulator)
                if let p = Page.allCases.first(where: { $0.rawValue.lowercased() == UserDefaults.standard.string(forKey: "LTDemo") }) { page = p }
                #endif
            }
        } else {
            VStack(spacing: 12) {
                if store.syncing { ProgressView(); Text("Getting this show from Whatnot") } else { Text("No sales in this show yet"); Button("Check again") { Task { await store.sync() } } }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).themed(theme)
        }
    }
    @ViewBuilder private func sales(_ s: ShowSummary) -> some View {
        let missing = s.withoutTickets
        if !missing.isEmpty {
            Section {
                Button("Print \(missing.count) missing \(missing.count == 1 ? "ticket" : "tickets")") { confirmTickets = true }.disabled(!canPrint)
                    .confirmationDialog("Print \(missing.count) \(missing.count == 1 ? "ticket" : "tickets")?", isPresented: $confirmTickets, titleVisibility: .visible) {
                        Button("Print") { runner.printPast(missing, title: s.title) }
                    } message: { Text(missing.count == 1 ? "It will be lot \(runner.journal.next)." : "They will be lots \(runner.journal.next) to \(runner.journal.next + missing.count - 1). To use other numbers, change the next lot number in Settings first.") }
            } footer: { Text(canPrint ? "These sales never had a ticket from this device." : why) }.listRowBackground(theme.card)
        }
        Section { ForEach(s.sales.reversed()) { PastSaleRow(sale: $0, theme: theme) } }.listRowBackground(theme.card)
    }
    @ViewBuilder private func packing(_ s: ShowSummary) -> some View {
        let parcels = s.parcels
        let left = parcels.filter { !store.ledger.isPacked($0) && !printedSlips.contains($0.id) }
        Section {
            Button(left.count == parcels.count ? "Print all \(left.count) packing slips" : "Print the \(left.count) slips left") { confirmSlips = true }.disabled(!canPrint || left.isEmpty)
                .confirmationDialog("Print \(left.count) packing \(left.count == 1 ? "slip" : "slips")?", isPresented: $confirmSlips, titleVisibility: .visible) {
                    Button("Print") { printSlips(left, s) }
                }
        } header: { Text("\(parcels.filter { store.ledger.isPacked($0) }.count) of \(parcels.count) parcels packed") } footer: {
            Text((canPrint ? "Tap a parcel to tick it off. Swipe it to print one slip." : why) + (s.pending > 0 ? " \(s.pending) unpaid \(s.pending == 1 ? "sale isn't" : "sales aren't") listed." : ""))
        }.listRowBackground(theme.card)
        Section {
            ForEach(parcels) { p in
                let packed = store.ledger.isPacked(p)
                Button { store.change { $0.setPacked(p, !packed) } } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: packed ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(packed ? theme.accent : theme.quiet)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.headline).lineLimit(1)
                            Text(p.lotText).font(.subheadline).foregroundStyle(theme.quiet)
                            if printedSlips.contains(p.id) { Text("Slip printed").font(.footnote).foregroundStyle(theme.quiet) }
                        }
                        Spacer()
                        if let t = p.total { Text(t.text).font(.subheadline).monospacedDigit() }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(packed ? .isSelected : [])
                    .swipeActions { Button("Print slip") { printSlips([p], s) }.tint(.blue).disabled(!canPrint) }
                    .contextMenu { Button("Print slip") { printSlips([p], s) }.disabled(!canPrint) }
            }
        }.listRowBackground(theme.card)
    }
    private func printSlips(_ parcels: [Parcel], _ s: ShowSummary) {
        Task {
            await runner.printSheets(parcels.map { ($0.id, TicketContent.slip($0, show: s)) }) { printedSlips.insert($0) }
        }
    }
    @ViewBuilder private func money(_ s: ShowSummary) -> some View {
        Section {
            LabeledContent("Sales", value: s.totals.money.text)
            if let a = s.average { LabeledContent("Average sale", value: a.text) }
            if let b = s.topBuyer { LabeledContent("Top buyer", value: "\(b.name), \(b.total.text)") }
            LabeledContent("Giveaways", value: String(s.giveaways))
            LabeledContent("Cancelled", value: String(s.cancelled))
            if s.pending > 0 { LabeledContent("Waiting for payment", value: String(s.pending)) }
        }.listRowBackground(theme.card)
        Section {
            CostField(title: "Stock", value: cost(\.stock))
            CostField(title: "Postage and packing", value: cost(\.postage))
            CostField(title: "Whatnot fees", value: cost(\.fees))
            CostField(title: "Anything else", value: cost(\.other))
            if let p = s.profit { LabeledContent("Profit") { Text(p.text).font(.headline).foregroundStyle(p.amount < 0 ? theme.warn : theme.text) } }
        } header: { Text("Your costs") } footer: { Text("Profit is sales minus the costs you enter. Postage your buyers paid isn't included in sales.") }.listRowBackground(theme.card)
        Section {
            Button("Print a show summary") { Task { await runner.printSheets([(s.id, TicketContent.summary(s))]) { _ in } } }.disabled(!canPrint)
        } footer: { if !canPrint { Text(why) } }.listRowBackground(theme.card)
    }
    private func cost(_ key: WritableKeyPath<Costs, Double?>) -> Binding<Double?> {
        Binding(get: { store.ledger.costs[id]?[keyPath: key] }, set: { v in
            store.change { l in
                var c = l.costs[id] ?? Costs()
                c[keyPath: key] = v.map { max(0, $0) }
                l.costs[id] = c.entered ? c : nil
            }
        })
    }
}
struct CostField: View {
    var title: String
    @Binding var value: Double?
    var body: some View {
        LabeledContent(title) { TextField("0.00", value: $value, format: .number.precision(.fractionLength(2))).keyboardType(.decimalPad).multilineTextAlignment(.trailing).accessibilityLabel(title) }
    }
}

struct BuyerDetail: View {
    @EnvironmentObject var store: HistoryStore
    @EnvironmentObject var settings: AppSettings
    var id: String
    var body: some View {
        let theme = Theme.sheet(settings.values.look)
        List {
            if let b = store.buyer(id) {
                Section {
                    LabeledContent("Spent", value: b.totals.money.text)
                    LabeledContent("Sales", value: String(b.sales.count))
                    LabeledContent("Shows", value: String(b.shows))
                    if let d = b.last { LabeledContent("Last bought", value: HistorySheet.day(d)) }
                }.listRowBackground(theme.card)
                Section { ForEach(b.sales) { PastSaleRow(sale: $0, theme: theme, dated: true) } }.listRowBackground(theme.card)
            }
        }.themed(theme).navigationTitle("@" + id).navigationBarTitleDisplayMode(.inline)
    }
}

/// Written only when someone actually shares it.
struct Spreadsheet: Transferable {
    var name: String
    var shows: [ShowSummary]
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { s in
            let safe = s.name.map { $0.isLetter || $0.isNumber || " -_".contains($0) ? $0 : " " }
            let title = String(safe).trimmingCharacters(in: .whitespaces)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent((title.isEmpty ? "Sales" : String(title.prefix(60))) + ".csv")
            try CSV.text(s.shows).write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}
