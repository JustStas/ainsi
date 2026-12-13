import Charts
import SwiftUI

struct ProgressEnergyCard: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var valueSize: CGFloat = 26
    @State private var showingInfo = false
    @State private var openTargets = false
    let report: ProgressNutrition
    let range: WeightHistory.Range
    @Binding var selection: Int?
    let viewTargets: () -> Void

    private var bins: [ProgressNutrition.Bin] { report.bins }
    private var selected: ProgressNutrition.Bin? {
        guard let selection, bins.indices.contains(selection) else { return nil }
        return bins[selection]
    }

    private var burnColor: Color { theme.heroAppearance == .dark ? .cyan : .blue }
    private var targetStyle: StrokeStyle { StrokeStyle(lineWidth: 1.3, lineCap: .round, dash: [3, 3.5]) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if report.logged > 0 || bins.contains(where: { $0.burn != nil }) {
                metrics
                // Returning from a lower card can otherwise reuse the offscreen
                // plot's previous axes even after the headline has changed.
                chart.id(range).padding(.top, 5)
                footer.padding(.top, 10)
            } else {
                Text("Log food or mark a fasting day to see your intake here. Averages start with completed days.")
                    .font(.subheadline).foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .panel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("progress.energy")
        .sheet(isPresented: $showingInfo, onDismiss: {
            if openTargets {
                openTargets = false
                viewTargets()
            }
        }) {
            information
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            let title = selected.map { dates($0.start, $0.end) } ?? "Energy balance"
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            layout {
                Text(title).font(.title3.bold())
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.65)
                Text("kcal/day").font(.footnote).foregroundStyle(theme.muted).fixedSize()
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Button {
                if selected == nil { showingInfo = true } else { selection = nil }
            } label: {
                Image(systemName: selected == nil ? "info.circle" : "xmark.circle.fill")
                    .foregroundStyle(selected == nil ? theme.accent : theme.muted)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(selected == nil ? "How energy balance is estimated" : "Clear energy selection")
            .accessibilityIdentifier(selected == nil ? "progress.energy.info" : "progress.energy.clear")
        }
        .padding(.top, -10).padding(.trailing, -10).padding(.bottom, -2)
    }

    private var metrics: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        // An unlogged selection must never fall back to the period average.
        let intake = selected.map { $0.pairedIntake ?? $0.intake } ?? (report.pairedIntake ?? report.intake)
        let burn = selected.map(\.burn) ?? report.burn
        let balance = selected.map(\.balance) ?? report.balance
        return layout {
            metric("Intake", amount(intake)) {
                Image(systemName: "chart.bar.fill").font(.caption).foregroundStyle(theme.warning)
            }
            metric("Est. burn", amount(burn)) {
                Capsule().fill(burnColor).frame(width: 14, height: 3)
            }
            metric("Balance", amount(balance, signed: true), highlight: balance != nil) { EmptyView() }
        }
    }

    private func metric(_ label: String, _ value: String, highlight: Bool = false,
                        @ViewBuilder key: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                key().accessibilityHidden(true)
                Text(label).font(.footnote.weight(.medium)).foregroundStyle(theme.muted)
            }
            Text(value).font(.system(size: valueSize, weight: .bold, design: .rounded))
                .foregroundStyle(highlight ? theme.positive : theme.ink)
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        let target = selected.map(\.target) ?? report.target
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if let target {
                HStack(spacing: 5) {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 2))
                        path.addLine(to: CGPoint(x: 17, y: 2))
                    }
                    .stroke(style: targetStyle).frame(width: 17, height: 4)
                    Text("Target " + amount(target)).fontWeight(.medium)
                }
            } else {
                Text("No target")
            }
            if typeSize < .xxLarge { Spacer(minLength: 0) }
            Text(coverage).lineLimit(typeSize >= .xxLarge ? nil : 1).minimumScaleFactor(0.75)
        }
        .font(.footnote).foregroundStyle(theme.muted)
    }

    private var coverage: String {
        let logged = selected?.logged ?? report.logged
        let paired = selected?.paired ?? report.paired
        if let selected, selected.start == selected.end {
            return logged == 0 ? "No complete log" : "Logged"
        }
        let days = selected.map { bin in
            (Day.calendar.dateComponents([.day], from: Day.date(bin.start), to: Day.date(bin.end)).day ?? 0) + 1
        } ?? report.days
        if paired > 0 && paired < logged { return "\(logged)/\(days) logged · \(paired) paired" }
        return "\(logged) of \(days) " + (days == 1 ? "day logged" : "days logged")
    }

    private var chart: some View {
        let largest = bins.map { max($0.intake ?? 0, $0.burn ?? 0, $0.target ?? 0) }.max() ?? 0
        let ceiling = max(1000, ceil(largest / 500) * 500)
        let count = bins.count
        return Chart {
            ForEach(bins.indices, id: \.self) { i in
                intakeMark(i)
            }
            ForEach(bins.indices, id: \.self) { i in
                if let target = bins[i].target, i == 0 || bins[i - 1].target != target {
                    // One mark per uninterrupted target keeps the dash pattern continuous.
                    let end = bins[i...].firstIndex { $0.target != target } ?? count
                    RuleMark(xStart: .value("Start", Double(i)), xEnd: .value("End", Double(end)),
                             y: .value("Target", target))
                        .foregroundStyle(theme.ink.opacity(0.8)).lineStyle(targetStyle)
                }
            }
            let points = burnPoints
            ForEach([true, false], id: \.self) { outline in
                ForEach(points, id: \.x) { point in
                    LineMark(x: .value("Date", point.x), y: .value("Estimated burn", point.value),
                             series: .value("Run", outline ? -point.run - 1 : point.run))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: outline ? 5.4 : 2.7, lineCap: .round))
                        .foregroundStyle(outline ? theme.panel : burnColor)
                }
            }
            if let selection, bins.indices.contains(selection) {
                RuleMark(x: .value("Selected", Double(selection) + 0.5))
                    .foregroundStyle(theme.ink.opacity(0.75))
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: 0...Double(max(1, count)), range: .plotDimension(padding: 0))
        .chartYScale(domain: 0...ceiling, range: .plotDimension(padding: 3))
        .chartYAxis {
            AxisMarks(values: [0, ceiling / 2, ceiling]) { tick in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.7)).foregroundStyle(theme.ink.opacity(0.14))
                if let value = tick.as(Double.self) {
                    AxisValueLabel { Text(amount(value)).font(.caption).foregroundStyle(theme.muted) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: dateTicks) { tick in
                if let x = tick.as(Double.self) {
                    let anchor: UnitPoint = x == 0 ? .topLeading : x == Double(count) ? .topTrailing : .top
                    let edge = x == 0 || x == Double(count)
                    AxisValueLabel(centered: false, anchor: anchor,
                                   collisionResolution: .greedy(priority: edge ? 1 : 0, minimumSpacing: 8),
                                   horizontalSpacing: 0, verticalSpacing: 8) {
                        Text(dateLabel(x)).font(.caption.weight(.medium)).foregroundStyle(theme.muted)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame, count > 0 {
                    let plot = geometry[frame]
                    ChartDayTouchSurface(horizon: count - 1, selection: $selection, bins: true)
                        .frame(width: plot.width, height: plot.height)
                        .position(x: plot.midX, y: plot.midY)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(height: typeSize.isAccessibilitySize ? 185 : 134)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Energy balance, " + range.title)
        .accessibilityValue(readout)
        .accessibilityHint("Adjust to inspect intake, estimated burn and balance.")
        .accessibilityAdjustableAction { direction in
            guard count > 0 else { return }
            if direction == .increment { selection = min(count - 1, (selection ?? -1) + 1) }
            if direction == .decrement { selection = max(0, (selection ?? count) - 1) }
        }
        .accessibilityIdentifier("progress.energy.chart")
    }

    @ChartContentBuilder
    private func intakeMark(_ index: Int) -> some ChartContent {
        let x = Double(index) + 0.5
        if let intake = bins[index].intake {
            if intake == 0 {
                PointMark(x: .value("Date", x), y: .value("Intake", 0.0))
                    .foregroundStyle(theme.warning).symbolSize(26)
            } else {
                let halfWidth = min(0.35, Double(bins.count) * 0.043)
                RectangleMark(xStart: .value("Start", x - halfWidth), xEnd: .value("End", x + halfWidth),
                              yStart: .value("Base", 0.0), yEnd: .value("Intake", intake))
                    .clipShape(.rect(cornerRadius: 3.5))
                    .foregroundStyle(theme.warning.opacity(selection == nil || selection == index ? 0.93 : 0.5))
            }
        } else {
            RectangleMark(x: .value("Date", x), y: .value("Intake", 0.0), width: 5, height: 2)
                .foregroundStyle(theme.muted.opacity(0.75))
        }
    }

    // Extend each estimate to the edge of its bin, including single-day runs.
    // A new series after every gap prevents Charts from bridging unknown days.
    private var burnPoints: [(x: Double, value: Double, run: Int)] {
        var points: [(Double, Double, Int)] = []
        var run = 0
        for i in bins.indices {
            guard let burn = bins[i].burn else { continue }
            if i == 0 || bins[i - 1].burn == nil {
                run = i
                points.append((Double(i), burn, run))
            }
            points.append((Double(i) + 0.5, burn, run))
            if i == bins.count - 1 || bins[i + 1].burn == nil {
                points.append((Double(i + 1), burn, run))
            }
        }
        return points
    }

    private var dateTicks: [Double] {
        if bins.isEmpty { return [] }
        if bins.count == 1 { return [0.5] }
        if range == .week && typeSize < .xxLarge {
            return bins.indices.map { $0 == 0 ? 0 : Double($0) + 0.5 }
        }
        // Each end label occupies a full width inside the plot. Leave room
        // for both before Charts resolves collisions at the actual plot width.
        let divisions = min(bins.count / 2, typeSize >= .xxLarge ? 2 : 3)
        return (0...divisions).map { (Double($0) * Double(bins.count) / Double(divisions)).rounded() }
    }

    private func dateLabel(_ x: Double) -> String {
        guard !bins.isEmpty else { return "" }
        let last = x >= Double(bins.count)
        let key = last ? bins[bins.count - 1].end : bins[Int(x)].start
        let date = Day.date(key)
        if range == .week, x > 0 { return date.formatted(.dateTime.day().locale(journalLocale)) }
        if report.days > 180 {
            let month = date.formatted(.dateTime.month(.abbreviated).locale(journalLocale))
            return month + " ’" + date.formatted(.dateTime.year(.twoDigits).locale(journalLocale))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(journalLocale))
    }

    private var readout: String {
        guard let bin = selected else { return "Daily averages. " + coverage }
        return dates(bin.start, bin.end) + ", intake " + amount(bin.pairedIntake ?? bin.intake) +
            ", estimated burn " + amount(bin.burn) + ", balance " + amount(bin.balance, signed: true) + " kcal per day"
    }

    private func dates(_ start: String, _ end: String) -> String {
        let style = Date.IntervalFormatStyle().day().month(.abbreviated).year().locale(journalLocale)
        return (Day.date(start)..<Day.date(end)).formatted(style)
    }

    private func amount(_ value: Double?, signed: Bool = false) -> String {
        guard let value else { return "—" }
        let number = Int(value.rounded())
        let sign = number < 0 ? "−" : signed && number > 0 ? "+" : ""
        return sign + abs(number).formatted(.number.locale(journalLocale))
    }

    private var information: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Days logged", value: report.days > 0 ? "\(report.logged) of \(report.days)" : "0")
                    LabeledContent("Intake", value: amount(report.intake))
                    LabeledContent("Average target", value: amount(report.target))
                } header: {
                    if let first = bins.first, let last = bins.last { Text(dates(first.start, last.end)) }
                } footer: {
                    Text("Averages use complete days through yesterday, including fasting at zero. The dashed line shows your target on each date.")
                }
                .listRowBackground(theme.panel)
                Section {
                    LabeledContent("Paired days", value: report.logged > 0 ? "\(report.paired) of \(report.logged)" : "0")
                    if report.paired > 0 && report.paired < report.logged {
                        LabeledContent("Intake on paired days", value: amount(report.pairedIntake))
                    }
                    LabeledContent("Estimated burn", value: amount(report.burn))
                    LabeledContent("Balance", value: amount(report.balance, signed: true))
                } footer: {
                    Text("Burn uses food logs and weight changes over 2–4 weeks. Bars show all complete logs. The figures above the chart compare days with both intake and burn. Balance is intake minus burn.")
                }
                .listRowBackground(theme.panel)
                Button("View daily targets") {
                    openTargets = true
                    showingInfo = false
                }
                .accessibilityIdentifier("progress.energy.targets")
                .listRowBackground(theme.panel)
            }
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .navigationTitle("Energy balance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingInfo = false }
                }
            }
        }
        .tint(theme.accent)
        .presentationDetents([.large])
    }
}
