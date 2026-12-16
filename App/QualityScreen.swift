import SwiftUI
import Charts

typealias MinimizeFoodCorrection = (Food, String, CaptureWork) -> Void
typealias TakeFoodCorrection = (UUID) -> (food: Food, day: String, work: CaptureWork)?

private enum TakeFoodCorrectionKey: EnvironmentKey {
    static let defaultValue: TakeFoodCorrection = { _ in nil }
}

extension EnvironmentValues {
    var takeFoodCorrection: TakeFoodCorrection {
        get { self[TakeFoodCorrectionKey.self] }
        set { self[TakeFoodCorrectionKey.self] = newValue }
    }
}

// A correction may already be running in another tab. Reuse its original
// entry as well as its work so Capture can detect intervening edits.
private struct MealEdit: Identifiable {
    let food: Food
    let day: String
    let work: CaptureWork?
    var id: UUID { food.id }

    init(_ entry: QualityFocus.Entry, taking take: TakeFoodCorrection) {
        let pending = take(entry.food.id)
        food = pending?.food ?? entry.food
        day = pending?.day ?? entry.day
        work = pending?.work
    }

    @MainActor func editor(onMinimize: MinimizeFoodCorrection?, close: @escaping () -> Void) -> Capture {
        Capture(day: day, manual: true, editing: food, resumedWork: work,
                onMinimize: onMinimize.map { minimize in
                    { work in
                        minimize(food, day, work)
                        close()
                    }
                })
    }
}

extension QualityRow {
    func coverage(in window: Int) -> String {
        let days = "\(daysWithData) of \(window) days with data"
        if metric.weekly && partial && value != nil {
            let weeks = window / 7
            let period = window.isMultiple(of: 7) ? (weeks == 1 ? "1 week" : "\(weeks) weeks") : "\(window) days"
            return "Lower bound over \(period) · " + days
        }
        return metric == .saturated || metric == .processedEnergy ? days + " · Share of total energy" : days
    }

    func colour(in theme: Theme) -> Color {
        switch status {
        case .met, .within: theme.positive
        case .high, .low, .limit: theme.warning
        default: theme.muted
        }
    }

    var amount: String { amount(inGrams: false) }
    var scoreAmount: String { amount(inGrams: true) }

    private func amount(inGrams: Bool) -> String {
        guard var number = value else { return "—" }
        let scale: Double
        switch metric {
        case .produce where !inGrams: scale = 1 / 80
        case .saturated where inGrams:
            guard let averageEnergy else { return "—" }
            scale = averageEnergy / 900
        default: scale = 1
        }
        number *= scale
        let unit = inGrams ? "g" : metric.spec.unit
        let suffix = (unit == "%" ? "" : " ") + (unit == "portions" && number == 1 ? "portion" : unit)
        if number > 0 && number < 0.01 { return (partial ? "> 0" : "<0.01") + suffix }
        let digits = number > 0 && number < 1 ? 2 : 1
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...digits))
            .rounded(rule: partial ? .down : .toNearestOrEven).locale(journalLocale)
        let text = number.formatted(format)
        let boundary: Double?
        switch metric.spec.guide {
        case .minimum(let target), .maximum(let target): boundary = target * scale
        case .varies(let lower, let upper): boundary = number < lower ? lower : upper
        default: boundary = nil
        }
        if let boundary, number != boundary, text == boundary.formatted(format) {
            if number > boundary { return "> " + text + suffix }
            if !partial { return "< " + text + suffix }
        }
        return (partial ? "≥ " : "") + text + suffix
    }

    func comparison(_ impact: QualityReport.Contribution, scored: Int, daily: Bool) -> String {
        let threshold: Double
        let direction: String
        switch metric.spec.guide {
        case .minimum(let target): threshold = target; direction = "below"
        case .maximum(let target): threshold = target; direction = "over"
        default: return metric.spec.target
        }
        // A period mean can be within the target while some individual days
        // lose points. Don't imply those points were lost on the mean.
        if partial || daysWithData != scored || (status != .high && status != .low) {
            let count = impact.affected.count
            return "\(count) \(count == 1 ? "day" : "days") \(direction) target"
        }
        let frequency = daily ? "" : " per day"
        if metric == .saturated {
            return "\(amount) of energy vs \(Int(threshold))% target"
        }
        return "\(scoreAmount)\(frequency) vs \(Int(threshold)) g target"
    }
}

private extension QualityReport.Contribution {
    var points: Double { max(0, 20 - loss) }
    var scoreText: String {
        if points > 0 && points < 0.5 { return "<1" }
        if points < 20 && points >= 19.5 { return "<20" }
        return String(Int(points.rounded()))
    }

    func summary(_ metric: QualityMetric) -> String {
        let direction = switch metric.spec.guide {
        case .maximum: "over"
        default: "below"
        }
        let count = affected.count
        let points = loss < 0.05 ? "<0.1" : loss.formatted(.number.precision(.fractionLength(0...1)).locale(journalLocale))
        return "\(count) \(count == 1 ? "day" : "days") \(direction) · \(points) pts lost"
    }
}

struct QualityFoodDetails: View {
    @Environment(\.ainsiTheme) private var theme
    let food: Food
    // These metrics already have editable rows in the nutrition card.
    private var remaining: [QualityMetric] {
        let editable: Set<QualityMetric> = [.produce, .fibre, .saturated, .freeSugar, .salt, .legumes, .juice]
        return QualityMetric.allCases.filter { !editable.contains($0) }
    }

    var body: some View {
        if food.quality != nil || food.publishedQuality != nil || food.plantFoods != nil {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(remaining) { metric in
                    let row = QualityReport.sum(metric, [food])
                    if row.value != nil {
                        LabeledContent(metric.spec.name, value: row.amount)
                    }
                }
                if let plants = food.plantFoods, !plants.isEmpty {
                    Text(plants.joined(separator: ", ").capitalized).foregroundStyle(theme.muted)
                }
            }.font(.subheadline)
        }
    }
}

// The ring, key and list all use the same order. This is independent of
// the order in which equal point losses are resolved by QualityFocus.
private struct ScoreMeasure: Identifiable {
    let metric: QualityMetric
    let symbol: String
    let tint: Color
    var id: QualityMetric { metric }

    static func measures(in theme: Theme) -> [Self] {
        [
            Self(metric: .produce, symbol: "leaf.fill", tint: theme.fat),
            Self(metric: .fibre, symbol: "carrot.fill", tint: theme.fibre),
            Self(metric: .freeSugar, symbol: "cube.fill", tint: theme.carbs),
            Self(metric: .saturated, symbol: "drop.fill", tint: theme.protein),
            Self(metric: .salt, symbol: "circle.grid.3x3.fill", tint: FoodIcon.Role.water.colors(in: theme).ink)
        ]
    }
}

// In particular, scrubbing a year of scores must not recalculate two full
// years of daily reports. Keep the previous period only for the comparison.
struct ScorePeriod {
    struct Request: Equatable {
        let today: Date
        let length: Int
        let mealRevision: UInt64
        let exceptions: [String: DayLogStatus]?
        let health: HealthState?

        @concurrent func load(using nutrition: @Sendable (Date) -> DayNutrition) async -> ScorePeriod? {
            guard !Task.isCancelled else { return nil }
            let current = ScorePeriod.days(through: today, count: length, using: nutrition)
            guard !Task.isCancelled else { return nil }
            let previous = ScorePeriod.days(through: today, count: length, offset: length, using: nutrition)
            guard !Task.isCancelled else { return nil }
            return ScorePeriod(days: current, previous: previous)
        }
    }

    let days: [DayNutrition]
    let average: QualityFocus
    let missing: [QualityFocus.Entry]
    let change: Int?

    static func days(through today: Date, count: Int, offset: Int = 0,
                     using nutrition: (Date) -> DayNutrition) -> [DayNutrition] {
        let calendar = Day.calendar
        return (offset..<(offset + count)).reversed().compactMap { index in
            calendar.date(byAdding: .day, value: -index, to: today).map(nutrition)
        }
    }

    init(days: [DayNutrition], previous: [DayNutrition]) {
        self.days = days
        average = QualityFocus(days: days, selected: nil)
        missing = average.needingReview
        if let score = average.visible.average, let previousScore = QualityReport(days: previous).average {
            change = Int((score - previousScore).rounded())
        } else {
            change = nil
        }
    }

    func focus(on date: Date?) -> QualityFocus {
        guard let date, let day = days.first(where: { $0.date == date }) else { return average }
        return QualityFocus(days: [day], selected: date)
    }
}

struct QualityScreen: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.takeFoodCorrection) private var takeCorrection
    @EnvironmentObject private var store: Diary
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var scoreSize = 39
    @ScaledMetric(relativeTo: .largeTitle) private var ringSize = 109
    let today: Date
    let onAdd: () -> Void
    @Binding var selectedDate: Date?
    let onMinimize: MinimizeFoodCorrection?
    @State private var requestedLength = 7
    @State private var period: ScorePeriod?
    @State private var previousSelection: Date?
    @State private var showChart = false
    @State private var showGuide = false
    @State private var editing: MealEdit?
    @State private var detail: Detail?
    @State private var moreDetail: Detail?

    init(today: Date, onAdd: @escaping () -> Void, selectedDate: Binding<Date?> = .constant(nil),
         onMinimize: MinimizeFoodCorrection? = nil) {
        self.today = today
        self.onAdd = onAdd
        _selectedDate = selectedDate
        self.onMinimize = onMinimize
    }

    private enum Detail: Identifiable {
        case missing, meals, metric(QualityMetric), affected(QualityMetric)
        var id: String {
            switch self {
            case .missing: "Review meals"
            case .meals: "Meals"
            case .metric(let metric), .affected(let metric): metric.spec.name
            }
        }
        var onlyMissing: Bool {
            if case .missing = self { return true }
            return false
        }
        var affectedOnly: Bool {
            if case .affected = self { return true }
            return false
        }
        var metric: QualityMetric? {
            switch self {
            case .metric(let metric), .affected(let metric): metric
            default: nil
            }
        }
    }

    var body: some View {
        let request = ScorePeriod.Request(today: today, length: requestedLength, mealRevision: store.mealRevision,
                                          exceptions: store.cloudState.dayExceptions, health: store.cloudState.health)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                DashboardPeriodPicker(selection: $requestedLength) {
                    // Add must target today immediately. Keep the visible chart still until the replacement is ready.
                    if period?.days.count == requestedLength { previousSelection = selectedDate }
                    selectedDate = nil
                }
                .accessibilityIdentifier("quality.period")
                .padding(.bottom, 2)
                if let period, period.days.last?.date == today {
                    let switching = period.days.count != requestedLength
                    cards(period, focus: period.focus(on: switching ? previousSelection : selectedDate))
                        .allowsHitTesting(!switching)
                        .accessibilityHidden(switching)
                        .animation(nil, value: period.days.count)
                } else {
                    ProgressView("Calculating score…").frame(maxWidth: .infinity, minHeight: 180).panel()
                }
                Button { showGuide = true } label: {
                    Label("About diet quality", systemImage: "info.circle")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .foregroundStyle(theme.accent)
                .accessibilityIdentifier("quality.info")
            }
            .buttonStyle(.plain)
            .padding(.top, MainTabLayout.dashboardTop)
            .padding(.bottom, MainTabLayout.top)
        }
        .scrollIndicators(.hidden, axes: .vertical)
        .mainTabPage()
        .task(id: request) {
            guard let result = await request.load(using: store.nutritionSnapshot),
                  !Task.isCancelled, request.length == requestedLength else { return }
            period = result
            previousSelection = nil
            if let selectedDate, !result.average.period.points.contains(where: { $0.date == selectedDate }) {
                self.selectedDate = nil
            }
        }
        .onChange(of: today) { _, _ in selectedDate = nil }
        .navigationTitle("Score").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showGuide) { QualityGuide() }
        .sheet(item: $editing) { edit in
            edit.editor(onMinimize: onMinimize) { editing = nil }
        }
        .sheet(item: $detail) { meals($0) }
    }

    @ViewBuilder private func cards(_ period: ScorePeriod, focus: QualityFocus) -> some View {
        scoreCard(period, focus: focus)
        averagesCard(focus)
        NavigationLink {
            moreNutrients(focus)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "list.bullet").frame(width: 24).foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
                Text("More nutrients")
                Spacer()
                chevron
            }
            .font(.headline)
            .frame(minHeight: 22)
            .panel()
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("quality.more")
    }

    private func meals(_ active: Detail) -> some View {
        QualityMeals(title: active.id, metric: active.metric.map(MealMetric.quality),
                     missing: active.onlyMissing, affectedOnly: active.affectedOnly,
                     report: period?.focus(on: selectedDate).visible, onMinimize: onMinimize) { diary in
            let days = ScorePeriod.days(through: today, count: period?.days.count ?? requestedLength,
                                        using: diary.nutritionSnapshot)
            let current = QualityFocus(days: days, selected: selectedDate)
            if case .affected(let metric) = active { return current.affectedEntries(metric) }
            return active.onlyMissing ? current.needingReview : current.entries
        }
    }

    private func moreNutrients(_ focus: QualityFocus) -> some View {
        let subtitle = focus.selected.map { dateText($0.date) } ?? "Average per day with data"
        let energySubtitle = focus.selected == nil ? "Daily averages and shares of total energy" : subtitle
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: MainTabLayout.gap) {
                TargetGuidance()
                if focus.selected == nil {
                    let weekly: [QualityMetric] = [.fish, .oilyFish, .redMeat, .processedMeat, .alcohol, .plants]
                    let note = weekly.contains { focus.visible.row($0).partial }
                        ? "The weekly average covers the full period. Intake on missing days is unknown. Choose a period with complete data to compare."
                        : "Average per week"
                    section("Weekly intake", note, weekly, focus)
                }
                section("Vitamins & minerals", subtitle, [.calcium, .potassium, .iron, .magnesium, .vitaminD, .b12], focus)
                section("Other foods & drinks", energySubtitle, [.grains, .nuts, .legumes, .juice, .sugaryDrinks, .caffeine, .processedEnergy], focus)
            }
            .padding(.vertical, MainTabLayout.top)
        }
        .scrollIndicators(.hidden, axes: .vertical)
        .mainTabPage()
        .navigationTitle("More nutrients").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $moreDetail) { meals($0) }
    }

    private func dateText(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).locale(journalLocale)) }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            .foregroundStyle(theme.muted.opacity(0.85)).accessibilityHidden(true)
    }

    private func scoreCard(_ period: ScorePeriod, focus: QualityFocus) -> some View {
        let report = period.average.period
        let selected = focus.selected
        let missing = selected == nil ? period.missing : focus.needingReview
        let start = period.days.first?.date ?? today
        let priorityMetric = focus.priority
        return VStack(alignment: .leading, spacing: 0) {
            if report.points.isEmpty {
                headline(period, focus: focus)
                Text("No score yet").font(.title3.bold())
                if focus.visible.recorded == 0 {
                    Button("Add a meal", action: onAdd)
                        .font(.headline).frame(minHeight: 44).foregroundStyle(theme.positive)
                        .accessibilityIdentifier("quality.add")
                } else if missing.isEmpty {
                    Text(focus.entries.contains { !$0.editable && !$0.missing.isEmpty }
                         ? "Some imported meals are missing nutrients. Check their source in Apple Health."
                         : "A score needs a day with calories and all five measures.")
                        .font(.subheadline).foregroundStyle(theme.muted).padding(.top, 5)
                }
            } else {
                Button {
                    showChart.toggle()
                    if !showChart { selectedDate = nil }
                } label: {
                    headline(period, focus: focus)
                }
                .accessibilityHint(showChart ? "Hide daily scores and return to the average" : "Show daily scores")
                .accessibilityIdentifier("quality.score")
                if showChart {
                    chart(report, start: start, selected: selected?.date)
                    HStack { Text(dateText(start)); Spacer(); Text("Today") }.font(.caption).foregroundStyle(theme.muted)
                    if let selected, Day.calendar.isDate(selected.date, inSameDayAs: today) {
                        Text("Today so far").font(.subheadline.weight(.semibold)).padding(.top, 6)
                    }
                    CardPair(spacing: 0) {
                        if selected != nil {
                            Button("Show average") { selectedDate = nil }
                                .frame(minHeight: 44).accessibilityIdentifier("quality.average")
                        }
                    } trailing: {
                        Button("View meals") { detail = .meals }
                            .frame(minHeight: 44).accessibilityIdentifier("quality.meals")
                    }.font(.subheadline.bold()).foregroundStyle(theme.accent)
                }
                if let metric = priorityMetric, let impact = focus.visible.contribution(metric),
                   let measure = ScoreMeasure.measures(in: theme).first(where: { $0.metric == metric }) {
                    Divider()
                    priority(measure, row: focus.visible.row(metric), impact: impact, focus: focus)
                        .padding(.top, 16)
                    TargetGuidance().padding(.top, 6)
                }
            }
            if !missing.isEmpty {
                Text("Review a meal to enter missing values or choose Fill missing nutrients.")
                    .font(.subheadline).foregroundStyle(theme.muted).padding(.top, 12)
                Button(missing.count == 1 ? "Review 1 meal" : "Review \(missing.count) meals") {
                    if missing.count == 1, let entry = missing.first {
                        editing = MealEdit(entry, taking: takeCorrection)
                    } else { detail = .missing }
                }
                .font(.headline).foregroundStyle(theme.positive).frame(minHeight: 44)
                .accessibilityIdentifier("quality.review")
            }
            if report.points.isEmpty, !focus.entries.isEmpty {
                Button("View meals") { detail = .meals }
                    .font(.subheadline.bold()).foregroundStyle(theme.accent)
                    .frame(minHeight: 44).accessibilityIdentifier("quality.meals")
            }
        }
        .padding(.top, -18)
        .padding(.bottom, priorityMetric == nil && report.score != nil && missing.isEmpty ? -18 : 0)
        .panel()
    }

    private func headline(_ period: ScorePeriod, focus: QualityFocus) -> some View {
        let report = focus.visible
        let layout = typeSize > .xLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 18))
        return layout {
            scoreRing(report)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Diet quality").font(.title2.bold())
                    if !period.average.period.points.isEmpty {
                        Image(systemName: showChart ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold)).foregroundStyle(theme.muted)
                            .accessibilityHidden(true)
                    }
                }
                if let selected = focus.selected {
                    Text(dateText(selected.date)).foregroundStyle(theme.muted)
                } else {
                    Text("\(report.points.count) of \(report.window) days scored").foregroundStyle(theme.muted)
                    if let change = period.change { comparison(change, length: report.window) }
                }
            }
            .font(.subheadline)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 15)
        .contentShape(Rectangle())
    }

    private func comparison(_ change: Int, length: Int) -> some View {
        let reference = switch length {
        case 7: "last week"
        case 28: "prior 4 weeks"
        case 90: "prior 3 months"
        default: "last year"
        }
        let delta = change > 0 ? "+\(change)" : "\(change)"
        return HStack(spacing: 5) {
            Image(systemName: change > 0 ? "arrow.up.right" : change < 0 ? "arrow.down.right" : "arrow.right")
                .font(.footnote.bold()).accessibilityHidden(true)
            Text("\(delta) vs \(reference)")
                .font(.subheadline.weight(.semibold))
        }.foregroundStyle(change > 0 ? theme.positive : change < 0 ? theme.warning : theme.muted)
    }

    private func scoreRing(_ report: QualityReport) -> some View {
        let measures = ScoreMeasure.measures(in: theme)
        let style = StrokeStyle(lineWidth: ringSize * 0.096, lineCap: .round)
        return ZStack {
            ForEach(Array(measures.enumerated()), id: \.element.id) { index, measure in
                let points = report.contribution(measure.metric)?.points ?? 0
                ZStack {
                    Circle().trim(from: 0, to: 55.6 / 360).stroke(measure.tint.opacity(theme.heroAppearance == .dark ? 0.2 : 0.16), style: style)
                    if points > 0 {
                        Circle().trim(from: 0, to: (55.6 / 360) * points / 20).stroke(measure.tint, style: style)
                    }
                }
                .rotationEffect(.degrees(-81.8 + Double(index) * 72))
            }
            .padding(style.lineWidth / 2)
            .accessibilityHidden(true)
            VStack(spacing: -4) {
                Text(report.displayScore ?? "—")
                    .font(.system(size: scoreSize, weight: .bold, design: .rounded))
                Text("out of 100").font(.caption.weight(.medium)).foregroundStyle(theme.muted)
            }
            .lineLimit(1).minimumScaleFactor(0.55)
            .frame(width: ringSize * 0.73)
        }
        .frame(width: ringSize, height: ringSize)
        .padding(.horizontal, 6.5)
        .accessibilityElement(children: .combine)
    }

    private func priority(_ measure: ScoreMeasure, row: QualityRow,
                          impact: QualityReport.Contribution, focus: QualityFocus) -> some View {
        let loss = impact.loss < 0.5 ? "<1" : String(Int(impact.loss.rounded()))
        let subtitle = row.comparison(impact, scored: focus.visible.points.count, daily: focus.selected != nil)
        return Button { detail = .affected(row.metric) } label: {
            HStack(spacing: 12) {
                Image(systemName: measure.symbol).font(.title3.weight(.medium))
                    .foregroundStyle(measure.tint)
                    .frame(width: 40, height: 40)
                    .background(measure.tint.opacity(theme.heroAppearance == .dark ? 0.13 : 0.105),
                                in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    CardPair(spacing: 2) {
                        Text(row.metric.spec.name).font(.headline)
                    } trailing: {
                        Text("−\(loss) pts").font(.system(.headline, design: .rounded))
                            .foregroundStyle(measure.tint)
                    }
                    Text(subtitle).font(.subheadline).foregroundStyle(theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                chevron
            }
            .frame(minHeight: 44)
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .accessibilityHint("Show days and meals with the largest average point loss")
        .accessibilityIdentifier("quality.priority")
    }

    private func averagesCard(_ focus: QualityFocus) -> some View {
        let title = focus.selected.map { dateText($0.date) } ?? "Daily averages"
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.bold())
                Spacer(minLength: 6)
                if !typeSize.isAccessibilitySize {
                    Text("Points").font(.subheadline.weight(.medium)).foregroundStyle(theme.muted)
                        .frame(width: 72).padding(.trailing, 18)
                }
            }
            .padding(.bottom, 6)
            ForEach(ScoreMeasure.measures(in: theme)) { measure in
                let row = focus.visible.row(measure.metric)
                let contribution = focus.visible.contribution(measure.metric)
                Button { detail = .metric(measure.metric) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: measure.symbol).font(.callout.weight(.medium))
                            .foregroundStyle(measure.tint).frame(width: 22).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            CardPair(spacing: 2) {
                                Text(measure.metric.spec.name).font(.callout.weight(.medium))
                            } trailing: {
                                Text(row.scoreAmount).font(.system(.subheadline, design: .rounded, weight: .medium))
                                    .foregroundStyle(theme.muted)
                            }
                            Capsule().fill(theme.ink.opacity(0.085))
                                .overlay(alignment: .leading) {
                                    if let contribution, contribution.points > 0 {
                                        GeometryReader { proxy in
                                            Capsule().fill(measure.tint)
                                                .frame(width: proxy.size.width * contribution.points / 20)
                                        }
                                    }
                                }
                                .frame(height: 4)
                                .accessibilityHidden(true)
                            if row.partial || (row.value != nil && row.daysWithData != focus.visible.points.count) {
                                Text(row.coverage(in: focus.visible.window))
                                    .font(.caption).foregroundStyle(theme.muted)
                            }
                            if row.isEstimatedZero {
                                Text("Includes a zero from food analysis").font(.caption).foregroundStyle(theme.muted)
                            }
                            if typeSize.isAccessibilitySize { points(contribution) }
                        }
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if !typeSize.isAccessibilitySize {
                            points(contribution).frame(width: 72)
                        }
                        chevron
                    }
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Show meals and sources")
                .accessibilityIdentifier("quality." + row.metric.rawValue)
            }
        }
        .padding(.bottom, -6)
        .panel()
    }

    private func points(_ impact: QualityReport.Contribution?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(impact?.scoreText ?? "—").font(.system(.headline, design: .rounded))
            Text("/20").font(.system(.subheadline, design: .rounded, weight: .medium)).foregroundStyle(theme.muted)
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(impact.map { "\($0.scoreText) out of 20 points" } ?? "No score")
    }

    private func chart(_ report: QualityReport, start: Date, selected: Date?) -> some View {
        let selectedPoint = report.points.first { $0.date == selected }
        return Chart {
            ForEach([0, 50, 100], id: \.self) { tick in
                RuleMark(y: .value("Points", tick)).foregroundStyle(theme.heroInk.opacity(0.2))
            }
            ForEach(report.points) { point in
                LineMark(x: .value("Day", point.date), y: .value("Score", point.score),
                         series: .value("Run", point.segment))
                    .foregroundStyle(theme.lime).lineStyle(StrokeStyle(lineWidth: 2.5))
                PointMark(x: .value("Day", point.date), y: .value("Score", point.score))
                    .foregroundStyle(theme.lime).symbolSize(report.window > 28 ? 8 : 30)
            }
            if let selectedPoint {
                RuleMark(x: .value("Day", selectedPoint.date)).foregroundStyle(theme.heroInk.opacity(0.65))
                PointMark(x: .value("Day", selectedPoint.date), y: .value("Score", selectedPoint.score))
                    .foregroundStyle(theme.heroInk).symbolSize(65)
            }
        }
        .chartYScale(domain: 0...100, range: .plotDimension(padding: 5))
        .chartXScale(domain: start...today, range: .plotDimension(padding: 5))
        .chartYAxis(.hidden).chartXAxis(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                let plot = proxy.plotFrame.map { geo[$0] } ?? CGRect(origin: .zero, size: geo.size)
                let select: (CGFloat) -> Void = { x in
                    let offset = min(max(x - plot.minX, 0), plot.width)
                    guard let date = proxy.value(atX: offset, as: Date.self) else { return }
                    selectedDate = report.points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.date
                }
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in select(location.x) }
                    .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { event in
                        if abs(event.translation.width) > abs(event.translation.height) { select(event.location.x) }
                    })
            }
        }
        .frame(height: 104).padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Daily scores")
        .accessibilityValue(selectedPoint.map { "\(dateText($0.date)), \(QualityReport.scoreText($0.score)) out of 100" } ?? "Period average")
        .accessibilityAdjustableAction { direction in
            let last = report.points.count - 1
            guard last >= 0 else { return }
            let index = report.points.firstIndex { $0.date == selected }
            switch direction {
            case .increment: selectedDate = report.points[min(last, (index ?? -1) + 1)].date
            case .decrement: selectedDate = report.points[max(0, (index ?? (last + 1)) - 1)].date
            @unknown default: break
            }
        }
        .accessibilityIdentifier("quality.chart")
    }

    private func section(_ title: String, _ subtitle: String, _ metrics: [QualityMetric], _ focus: QualityFocus) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.bold())
                Text(subtitle).font(.subheadline).foregroundStyle(theme.muted)
            }
            ForEach(metrics) { metric in
                let row = focus.visible.row(metric)
                let statusColor = row.colour(in: theme)
                Divider()
                Button {
                    moreDetail = .metric(metric)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        CardPair(spacing: 4) {
                            Text(metric.spec.name).font(.body.weight(.medium))
                        } trailing: {
                            HStack {
                                Text(row.amount).font(.headline.monospacedDigit())
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.muted)
                                    .accessibilityHidden(true)
                            }
                        }
                        CardPair(alignment: .center, spacing: 4) {
                            Text(metric.spec.target).font(.footnote).foregroundStyle(theme.muted)
                        } trailing: {
                            Text(row.status.rawValue).font(.caption.weight(.semibold))
                                .foregroundStyle(statusColor).padding(.horizontal, 9).padding(.vertical, 4)
                                .background(statusColor.opacity(0.09), in: Capsule())
                        }
                        if focus.selected == nil {
                            Text(row.coverage(in: focus.visible.window))
                                .font(.caption).foregroundStyle(theme.muted)
                        }
                        if row.isEstimatedZero {
                            Text("Includes a zero from food analysis").font(.caption).foregroundStyle(theme.muted)
                        }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).id(metric)
                    .accessibilityHint("Show meals and sources")
                    .accessibilityIdentifier("quality." + metric.rawValue)
            }
            if metrics.contains(.iron) {
                Text("Iron and magnesium needs vary by age and sex. A low food estimate doesn’t diagnose a deficiency.")
                    .font(.footnote).foregroundStyle(theme.muted)
            }
        }.panel()
    }
}

enum MealMetric {
    case quality(QualityMetric)
    case macro(NutritionMetric)

    struct Row: Identifiable {
        let entry: QualityFocus.Entry
        let amount: String
        let detail: String
        var id: String { entry.id }
    }

    struct Group: Identifiable {
        let day: String
        let total: String
        let rows: [Row]
        var id: String { day }
    }

    func sections(_ entries: [QualityFocus.Entry], showStatus: Bool = false, includeZero: Bool = false) -> [Group] {
        let grouped = Dictionary(grouping: entries, by: \.day)
        return grouped.keys.sorted(by: >).compactMap { day in
            let meals = grouped[day] ?? []
            // Keep every meal in the denominator for energy shares and daily caps.
            let foods = meals.map(\.food)
            let total: String
            let showZeroMeals: Bool
            switch self {
            case .quality(let metric):
                let daily = QualityReport.sum(metric, foods)
                total = daily.amount + (showStatus ? " · " + daily.status.rawValue : "")
                showZeroMeals = daily.value == 0 && (includeZero || (showStatus && daily.status == .low))
            case .macro(let metric):
                let daily = foods.total(metric.field)
                total = (daily.complete ? "" : "≥ ") + grams(daily.value)
                showZeroMeals = false
            }
            let rows = meals.compactMap { contribution($0, includeZero: showZeroMeals) }
            guard !rows.isEmpty else { return nil }
            return Group(day: day, total: total, rows: rows)
        }
    }

    private func contribution(_ entry: QualityFocus.Entry, includeZero: Bool) -> Row? {
        let food = entry.food
        switch self {
        case .quality(let metric):
            let row = QualityReport.sum(metric, [food])
            guard let value = row.value, value > 0 || (includeZero && value == 0 && !row.partial) else { return nil }
            return Row(entry: entry, amount: row.amount, detail: metric.basis(for: food, value: row))
        case .macro(let metric):
            guard let reading = food.nutrients[metric.field] else { return nil }
            let value = reading.value * food.multiplier
            guard value.isFinite, value > 0 else { return nil }
            return Row(entry: entry, amount: grams(value), detail: food.portionDisplay)
        }
    }

    private func grams(_ value: Double) -> String {
        if value < 0.01 { return "<0.01 g" }
        return NutrientAmount.complete(value).formatted(unit: "g", fractionDigits: 2)
    }
}

struct QualityMeals: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.takeFoodCorrection) private var takeCorrection
    @EnvironmentObject private var store: Diary
    let title: String
    let metric: MealMetric?
    let missing: Bool
    var affectedOnly = false
    var report: QualityReport? = nil
    let onMinimize: MinimizeFoodCorrection?
    let entries: (Diary) -> [QualityFocus.Entry]
    @State private var editing: MealEdit?
    @State private var minimized = false

    var body: some View {
        let current = entries(store)
        NavigationStack {
            List {
                if let metric {
                    if case .quality(let quality) = metric, let report, QualityMetric.core.contains(quality) {
                        let row = report.row(quality)
                        VStack(alignment: .leading, spacing: 6) {
                            CardPair {
                                Text(row.amount).font(.headline)
                            } trailing: {
                                Text(row.status.rawValue).font(.subheadline.bold()).foregroundStyle(row.colour(in: theme))
                            }
                            Text(quality.spec.target).font(.subheadline)
                            TargetGuidance()
                            if report.window > 1 {
                                Text(row.coverage(in: report.window)).font(.footnote).foregroundStyle(.secondary)
                            }
                            if let impact = report.contribution(quality) {
                                Text(impact.loss > 0 ? impact.summary(quality) : "20 / 20 points")
                                    .font(.footnote.weight(.medium)).foregroundStyle(theme.accent)
                            }
                        }
                    }
                    contributions(metric, entries: current)
                } else if current.isEmpty {
                    Text(missing ? "All meals reviewed" : "No meals in this period")
                } else {
                    ForEach(current) { entry in meal(entry) }
                }
            }
            .accessibilityIdentifier("quality.meals.list")
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(item: $editing, onDismiss: {
                // Only minimizing needs to reveal the shared resume banner.
                if minimized { dismiss() }
            }) { edit in
                edit.editor(onMinimize: onMinimize) {
                    minimized = true
                    editing = nil
                }
            }
        }
    }

    @ViewBuilder private func contributions(_ metric: MealMetric, entries: [QualityFocus.Entry]) -> some View {
        let contributions = metric.sections(entries, showStatus: affectedOnly)
        // When the whole measure is zero, show its sources instead of an empty list.
        let groups = contributions.isEmpty && !affectedOnly ? metric.sections(entries, includeZero: true) : contributions
        if groups.isEmpty {
            Text(affectedOnly ? "No scored days lost points here." : "No contributions recorded")
                .foregroundStyle(.secondary)
        } else {
            if case .quality(let quality) = metric {
                if quality == .saturated || quality == .processedEnergy {
                    Text("Meal percentages use each meal’s calories. The period percentage uses total calories across days with data, so higher-energy days carry more weight.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if quality == .produce {
                    Text("Pulses and juice each contribute up to one portion across the whole day.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.rows) { row in meal(row.entry, contribution: row) }
                } header: {
                    let date = Day.date(group.day).formatted(.dateTime.day().month(.wide).locale(journalLocale))
                    Text(date + " · " + group.total)
                        .textCase(nil)
                        .accessibilityIdentifier("contributions.day." + group.day)
                }
            }
        }
    }

    @ViewBuilder private func meal(_ entry: QualityFocus.Entry, contribution: MealMetric.Row? = nil) -> some View {
        if entry.editable {
            Button { editing = MealEdit(entry, taking: takeCorrection) } label: {
                HStack {
                    row(entry, contribution)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(theme.muted).accessibilityHidden(true)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Edit meal")
        } else { row(entry, contribution) }
    }

    private func row(_ entry: QualityFocus.Entry, _ contribution: MealMetric.Row?) -> some View {
        let food = entry.food
        return VStack(alignment: .leading, spacing: 5) {
            if contribution == nil {
                Text(Day.date(entry.day).formatted(.dateTime.day().month(.abbreviated).locale(journalLocale))).font(.caption).foregroundStyle(.secondary)
            }
            Text(food.name).font(.headline)
            if let contribution {
                Text(contribution.amount).font(.subheadline.monospacedDigit())
                if !contribution.detail.isEmpty {
                    Text(contribution.detail).font(.footnote).foregroundStyle(.secondary)
                }
            } else if missing {
                Text(entry.missing.map { $0.spec.name }.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary)
            } else if !food.portionDisplay.isEmpty {
                Text(food.portionDisplay).font(.subheadline).foregroundStyle(.secondary)
            }
            if !entry.editable { Text("Apple Health · Read only").font(.footnote).foregroundStyle(.secondary) }
        }.frame(minHeight: 44, alignment: .leading)
    }
}

private struct QualityGuide: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("Ainsi score") {
                    Text("Ainsi’s score uses five daily recommendations for adults. It has no clinical validation.")
                    Text("Fruit and veg and fibre each earn up to 20 points in proportion to the target. Salt, free sugars and saturated fat each earn 20 up to the limit, then fall evenly to zero at twice the limit.")
                    Text("The period score averages the daily scores. Points lost are averaged over those same scored days. The change compares this score with the preceding period of the same length.")
                    Text("Tap the ring to choose a day on the chart. Tap the largest loss to see the days and meals involved.")
                }
                Section("Reading the numbers") {
                    Text("Unlogged, incomplete and fasting days are excluded. Missing or partial measures leave a gap. Each daily average uses days with data for that measure. Weekly totals are divided by the number of weeks shown.")
                    Text("Label values take priority. Only omitted items in the food group and nutrient analysis count as zero. Missing fibre stays unknown. Invalid values stay unknown until corrected. Partial amounts (≥) can occur with older meals or Apple Health imports.")
                    Text("Free sugars include added sugars, honey, syrups and juice. Whole fruit and the sugars naturally in milk are excluded. Salt is calculated from sodium.")
                    Text("Fruit and veg are shown in equivalent grams. One portion is 80 g of fruit or vegetables, or 30 g dried. Pulses and juice each count for up to one portion a day. Saturated fat is shown in grams and scored as a share of energy.")
                    Text("Oily fish counts towards total fish. Processed red meat also counts towards red meat.")
                }
                Section("Adult references") {
                    Text("Iron is 14.8 mg for women aged 19–49 and 8.7 mg for men and women aged 50+. Magnesium is 270 mg for women and 300 mg for men. Vitamin D from sunlight isn’t included.")
                    Text("Whole grains and nuts use Nordic guidance. Plant variety counts distinct plants per week. There is no fixed target here for pulses, variety or ultra-processed foods.")
                    Text("Daily averages can hide individual high days. Caffeine guidance is for healthy, non-pregnant adults. Alcohol limits are not a safe intake goal. Needs can differ in pregnancy or with health conditions.")
                    Link("NHS · The Eatwell Guide", destination: URL(string: "https://www.nhs.uk/live-well/eat-well/food-guidelines-and-food-labels/the-eatwell-guide/")!)
                    Link("NHS · Vitamins and minerals", destination: URL(string: "https://www.nhs.uk/conditions/vitamins-and-minerals/")!)
                    Link("WHO · Healthy diet", destination: URL(string: "https://www.who.int/news-room/fact-sheets/detail/healthy-diet")!)
                    Link("WCRF · Meat and cancer", destination: URL(string: "https://www.wcrf.org/preventing-cancer/topics/meat-and-cancer/")!)
                    Link("Nordic Nutrition Recommendations", destination: URL(string: "https://pub.norden.org/nord2023-003/recommendations.html")!)
                    Link("EFSA · Caffeine", destination: URL(string: "https://www.efsa.europa.eu/en/topics/topic/caffeine")!)
                }
            }.navigationTitle("About diet quality").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
