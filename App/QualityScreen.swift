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

    var amount: String {
        guard var number = value else { return "—" }
        if metric == .produce { number /= 80 }
        let unit = metric.spec.unit
        let suffix = (unit == "%" ? "" : " ") + (unit == "portions" && number == 1 ? "portion" : unit)
        if number > 0 && number < 0.01 { return (partial ? "> 0" : "<0.01") + suffix }
        let digits = number > 0 && number < 1 ? 2 : 1
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...digits))
            .rounded(rule: partial ? .down : .toNearestOrEven).locale(journalLocale)
        let text = number.formatted(format)
        let boundary: Double?
        switch metric.spec.guide {
        case .minimum(let target), .maximum(let target): boundary = metric == .produce ? target / 80 : target
        case .varies(let lower, let upper): boundary = number < lower ? lower : upper
        default: boundary = nil
        }
        if let boundary, number != boundary, text == boundary.formatted(format) {
            if number > boundary { return "> " + text + suffix }
            if !partial { return "< " + text + suffix }
        }
        return (partial ? "≥ " : "") + text + suffix
    }
}

private extension QualityReport.Contribution {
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

struct QualityScreen: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.takeFoodCorrection) private var takeCorrection
    @EnvironmentObject private var store: Diary
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var scoreSize = 46
    let today: Date
    let onAdd: () -> Void
    @Binding var selectedDate: Date?
    let onMinimize: MinimizeFoodCorrection?
    @State private var length = 7
    @State private var showGuide = false
    @State private var editing: MealEdit?
    @State private var detail: Detail?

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

    private func days(in store: Diary) -> [DayNutrition] {
        (0..<length).reversed().compactMap { offset in
            guard let date = Day.calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = Day.key(date)
            return DayNutrition(date: date, foods: store.effectiveFoods(key), status: store.logStatus(key))
        }
    }

    var body: some View {
        let period = days(in: store)
        let focus = QualityFocus(days: period, selected: selectedDate)
        let report = focus.visible
        let subtitle = focus.selected.map { dateText($0.date) } ?? "Average per day with data"
        let energySubtitle = focus.selected == nil ? "Daily averages and shares of total energy" : subtitle
        ScrollView {
            LazyVStack(alignment: .leading, spacing: MainTabLayout.gap) {
                periodControl
                    .padding(.horizontal, 12)
                    .mainTabHeader()
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("quality.period")
                scoreCard(focus, start: period.first?.date ?? today)
                if let metric = focus.priority, let impact = report.contribution(metric) {
                    Button { detail = .affected(metric) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(metric.spec.name).font(.headline)
                                Text(impact.summary(metric)).font(.subheadline).foregroundStyle(theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(theme.muted).accessibilityHidden(true)
                        }.frame(minHeight: 44).padding(16)
                            .background(theme.panel, in: RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(.plain).accessibilityHint("Show days and meals with the largest average point loss")
                        .accessibilityIdentifier("quality.priority")
                }
                section("Daily balance", energySubtitle, QualityMetric.core, focus)
                if focus.selected == nil {
                    let weekly: [QualityMetric] = [.fish, .oilyFish, .redMeat, .processedMeat, .alcohol, .plants]
                    let note = weekly.contains { report.row($0).partial }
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
        .onChange(of: length) { _, _ in selectedDate = nil }
        .onChange(of: today) { _, _ in selectedDate = nil }
        .onChange(of: focus.period.points.map(\.date), initial: true) { _, dates in
            if let selectedDate, !dates.contains(selectedDate) { self.selectedDate = nil }
        }
        .navigationTitle("Diet quality").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { showGuide = true } label: { Image(systemName: "info.circle") }
                .accessibilityLabel("About diet quality").accessibilityIdentifier("quality.info")
        }
        .sheet(isPresented: $showGuide) { QualityGuide() }
        .sheet(item: $editing) { edit in
            edit.editor(onMinimize: onMinimize) { editing = nil }
        }
        .sheet(item: $detail) { active in
            QualityMeals(title: active.id, metric: active.metric.map(MealMetric.quality),
                         missing: active.onlyMissing, affectedOnly: active.affectedOnly,
                         onMinimize: onMinimize) { diary in
                let current = QualityFocus(days: days(in: diary), selected: selectedDate)
                if case .affected(let metric) = active { return current.affectedEntries(metric) }
                return active.onlyMissing ? current.needingReview : current.entries
            }
        }
    }

    @ViewBuilder private var periodControl: some View {
        if typeSize.isAccessibilitySize {
            periodPicker.pickerStyle(.menu).frame(minHeight: 44)
        } else {
            ViewThatFits(in: .horizontal) {
                periodPicker.pickerStyle(.segmented).frame(minWidth: 310)
                periodPicker.pickerStyle(.menu).frame(minHeight: 44)
            }
        }
    }

    private var periodPicker: some View {
        Picker("Review period", selection: $length) {
            ForEach([7, 14, 28, 84], id: \.self) { n in
                Text(n == 84 ? "12 weeks" : "\(n) days").tag(n)
            }
        }
    }

    private func dateText(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).locale(journalLocale)) }

    private func scoreCard(_ focus: QualityFocus, start: Date) -> some View {
        let report = focus.period
        let selected = focus.selected
        let missing = focus.needingReview
        let currentDay = selected.map { Day.calendar.isDate($0.date, inSameDayAs: today) } ??
            (report.points.count == 1 && report.points.first?.date == today)
        let range = selected.map { dateText($0.date) } ?? "\(dateText(start)) – \(dateText(today))"
        let coverage = "\(report.points.count) of \(length) days scored"
        return VStack(alignment: .leading, spacing: 8) {
            Text(currentDay ? "Today so far" : selected == nil ? "Ainsi score" : "Daily score")
                .font(.headline).foregroundStyle(theme.lime)
            VStack(alignment: .leading, spacing: 8) {
                CardPair(spacing: 3) {
                    Text(range).font(.subheadline)
                } trailing: {
                    if selected == nil { Text(coverage).font(.caption) }
                }
                if let score = focus.visible.displayScore {
                    let layout = typeSize.isAccessibilitySize ?
                        AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) :
                        AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
                    layout {
                        Text(score)
                            .font(.system(size: scoreSize, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text("/ 100").font(.title3).opacity(0.9)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("quality.score")
            if focus.visible.score == nil {
                Text("No score yet").font(.title2.bold())
                if focus.visible.recorded == 0 {
                    Button("Add a meal", action: onAdd)
                        .font(.headline).frame(minHeight: 44).accessibilityIdentifier("quality.add")
                } else if missing.isEmpty {
                    Text(focus.entries.contains { !$0.editable && !$0.missing.isEmpty }
                         ? "Some imported meals are missing nutrients. Check their source in Apple Health."
                         : "A score needs a day with calories and all five measures.")
                        .font(.subheadline)
                }
            }
            if !report.points.isEmpty {
                chart(report, start: start, selected: selected?.date)
                HStack { Text(dateText(start)); Spacer(); Text("Today") }.font(.caption)
            }
            if selected != nil {
                CardPair(spacing: 0) {
                    Button("Show average") { selectedDate = nil }
                        .frame(minHeight: 44).accessibilityIdentifier("quality.average")
                } trailing: {
                    if !focus.entries.isEmpty {
                        Button("View meals") { detail = .meals }
                            .frame(minHeight: 44).accessibilityIdentifier("quality.meals")
                    }
                }.font(.subheadline.bold()).foregroundStyle(theme.lime)
            }
            if !missing.isEmpty {
                Text("Review a meal to enter missing values or choose Fill missing nutrients.").font(.subheadline)
                Button(missing.count == 1 ? "Review 1 meal" : "Review \(missing.count) meals") {
                    if missing.count == 1, let entry = missing.first {
                        editing = MealEdit(entry, taking: takeCorrection)
                    } else { detail = .missing }
                }
                .font(.headline).foregroundStyle(theme.lime).frame(minHeight: 44)
                .accessibilityIdentifier("quality.review")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.heroInk).padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: theme.qualityGradient, startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: Theme.panelShape)
        .overlay { Theme.panelShape.strokeBorder(theme.cardOutline).allowsHitTesting(false) }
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
                    .foregroundStyle(theme.lime).symbolSize(length > 28 ? 8 : 30)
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
                    detail = .metric(metric)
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
                        if let impact = focus.visible.contribution(metric) {
                            Text(impact.loss > 0 ? impact.summary(metric) : "20 / 20 points")
                                .font(.footnote.weight(.medium)).foregroundStyle(theme.accent)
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
    let onMinimize: MinimizeFoodCorrection?
    let entries: (Diary) -> [QualityFocus.Entry]
    @State private var editing: MealEdit?
    @State private var minimized = false

    var body: some View {
        let current = entries(store)
        NavigationStack {
            List {
                if let metric {
                    contributions(metric, entries: current)
                } else if current.isEmpty {
                    Text(missing ? "All meals reviewed" : "No meals in this period")
                } else {
                    ForEach(current) { entry in meal(entry) }
                }
            }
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
                    Text("The period score averages the daily scores. Points lost are averaged over those same scored days. Tap the largest loss to see the days and meals involved.")
                }
                Section("Reading the numbers") {
                    Text("Unlogged, incomplete and fasting days are excluded. Missing or partial measures leave a gap. Each daily average uses days with data for that measure. Weekly totals are divided by the number of weeks shown.")
                    Text("Label values take priority. Only omitted items in the food group and nutrient analysis count as zero. Missing fibre stays unknown. Invalid values stay unknown until corrected. Partial amounts (≥) can occur with older meals or Apple Health imports.")
                    Text("Free sugars include added sugars, honey, syrups and juice. Whole fruit and the sugars naturally in milk are excluded. Salt is calculated from sodium.")
                    Text("One portion is 80 g of fruit or vegetables, or 30 g dried. Pulses and juice each count for up to one portion a day. Oily fish counts towards total fish. Processed red meat also counts towards red meat.")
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
