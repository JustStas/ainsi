import SwiftUI

private let progressLocale = Locale(identifier: "en_GB")

private func kg(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1...2)).locale(progressLocale))
}

private func weightChange(_ delta: Double) -> String {
    abs(delta) < 0.005 ? "Unchanged" : (delta > 0 ? "+" : "−") + kg(abs(delta)) + " kg"
}

private func shortDate(_ day: String) -> String {
    Day.date(day).formatted(.dateTime.day().month(.abbreviated).locale(progressLocale))
}

private func parseWeight(_ text: String) -> Double? {
    guard let value = Double(text.replacingOccurrences(of: ",", with: ".")),
          Coach.weightRange.contains(value) else { return nil }
    return (value * 100).rounded() / 100
}

struct ProgressScreen: View {
    let today: String

    var body: some View {
        ScrollView {
            VStack(spacing: MainTabLayout.gap) {
                WeightSection(today: today)
                ProgressGoalCard(today: today)
                ProgressWeekCard(today: today)
            }
            .padding(.top, MainTabLayout.dashboardTop)
            .padding(.bottom, MainTabLayout.top)
        }
        .scrollIndicators(.hidden, axes: .vertical)
        .mainTabPage()
    }
}

private struct WeightSection: View {
    @EnvironmentObject private var store: Diary
    @State private var length = WeightHistory.Range.month.rawValue
    @State private var selection: Int?
    let today: String

    var body: some View {
        let range = WeightHistory.Range(rawValue: length) ?? .month
        VStack(spacing: MainTabLayout.gap) {
            DashboardPeriodPicker(selection: $length) { selection = nil }
                .accessibilityIdentifier("weight.range")
            if store.weeklyPlan?.isReviewDue(on: today) == true {
                ReviewReminder(today: today)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            WeightCard(selection: $selection, history: WeightHistory(weights: store.weights, through: today, range: range))
                .animation(nil, value: range)
        }
        .onChange(of: today) { selection = nil }
    }
}

private struct WeightCard: View {
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    @ScaledMetric(relativeTo: .largeTitle) private var weightSize: CGFloat = 40
    @Binding var selection: Int?
    @State private var editing: WeightHistory.DayValue?
    let history: WeightHistory

    var body: some View {
        let selected = selection.flatMap { history.days.indices.contains($0) ? history.days[$0] : nil }
        let reading = selected ?? history.latest
        VStack(alignment: .leading, spacing: 0) {
            CardPair(alignment: .center) {
                if let selected {
                    Button {
                        selection = nil
                    } label: {
                        HStack(spacing: 8) {
                            Text(shortDate(selected.day)).font(.title3.bold())
                            Image(systemName: "xmark.circle.fill").foregroundStyle(theme.muted)
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear selected day")
                    .accessibilityIdentifier("weight.chart.clear")
                } else {
                    Text("Weight").font(.title3.bold())
                }
            } trailing: {
                if let day = selected ?? history.days.last { weightButton(day) }
            }
            .padding(.top, -6)

            if let reading, let weight = reading.weight {
                weightSummary(weight: weight, reading: reading, inspecting: selected != nil)
                if let source = store.healthWeightSource(reading.day) {
                    Label(source, systemImage: "heart.fill")
                        .font(.caption).foregroundStyle(theme.muted)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selected == nil ? "No weigh-ins in this period." : "No weigh-in on this day.")
                    if let selected, let average = selected.average {
                        Text("\(selected.averageTitle) · \(kg(average)) kg")
                    }
                }
                .font(.subheadline).foregroundStyle(theme.muted)
                .frame(minHeight: 42)
            }
            if history.days.contains(where: { $0.average != nil }) {
                WeightGraph(history: history, selection: $selection)
                    .padding(.top, 5)
                legend(point: selected ?? history.days.last)
                    .padding(.top, 12)
            }
        }
        .panel()
        .sheet(item: $editing) { entry in
            NavigationStack { WeightEditor(day: entry.day, weight: store.weights[entry.day]) }
                .tint(theme.accent)
                .environment(\.locale, progressLocale)
        }
    }

    private func weightButton(_ day: WeightHistory.DayValue) -> some View {
        let imported = store.isHealthWeight(day.day)
        let title = imported ? "View weight" : day.weight == nil ? "Log weight" : "Edit weight"
        let symbol = imported ? "heart.fill" : day.weight == nil ? "plus" : "pencil"
        return Button(title, systemImage: symbol) { editing = day }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.positive)
            .ainsiActionStyle()
            .controlSize(.large)
            .accessibilityValue(shortDate(day.day))
            .accessibilityIdentifier("weight.add")
    }

    private func weightSummary(weight: Double, reading: WeightHistory.DayValue, inspecting: Bool) -> some View {
        let latest = HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(kg(weight))
                .font(.system(size: weightSize, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.65).lineLimit(1)
            Text("kg").font(.title3.weight(.medium)).foregroundStyle(theme.muted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(kg(weight) + " kg")

        let comparison = VStack(alignment: .leading, spacing: 2) {
            if inspecting, let average = reading.average {
                Text(reading.averageTitle)
                Text(kg(average) + " kg").fontWeight(.semibold).foregroundStyle(theme.positive)
            } else {
                if let change = history.measuredChange {
                    let full = change.from == history.days.first?.day && reading.day == history.days.last?.day
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(weightChange(change.kg)).font(.system(.callout, design: .rounded, weight: .semibold))
                            .foregroundStyle(theme.positive)
                        Text(full ? "in " + history.range.title : "since " + shortDate(change.from))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("weight.change")
                }
                if reading.day != history.days.last?.day {
                    Text("Weighed on \(shortDate(reading.day))")
                }
            }
        }
        .font(.subheadline).foregroundStyle(theme.muted)

        let twoLines = inspecting || reading.day != history.days.last?.day
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: twoLines ? .center : .firstTextBaseline, spacing: 27) {
                latest.fixedSize()
                comparison.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                latest
                comparison
            }
        }
        .padding(.top, -5)
    }

    private func legend(point: WeightHistory.DayValue?) -> some View {
        let average = point?.average.map { kg($0) + " kg" } ?? "No recent weigh-ins"
        let line = HStack(spacing: 8) {
            Capsule().fill(theme.positive).frame(width: 18, height: 3)
            Text("7-day average")
                .accessibilityLabel((point?.averageTitle ?? "7-day average") + ", " + average)
                .accessibilityIdentifier("weight.average")
        }
        let dots = HStack(spacing: 8) {
            Circle().fill(theme.ink.opacity(0.4)).frame(width: 6, height: 6)
            Text("Weigh-ins")
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 28) { line.fixedSize(); dots.fixedSize() }
            VStack(alignment: .leading, spacing: 6) { line; dots }
        }
        .font(.footnote.weight(.medium)).foregroundStyle(theme.muted)
        .frame(maxWidth: .infinity)
    }
}

private struct WeightGraph: View {
    @Environment(\.ainsiTheme) private var theme
    @ScaledMetric(relativeTo: .caption) private var gutter: CGFloat = 44
    @ScaledMetric(relativeTo: .caption) private var bottom: CGFloat = 31
    let history: WeightHistory
    @Binding var selection: Int?

    var body: some View {
        let last = history.days.count - 1
        let index = min(last, max(0, selection ?? last))
        Canvas { context, size in
            drawPlot(&context, size: size)
        }
        .frame(height: 139 + bottom)
        .overlay {
            ChartDayTouchSurface(horizon: last, selection: $selection)
                .padding(.trailing, gutter - 6)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Weight history, " + history.range.title)
        .accessibilityValue(description(history.days[index]))
        .accessibilityHint("Adjust to select a day to view or edit.")
        .accessibilityIdentifier("weight.chart")
        .accessibilityAdjustableAction { direction in
            selection = min(last, max(0, index + (direction == .increment ? 1 : -1)))
        }
    }

    private func description(_ reading: WeightHistory.DayValue) -> String {
        let date = Day.date(reading.day).formatted(.dateTime.day().month().year().locale(progressLocale))
        let weight = reading.weight.map { kg($0) + " kg" } ?? "No weigh-in"
        let average = reading.average.map { ", \(reading.averageTitle) \(kg($0)) kg" } ?? ""
        return date + ", " + weight + average
    }

    private func drawPlot(_ context: inout GraphicsContext, size: CGSize) {
        let days = history.days
        let values = days.compactMap(\.weight) + days.compactMap(\.average)
        guard let minimum = values.min(), let maximum = values.max(), days.count > 1 else { return }
        let step = [0.5, 1, 2, 5, 10, 20, 50, 100].first { $0 * 3 >= maximum - minimum } ?? 100
        let low = floor(minimum / step) * step
        let high = ceil(maximum / step) * step
        let lower = high == low ? low - step : low
        let upper = max(high, lower + 2 * step)
        let width = max(1, size.width - gutter - 6)
        let base = size.height - bottom
        let last = days.count - 1
        let color = theme.positive
        func x(_ i: Int) -> CGFloat { 6 + width * CGFloat(i) / CGFloat(last) }
        func y(_ kg: Double) -> CGFloat { base - (base - 11) * CGFloat((kg - lower) / (upper - lower)) }
        func dot(at point: CGPoint, radius: CGFloat, tint: Color) {
            let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: rect), with: .color(tint))
        }
        for value in stride(from: lower, through: upper, by: step) {
            let line = Path { path in
                path.move(to: CGPoint(x: x(0), y: y(value)))
                path.addLine(to: CGPoint(x: x(last), y: y(value)))
            }
            context.stroke(line, with: .color(theme.ink.opacity(0.12)), lineWidth: 0.7)
            let label = Text(PortionUnit.format(value)).font(.system(.caption, design: .rounded)).foregroundStyle(theme.muted)
            context.draw(label, at: CGPoint(x: size.width - 3, y: y(value)), anchor: .trailing)
        }
        let divisions = switch history.range {
        case .week: 6
        case .quarter: 3
        case .month, .year: 4
        }
        let compact = width < 5.5 * gutter
        for tick in 0...divisions where !compact || tick == 0 || tick == divisions {
            let i = Int((Double(tick * last) / Double(divisions)).rounded())
            let date = Day.date(days[i].day)
            let caption: String
            if history.range == .year {
                caption = date.formatted(.dateTime.month(.abbreviated).locale(progressLocale))
            } else if history.range == .week, i > 0, !compact {
                caption = date.formatted(.dateTime.day().locale(progressLocale))
            } else {
                caption = shortDate(days[i].day)
            }
            let label = Text(caption).font(.caption.weight(.medium)).foregroundStyle(theme.muted)
            context.draw(label, at: CGPoint(x: i == 0 ? 2 : x(i), y: base + bottom * 0.68),
                         anchor: i == 0 ? .leading : .center)
        }

        // Draw each run separately so a week without data leaves a genuine gap.
        let dashed = Set(history.segments.filter(\.isDashed).map(\.id))
        var solidLine = Path(), dashedLine = Path()
        for run in days.split(whereSeparator: { $0.average == nil }) {
            let points = run.indices.compactMap { i in days[i].average.map { CGPoint(x: x(i), y: y($0)) } }
            guard let first = points.first, let end = points.last else { continue }
            if points.count == 1 {
                dot(at: first, radius: 3, tint: color)
                continue
            }
            var area = Path()
            area.move(to: first)
            for i in 1..<points.count {
                let a = points[i - 1], b = points[i]
                let previous = points[max(0, i - 2)], next = points[min(points.count - 1, i + 1)]
                let h = (b.x - a.x) / 3
                let c1 = CGPoint(x: a.x + h, y: a.y + (b.y - previous.y) / 6)
                let c2 = CGPoint(x: b.x - h, y: b.y - (next.y - a.y) / 6)
                area.addCurve(to: b, control1: c1, control2: c2)
                if dashed.contains(days[run.startIndex + i - 1].day) {
                    dashedLine.move(to: a)
                    dashedLine.addLine(to: b)
                } else {
                    solidLine.move(to: a)
                    solidLine.addCurve(to: b, control1: c1, control2: c2)
                }
            }
            area.addLine(to: CGPoint(x: end.x, y: base))
            area.addLine(to: CGPoint(x: first.x, y: base))
            area.closeSubpath()
            let gradient = Gradient(colors: [color.opacity(theme.heroAppearance == .dark ? 0.19 : 0.16), color.opacity(0.01)])
            context.fill(area, with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: base)))
        }
        let radius: CGFloat = history.range == .week ? 3.3 : history.range == .month ? 2.65 : 1.8
        for (i, point) in days.enumerated() {
            if let weight = point.weight {
                dot(at: CGPoint(x: x(i), y: y(weight)), radius: radius, tint: theme.ink.opacity(0.4))
            }
        }
        context.stroke(solidLine, with: .color(color), style: StrokeStyle(lineWidth: history.range == .year ? 2.3 : 2.8, lineCap: .round))
        context.stroke(dashedLine, with: .color(color), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
        let index = min(last, max(0, selection ?? last))
        if selection != nil {
            let cursor = Path { path in
                path.move(to: CGPoint(x: x(index), y: 4))
                path.addLine(to: CGPoint(x: x(index), y: base))
            }
            context.stroke(cursor, with: .color(theme.ink.opacity(0.45)), lineWidth: 1)
        }
        if let average = days[index].average {
            let point = CGPoint(x: x(index), y: y(average))
            dot(at: point, radius: 8, tint: color.opacity(0.19))
            dot(at: point, radius: 4.5, tint: color)
            dot(at: point, radius: 1.9, tint: theme.panel)
        }
    }
}

private struct ProgressGoalCard: View {
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    @State private var editing = false
    let today: String

    var body: some View {
        let settings = store.settings
        let proposal = store.weeklyProposal(today: today)
        let summary = GoalSummary(proposal: proposal, settings: settings, today: today)
        let goal = settings.goal == .maintain ? nil : settings.goalWeight
        let weight = metric(
            goal.map { PortionUnit.format($0) + " kg" } ?? settings.goal.name,
            caption: distance(to: goal, reference: proposal.referenceKg, reached: summary.reached),
            id: "goal.summary.weight"
        )
        let calories = metric(
            summary.calories.map { $0.formatted(.number.locale(progressLocale)) + " kcal/day" } ?? "Not set",
            caption: weeklyPace(summary: summary, proposal: proposal, settings: settings),
            id: "goal.summary.calories"
        )
        VStack(alignment: .leading, spacing: 5) {
            CardPair(alignment: .center) {
                Text("My goal").font(.title3.bold())
            } trailing: {
                Button("Edit") { editing = true }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .ainsiActionStyle()
                    .controlSize(.large)
                    .accessibilityIdentifier("goal.edit")
            }
            .padding(.top, -6)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) {
                    weight.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    calories.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 10) {
                    weight
                    Divider()
                    calories
                }
            }
        }
        .panel()
        .sheet(isPresented: $editing) {
            NavigationStack { WeeklyReview(today: today, intent: .goal) }
                .tint(theme.accent)
                .environment(\.locale, progressLocale)
        }
    }

    private func metric(_ value: String, caption: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value).font(.system(.title3, design: .rounded, weight: .semibold))
                .accessibilityIdentifier(id)
            Text(caption).font(.subheadline).foregroundStyle(theme.muted)
        }
        .frame(minHeight: 51)
    }

    private func distance(to goal: Double?, reference: Double?, reached: Bool) -> String {
        guard let goal else { return "Weight goal" }
        if reached { return "Goal reached" }
        guard let reference else { return "Target weight" }
        return PortionUnit.format(abs(reference - goal)) + " kg to go"
    }

    private func weeklyPace(summary: GoalSummary, proposal: WeeklyProposal, settings: CoachSettings) -> String {
        guard let calories = summary.calories else { return "Daily calories" }
        if settings.goal == .maintain || summary.reached {
            return summary.balance == 0 ? "Maintenance" : "Daily target"
        }
        let pace: Double?
        if calories == proposal.coach.target {
            pace = settings.rate
        } else {
            let maintenance = proposal.coach.forecastMaintenance(baseline: settings.baseline)
            pace = maintenance.flatMap { IntakePace(maintenance: $0, calories: calories)?.planRate(for: settings.goal) }
        }
        guard let pace, WeightEquation.paceRange.contains(pace) else { return "Daily target" }
        return (settings.goal == .lose ? "−" : "+") + kg(pace) + " kg per week"
    }
}

// The weekly review covers the seven completed days before today, independently of the chart range.
extension NutritionWeek {
    init(ending end: Date, today: Date, nutrition: (Date) -> DayNutrition) {
        let days = (-6...0).compactMap { Day.calendar.date(byAdding: .day, value: $0, to: end) }
        self.init(days: days.map(nutrition), today: today)
    }

    var reviewCalories: [Double?] {
        days.map { day in
            guard day.qualifiesForAverage, case .complete(let value) = day.amount(\.kcal),
                  (0...20_000).contains(value) else { return nil }
            return value
        }
    }

    var dateRange: String {
        guard let first = days.first, let last = days.last else { return "" }
        return shortDate(first.id) + " – " + shortDate(last.id)
    }
}

private struct ProgressWeekCard: View {
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    let today: String

    var body: some View {
        let current = Day.date(today)
        let end = Day.calendar.date(byAdding: .day, value: -1, to: current) ?? current
        let week = NutritionWeek(ending: end, today: current, nutrition: store.nutrition(on:))
        let calories = week.reviewCalories
        let recorded = calories.compactMap { $0 }
        let average = recorded.isEmpty ? NutrientAmount.unknown : .complete(recorded.reduce(0, +) / Double(recorded.count))
        let energy = average.formatted(unit: "kcal/day")
        let coverage = "\(recorded.count) of 7 days logged"
        let details = VStack(alignment: .leading, spacing: 7) {
            Text("Weekly review").font(.title3.bold()).padding(.bottom, 3)
            Text(energy).font(.system(.title3, design: .rounded, weight: .semibold))
            Text(coverage).font(.subheadline).foregroundStyle(theme.muted)
        }
        let targets = week.days.map { store.targets(on: $0.id)?.calories.map(Double.init) }
        return NavigationLink {
            ProgressWeekDetails(today: today, ending: end)
        } label: {
            HStack(spacing: 16) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        details.fixedSize()
                        Spacer(minLength: 0)
                        bars(calories, targets: targets).frame(width: 114)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        details
                        bars(calories, targets: targets)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(theme.muted.opacity(0.8))
            }
            .frame(minHeight: 83)
            .multilineTextAlignment(.leading)
            .panel()
            .contentShape(Theme.panelShape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Weekly review")
        .accessibilityValue(week.dateRange + ", " + energy + ", " + coverage)
        .accessibilityIdentifier("progress.week")
    }

    private func bars(_ calories: [Double?], targets: [Double?]) -> some View {
        Canvas { context, size in
            let maximum = max(1, (calories + targets).compactMap { $0 }.max() ?? 0)
            let slot = size.width / 7
            let tint = theme.accent.opacity(theme.heroAppearance == .dark ? 0.88 : 0.78)
            var goal = Path()
            for i in calories.indices {
                let x = slot * CGFloat(i)
                if let value = calories[i] {
                    let height = max(3, CGFloat(value / maximum) * size.height)
                    let bar = CGRect(x: x + slot * 0.17, y: size.height - height, width: slot * 0.66, height: height)
                    context.fill(Path(roundedRect: bar, cornerRadius: 4), with: .color(tint))
                } else {
                    let mark = CGRect(x: x + slot * 0.26, y: size.height - 4, width: slot * 0.48, height: 1.7)
                    context.fill(Path(roundedRect: mark, cornerRadius: 1), with: .color(theme.muted.opacity(0.7)))
                }
                if let target = targets[i] {
                    let y = (1 - CGFloat(target / maximum)) * size.height
                    goal.move(to: CGPoint(x: x, y: y))
                    goal.addLine(to: CGPoint(x: x + slot, y: y))
                }
            }
            context.stroke(goal, with: .color(theme.ink.opacity(0.72)), style: StrokeStyle(lineWidth: 1.1, dash: [3.2, 2.6]))
        }
        .frame(height: 63)
    }
}

private struct ProgressWeekDetails: View {
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    let today: String
    @State private var ending: Date

    init(today: String, ending: Date) {
        self.today = today
        _ending = State(initialValue: ending)
    }

    var body: some View {
        let date = Day.date(today)
        let week = NutritionWeek(ending: ending, today: date, nutrition: store.nutrition(on:))
        let history = WeightHistory(weights: store.weights, through: Day.key(ending))
        ScrollView {
            VStack(spacing: MainTabLayout.gap) {
                if store.weeklyPlan?.isReviewDue(on: today) == true {
                    ReviewReminder(today: today)
                }
                DatePicker("Week ending", selection: $ending, in: ...date, displayedComponents: .date)
                    .environment(\.locale, progressLocale)
                    .accessibilityIdentifier("progress.week.ending")
                WeekNutritionCard(week: week, title: week.dateRange)
                if let point = history.days.last, let average = point.average {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Weight").font(.title3.bold())
                        CardPair {
                            Text(point.averageTitle)
                        } trailing: {
                            Text(kg(average) + " kg").fontWeight(.semibold)
                        }
                        if let change = history.weeklyDifference {
                            let previous = history.days.dropLast(7).last?.measurementCount == 1
                                ? " vs one weigh-in last week" : " vs previous 7-day average"
                            Text(weightChange(change) + previous).font(.subheadline).foregroundStyle(theme.muted)
                        }
                    }
                    .panel()
                }
                ProgrammeCard(today: today)
            }
            .padding(.vertical, MainTabLayout.top)
        }
        .scrollIndicators(.hidden, axes: .vertical)
        .mainTabPage()
        .navigationTitle("Weekly review")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct WeightEditor: View {
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var date: Date
    @State private var text: String
    @State private var initialWeight: Double?
    @State private var newMeasurement = false
    private var viewingHealth: Bool { store.isHealthWeight(key) && !newMeasurement }
    @State private var confirmDeletion = false
    @State private var showingDate = false
    @State private var saveError: String?
    @FocusState private var editing: Bool
    private var key: String { Day.key(date) }

    init(day: String, weight: Double?) {
        _date = State(initialValue: min(Date(), Day.date(day)))
        _text = State(initialValue: weight.map(kg) ?? "")
        _initialWeight = State(initialValue: weight)
    }

    var body: some View {
        Form {
            Section {
                let dateLayout = typeSize >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout())
                dateLayout {
                    Button {
                        editing = false
                        showingDate = true
                    } label: {
                        LabeledContent("Date", value: date.formatted(.dateTime.day().month(.abbreviated).year().locale(progressLocale)))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityValue(key)
                    .accessibilityIdentifier("weight.date")
                    Button("Today") {
                        editing = false
                        date = Day.calendar.startOfDay(for: Date())
                    }
                    .buttonStyle(.borderless)
                    .disabled(Day.calendar.isDateInToday(date))
                    .accessibilityIdentifier("weight.date.returnToday")
                }
                .onChange(of: key) { old, new in
                    initialWeight = store.weights[new]
                    newMeasurement = false
                    if let existing = initialWeight { text = kg(existing) }
                    else if store.weights[old] != nil { text = "" }
                }
                if viewingHealth, let value = store.weights[key] {
                    LabeledContent("Weight", value: "\(kg(value)) kg")
                        .accessibilityIdentifier("weight.imported")
                    Button("Log a new weigh-in") {
                        newMeasurement = true
                        initialWeight = value
                        text = ""
                        editing = true
                    }
                    .accessibilityIdentifier("weight.new")
                } else {
                    LabeledContent("Weight, kg") {
                        TextField("0.0", text: $text)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing).focused($editing)
                            .accessibilityIdentifier("weight.value")
                    }
                }
            } footer: {
                if !viewingHealth && !text.isEmpty && parseWeight(text) == nil {
                    Text("Enter a weight between 35 and 350 kg.")
                } else if let source = store.healthWeightSource(key) {
                    Text("Current weight from \(source). A new weigh-in takes priority in Ainsi.")
                } else if store.localWeights[key] != nil {
                    Text("Saving replaces this weigh-in.")
                }
            }
            if store.localWeights[key] != nil && !store.isHealthWeight(key) {
                Button("Delete weigh-in", role: .destructive) { confirmDeletion = true }
                    .confirmationDialog("Delete weigh-in for \(shortDate(key))?", isPresented: $confirmDeletion,
                                        titleVisibility: .visible) {
                        Button("Delete", role: .destructive) {
                            save(nil)
                        }
                    }
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .navigationTitle("Weight")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let weight = parseWeight(text) else { return }
                    save(weight)
                }
                .disabled(viewingHealth || parseWeight(text) == nil || parseWeight(text) == initialWeight)
                .accessibilityIdentifier("weight.save")
            }
        }
        .onAppear { editing = !viewingHealth }
        .safeAreaInset(edge: .bottom) {
            if let saveError {
                Text(saveError).font(.footnote).foregroundStyle(.red)
                    .frame(maxWidth: .infinity).padding().background(.regularMaterial)
            }
        }
        .sheet(isPresented: $showingDate) {
            JournalCalendarPicker(date: $date, today: Day.calendar.startOfDay(for: Date()),
                                  identifier: "weight.date", onClose: { showingDate = false })
        }
    }

    private func save(_ value: Double?) {
        guard initialWeight == store.weights[key] else {
            initialWeight = store.weights[key]
            saveError = "This weigh-in changed. Review the latest value before saving."
            text = initialWeight.map(kg) ?? ""
            newMeasurement = false
            return
        }
        store.setWeight(value, day: key, explicitlyReplacing: newMeasurement)
        if let message = store.error {
            saveError = message
            store.error = nil
        } else {
            dismiss()
        }
    }
}
