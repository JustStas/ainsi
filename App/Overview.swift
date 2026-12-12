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

struct OverviewScreen: View {
    @AppStorage("fluidGoalMl") private var fluidGoal = FluidProgress.defaultGoal
    @EnvironmentObject private var store: Diary
    @Environment(\.ainsiTheme) private var theme
    @State private var weightEntry: WeightEntry?
    let today: Date
    @Binding var selectedDate: Date
    let onAdd: () -> Void
    var onMinimize: MinimizeFoodCorrection? = nil

    private struct WeightEntry: Identifiable {
        let id: String
    }

    var body: some View {
        let todayKey = Day.key(today)
        let selectedKey = Day.key(selectedDate)
        let isToday = selectedKey == todayKey
        let nutrition = store.nutrition(on: selectedDate)
        let week = NutritionWeek(containing: selectedDate, through: today, statusForDay: { store.logStatus($0) },
                                 foodsForDay: store.effectiveFoods)
        let targets = store.targets(on: selectedKey)
        let drinks = store.hydration(day: selectedKey)
        ScrollView {
            VStack(alignment: .leading, spacing: MainTabLayout.gap) {
                JournalDateStrip(date: $selectedDate, today: today)
                if isToday, store.weeklyPlan?.isReviewDue(on: todayKey) == true {
                    ReviewReminder(today: todayKey)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                DayNutritionCard(nutrition: nutrition,
                                 fluids: FluidProgress(water: drinks.water, fluids: drinks.fluids, goal: fluidGoal),
                                 target: targets?.calories,
                                 macroTargets: targets?.macros, isToday: isToday, onAdd: onAdd,
                                 onLogWeight: isToday && store.weights[todayKey] == nil
                                     ? { weightEntry = WeightEntry(id: todayKey) } : nil,
                                 onSetStatus: { status in
                                     store.setLogStatus(status, day: selectedKey, overridingFood: status == .fasting)
                                 },
                                 showMacroSetup: !nutrition.foods.isEmpty || !store.weights.isEmpty || targets != nil,
                                 onMinimize: onMinimize, onWaterLogged: { selectedDate = Day.date($0) })
                if isToday { ProgrammeCard(today: todayKey) }
                if !isToday || !store.weights.isEmpty || store.settings.goalWeight != nil {
                    ProgressScreen(day: selectedKey, today: todayKey) { weightEntry = WeightEntry(id: selectedKey) }
                }
                WeekNutritionCard(week: week, title: DiaryWeek(containing: selectedDate).title)
            }
            .padding(.vertical, MainTabLayout.top)
        }
        .scrollIndicators(.hidden, axes: .vertical)
        .mainTabPage()
        .sheet(item: $weightEntry) { entry in
            NavigationStack {
                WeightEditor(day: entry.id, weight: store.weights[entry.id])
            }
            .tint(theme.accent)
            .environment(\.locale, journalLocale)
        }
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
    static let macros = [
        Self(id: "protein", name: "Protein", field: \.protein, targetField: \.protein, unit: "g", color: \.protein),
        Self(id: "fat", name: "Fat", field: \.fat, targetField: \.fat, unit: "g", color: \.fat),
        Self(id: "carbs", name: "Carbs", field: \.carbs, targetField: \.carbs, unit: "g", color: \.carbs),
        Self(id: "fiber", name: "Fibre", field: \.fiber, targetField: \.fiber, unit: "g", color: \.fibre)
    ]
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

struct DayNutritionCard: View {
    @Environment(\.ainsiTheme) private var theme
    let nutrition: DayNutrition
    let fluids: FluidProgress
    let target: Int?
    let macroTargets: MacroTargets?
    let isToday: Bool
    let onAdd: () -> Void
    var onLogWeight: (() -> Void)? = nil
    let onSetStatus: (DayLogStatus?) -> Void
    var showMacroSetup = true
    var onMinimize: MinimizeFoodCorrection? = nil
    var onWaterLogged: ((String) -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var review: ReviewDay?
    @State private var selectedMacro: NutritionMetric?
    @State private var askFasting = false

    @State private var showRemaining = false

    private struct ReviewDay: Identifiable {
        let id: String
    }

    private var needsMacroTargets: Bool {
        macroTargets?.protein == nil || macroTargets?.fat == nil || macroTargets?.carbs == nil
    }

    private var budgetChange: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.25) }

    var body: some View {
        let energy = nutrition.overviewAmount(\.kcal, isToday: isToday)
        let budget = NutritionBudget(intake: energy, target: target.map(Double.init))
        let showMacros = (isToday && nutrition.status == .unresolved) || nutrition.status == .fasting
            || !nutrition.foods.isEmpty || macroTargets?.isEmpty == false
        VStack(alignment: .leading, spacing: 14) {
            Picker("Nutrition view", selection: $showRemaining) {
                Text("Consumed").tag(false)
                Text("Remaining").tag(true)
            }
            .pickerStyle(.segmented)
            .environment(\.colorScheme, theme.heroAppearance)
            .accessibilityIdentifier("overview.mode")

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    calorieSummary(energy, budget: budget).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    dayStatusMenu(labelled: true)
                }
                HStack(spacing: 8) {
                    calorieSummary(energy, budget: budget)
                    Spacer(minLength: 0)
                    dayStatusMenu(labelled: false)
                }
            }
            if showMacros {
                Rectangle().fill(theme.heroInk.opacity(0.2)).frame(height: 1)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9, alignment: .topLeading),
                                         count: typeSize >= .xxLarge ? 1 : 2), spacing: 9) {
                    ForEach(NutritionMetric.macros) { metric in
                        Button {
                            selectedMacro = metric
                        } label: {
                            macro(metric).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Show foods contributing to " + metric.name.lowercased())
                        .accessibilityIdentifier((showRemaining ? "overview.remaining." : "overview.today.") + metric.id)
                    }
                }
            }
            HydrationRow(day: nutrition.id, progress: fluids, showRemaining: showRemaining, onLoggedDay: onWaterLogged)
            if isToday && showMacroSetup && needsMacroTargets {
                Button { review = ReviewDay(id: nutrition.id) } label: {
                    Label("Set macro targets", systemImage: "target")
                        .font(.subheadline.bold()).foregroundStyle(theme.lime)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .accessibilityHint("Edit macro targets without completing your weekly review.")
                .accessibilityIdentifier("overview.setMacroTargets")
            }
            if !showRemaining && LabelNutrient.allCases.contains(where: { nutrition.reportingCount($0.field) > 0 }) {
                DisclosureGroup {
                    VStack(spacing: 12) {
                        ForEach(LabelNutrient.allCases, id: \.self) { nutrient in
                            LabelNutrientRow(nutrient: nutrient, amount: nutrition.amount(nutrient.field))
                                .accessibilityIdentifier("overview.today." + nutrient.rawValue)
                        }
                    }.padding(.top, 12)
                } label: {
                    Text("More nutrients").font(.subheadline.bold()).foregroundStyle(theme.lime)
                        .accessibilityIdentifier("overview.moreNutrition")
                }.tint(theme.lime)
            }
            if nutrition.status != .recorded || onLogWeight != nil {
                Divider().overlay(theme.heroInk.opacity(0.18))
                if nutrition.status == .unresolved {
                    CardPair(alignment: .center) {
                        if let onLogWeight {
                            weightButton(onLogWeight)
                        } else {
                            statusLabel
                        }
                    } trailing: {
                        Button(action: onAdd) {
                            Label("Add food", systemImage: "plus")
                                .font(.subheadline.bold())
                                .padding(.horizontal, onLogWeight == nil ? 16 : 10)
                                .padding(.vertical, typeSize.isAccessibilitySize ? 8 : 0)
                                .frame(minWidth: 44, minHeight: 44)
                                .foregroundStyle(theme.heroEnd)
                                .background(theme.lime, in: actionShape)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("overview.food")
                    }
                } else {
                    if nutrition.status != .recorded { statusLabel }
                    if let onLogWeight { weightButton(onLogWeight) }
                }
            }
        }
        // Start a fresh set of numbers on date changes. Only animate edits within a day.
        .id(nutrition.id)
        .padding(18)
        .foregroundStyle(theme.heroInk)
        .background(
            LinearGradient(colors: [theme.hero, theme.heroEnd], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: Theme.panelShape
        )
        .overlay { Theme.panelShape.strokeBorder(theme.cardOutline).allowsHitTesting(false) }
        .alert("Count this day as 0 kcal?", isPresented: $askFasting) {
            Button("Cancel", role: .cancel) {}
            Button("Count as fasting") { onSetStatus(.fasting) }
        } message: { Text("Your entries will stay in the diary.") }
        .onChange(of: nutrition.id) { _, _ in askFasting = false }
        .sheet(item: $selectedMacro) { metric in
            QualityMeals(title: metric.name, metric: .macro(metric), missing: false, onMinimize: onMinimize) { diary in
                let day = nutrition.id
                return DayNutrition(date: nutrition.date, foods: diary.effectiveFoods(day),
                                    status: diary.logStatus(day)).mealEntries
            }
        }
        .sheet(item: $review) { day in
            NavigationStack { WeeklyReview(today: day.id, intent: .macros) }
                .tint(theme.accent)
                .environment(\.locale, journalLocale)
        }
    }

    @ViewBuilder private func calorieSummary(_ energy: NutrientAmount, budget: NutritionBudget) -> some View {
        if showRemaining && target == nil {
            Text("No calorie target").font(.title3.bold())
                .accessibilityIdentifier("overview.remaining.energy")
        } else {
            let value = showRemaining ? budget.formatted(unit: "") : energy.formatted()
            let unit = showRemaining && budget.isOver ? "kcal over" : "kcal"
            let number = Text(value).font(.system(.largeTitle, design: .rounded, weight: .bold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                .contentTransition(.numericText())
                .animation(budgetChange, value: value)
                .accessibilityLabel(value == "—" ? "No calorie data" : "\(value) \(unit)")
                .accessibilityIdentifier(showRemaining ? "overview.remaining.energy" : "overview.today.energy")
            let suffix = Group {
                if let target {
                    let prefix = showRemaining && budget.isOver ? "over" : "of"
                    Text("\(prefix) \(target.formatted(.number.locale(journalLocale))) kcal")
                        .font(.subheadline).foregroundStyle(theme.accent)
                        .accessibilityLabel("Calorie target")
                        .accessibilityValue("\(String(target)) kcal")
                        .accessibilityIdentifier("goal.target")
                } else {
                    Text(unit).font(.subheadline).accessibilityHidden(true)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 5) { number; suffix }.fixedSize()
                VStack(alignment: .leading, spacing: 2) { number; suffix }
            }
        }
    }

    private var dayStatusSelection: DayLogStatus {
        switch nutrition.status {
        case .recorded, .unresolved: return .recorded
        case .incomplete, .notLogged: return .incomplete
        case .fasting: return .fasting
        }
    }

    private var dayStatusTitle: String {
        switch nutrition.status {
        case .incomplete, .notLogged: return "Incomplete"
        case .fasting: return "Fasting"
        case .recorded, .unresolved: return "As usual"
        }
    }

    private func dayStatusMenu(labelled: Bool) -> some View {
        Menu {
            Picker("Day status", selection: Binding(get: { dayStatusSelection }, set: { status in
                guard status != dayStatusSelection else { return }
                switch status {
                case .recorded, .unresolved:
                    onSetStatus(nil)
                case .incomplete, .notLogged:
                    onSetStatus(nutrition.foods.isEmpty ? .notLogged : .incomplete)
                case .fasting:
                    if nutrition.foods.isEmpty { onSetStatus(.fasting) }
                    else { askFasting = true }
                }
            })) {
                Text("As usual").tag(DayLogStatus.recorded)
                Text("Incomplete").tag(DayLogStatus.incomplete)
                Text("Fasting").tag(DayLogStatus.fasting)
            }
            .labelsHidden()
        } label: {
            Group {
                if labelled {
                    HStack(spacing: 6) {
                        Text(dayStatusTitle).font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(theme.heroInk.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                    .fixedSize()
                } else {
                    Image(systemName: "ellipsis.circle").font(.system(size: 26))
                }
            }
            .foregroundStyle(theme.heroInk)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Day status")
        .accessibilityValue(dayStatusTitle)
        .accessibilityIdentifier("overview.dayStatus")
    }

    private func macro(_ metric: NutritionMetric) -> some View {
        let amount = nutrition.overviewAmount(metric.field, isToday: isToday)
        let grams = metric.targetField.flatMap { macroTargets?[keyPath: $0] }
        let consumed = amount.formatted(unit: metric.unit, fractionDigits: metric.fractionDigits, showUnit: grams == nil)
        let goal = grams.map { value in
            let text = metric.field == \.fiber ? PortionUnit.format(value) : PortionUnit.macroGrams(value)
            return " of \(text) g"
        } ?? ""
        let budget = NutritionBudget(intake: amount, target: grams)
        let remaining = grams == nil ? "No target" : budget.caption(unit: metric.unit, fractionDigits: metric.fractionDigits)
        let color = theme[keyPath: metric.color]
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(metric.name).font(.subheadline.weight(.medium))
            }
            Text(showRemaining ? remaining : consumed + goal)
                .font(.system(.body, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .fixedSize(horizontal: false, vertical: true)
            if let grams, grams > 0, let value = amount.value, !showRemaining || !amount.isPartial {
                let progress = min(1, max(0, value / grams))
                ProgressView(value: showRemaining ? 1 - progress : progress)
                    .tint(color).accessibilityHidden(true)
            }
        }
        .padding(9)
        .animation(budgetChange, value: amount)
        .animation(budgetChange, value: grams)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.macroFill(for: metric.color), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func weightButton(_ onLogWeight: @escaping () -> Void) -> some View {
        VStack {
            Button(action: onLogWeight) {
                Label("Log weight", systemImage: "scalemass")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, typeSize.isAccessibilitySize ? 8 : 0)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(theme.heroInk.opacity(0.12), in: actionShape)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Log today’s weight")
            .accessibilityIdentifier("overview.weight.log")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview.weight.reminder")
    }

    private var actionShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: typeSize.isAccessibilitySize ? 16 : 22)
    }

    private var statusLabel: some View {
        Text(statusCopy).font(.caption).foregroundStyle(theme.heroInk.opacity(0.8))
    }

    private var statusCopy: String {
        switch nutrition.status {
        case .fasting: return nutrition.foods.isEmpty ? "Fasting" : "Fasting · Entries saved, counted as zero"
        case .notLogged: return "Incomplete"
        case .unresolved: return "No entries"
        case .incomplete: return "Incomplete · Excluded from analysis"
        case .recorded: return ""
        }
    }
}

private struct WeekNutritionCard: View {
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
