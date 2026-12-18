import SwiftUI

let progressLocale = Locale(identifier: "en_GB")

func kg(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1...2)).locale(progressLocale))
}

private func weightChange(_ delta: Double) -> String {
    abs(delta) < 0.005 ? "Unchanged" : (delta > 0 ? "+" : "−") + kg(abs(delta)) + " kg"
}

func shortDate(_ day: String) -> String {
    Day.date(day).formatted(.dateTime.day().month(.abbreviated).locale(progressLocale))
}

private func parseWeight(_ text: String) -> Double? {
    guard let value = Double(text.replacingOccurrences(of: ",", with: ".")),
          Coach.weightRange.contains(value) else { return nil }
    return (value * 100).rounded() / 100
}

/// Compute all ranges together. The picker and chart gestures only select existing
/// values, and an obsolete task can never replace a newer diary revision.
struct ProgressReport {
    typealias Period = WeightHistory.Range
    let nutrition: [Period: ProgressNutrition]
    let histories: [Period: WeightHistory]
    let proposal: WeeklyProposal
    let settings: CoachSettings
    let goal: GoalSummary
    let today: String
    let maintenance: WeightRange.Assessment?
    let coverage: [Period: WeightRange.Comparison]
    let planStatus: WeightRange.PlanStatus
    let expectedWeight: Double?

    init(input: ProgressNutrition.Input, proposal: WeeklyProposal, settings: CoachSettings) {
        today = input.today
        self.settings = settings
        self.proposal = proposal
        goal = GoalSummary(proposal: proposal, settings: settings, today: input.today)
        nutrition = ProgressNutrition.reports(input)
        histories = Dictionary(uniqueKeysWithValues: Period.allCases.map { range in
            (range, WeightHistory(weights: input.weights, through: input.today, range: range))
        })
        planStatus = WeightRange.planStatus(settings: settings, proposal: proposal, today: input.today)
        expectedWeight = WeightRange.expectedWeight(settings: settings, today: input.today)
        if let band = settings.weightRange, let history = histories[.all] {
            maintenance = proposal.assessment ?? band.assessment(weights: input.weights, today: input.today)
            coverage = Dictionary(uniqueKeysWithValues: Period.allCases.map { period in
                (period, band.coverage(history: history, period: period))
            })
        } else {
            maintenance = nil
            coverage = [:]
        }
    }

    // A manual starting point belongs to the scenario editor. Joining it to
    // real measurements would produce a fictional jump at today's date.
    var forecast: ForecastSeries? {
        guard settings.goal != .maintain, let reference = proposal.referenceKg, let weekly = goal.weekly,
              abs(weekly.kg(at: 0) - reference) < 0.005 else { return nil }
        return weekly
    }
}

struct ProgressScreen: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("progressChangesFirst") private var changesFirst = false
    @State private var length = WeightHistory.Range.month.rawValue
    @State private var weightSelection: Int?
    @State private var energySelection: Int?
    @State private var projecting = false
    @State private var report: ProgressReport?
    @State private var loaded: Request?
    let today: String

    private struct Request: Equatable {
        let today: String
        let revision: UInt64
    }
    private enum Anchor { case top, targets }
    private var range: WeightHistory.Range { WeightHistory.Range(rawValue: length) ?? .month }

    var body: some View {
        let request = Request(today: today, revision: store.stateRevision)
        VStack(spacing: 10) {
            DashboardPeriodPicker(selection: $length, includesAllTime: true, clearInspection: clearInspection)
                .accessibilityIdentifier("weight.range")
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        if store.reviewNotice(today: today)?.needsAttention == true {
                            ReviewReminder(today: today)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        if let report, let history = report.histories[range] {
                            cards(report, history: history, proxy: proxy)
                                .animation(nil, value: length)
                        } else {
                            ProgressView("Loading progress…")
                                .frame(maxWidth: .infinity, minHeight: 160).panel()
                        }
                    }
                    .padding(.bottom, MainTabLayout.top)
                    .id(Anchor.top)
                }
                .scrollIndicators(.hidden, axes: .vertical)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
            }
        }
        .padding(.top, MainTabLayout.dashboardTop)
        .mainTabPage()
        .task(id: request) {
            guard loaded != request else { return }
            let input = store.progressInput(through: today)
            let settings = store.settings
            let proposal = store.weeklyProposal(today: today)
            let task = Task.detached(priority: .userInitiated) {
                ProgressReport(input: input, proposal: proposal, settings: settings)
            }
            let updated = await withTaskCancellationHandler {
                await task.value
            } onCancel: { task.cancel() }
            guard !Task.isCancelled, request.revision == store.stateRevision else { return }
            reconcileSelections(with: updated)
            report = updated
            loaded = request
        }
    }

    @ViewBuilder private func cards(_ report: ProgressReport, history: WeightHistory, proxy: ScrollViewProxy) -> some View {
        WeightCard(report: report, history: history, selection: $weightSelection, projecting: $projecting)
            .onChange(of: weightSelection) { if weightSelection != nil { energySelection = nil } }
        let changes = ProgressChangesCard(histories: report.histories, selected: range) { period in
            clearInspection()
            projecting = false
            length = period.rawValue
            scroll(proxy, to: .top)
        }
        if changesFirst { changes }
        ProgressEnergyCard(report: report.nutrition[range] ?? .empty, range: range, selection: $energySelection) {
            scroll(proxy, to: .targets)
        }
        .onChange(of: energySelection) { if energySelection != nil { weightSelection = nil } }
        if !changesFirst { changes }
        ProgressGoalsCard(report: report, range: range,
                          reviewDue: store.weeklyPlan?.isReviewDue(on: today) == true).id(Anchor.targets)
        ProgressWeekCard(today: today)
    }

    private func clearInspection() {
        weightSelection = nil
        energySelection = nil
    }

    private func reconcileSelections(with updated: ProgressReport) {
        if updated.forecast == nil { projecting = false }
        guard let report, updated.today == report.today else {
            clearInspection()
            return
        }
        if let selection = weightSelection, let history = updated.histories[range] {
            let newHorizon = projecting ? updated.forecast?.horizon ?? 0 : 0
            if report.histories[range]?.days.first?.day != history.days.first?.day ||
                selection > history.elapsedDays + newHorizon {
                weightSelection = nil
            }
        }
        if let i = energySelection {
            guard let before = report.nutrition[range]?.bins, let after = updated.nutrition[range]?.bins,
                  before.indices.contains(i), after.indices.contains(i),
                  before[i].start == after[i].start, before[i].end == after[i].end else {
                energySelection = nil
                return
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, to anchor: Anchor) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
            proxy.scrollTo(anchor, anchor: .top)
        }
    }
}

private struct WeightCard: View {
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    @ScaledMetric(relativeTo: .largeTitle) private var weightSize: CGFloat = 42
    @State private var editing: WeightHistory.DayValue?
    @State private var showGoal = false
    @State private var showGoalSummary = false
    @State private var showMeasurements = false
    let report: ProgressReport
    let history: WeightHistory
    @Binding var selection: Int?
    @Binding var projecting: Bool

    private var forecast: ForecastSeries? { projecting ? report.forecast : nil }
    private var selected: WeightHistory.DayValue? {
        selection.flatMap(history.reading(at:))
    }
    private var futureDay: Int? {
        guard let forecast, let selection else { return nil }
        let offset = selection - history.elapsedDays
        return (1...forecast.horizon).contains(offset) ? offset : nil
    }
    private var selectedDate: String? {
        if let futureDay {
            return Day.calendar.date(byAdding: .day, value: futureDay, to: Day.date(report.today)).map(Day.key)
        }
        return selected?.day
    }
    private var goalWeight: Double? { report.settings.goal == .maintain ? nil : report.settings.goalWeight }
    private var hasForecastAction: Bool {
        goalWeight != nil && report.proposal.referenceKg != nil && !report.goal.reached
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.top, -14)
            reading.padding(.vertical, -2)
            if history.days.contains(where: { $0.average != nil }) {
                ProgressWeightChart(history: history, forecast: forecast, selection: $selection,
                                    targetRange: report.settings.weightRange)
                legend.padding(.top, -10)
            }
            Divider().padding(.top, 2)
            if let coverage = report.coverage[history.range] {
                goalRow
                timeInRange(coverage)
            } else {
                goalRow.padding(.bottom, -14)
            }
        }
        .panel()
        .sheet(item: $editing) { value in
            NavigationStack { WeightEditor(day: value.day, weight: store.weights[value.day]) }
                .tint(theme.accent)
                .environment(\.locale, progressLocale)
        }
        .sheet(isPresented: $showMeasurements) { measurements }
        .sheet(isPresented: $showGoalSummary) {
            ProgressGoalSummary(report: report)
        }
        .sheet(isPresented: $showGoal) {
            NavigationStack { WeeklyReview(today: report.today, intent: .goal) }
                .tint(theme.accent)
                .environment(\.locale, progressLocale)
        }
    }

    private var header: some View {
        CardPair(alignment: .center) {
            if let day = selectedDate {
                Button { selection = nil } label: {
                    HStack(spacing: 6) {
                        Text(Day.date(day).formatted(.dateTime.day().month(.abbreviated).year().locale(progressLocale)))
                            .font(.headline)
                        Image(systemName: "xmark.circle.fill").foregroundStyle(theme.muted)
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear selected day")
                .accessibilityValue(day)
                .accessibilityIdentifier("weight.chart.clear")
            } else {
                Text("Weight").font(.title3.bold())
            }
        } trailing: {
            if hasForecastAction {
                Button(projecting ? "History" : "Forecast", systemImage: projecting ? "chart.xyaxis.line" : "chart.line.uptrend.xyaxis") {
                    selection = nil
                    if report.forecast == nil { showGoalSummary = true }
                    else { projecting.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(projecting ? theme.positive : theme.accent)
                .ainsiActionStyle()
                .accessibilityIdentifier("progress.forecast")
                .frame(minHeight: 44)
            } else if selectedDate == nil, let day = history.days.last, day.weight == nil {
                Button("Log weight", systemImage: "plus") { editing = day }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.positive)
                    .ainsiActionStyle()
                    .accessibilityIdentifier("weight.add")
                    .frame(minHeight: 44)
            } else {
                Color.clear.frame(width: 1, height: 44).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var reading: some View {
        let reading = selected ?? history.latest
        CardPair(alignment: .center) {
            if let futureDay, let forecast {
                number(forecast.kg(at: futureDay))
            } else if let reading {
                let imported = store.isHealthWeight(reading.day)
                let action = imported ? "View weight" : reading.weight == nil ? "Log weight" : "Edit weight"
                Button { editing = reading } label: {
                    if let weight = reading.weight {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            number(weight)
                            if imported || selected != nil {
                                Image(systemName: imported ? "heart.fill" : "pencil")
                                    .font(.footnote).foregroundStyle(theme.muted)
                            }
                        }
                    } else {
                        Label("Log weight", systemImage: "plus").font(.headline).foregroundStyle(theme.positive)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(action)
                .accessibilityValue([reading.weight.map { kg($0) + " kg" }, shortDate(reading.day),
                                     store.healthWeightSource(reading.day)].compactMap { $0 }.joined(separator: ", "))
                .accessibilityIdentifier(selected == nil && reading.day != report.today && !hasForecastAction
                                         ? "weight.latest" : "weight.add")
            } else {
                Text("No weigh-ins in this period.").font(.subheadline).foregroundStyle(theme.muted)
            }
        } trailing: {
            comparison
        }
        .frame(minHeight: 50)
    }

    private func number(_ value: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(kg(value)).font(.system(size: weightSize, weight: .bold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.72)
            Text("kg").font(.title3.weight(.semibold)).foregroundStyle(theme.muted)
        }
        .monospacedDigit()
    }

    private var comparison: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if let futureDay, let forecast {
                Text("Planned").font(.headline)
                Text("\(forecast.kcal(at: futureDay).formatted(.number.locale(progressLocale))) kcal/day")
            } else if let selected {
                Text(selected.weight == nil ? "No weigh-in" : "Weigh-in")
            } else if let assessment = report.maintenance {
                Text(assessment.status.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(assessment.status == .within ? theme.positive
                                     : assessment.status == .outside ? theme.accent : theme.ink)
                    .accessibilityIdentifier("progress.range.status")
                if let day = history.latest?.day, day != report.today {
                    Text("Weighed " + shortDate(day))
                } else if assessment.status == .insufficient {
                    Text("\(assessment.weighIns)/3 weigh-in days")
                } else if assessment.status == .watching {
                    Text("\(assessment.observations)/3 checks")
                } else {
                    Text("7-day average")
                }
            } else {
                if let change = history.trend?.change {
                    Text(weightChange(change)).font(.system(.headline, design: .rounded, weight: .bold))
                        .foregroundStyle(theme.positive)
                        .accessibilityIdentifier("weight.change")
                }
                if let day = history.latest?.day, day != report.today {
                    Text("Weighed " + shortDate(day))
                } else if history.trend != nil {
                    Text(history.range == .all ? "All-time trend" : "Trend · " + history.range.title)
                }
            }
        }
        .foregroundStyle(theme.muted).font(.footnote)
    }

    private var legend: some View {
        let point = selected ?? history.days.last
        let average = point?.average.map { kg($0) + " kg" } ?? "—"
        let line = Text("7-day avg  \(Text(average).fontWeight(.semibold).foregroundStyle(theme.ink))")
            .padding(.leading, 23)
            .overlay(alignment: .leading) { Capsule().fill(theme.positive).frame(width: 17, height: 3) }
            .accessibilityLabel((point?.averageTitle ?? "7-day average") + ", " + average)
            .accessibilityIdentifier("weight.average")
        let detail = Group {
            if forecast == nil && history.latest != nil {
                Button { showMeasurements = true } label: {
                    HStack(spacing: 6) {
                        Circle().fill(theme.ink.opacity(0.44)).frame(width: 6, height: 6)
                        Text("Weigh-ins")
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("progress.measurements")
            } else if forecast != nil {
                HStack(spacing: 6) {
                    HStack(spacing: 3) {
                        ForEach(0..<3) { _ in Capsule().fill(theme.positive).frame(width: 4, height: 2) }
                    }
                    Text("Planned")
                }
                .frame(minHeight: 44)
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 30) { line.fixedSize(); detail.fixedSize() }
            VStack(spacing: 2) { line; detail }
        }
        .font(.footnote.weight(.medium)).foregroundStyle(theme.muted)
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    private var goalRow: some View {
        let title = goalTitle
        return Button { showGoal = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "target").foregroundStyle(theme.accent)
                CardPair {
                    Text(title).fontWeight(.semibold)
                } trailing: {
                    Text(goalDetail).foregroundStyle(theme.muted)
                }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(theme.muted)
            }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit goal")
        .accessibilityValue(title + ", " + goalDetail)
        .accessibilityIdentifier("goal.edit")
        .overlay { QuickTourAnchor(.goal, isToday: true) }
    }

    private var goalTitle: String {
        if report.settings.manualTargets == true, report.goal.calories != nil { return "Manual targets" }
        if report.settings.weightRange != nil { return "Target range" }
        if let goalWeight { return "Goal " + PortionUnit.format(goalWeight) + " kg" }
        return report.goal.calories == nil ? "Set a goal" : report.settings.goal.name + " weight"
    }

    private var goalDetail: String {
        if let band = report.settings.weightRange { return "\(kg(band.lower))–\(kg(band.upper)) kg" }
        if report.goal.reached { return "Goal reached" }
        if forecast != nil, let day = report.goal.goalDay {
            let prefix = report.settings.targetDate == nil ? "By " : "Est. "
            return prefix + Day.date(day).formatted(.dateTime.day().month(.abbreviated).year().locale(progressLocale))
        }
        if let goalWeight, let reference = report.proposal.referenceKg {
            return PortionUnit.format(abs(goalWeight - reference)) + " kg to go"
        }
        if let calories = report.goal.calories { return calories.formatted(.number.locale(progressLocale)) + " kcal/day" }
        return "Daily targets"
    }

    private func timeInRange(_ comparison: WeightRange.Comparison) -> some View {
        let current = comparison.current
        let content = VStack(alignment: .leading, spacing: 5) {
            CardPair {
                HStack(spacing: 4) {
                    Text("Time in range").fontWeight(.medium)
                    Image(systemName: "info.circle").font(.caption).foregroundStyle(theme.accent).accessibilityHidden(true)
                }
            } trailing: {
                if let percent = current.percent {
                    Text("\(current.within)/\(current.assessed) days · \(percent)%")
                        .fontWeight(.semibold).monospacedDigit()
                } else {
                    Text("—").foregroundStyle(theme.muted)
                }
            }
            .font(.subheadline)
            if current.assessed > 0 {
                ProgressView(value: Double(current.within), total: Double(current.assessed))
                    .tint(theme.positive).accessibilityHidden(true)
                CardPair(spacing: 2) {
                    Text("\(current.assessed)/\(current.days) days assessed")
                } trailing: {
                    if let previous = comparison.previous, let percent = previous.percent {
                        Text("Previous \(previous.within)/\(previous.assessed) · \(percent)%")
                    }
                }
                .font(.caption).foregroundStyle(theme.muted)
            } else {
                Text("Weigh in on 3 different days in a week to see your time in range.")
                    .font(.footnote).foregroundStyle(theme.muted)
            }
        }
        return Button { showGoalSummary = true } label: {
            content.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .multilineTextAlignment(.leading)
        .accessibilityHint("How time in range is calculated")
        .accessibilityIdentifier("progress.range.coverage")
    }

    private var measurements: some View {
        NavigationStack {
            List {
                ForEach(history.days.reversed().filter { $0.weight != nil }) { day in
                    Button {
                        selection = day.offset
                        showMeasurements = false
                    } label: {
                        LabeledContent {
                            Text(kg(day.weight ?? 0) + " kg").foregroundStyle(theme.ink)
                        } label: {
                            Text(Day.date(day.day).formatted(.dateTime.day().month(.abbreviated).year().locale(progressLocale)))
                            if let source = store.healthWeightSource(day.day) {
                                Label(source, systemImage: "heart.fill").font(.caption).foregroundStyle(theme.muted)
                            }
                        }
                    }
                }
                .listRowBackground(theme.panel)
            }
            .scrollContentBackground(.hidden).background(theme.bg)
            .navigationTitle("Weigh-ins").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { showMeasurements = false } }
        }
        .tint(theme.accent)
        .presentationDetents([.medium, .large])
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
        let weights = store.weights
        let count = week.days.filter { day in weights[day.id].map(Coach.weightRange.contains) == true }.count
        let coverage = "\(recorded.count) " + (recorded.count == 1 ? "day" : "days") + " logged · "
            + "\(count) " + (count == 1 ? "weigh-in" : "weigh-ins")
        let details = VStack(alignment: .leading, spacing: 4) {
            Text("Week summary").font(.title3.bold())
            Text(week.dateRange).font(.subheadline.weight(.medium))
            Text(coverage).font(.footnote).foregroundStyle(theme.muted)
        }
        let targets = week.days.map { store.targets(on: $0.id)?.calories.map(Double.init) }
        return NavigationLink {
            ProgressWeekDetails(today: today, ending: end)
        } label: {
            HStack(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        details.fixedSize()
                        Spacer(minLength: 0)
                        bars(calories, targets: targets).frame(width: 88)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        details
                        bars(calories, targets: targets)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(theme.muted.opacity(0.8))
            }
            .frame(minHeight: 60)
            .padding(.vertical, -6)
            .multilineTextAlignment(.leading)
            .panel()
            .contentShape(Theme.panelShape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Week summary")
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
        .frame(height: 48)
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
                if store.reviewNotice(today: today)?.needsAttention == true {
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
        .navigationTitle("Week summary")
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
