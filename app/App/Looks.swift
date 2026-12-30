import SwiftUI

// MARK: Shared pieces

struct BigButton: View {
    var title: String, icon: String, theme: Theme, quiet = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.headline).frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(quiet ? theme.text : theme.onAccent)
                .background(quiet ? theme.card : theme.accent, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }
}

/// The buttons at the bottom of every look.
struct Actions: View {
    @EnvironmentObject var runner: ShowRunner
    var theme: Theme
    var open: (Sheet) -> Void
    var reprint = true
    var body: some View {
        HStack(spacing: 10) {
            if runner.live || runner.practice {
                if reprint, let last = runner.journal.lastPrinted {
                    BigButton(title: "Reprint \(last.number ?? 0)", icon: "arrow.counterclockwise", theme: theme, quiet: true) { runner.printAgain(last.id) }
                }
                BigButton(title: "Print \(runner.journal.next)", icon: "printer.fill", theme: theme) { runner.printByHand() }
                    .accessibilityHint("Prints the next lot number without a sale")
            } else {
                BigButton(title: "Print \(runner.journal.next)", icon: "printer.fill", theme: theme, quiet: true) { runner.printByHand() }
                BigButton(title: "Start show", icon: "play.fill", theme: theme) { open(runner.linked ? .start : .settings) }
            }
        }.padding(.horizontal, 16).padding(.vertical, 10)
    }
}

struct LastCheck: View {
    @EnvironmentObject var runner: ShowRunner
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { now in
            if !runner.live { Text("Not checking") }
            else if let last = runner.lastCheck { Text("Checked \(max(0, Int(now.date.timeIntervalSince(last))))s ago") }
            else { Text("Checking") }
        }.monospacedDigit()
    }
}

/// Marks a buyer who has bought in an earlier show.
struct BackAgain: View {
    @EnvironmentObject var runner: ShowRunner
    @EnvironmentObject var history: HistoryStore
    var entry: Entry
    var body: some View {
        let n = shown ? history.boughtBefore(entry.buyer, notIn: runner.journal.session?.showID ?? "") : 0
        if n > 0 {
            Text("\(n) before").font(.caption2.weight(.bold)).lineLimit(1).fixedSize().padding(.horizontal, 6).padding(.vertical, 2)
                .overlay(Capsule().stroke(lineWidth: 1)).accessibilityLabel("Bought \(n) times before")
        }
    }
    private var shown: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return !runner.practice     // practice buyers are made up
        #endif
    }
}

extension Entry {
    var headline: String {
        if let buyer, !buyer.isEmpty { return "@" + buyer }
        return manual ? "Printed by hand" : "Sale"
    }
    var statusText: String {
        if wantsCopy { return "Reprinting" }
        switch state {
        case .waiting, .skipped, .check, .failed: return reason?.text ?? "Waiting"
        case .queued: return "In the queue"
        case .printing: return "Printing"
        case .printed: return cancelledAfterPrint ? "Cancelled after printing" : numberOnly == true ? "Printed the number only" : "Printed"
        }
    }
    var numberText: String { number.map(String.init) ?? "–" }
    var quietRow: Bool { state == .skipped || state == .waiting }
}

struct EmptyList: View {
    @EnvironmentObject var runner: ShowRunner
    var theme: Theme
    var open: (Sheet) -> Void
    var body: some View {
        VStack(spacing: 14) {
            Text(runner.live ? "No sales yet" : "Ready when you are").font(.title3.weight(.semibold))
            Text(runner.live ? "Each sale appears here and prints by itself." : "Run the pre-show check, or try a practice show with made-up sales.")
                .font(.subheadline).foregroundStyle(theme.quiet).multilineTextAlignment(.center)
            if !runner.live {
                Button("Pre-show check") { open(.check) }.font(.headline).padding(.horizontal, 18).frame(minHeight: 46)
                    .background(theme.card, in: Capsule()).buttonStyle(.plain)
            }
        }.padding(28).frame(maxWidth: 420)
    }
}

// MARK: A. Control desk

struct DeskView: View {
    @EnvironmentObject var runner: ShowRunner
    @EnvironmentObject var printer: Printer
    var theme: Theme
    var pick: (Entry) -> Void
    var open: (Sheet) -> Void
    var body: some View {
        GeometryReader { box in
            if box.size.width > 700 {
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 12) { status; last; Spacer(); Actions(theme: theme, open: open).padding(.horizontal, -16) }.frame(width: box.size.width * 0.42)
                    list
                }.padding(.horizontal, 16)
            } else {
                VStack(spacing: 12) {
                    Group { status; last }.padding(.horizontal, 16)
                    list.padding(.horizontal, 16)
                    Actions(theme: theme, open: open)
                }
            }
        }
    }
    private var status: some View {
        let h = runner.health
        let colour: Color = h.level == .good ? theme.accent : h.level == .idle ? theme.quiet : h.level == .attention ? theme.warn : .hex(0xFF7B72)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(colour).frame(width: 11, height: 11)
                VStack(alignment: .leading, spacing: 2) {
                    Text(h.title).font(.headline).foregroundStyle(colour)
                    if !h.detail.isEmpty { Text(h.detail).font(.subheadline).foregroundStyle(theme.quiet).fixedSize(horizontal: false, vertical: true) }
                }
            }
            HStack {
                Label(runner.practice && runner.savePaper ? "Pretend printer" : printer.connected ? "Printer ready" : "No printer", systemImage: "printer")
                Spacer()
                LastCheck()
            }.font(.footnote).foregroundStyle(theme.quiet)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).background(theme.card, in: RoundedRectangle(cornerRadius: 16))
    }
    @ViewBuilder private var last: some View {
        if let e = runner.journal.lastPrinted {
            Button { pick(e) } label: {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Last printed").font(.footnote).foregroundStyle(theme.quiet)
                        Text(e.numberText).font(.system(size: 64, weight: .heavy)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1).foregroundStyle(theme.accent)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(e.headline).font(.headline).lineLimit(1)
                        if let t = e.item?.title { Text(t).font(.subheadline).foregroundStyle(theme.quiet).lineLimit(2).multilineTextAlignment(.trailing) }
                        if let p = e.price { Text(p.text).font(.subheadline.weight(.semibold)) }
                    }
                }.padding(14).background(theme.card, in: RoundedRectangle(cornerRadius: 16))
            }.buttonStyle(.plain)
        }
    }
    private var list: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !runner.journal.entries.isEmpty {
                Text("\(runner.journal.printedCount) printed, \(runner.journal.queuedCount) queued, \(runner.journal.waitingCount) waiting").font(.footnote).foregroundStyle(theme.quiet).monospacedDigit()
            }
            ScrollView {
                if runner.journal.entries.isEmpty { EmptyList(theme: theme, open: open).frame(maxWidth: .infinity) }
                LazyVStack(spacing: 0) {
                    ForEach(runner.journal.newestFirst) { e in
                        Button { pick(e) } label: { row(e) }.buttonStyle(.plain)
                        Rectangle().fill(theme.line).frame(height: 1)
                    }
                }
            }
        }
    }
    private func row(_ e: Entry) -> some View {
        HStack(spacing: 12) {
            Text(e.numberText).font(.title2.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).frame(width: 58, alignment: .leading).foregroundStyle(e.quietRow ? theme.quiet : theme.text)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) { Text(e.headline).font(.subheadline.weight(.semibold)).lineLimit(1); BackAgain(entry: e) }
                if e.state == .printed, !e.cancelledAfterPrint, !e.wantsCopy, e.numberOnly != true { if let t = e.item?.title { Text(t).font(.footnote).foregroundStyle(theme.quiet).lineLimit(1) } }
                else { Text(e.statusText).font(.footnote).foregroundStyle(e.needsYou || e.cancelledAfterPrint || e.numberOnly == true || e.quietRow ? theme.warn : theme.accent).lineLimit(2) }
            }
            Spacer(minLength: 6)
            if let p = e.price { Text(p.text).font(.subheadline).monospacedDigit().foregroundStyle(theme.quiet) }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.quiet)
        }.frame(minHeight: 56).contentShape(Rectangle())
    }
}

// MARK: B. Ticket roll

struct RollView: View {
    @EnvironmentObject var runner: ShowRunner
    var theme: Theme
    var pick: (Entry) -> Void
    var open: (Sheet) -> Void
    var body: some View {
        VStack(spacing: 0) {
            slot
            ScrollView {
                if runner.journal.entries.isEmpty { EmptyList(theme: theme, open: open).frame(maxWidth: .infinity).padding(.top, 20) }
                LazyVStack(spacing: 0) {
                    let list = runner.journal.newestFirst
                    let top = list.first { $0.number != nil }?.id
                    ForEach(list) { e in
                        Button { pick(e) } label: { paper(e, large: e.id == top) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 34).animation(.easeOut(duration: 0.35), value: runner.journal.entries.count)
            }
            Actions(theme: theme, open: open)
        }.frame(maxWidth: 520)
    }
    private var slot: some View {
        let h = runner.health
        return VStack(alignment: .leading, spacing: 3) {
            HStack { Text(h.title).font(.headline); Spacer(); Text("\(runner.journal.printedCount) printed").font(.subheadline).monospacedDigit() }
            HStack(alignment: .top) { Text(h.detail).fixedSize(horizontal: false, vertical: true); Spacer(); LastCheck() }.font(.footnote).opacity(0.9)
        }.foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 12)
            .background(h.level == .stopped ? Color.hex(0xA31621) : h.level == .attention ? .hex(0x8A4B00) : .hex(0x16252E), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 16)
    }
    private func paper(_ e: Entry, large: Bool) -> some View {
        VStack(spacing: 6) {
            if large {
                Text(e.numberText).font(.system(size: 108, weight: .black)).monospacedDigit().minimumScaleFactor(0.4).lineLimit(1)
                Text(e.headline).font(.title3.weight(.bold)).lineLimit(1)
                BackAgain(entry: e)
                if let t = e.item?.title { Text(t).font(.subheadline).lineLimit(2).multilineTextAlignment(.center) }
                if let p = e.price { Text(p.text).font(.title3.weight(.bold)) }
            } else {
                HStack {
                    Text(e.numberText).font(.title.weight(.black)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).frame(width: 74, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) { Text(e.headline).font(.subheadline.weight(.bold)).lineLimit(1); BackAgain(entry: e) }
                        if let t = e.item?.title { Text(t).font(.footnote).lineLimit(1) }
                    }
                    Spacer(minLength: 4)
                    if let p = e.price { Text(p.text).font(.subheadline.weight(.bold)).monospacedDigit() }
                }
            }
            if e.state != .printed || e.cancelledAfterPrint || e.wantsCopy || e.numberOnly == true {
                Text(e.statusText).font(.footnote.weight(.semibold)).foregroundStyle(theme.warn).frame(maxWidth: .infinity, alignment: large ? .center : .leading)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity)
        .background(e.quietRow ? Color.hex(0xEFF3F5) : .white)
        .overlay(alignment: .bottom) { DashedLine().stroke(theme.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])).frame(height: 1.5) }
        .contentShape(Rectangle())
    }
}
struct DashedLine: Shape {
    func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: 0, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } }
}

// MARK: C. Big board

struct BoardView: View {
    @EnvironmentObject var runner: ShowRunner
    var theme: Theme
    var pick: (Entry) -> Void
    var open: (Sheet) -> Void
    var body: some View {
        GeometryReader { box in
            VStack(spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(runner.health.title).font(.title2.weight(.bold))
                        Text(runner.health.detail).font(.subheadline).foregroundStyle(theme.quiet).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    LastCheck().font(.footnote).foregroundStyle(theme.quiet)
                }.padding(.horizontal, 18)
                Spacer(minLength: 0)
                if let e = hero {
                    Button { pick(e) } label: {
                        VStack(spacing: 4) {
                            Text(e.printedAt != nil ? "Last printed" : e.number == nil ? e.statusText : "Next to print").font(.title3.weight(.semibold)).foregroundStyle(theme.quiet)
                            Text(e.numberText).font(.system(size: min(box.size.width * 0.62, box.size.height * 0.42), weight: .black)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.2)
                            Text(e.headline).font(.title.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
                            BackAgain(entry: e)
                            if let t = e.item?.title { Text(t).font(.title3).lineLimit(2).multilineTextAlignment(.center) }
                            if let p = e.price { Text(p.text).font(.title2.weight(.bold)) }
                        }.padding(.horizontal, 18)
                    }.buttonStyle(.plain)
                } else { EmptyList(theme: theme, open: open) }
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    ForEach(others) { e in
                        Rectangle().fill(theme.line).frame(height: 1)
                        Button { pick(e) } label: {
                            HStack {
                                Text(e.numberText).font(.title3.weight(.heavy)).monospacedDigit().frame(width: 64, alignment: .leading).lineLimit(1).minimumScaleFactor(0.5)
                                VStack(alignment: .leading) {
                                    HStack(spacing: 6) { Text(e.headline).font(.subheadline.weight(.semibold)).lineLimit(1); BackAgain(entry: e) }
                                    if e.state != .printed || e.cancelledAfterPrint || e.numberOnly == true { Text(e.statusText).font(.footnote).foregroundStyle(theme.warn).lineLimit(1) }
                                }
                                Spacer()
                                if let p = e.price { Text(p.text).font(.subheadline).monospacedDigit() }
                            }.frame(minHeight: 50).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 18)
                AllSales(theme: theme, pick: pick)
                Actions(theme: theme, open: open)
            }
        }
    }
    private var hero: Entry? { runner.journal.lastPrinted ?? runner.journal.upNext }
    private var others: [Entry] {
        let rest = runner.journal.newestFirst.filter { $0.id != hero?.id }
        return Array((rest.filter(\.needsYou) + rest.filter { !$0.needsYou }).prefix(3))
    }
}

/// Opens the full list from the Big board.
struct AllSales: View {
    @EnvironmentObject var runner: ShowRunner
    var theme: Theme
    var pick: (Entry) -> Void
    @State private var showing = false
    var body: some View {
        if runner.journal.entries.count > 4 {
            Button("See all \(runner.journal.entries.count)") { showing = true }.font(.subheadline.weight(.semibold)).buttonStyle(.plain).frame(minHeight: 44)
                .sheet(isPresented: $showing) {
                    NavigationStack {
                        List(runner.journal.newestFirst) { e in
                            NavigationLink { SaleDetail(id: e.id) } label: {
                                HStack {
                                    Text(e.numberText).font(.title3.weight(.heavy)).monospacedDigit().frame(width: 60, alignment: .leading)
                                    VStack(alignment: .leading) { Text(e.headline).font(.subheadline.weight(.semibold)); Text(e.statusText).font(.footnote).foregroundStyle(.secondary) }
                                }
                            }
                        }.navigationTitle("All sales").navigationBarTitleDisplayMode(.inline)
                            .toolbar { Button("Done") { showing = false } }
                    }.environmentObject(runner)
                }
        }
    }
}
