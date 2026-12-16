import Foundation
import Charts
import SwiftUI

let journalLocale = Locale(identifier: "en_GB")

struct DiaryWeek {
    let days: [Date]

    var title: String {
        guard let start = days.first, let end = days.last else { return "" }
        let format = Date.FormatStyle().day().month(.abbreviated).locale(journalLocale)
        let first = Day.calendar.isDate(start, equalTo: end, toGranularity: .month)
            ? start.formatted(.dateTime.day().locale(journalLocale)) : start.formatted(format)
        return "\(first)–\(end.formatted(format))"
    }

    init(containing date: Date) {
        let calendar = Day.calendar
        let selected = calendar.startOfDay(for: date)
        let daysSinceMonday = (calendar.component(.weekday, from: selected) + 5) % 7
        days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - daysSinceMonday, to: selected) }
    }

    static func selection(from date: Date, movingBy weeks: Int, through today: Date) -> Date? {
        let calendar = Day.calendar
        let last = calendar.startOfDay(for: today)
        guard let candidate = calendar.date(byAdding: .weekOfYear, value: weeks, to: calendar.startOfDay(for: date)),
              let monday = Self(containing: candidate).days.first, monday <= last else { return nil }
        return min(candidate, last)
    }
}

enum NutrientAmount: Equatable {
    case unknown, partial(Double), complete(Double)

    var value: Double? {
        switch self {
        case .unknown: return nil
        case .partial(let value), .complete(let value): return value
        }
    }

    var isPartial: Bool {
        if case .partial = self { return true }
        return false
    }

    func formatted(unit: String = "", fractionDigits: Int = 0, showUnit: Bool = true) -> String {
        guard let value else { return "—" }
        let amount = unit == "g" && fractionDigits == 0
            ? PortionUnit.macroGrams(value)
            : value.formatted(.number.precision(.fractionLength(0...fractionDigits)).locale(journalLocale))
        return (isPartial ? "≥ " : "") + amount + (showUnit && !unit.isEmpty ? " " + unit : "")
    }
}

enum NutritionBudget: Equatable {
    case unknown, remaining(Double), over(Double)

    init(intake: NutrientAmount, target: Double?) {
        guard let target, target.isFinite, target >= 0,
              case .complete(let value) = intake, value.isFinite, value >= 0 else {
            self = .unknown
            return
        }
        self = value > target ? .over(value - target) : .remaining(target - value)
    }

    var isOver: Bool {
        if case .over = self { return true }
        return false
    }

    func formatted(unit: String, fractionDigits: Int = 0) -> String {
        switch self {
        case .unknown: return "—"
        case .remaining(let value), .over(let value):
            return NutrientAmount.complete(value).formatted(unit: unit, fractionDigits: fractionDigits)
        }
    }

    func caption(unit: String, fractionDigits: Int = 1) -> String {
        switch self {
        case .unknown: return "—"
        case .remaining: return formatted(unit: unit, fractionDigits: fractionDigits) + " left"
        case .over: return formatted(unit: unit, fractionDigits: fractionDigits) + " over"
        }
    }
}

struct DayNutrition: Identifiable {
    let date: Date
    let foods: [Food]
    let status: DayLogStatus
    let awaitingSource: Bool
    var id: String { Day.key(date) }
    var qualifiesForAverage: Bool { status == .recorded || status == .fasting }
    var energyDescription: String { amount(\.kcal).formatted(unit: "kcal") }

    init(date: Date, foods: [Food], status: DayLogStatus? = nil, awaitingSource: Bool = false) {
        self.awaitingSource = awaitingSource
        self.date = date
        self.foods = foods
        self.status = status ?? (foods.isEmpty ? .unresolved : .recorded)
    }

    func summary(_ field: KeyPath<Food, Double?>) -> (amount: NutrientAmount, count: Int) {
        if status == .fasting { return (.complete(0), 0) }
        let (total, count, complete) = foods.nutrientSummary(field)
        guard count > 0, total.isFinite else { return (.unknown, 0) }
        return (complete && status != .incomplete ? .complete(total) : .partial(total), count)
    }

    func amount(_ field: KeyPath<Food, Double?>) -> NutrientAmount {
        summary(field).amount
    }

    // Today's running count starts at zero without recording a fast in the weekly history.
    func overviewAmount(_ field: KeyPath<Food, Double?>, isToday: Bool) -> NutrientAmount {
        if isToday && !awaitingSource && status == .unresolved && foods.isEmpty { return .complete(0) }
        return amount(field)
    }

    func reportingCount(_ field: KeyPath<Food, Double?>) -> Int {
        summary(field).count
    }

    var mealEntries: [QualityFocus.Entry] {
        guard status != .fasting else { return [] }
        return foods.map { QualityFocus.Entry(day: id, food: $0) }
    }
}

enum LabelNutrient: String, CaseIterable {
    case saturatedFat, sugars, sodium

    var name: String {
        switch self {
        case .saturatedFat: "Saturated fat"
        case .sugars: "Total sugars"
        case .sodium: "Sodium"
        }
    }

    var field: KeyPath<Food, Double?> {
        switch self {
        case .saturatedFat: \.saturatedFat
        case .sugars: \.sugars
        case .sodium: \.sodium
        }
    }
}

struct NutritionWeek {
    let days: [DayNutrition]
    let today: Date
    var analysisDays: [DayNutrition] { days.filter(\.qualifiesForAverage) }
    var recordedDays: Int { analysisDays.count }
    var elapsedDays: Int { days.filter { $0.date <= today }.count }
    var emptyDays: [DayNutrition] { days.filter { $0.date <= today && $0.foods.isEmpty } }
    var unresolvedDays: [DayNutrition] { emptyDays.filter { $0.status == .unresolved } }

    init(days: [DayNutrition], today: Date) {
        self.days = days
        self.today = Day.calendar.startOfDay(for: today)
    }

    init(containing date: Date, through today: Date, statusForDay: (String) -> DayLogStatus? = { _ in nil },
         foodsForDay: (String) -> [Food]) {
        let end = Day.calendar.startOfDay(for: today)
        self.today = end
        days = DiaryWeek(containing: date).days.map { day in
            guard day <= end else { return DayNutrition(date: day, foods: []) }
            let key = Day.key(day)
            return DayNutrition(date: day, foods: foodsForDay(key), status: statusForDay(key))
        }
    }

    func amount(_ field: KeyPath<Food, Double?>) -> (total: NutrientAmount, average: NutrientAmount, coveredDays: Int) {
        let totals = analysisDays.map { $0.amount(field) }
        let knownTotals = totals.compactMap(\.value)
        let sum = knownTotals.reduce(0, +)
        guard !knownTotals.isEmpty, sum.isFinite else { return (.unknown, .unknown, 0) }
        let total: NutrientAmount = totals.contains(where: \.isPartial) || knownTotals.count < totals.count
            ? .partial(sum) : .complete(sum)

        let mean = sum / Double(knownTotals.count)
        let average: NutrientAmount = totals.contains(where: \.isPartial) ? .partial(mean) : .complete(mean)
        return (total, average, knownTotals.count)
    }
}

struct NutritionMetric: Identifiable {
    let id: String
    let name: String
    let field: KeyPath<Food, Double?>
    let targetField: KeyPath<MacroTargets, Double?>?
    let unit: String
    let color: KeyPath<Theme, Color>
    var fractionDigits: Int { field == \.fiber ? 1 : 0 }

    static let energy = Self(id: "kcal", name: "Calories", field: \.kcal, targetField: nil, unit: "kcal", color: \.accent)
    static let protein = Self(id: "protein", name: "Protein", field: \.protein, targetField: \.protein, unit: "g", color: \.protein)
    static let fat = Self(id: "fat", name: "Fat", field: \.fat, targetField: \.fat, unit: "g", color: \.fat)
    static let carbs = Self(id: "carbs", name: "Carbs", field: \.carbs, targetField: \.carbs, unit: "g", color: \.carbs)
    static let fiber = Self(id: "fiber", name: "Fibre", field: \.fiber, targetField: \.fiber, unit: "g", color: \.fibre)
    static let macros = [protein, fat, carbs, fiber]

    func amount(in food: Food) -> Double? {
        guard let value = food[keyPath: field] else { return nil }
        let amount = value * food.multiplier
        return amount.isFinite ? amount : nil
    }
}

/// Keep both values intact. When a row would wrap, give each value its own line.
struct CardPair<Leading: View, Trailing: View>: View {
    var alignment: VerticalAlignment = .firstTextBaseline
    var spacing: CGFloat = 6
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: alignment, spacing: 0) {
                leading().fixedSize(horizontal: true, vertical: true)
                Spacer(minLength: 10)
                trailing().fixedSize(horizontal: true, vertical: true)
            }
            VStack(alignment: .leading, spacing: spacing) {
                leading()
                trailing()
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct MealBudgetPreview: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.ainsiTheme) private var theme
    let day: String
    let foods: [Food]

    var body: some View {
        let after = store.nutritionAfterSaving(foods, day: day)
        if store.healthFood(day) != nil && foods.contains(where: { !$0.isPlainWater }) {
            Text("Saving replaces this day’s imported total in Ainsi.")
                .font(.caption).foregroundStyle(theme.muted)
        }
        if let targets = store.targets(on: day), targets.calories != nil || targets.macros?.isEmpty == false {
            let balance = NutritionBudget(intake: after.amount(\.kcal), target: targets.calories.map(Double.init))
            let summary = CardPair {
                Text(targets.calories == nil ? "Daily total after saving" : "After saving")
            } trailing: {
                Text(targets.calories == nil ? after.energyDescription : balance.caption(unit: "kcal"))
            }
            Group {
                if let macros = targets.macros, !macros.isEmpty {
                    DisclosureGroup {
                        ForEach(NutritionMetric.macros) { metric in
                            if let key = metric.targetField, let grams = macros[keyPath: key] {
                                let remaining = NutritionBudget(intake: after.amount(metric.field), target: grams)
                                LabeledContent(metric.name, value: remaining.caption(unit: metric.unit, fractionDigits: metric.fractionDigits))
                            }
                        }
                    } label: { summary }
                } else {
                    summary
                }
            }
            .font(.subheadline.weight(.medium))
            .accessibilityIdentifier("food.budget")
        }
    }
}

// Use the same units in the food preview and the daily totals.
struct LabelNutrientRow: View {
    let nutrient: LabelNutrient
    let amount: NutrientAmount
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            Text(nutrient.name)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                if let value = amount.value {
                    Text(formatted(value, unit: nutrient == .sodium ? "mg" : "g")).fontWeight(.semibold)
                    if nutrient == .sodium {
                        Text(formatted(value / SaltEquivalent.sodiumMgPerGram, unit: "g salt"))
                            .font(.caption).opacity(0.8)
                    }
                } else {
                    Text("No data").font(.caption).opacity(0.8)
                }
            }.monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func formatted(_ value: Double, unit: String) -> String {
        let prefix = amount.isPartial ? "≥ " : ""
        let number = value > 0 && value < 0.01
            ? value.formatted(.number.precision(.significantDigits(1...2)).locale(journalLocale))
            : value.formatted(.number.precision(.fractionLength(0...2)).locale(journalLocale))
        return prefix + number + " " + unit
    }
}

/// Progress is always the amount consumed. Missing data and absent targets
/// leave the space blank instead of drawing an empty (zero) track.
struct NutritionProgressBar: View {
    @Environment(\.ainsiTheme) private var theme
    let value: Double?
    let goal: Double?
    let tint: Color
    let height: CGFloat

    var body: some View {
        GeometryReader { bounds in
            if let value, let goal, value.isFinite, goal.isFinite, goal > 0 {
                Capsule().fill(theme.ink.opacity(theme.heroAppearance == .dark ? 0.108 : 0.095))
                if value > 0 {
                    let width = bounds.size.width * min(1, value / goal)
                    Capsule().fill(tint).frame(width: min(bounds.size.width, max(height, width)))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct DayNutritionCard: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var balanceSize: CGFloat = 38
    @ScaledMetric(relativeTo: .title2) private var compactSize: CGFloat = 23
    @ScaledMetric(relativeTo: .title3) private var unitSize: CGFloat = 20
    @ScaledMetric(relativeTo: .subheadline) private var smallUnitSize: CGFloat = 15
    let nutrition: DayNutrition
    let fluids: FluidProgress
    let target: Int?
    let macroTargets: MacroTargets?
    let isToday: Bool
    let compact: Bool
    var onToggle: () -> Void
    var onMinimize: MinimizeFoodCorrection? = nil
    var onWaterLogged: ((String) -> Void)? = nil
    var onLogWeight: (() -> Void)? = nil

    @State private var review: ReviewDay?
    @State private var selectedMacro: NutritionMetric?
    private(set) var progress: CGFloat = 0

    func folding(_ progress: CGFloat, toggle: @escaping () -> Void) -> Self {
        var card = self
        card.progress = progress
        card.onToggle = toggle
        return card
    }

    private struct ReviewDay: Identifiable {
        let id: String
        let intent: WeeklyReview.Intent
    }

    private var needsMacroTargets: Bool {
        macroTargets?.protein == nil || macroTargets?.fat == nil || macroTargets?.carbs == nil
    }

    private var emptyWithoutGoals: Bool {
        // The initial plan includes a default fibre reference before setup.
        isToday && nutrition.status == .unresolved && nutrition.foods.isEmpty
            && target == nil && macroTargets?.protein == nil && macroTargets?.fat == nil && macroTargets?.carbs == nil
            && (macroTargets?.fiber == nil || macroTargets?.fiber == NutrientGuide.dailyFibreGrams)
    }

    private var budgetChange: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.25) }

    var body: some View {
        let energy = nutrition.overviewAmount(\.kcal, isToday: isToday)
        let budget = NutritionBudget(intake: energy, target: target.map(Double.init))
        VStack(alignment: .leading, spacing: 0) {
            if compact {
                collapsed(energy, budget: budget)
            } else if emptyWithoutGoals {
                header(energy, budget: budget).padding(.top, 12)
                hydration
                Divider()
                setupButton.frame(minHeight: 52)
            } else {
                expanded(energy, budget: budget)
            }
        }
        // Changing date should replace the figures, not animate through intermediate values.
        .id(nutrition.id)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(theme.ink)
        .background(theme.heroAppearance == .dark ? theme.panel : theme.hero,
                    in: RoundedRectangle(cornerRadius: compact ? 23 : 26))
        .sheet(item: $selectedMacro) { metric in
            QualityMeals(title: metric.name, metric: .macro(metric), missing: false, onMinimize: onMinimize) { diary in
                diary.nutrition(on: nutrition.date).mealEntries
            }
        }
        .sheet(item: $review) { day in
            NavigationStack { WeeklyReview(today: day.id, intent: day.intent) }
                .tint(theme.accent)
                .environment(\.locale, journalLocale)
        }
    }

    private var inlineWeight: Bool { onLogWeight != nil && !compact && typeSize <= .xxLarge }

    @ViewBuilder private var weightButton: some View {
        if let onLogWeight {
            Button(action: onLogWeight) {
                ViewThatFits(in: .horizontal) {
                    Text("Log weight").font(.subheadline.weight(.semibold))
                    Image(systemName: "scalemass.fill")
                }
                .frame(minHeight: 30)
            }
            .modifier(ProminentAction(palette: .positive))
            .accessibilityLabel("Log weight")
            .accessibilityIdentifier("overview.weight.log")
            .fadingOut(progress, over: 0.22...0.55)
        }
    }

    @ViewBuilder private func header(_ energy: NutrientAmount, budget: NutritionBudget) -> some View {
        HStack(spacing: 6) {
            headline(energy, budget: budget)
                .offset(y: (target == nil ? -3 : -12) * progress)
            Spacer(minLength: 0)
            if inlineWeight { weightButton.layoutPriority(1) }
            if !emptyWithoutGoals { toggle.offset(y: -3 * progress) }
        }
        .frame(minHeight: 48)
        if typeSize > .xxLarge { weightButton.padding(.top, 6) }
    }

    private func expanded(_ energy: NutrientAmount, budget: NutritionBudget) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(energy, budget: budget)
            if let target {
                energyBar(energy)
                    .padding(.trailing, 52 * progress)
                    .frame(height: 8)
                    .padding(.top, 7)
                    .offset(y: -22 * progress)
                CardPair {
                    eaten(energy, small: false)
                } trailing: {
                    HStack(spacing: 5) {
                        Text(target.formatted(.number.locale(journalLocale)))
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .accessibilityLabel("Calorie target")
                            .accessibilityValue("\(String(target)) kcal")
                            .accessibilityIdentifier("goal.target")
                        Text("goal").foregroundStyle(theme.muted).accessibilityHidden(true)
                    }
                }
                .font(.subheadline)
                .frame(minHeight: 34)
                .padding(.bottom, 5)
                .offset(y: -22 * progress)
                .fadingOut(progress, over: 0.56...0.79)
            } else if isToday {
                setupButton.padding(.bottom, 8).fadingOut(progress, over: 0.55...0.84)
            }
            if isToday || !nutrition.foods.isEmpty || nutrition.status == .fasting || macroTargets?.isEmpty == false {
                macroGrid.padding(.horizontal, -2).padding(.top, target == nil && !isToday ? 8 : 0)
                    .offset(y: -22 * progress)
                    .fadingOut(progress, over: 0.24...0.46)
            }
            hydration.padding(.top, 3)
                .offset(y: -22 * progress)
                .fadingOut(progress, over: 0...0.24)
            if isToday && target != nil && needsMacroTargets {
                Group {
                    Divider()
                    setupButton
                }.fadingOut(progress, over: 0...0.2)
            }
        }
        .overlay(alignment: .topTrailing) {
            if target != nil {
                eaten(energy, small: true)
                    .padding(.trailing, 52)
                    .frame(height: 26)
                    .fadingOut(1 - progress, over: 0...0.24)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 5)
    }

    private func collapsed(_ energy: NutrientAmount, budget: NutritionBudget) -> some View {
        HStack(spacing: 13) {
            VStack(alignment: .leading, spacing: 6) {
                if target != nil {
                    CardPair(alignment: .firstTextBaseline) {
                        headline(energy, budget: budget)
                    } trailing: {
                        eaten(energy, small: true)
                    }
                    energyBar(energy)
                } else {
                    headline(energy, budget: budget)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, target == nil ? 0 : 6)
            toggle
        }
        .padding(.vertical, 8)
        .frame(minHeight: 66)
    }

    private var toggle: some View {
        Button(action: onToggle) {
            Image(systemName: "chevron.up")
                .font(.footnote.weight(.semibold)).foregroundStyle(theme.muted)
                .rotationEffect(.degrees(compact || progress >= 0.5 ? 180 : 0))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: progress >= 0.5)
                .frame(width: 31, height: 31)
                .background(theme.ink.opacity(0.067), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(compact || progress >= 0.5 ? "Expand nutrition summary" : "Collapse nutrition summary")
        .accessibilityIdentifier("overview.toggle")
        .padding(.trailing, -5)
    }

    private func energyBar(_ energy: NutrientAmount) -> some View {
        NutritionProgressBar(value: energy.value, goal: target.map(Double.init),
                             tint: theme.positive, height: compact ? 6 : 8 - 2 * progress)
            .animation(budgetChange, value: energy)
    }

    private func headline(_ energy: NutrientAmount, budget: NutritionBudget) -> some View {
        let remaining = target != nil
        let value = remaining ? budget.formatted(unit: "") : energy.formatted()
        let unit = remaining ? (budget.isOver ? "kcal over" : "kcal left") : "kcal eaten"
        let fraction = compact ? 1 : progress
        let size = emptyWithoutGoals ? balanceSize * 0.9 : balanceSize + (compactSize - balanceSize) * fraction
        let unitFont = unitSize + (smallUnitSize - unitSize) * fraction
        let number = Text(value)
            .font(.system(size: size, weight: .bold, design: .rounded))
            .kerning(-1.15 + 0.62 * fraction)
            .lineLimit(1).minimumScaleFactor(0.55)
            .contentTransition(.numericText())
            .animation(budgetChange, value: value)
            .accessibilityLabel(value == "—" ? "No calorie data" : value + (remaining ? " " + unit : " kcal"))
            .accessibilityIdentifier(remaining ? "overview.remaining.energy" : "overview.today.energy")
        let suffix = Text(unit)
            .font(emptyWithoutGoals ? .headline : .system(size: unitFont, weight: .semibold))
            .accessibilityHidden(true)
        return Group {
            if inlineWeight {
                // Keep the header on one line throughout the fold, even as the font shrinks.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    number
                    suffix.lineLimit(1).minimumScaleFactor(0.55)
                }
                .frame(minWidth: 130, alignment: .leading)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8 - 2 * fraction) { number; suffix }.fixedSize()
                    VStack(alignment: .leading, spacing: 0) { number; suffix }
                }
            }
        }
    }

    private func eaten(_ energy: NutrientAmount, small: Bool) -> some View {
        let value = energy.formatted()
        return HStack(spacing: 5) {
            Text(value)
                .font(.system(.subheadline, design: .rounded, weight: small ? .medium : .semibold))
                .foregroundStyle(small ? theme.muted : theme.ink)
                .contentTransition(.numericText())
                .animation(budgetChange, value: energy)
                .accessibilityLabel(value == "—" ? "No calorie data" : value + " kcal")
                .accessibilityIdentifier("overview.today.energy")
            Text("eaten").font(.subheadline).foregroundStyle(theme.muted).accessibilityHidden(true)
        }
    }

    private var setupButton: some View {
        Button {
            review = ReviewDay(id: nutrition.id, intent: target == nil ? .goal : .macros)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "scope")
                Text(target == nil ? "Set daily targets" : "Set macro targets")
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(theme.muted)
            }
            .font(.body.weight(.semibold)).foregroundStyle(theme.positive)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edit targets without completing your weekly review.")
        .accessibilityIdentifier("overview.setMacroTargets")
    }

    private var hydration: some View {
        HydrationRow(day: nutrition.id, progress: fluids, simple: emptyWithoutGoals, onLoggedDay: onWaterLogged)
    }

    private var macroGrid: some View {
        DailyMacroTiles(nutrition: nutrition, targets: macroTargets, isToday: isToday) { selectedMacro = $0 }
    }
}

private extension View {
    @ViewBuilder func fadingOut(_ progress: CGFloat, over interval: ClosedRange<CGFloat>) -> some View {
        let fraction = min(1, max(0, (progress - interval.lowerBound) / (interval.upperBound - interval.lowerBound)))
        if fraction == 1 {
            hidden()
        } else {
            opacity(1 - fraction)
                .allowsHitTesting(fraction < 0.5)
                .accessibilityElement(children: .contain)
                .accessibilityHidden(fraction >= 0.5)
        }
    }
}

private struct DailyMacroTiles: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var macroSize: CGFloat = 18
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 64
    @State private var focused: String?
    let nutrition: DayNutrition
    let targets: MacroTargets?
    let isToday: Bool
    let showMeals: (NutritionMetric) -> Void

    var body: some View {
        if typeSize >= .xxLarge {
            let column = GridItem(.flexible(minimum: 0), spacing: 6)
            LazyVGrid(columns: Array(repeating: column, count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 6) {
                ForEach(NutritionMetric.macros) { tile($0, stacked: true) }
            }
        } else {
            GeometryReader { geometry in
                let width = max(0, geometry.size.width - 18)
                let small = min(width / 4, max(44, width * 0.16))
                HStack(spacing: 6) {
                    ForEach(NutritionMetric.macros) { metric in
                        tile(metric, stacked: false)
                            .frame(width: focused == nil ? width / 4 : focused == metric.id ? width - 3 * small : small)
                    }
                }
            }
            .frame(height: max(60, rowHeight))
        }
    }

    // Reveal the extra labels once the expanding column has room for them.
    private var detailsTransition: AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.12).delay(0.14)),
                           removal: .opacity.animation(.easeOut(duration: 0.05)))
    }

    private func tile(_ metric: NutritionMetric, stacked: Bool) -> some View {
        let amount = nutrition.overviewAmount(metric.field, isToday: isToday)
        let grams = metric.targetField.flatMap { targets?[keyPath: $0] }
        let goal = grams.map {
            "of " + (metric.field == \.fiber ? PortionUnit.format($0) : PortionUnit.macroGrams($0)) + " g"
        }
        let budget = NutritionBudget(intake: amount, target: grams)
        let balance = budget.caption(unit: metric.unit, fractionDigits: metric.fractionDigits)
        let value = amount.formatted(unit: metric.unit, fractionDigits: metric.fractionDigits)
        let consumed = amount.formatted(unit: metric.unit, fractionDigits: metric.fractionDigits, showUnit: grams == nil)
        let open = focused == metric.id
        let narrow = !stacked && focused != nil && !open
        let color = theme[keyPath: metric.color]
        let inset: CGFloat = narrow ? 5 : 9
        let actionWidth: CGFloat = 44

        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
                focused = open ? nil : metric.id
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        Text(metric.name).font(.footnote.weight(.medium)).kerning(-0.24)
                        if open, budget != .unknown {
                            Spacer(minLength: 0)
                            Text(budget == .remaining(0) ? "Goal met" : balance)
                                .font(.system(.footnote, design: .rounded, weight: .bold))
                                .foregroundStyle(color)
                                .transition(detailsTransition)
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(open ? consumed : value)
                            .font(.system(size: macroSize * (narrow ? 0.86 : open ? 1.1 : 1), weight: .semibold, design: .rounded))
                            .kerning(-0.45)
                            .contentTransition(.identity)
                        if open {
                            Text(goal ?? "No target")
                                .font(.system(.subheadline, design: .rounded, weight: .medium))
                                .foregroundStyle(theme.muted)
                                .transition(detailsTransition)
                        }
                    }
                }
                .padding(.trailing, open ? actionWidth - 2 * inset : 0)
                NutritionProgressBar(value: amount.value, goal: grams, tint: color, height: 4)
                    .padding(.top, 2)
            }
            .lineLimit(1).minimumScaleFactor(0.65)
            .padding(.horizontal, inset)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: max(60, rowHeight), alignment: narrow ? .center : .leading)
            .background(theme.macroFill(for: metric.color), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(metric.name + ", " + (amount.value == nil ? "No data" : consumed) + " " + (goal ?? "No target"))
        .accessibilityValue(budget == .unknown ? "" : balance)
        .accessibilityHint(open ? "Collapse nutrient" : "Show target and contributing foods")
        .accessibilityAddTraits(open ? .isSelected : [])
        .accessibilityIdentifier("overview.today." + metric.id)
        .accessibilityAction(named: "Show contributing foods") { showMeals(metric) }
        .overlay(alignment: .trailing) {
            if open {
                Button { showMeals(metric) } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(theme.muted)
                        .offset(x: 5)
                        .frame(width: actionWidth, height: max(60, rowHeight))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Foods contributing to " + metric.name.lowercased())
                .accessibilityIdentifier("overview.sources." + metric.id)
                .transition(detailsTransition)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct WeekNutritionCard: View {
    @Environment(\.ainsiTheme) private var theme
    let week: NutritionWeek
    let title: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var chartHeight: CGFloat = 122
    @ScaledMetric(relativeTo: .caption) private var emptyChartHeight: CGFloat = 66

    private var todayKey: String { Day.key(week.today) }
    private var containsToday: Bool { week.days.contains { $0.id == todayKey } }
    private var hasEnergy: Bool { week.analysisDays.contains { $0.amount(\.kcal).value != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardPair {
                Text("Week").font(.title3.bold())
            } trailing: {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(theme.muted)
            }
            if hasEnergy || containsToday {
                energyChart
            }
            if !hasEnergy {
                Text("No calorie data this week.").font(.subheadline).foregroundStyle(theme.muted)
            }
            if !week.analysisDays.isEmpty {
                if week.recordedDays < week.elapsedDays {
                    Text("\(week.recordedDays) of \(week.elapsedDays) days included. Missing and incomplete days are skipped.")
                        .font(.caption).foregroundStyle(theme.muted)
                        .accessibilityIdentifier("overview.week.coverage")
                }
                Divider()
                DisclosureGroup("Calories & macros") {
                    weeklyTotals.padding(.top, 8)
                }
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("overview.week.details")
            }
        }
        .panel()
    }

    private var energyChart: some View {
        GeometryReader { bounds in
            energyPlot(compact: bounds.size.width < 300 || typeSize >= .xxLarge)
        }
        .frame(height: hasEnergy ? chartHeight : emptyChartHeight)
    }

    private func energyPlot(compact: Bool) -> some View {
        Chart {
            if containsToday {
                RuleMark(x: .value("Today", todayKey))
                    .foregroundStyle(theme.accent.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .accessibilityLabel("Today")
            }
            ForEach(week.analysisDays) { day in
                let amount = day.amount(\.kcal)
                let base = day.id == todayKey ? theme.accent : theme.muted
                let tint = amount.isPartial ? base.opacity(0.55) : base
                let caption = chartDate(day)
                if let kcal = amount.value {
                    if kcal == 0 {
                        PointMark(x: .value("Date", day.id), y: .value("kcal", kcal))
                            .foregroundStyle(tint)
                            .accessibilityLabel(caption)
                            .accessibilityValue(amount.formatted(unit: "kcal"))
                    } else {
                        BarMark(x: .value("Date", day.id), y: .value("kcal", kcal), width: .ratio(0.62))
                            .clipShape(.rect(cornerRadius: 4))
                            .foregroundStyle(tint)
                            .accessibilityLabel(caption)
                            .accessibilityValue(amount.formatted(unit: "kcal"))
                    }
                }
            }
        }
        .chartXScale(domain: week.days.map(\.id))
        .chartYScale(domain: .automatic(includesZero: true))
        .chartXAxis {
            AxisMarks(values: week.days.map(\.id)) { value in
                if let key = value.as(String.self), let day = week.days.first(where: { $0.id == key }) {
                    AxisValueLabel {
                        Text(day.date.formatted(.dateTime.weekday(compact ? .narrow : .abbreviated).locale(journalLocale)))
                            .fontWeight(key == todayKey ? .bold : .regular)
                            .foregroundStyle(key == todayKey ? theme.accent : theme.muted)
                            .accessibilityLabel(chartDate(day))
                    }
                }
            }
        }
        .chartYAxis {
            if hasEnergy { AxisMarks(values: .automatic(desiredCount: typeSize.isAccessibilitySize ? 2 : 3)) }
        }
        .accessibilityLabel("Calories by day")
        .accessibilityIdentifier("overview.week.chart")
    }

    private func chartDate(_ day: DayNutrition) -> String {
        let date = day.date.formatted(.dateTime.day().month(.wide).locale(journalLocale))
        return day.id == todayKey ? "Today, " + date : date
    }

    private func weeklyLabel(_ metric: NutritionMetric, days: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(metric.name)
            if days < week.analysisDays.count {
                Text("\(days) of \(week.analysisDays.count) days")
                    .font(.caption).foregroundStyle(theme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var weeklyTotals: some View {
        ViewThatFits(in: .horizontal) {
            totalsGrid
            VStack(alignment: .leading, spacing: 12) {
                ForEach([NutritionMetric.energy] + NutritionMetric.macros) { metric in
                    let amount = week.amount(metric.field)
                    VStack(alignment: .leading, spacing: 3) {
                        weeklyLabel(metric, days: amount.coveredDays).font(.subheadline.bold())
                        LabeledContent("Total", value: amount.total.formatted(unit: metric.unit, fractionDigits: metric.fractionDigits))
                        LabeledContent("Daily average", value: amount.average.formatted(unit: metric.unit, fractionDigits: metric.fractionDigits))
                    }
                }
            }
            .font(.subheadline).monospacedDigit()
        }
    }

    private var totalsGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Color.clear.frame(width: 0, height: 0).gridCellUnsizedAxes(.horizontal)
                Text("Total").gridColumnAlignment(.trailing)
                Text("Daily average").fixedSize().gridColumnAlignment(.trailing)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(theme.muted)
            ForEach([NutritionMetric.energy] + NutritionMetric.macros) { metric in
                let amount = week.amount(metric.field)
                GridRow {
                    weeklyLabel(metric, days: amount.coveredDays).fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                    Text(amount.total.formatted(unit: metric.unit, fractionDigits: metric.fractionDigits)).fixedSize()
                    Text(amount.average.formatted(unit: metric.unit, fractionDigits: metric.fractionDigits)).fixedSize()
                }
                .font(.subheadline)
                .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
