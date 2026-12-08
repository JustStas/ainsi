import SwiftUI
import Charts

extension QualityRow {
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
    var body: some View {
        DisclosureGroup("Diet quality") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(QualityMetric.allCases) { metric in
                    let row = QualityReport.sum(metric, [food])
                    if row.value != nil {
                        LabeledContent(metric.spec.name, value: row.amount)
                    }
                }
                if let plants = food.plantFoods, !plants.isEmpty {
                    Text(plants.joined(separator: ", ").capitalized).foregroundStyle(theme.muted)
                }
            }.font(.subheadline).padding(.top, 8)
        }.accessibilityIdentifier("food.quality")
    }
}

struct QualityScreen: View {
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var scoreSize = 46
    let today: Date
    let onAdd: () -> Void
    @State private var length = 7
    @State private var showGuide = false
    @State private var selection: Date?
    @State private var editing: QualityFocus.Entry?
    @State private var detail: Detail?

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
        var metric: QualityMetric? {
            switch self {
            case .metric(let metric), .affected(let metric): metric
            default: nil
            }
        }
    }

    private var days: [DayNutrition] {
        (0..<length).reversed().compactMap { offset in
            guard let date = Day.calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = Day.key(date)
            return DayNutrition(date: date, foods: store.effectiveFoods(key), status: store.logStatus(key))
        }
    }

    var body: some View {
        let period = days
        let focus = QualityFocus(days: period, selected: selection)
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
                    .onChange(of: length) { _, _ in selection = nil }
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
                    section("Weekly intake", "Average per week", [.fish, .oilyFish, .redMeat, .processedMeat, .alcohol, .plants], focus)
                }
                section("Vitamins & minerals", subtitle, [.calcium, .potassium, .iron, .magnesium, .vitaminD, .b12], focus)
                section("Other foods & drinks", energySubtitle, [.grains, .nuts, .legumes, .juice, .sugaryDrinks, .caffeine, .processedEnergy], focus)
            }
            .padding(.vertical, MainTabLayout.top)
        }
        .scrollIndicators(.hidden, axes: .vertical)
        .mainTabPage()
        .navigationTitle("Diet quality").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { showGuide = true } label: { Image(systemName: "info.circle") }
                .accessibilityLabel("About diet quality").accessibilityIdentifier("quality.info")
        }
        .sheet(isPresented: $showGuide) { QualityGuide() }
        .sheet(item: $editing) { entry in Capture(day: entry.day, manual: true, editing: entry.food) }
        .sheet(item: $detail) { active in
            let current = QualityFocus(days: days, selected: selection)
            let missing = active.onlyMissing
            if case .affected(let metric) = active {
                QualityMeals(title: active.id, metric: metric, entries: current.affectedEntries(metric),
                             missing: false, affectedOnly: true)
            } else {
                QualityMeals(title: active.id, metric: active.metric,
                             entries: missing ? current.needingReview : current.entries, missing: missing)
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
                    Button("Show average") { selection = nil }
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
                    if missing.count == 1 { editing = missing.first } else { detail = .missing }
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
                    selection = report.points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.date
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
            case .increment: selection = report.points[min(last, (index ?? -1) + 1)].date
            case .decrement: selection = report.points[max(0, (index ?? (last + 1)) - 1)].date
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
                            let basis = metric == .saturated || metric == .processedEnergy ? " · Share of total energy" : ""
                            Text("\(row.daysWithData) of \(focus.visible.window) days with data\(basis)")
                                .font(.caption).foregroundStyle(theme.muted)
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

private struct QualityMeals: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let title: String
    let metric: QualityMetric?
    let entries: [QualityFocus.Entry]
    let missing: Bool
    var affectedOnly = false
    @State private var editing: QualityFocus.Entry?
    var body: some View {
        NavigationStack {
            List {
                if entries.isEmpty {
                    Text(missing ? "All meals reviewed" : "No meals in this period")
                }
                if metric == .saturated || metric == .processedEnergy {
                    Text("Meal percentages use each meal’s calories. The period percentage uses total calories across days with data, so higher-energy days carry more weight.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if metric == .produce {
                    Text("Pulses and juice each contribute up to one portion across the whole day.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if affectedOnly, let metric {
                    let grouped = Dictionary(grouping: entries, by: \.day)
                    ForEach(grouped.keys.sorted(by: >), id: \.self) { day in
                        let foods = grouped[day] ?? []
                        let total = QualityReport.sum(metric, foods.map(\.food))
                        Section {
                            ForEach(foods) { entry in meal(entry) }
                        } header: {
                            Text("\(Day.date(day).formatted(.dateTime.day().month(.abbreviated).locale(journalLocale))) · \(total.amount) · \(total.status.rawValue)")
                        }
                    }
                } else {
                    ForEach(entries) { entry in meal(entry) }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(item: $editing) { entry in
                Capture(day: entry.day, manual: true, editing: entry.food, onSaved: { dismiss() })
            }
        }
    }

    @ViewBuilder private func meal(_ entry: QualityFocus.Entry) -> some View {
        if entry.editable {
            Button { editing = entry } label: {
                HStack {
                    row(entry)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(theme.muted).accessibilityHidden(true)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Edit meal")
        } else { row(entry) }
    }

    private func row(_ entry: QualityFocus.Entry) -> some View {
        let food = entry.food
        return VStack(alignment: .leading, spacing: 5) {
            if !affectedOnly {
                Text(Day.date(entry.day).formatted(.dateTime.day().month(.abbreviated).locale(journalLocale))).font(.caption).foregroundStyle(.secondary)
            }
            Text(food.name).font(.headline)
            if let metric {
                let value = QualityReport.sum(metric, [food])
                Text(value.amount).font(.subheadline.monospacedDigit())
                Text(metric.basis(for: food, value: value)).font(.footnote).foregroundStyle(.secondary)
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
