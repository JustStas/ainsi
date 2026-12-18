import Charts
import SwiftUI

private let goalLocale = Locale(identifier: "en_GB")

private func goalDate(_ date: Date) -> String {
    date.formatted(.dateTime.day().month(.abbreviated).year().locale(goalLocale))
}

private func kgLabel(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)).locale(goalLocale)) + " kg"
}

/// Compare the requested trajectory with the same expenditure and energy limits
/// as ForecastSeries. Keep the date in calendar days across DST boundaries.
struct GoalTiming {
    let distance: Double
    let maximumRate: Double
    var dayRange: ClosedRange<Int>? {
        guard maximumRate >= WeightEquation.paceRange.lowerBound else { return nil }
        let first = max(1, Int(ceil(distance * 7 / maximumRate - 1e-9)))
        let last = Int(floor(distance * 7 / WeightEquation.paceRange.lowerBound + 1e-9))
        return last >= first ? first...last : nil
    }

    init?(start: Double?, goal: Double?, direction: CoachGoal, burn: Double?) {
        guard let start, let goal,
              WeightEquation.weekBounds(start: start, goal: goal, direction: direction) != nil else { return nil }
        distance = abs(goal - start)
        guard let burn else { maximumRate = WeightEquation.paceRange.upperBound; return }
        let endBurn = burn + (goal - start) * 22
        let available = direction == .lose ? endBurn - Double(Coach.energyRange.lowerBound)
                                           : Double(Coach.energyRange.upperBound) - endBurn
        maximumRate = min(WeightEquation.paceRange.upperBound, min(available, min(burn, endBurn) * 0.15) / 1100)
    }
}

struct ManualValues: Equatable {
    var calories = "", protein = "", fat = "", carbs = "", fibre = ""

    init(_ current: DailyTargets = DailyTargets()) {
        calories = current.calories.map(String.init) ?? ""
        protein = PortionUnit.format(current.macros?.protein)
        fat = PortionUnit.format(current.macros?.fat)
        carbs = PortionUnit.format(current.macros?.carbs)
        fibre = PortionUnit.format(current.macros?.fiber)
    }

    var targets: DailyTargets {
        let values = MacroTargets(protein: MacroTargets.parse(protein), fat: MacroTargets.parse(fat),
                                  carbs: MacroTargets.parse(carbs), fiber: MacroTargets.parse(fibre))
        return DailyTargets(calories: Int(calories), macros: values.isEmpty ? nil : values)
    }

    var valid: Bool {
        Coach.energyRange.contains(Int(calories) ?? 0) && [protein, fat, carbs, fibre].allSatisfy(MacroTargets.isValid)
    }

    var difference: Int? {
        guard valid, let values = targets.macros, let kcal = targets.calories else { return nil }
        let gap = Int(values.knownCalories.rounded()) - kcal
        if values.protein == nil || values.fat == nil || values.carbs == nil {
            return gap > 1 ? gap : nil
        }
        return gap
    }

    func fit(locks: Set<MacroLever>) -> MacroTargets? {
        guard difference != nil, let macros = targets.macros, let kcal = targets.calories else { return nil }
        let fitted = MacroPreset.fit(macros, preserving: macros, locked: locks.union([.protein]), calories: kcal)
        return fitted != macros ? fitted : nil
    }
}

private struct GoalDraft: Equatable {
    var manual = false
    var values = ManualValues()
    var direction = CoachGoal.maintain
    var start = "", target = "", anchor = "", baseline = ""
    var tolerance = 0.5
    var automatic = false
    var fixedDate = false
    var deadline = Date.now
    var pace = 0.2
    var weekday = 2
    var locks: Set<MacroLever> = []

    static func weight(_ text: String) -> Double? {
        guard let kg = MacroTargets.parse(text), Coach.weightRange.contains(kg) else { return nil }
        return (kg * 100).rounded() / 100
    }

    var holding: Bool { direction == .maintain }
    var startKg: Double? { Self.weight(start) }
    var targetKg: Double? { Self.weight(holding ? anchor : target) }
}

struct GoalSetup: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let today: String
    let startMaintaining: Bool

    private enum Field: String { case start, weight, baseline, calories, protein, fat, carbs, fibre }
    @FocusState private var focus: Field?
    @State private var proposal: WeeklyProposal?
    @State private var settings = CoachSettings()
    @State private var regularTargets: DailyTargets?
    @State private var draft = GoalDraft()
    @State private var initial: GoalDraft?
    @State private var preview = false
    @State private var previewTargets = DailyTargets()
    @State private var previewSource: GoalDraft?
    @State private var originalTargets = DailyTargets()
    @State private var originalLocks: Set<MacroLever> = []
    @State private var editingPreview = false
    @State private var advanced = false
    @State private var advancedSaved = false
    @State private var estimating = false
    @State private var discard = false
    @State private var saving = false
    @State private var saveError: String?

    private var edited: Bool {
        initial.map { $0 != draft } == true || previewTargets != originalTargets
    }
    private var startDay: Date { Day.date(today) }
    private var holding: Bool { draft.holding }
    private var burn: Double? { proposal?.coach.forecastMaintenance(baseline: Int(draft.baseline)) }
    private var timing: GoalTiming? {
        GoalTiming(start: draft.startKg, goal: draft.targetKg, direction: draft.direction, burn: burn)
    }
    private var days: Int {
        if draft.fixedDate {
            return Day.calendar.dateComponents([.day], from: startDay, to: draft.deadline).day ?? 0
        }
        return GoalTimeline(weight: draft.startKg, goal: draft.targetKg, direction: draft.direction, pace: draft.pace)?.days ?? 0
    }
    private func day(_ offset: Int) -> Date {
        Day.calendar.date(byAdding: .day, value: offset, to: startDay) ?? startDay
    }
    private var rate: Double? {
        if holding { return 0 }
        if !draft.fixedDate { return draft.pace }
        return WeightEquation.pace(start: draft.startKg, goal: draft.targetKg,
                                   weeks: Double(days) / 7, direction: draft.direction)
    }
    private var calculated: Int? {
        guard let burn, let rate else { return nil }
        return IntakePace.calories(maintenance: burn, rate: rate, direction: draft.direction)
    }
    private var ready: Bool {
        if draft.manual { return draft.values.valid && abs(draft.values.difference ?? 0) <= 1 }
        guard draft.targetKg != nil, calculated != nil else { return false }
        if holding { return true }
        guard let timing, let rate, rate <= timing.maximumRate + 1e-10 else { return false }
        return !draft.fixedDate || timing.dayRange?.contains(days) == true
    }

    private var configuration: CoachSettings {
        var value = settings
        value.manualTargets = draft.manual
        value.reviewWeekday = draft.weekday
        value.lockedMacros = draft.locks
        value.goal = draft.manual ? .maintain : draft.direction
        value.automatic = !draft.manual && holding && draft.automatic
        value.maintenanceWeight = !draft.manual && holding ? draft.targetKg : nil
        value.goalWeight = value.goal == .maintain ? nil : draft.targetKg
        value.targetDate = value.goal != .maintain && draft.fixedDate ? Day.key(draft.deadline) : nil
        value.planningWeight = nil
        if !draft.manual {
            value.baseline = Int(draft.baseline)
            if holding { value.tolerance = (draft.tolerance * 10).rounded() / 10 }
            else {
                value.rate = rate ?? draft.pace
                if let kg = draft.startKg, kg != proposal?.referenceKg {
                    value.planningWeight = PlanningWeight(day: today, kg: kg, reference: proposal?.referenceKg)
                }
            }
        }
        return value
    }

    private var proposedTargets: DailyTargets {
        if draft.manual { return draft.values.targets }
        guard let kcal = calculated, let proposal else { return DailyTargets() }
        let current = regularTargets ?? proposal.current
        let config = configuration
        if !startMaintaining, settings.manualTargets != true, current.calories != nil,
           (draft.fixedDate || holding || (settings.planningWeight == config.planningWeight)),
           config.goal == settings.goal, config.goalWeight == settings.goalWeight,
           config.maintenanceWeight == settings.maintenanceWeight, config.baseline == settings.baseline,
           config.targetDate == settings.targetDate, config.rate == settings.rate {
            // Changing a reminder or the range alone should not reset a custom split.
            return current
        }
        var result = current
        result.calories = kcal
        var macros = current.macros ?? MacroTargets()
        if !draft.locks.contains(.protein), let basis = current.proteinBasis,
           let updated = proposal.proteinBasis(rate: basis.rate) {
            result.proteinBasis = updated
            macros.protein = updated.grams
        }
        let preserved = macros.protein == nil ? draft.locks : draft.locks.union([.protein])
        let fitted = macros.adjustedForCalories(kcal, kg: proposal.referenceKg, preset: nil, locked: preserved)
        result.macros = fitted?.targets.macros ?? macros
        if let basis = fitted?.targets.proteinBasis { result.proteinBasis = basis }
        if result.proteinBasis?.grams != result.macros?.protein { result.proteinBasis = nil }
        if current.macros == nil { result.macros?.fiber = NutrientGuide.dailyFibreGrams }
        return result
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                method
                if regularTargets != nil { note("You’re editing your regular targets. Starting this plan ends the temporary adjustment.") }
                if draft.manual { manualCard }
                else {
                    weightCard
                    if proposal?.coach.supportedExpenditure == nil { maintenanceCard }
                    if holding { rangeCard } else { timingCard }
                    TargetGuidance()
                }
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(theme.bg)
        .foregroundStyle(theme.ink)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Set a goal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { if edited { discard = true } else { dismiss() } }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Advanced") { focus = nil; advanced = true }
                    .accessibilityHint("Edit saved targets directly")
                    .accessibilityIdentifier("goal.advanced")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if focus != nil { keyboardBar.background { QuantityEditingArea() } }
            else {
                footer("Preview plan", note: policy, id: "goal.preview", enabled: ready) {
                    if draft != previewSource {
                        originalTargets = proposedTargets
                        originalLocks = draft.locks
                        previewTargets = originalTargets
                        previewSource = draft
                    }
                    preview = true
                }
            }
        }
        .modifier(ReviewDismissalProtection(needsConfirmation: edited && !saving))
        .alert("Discard changes?", isPresented: $discard) {
            Button("Keep editing", role: .cancel) {}
            Button("Discard changes", role: .destructive) { dismiss() }
        }
        .onAppear { if proposal == nil { load() } }
        .navigationDestination(isPresented: $preview) { plan }
        .accessibilityHidden(advanced)
        .sheet(isPresented: $advanced, onDismiss: { if advancedSaved { dismiss() } }) {
            NavigationStack {
                AdvancedTargets(today: today, intent: .goal, onSaved: { advancedSaved = true })
            }.tint(theme.accent)
        }
        .sheet(isPresented: $estimating) {
            MaintenanceCalculator(weight: draft.startKg ?? draft.targetKg) { estimate, kg in
                draft.baseline = String(estimate)
                if draft.startKg == nil { draft.start = PortionUnit.format(kg) }
                if draft.anchor.isEmpty { draft.anchor = PortionUnit.format(kg) }
            }
        }
    }

    private var method: some View {
        Picker("Method", selection: $draft.manual) {
            Text("Help me calculate").tag(false)
            Text("Enter manually").tag(true)
        }.pickerStyle(.segmented).accessibilityIdentifier("goal.mode")
            .onChange(of: draft.manual) { _, _ in focus = nil }
    }

    private var weightCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Weight goal").font(.title3.bold())
                Spacer(minLength: 4)
                if holding { Text("Steady").foregroundStyle(theme.positive).font(.subheadline.bold()) }
                else if let timing {
                    Text((draft.direction == .lose ? "−" : "+") + kgLabel(timing.distance))
                        .foregroundStyle(theme.positive).font(.subheadline.bold())
                }
            }
            Picker("Weight goal", selection: $draft.direction) {
                ForEach(CoachGoal.allCases, id: \.self) { Text($0.name).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("goal.direction")
                .onChange(of: draft.direction) { _, _ in focus = nil }
            if let reference = proposal?.referenceKg {
                metric("7-day average", kgLabel(reference))
            } else if !holding {
                entry("Starting weight", text: $draft.start, field: .start, unit: "kg")
                note("This weight is for planning only. It won’t add a weigh-in.")
            }
            Divider()
            let text = holding ? $draft.anchor : $draft.target
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(holding ? "Maintain around" : "Goal weight").foregroundStyle(theme.muted).font(.subheadline)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        TextField("Set", text: text)
                            .keyboardType(.decimalPad).focused($focus, equals: .weight)
                            .accessibilityLabel(holding ? "Maintenance weight" : "Goal weight")
                            .accessibilityIdentifier("setup.weight")
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .frame(width: max(46, min(132, CGFloat(text.wrappedValue.count) * 21 + 8)))
                            .minimumScaleFactor(0.65)
                        Text("kg").font(.headline).foregroundStyle(theme.muted)
                    }.monospacedDigit()
                }
                Spacer(minLength: 0)
                Stepper("Weight in kilograms", value: Binding(get: {
                    draft.targetKg ?? draft.startKg ?? Coach.weightRange.lowerBound
                }, set: { value in
                    focus = nil
                    text.wrappedValue = PortionUnit.format((value * 100).rounded() / 100)
                }), in: Coach.weightRange, step: 0.1).labelsHidden()
                    .accessibilityValue(draft.targetKg.map(kgLabel) ?? "Not set")
            }
            if draft.targetKg == nil || !holding && draft.startKg == nil {
                note("Enter a weight between 35 and 350 kg.")
            } else if !holding && timing == nil {
                note(draft.direction == .lose ? "Choose a goal below your starting weight." : "Choose a goal above your starting weight.")
            }
        }.panel()
    }

    private var maintenanceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            entry("Estimated burn", text: $draft.baseline, field: .baseline, unit: "kcal/day")
            Button { focus = nil; estimating = true } label: {
                Label("Estimate maintenance", systemImage: "function")
            }.font(.subheadline.weight(.medium)).accessibilityIdentifier("setup.estimate")
            if burn == nil { note("Enter 1,500–5,000 kcal/day or use the calculator until there’s enough diary history.") }
        }.panel()
    }

    private var rangeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper(value: $draft.tolerance, in: 0.1...2, step: 0.1) {
                Text("Range ±" + kgLabel(draft.tolerance)).font(.headline).monospacedDigit()
            }.accessibilityIdentifier("goal.tolerance")
            if let anchor = draft.targetKg {
                graph
                metric("Maintain between", kgLabel(anchor - draft.tolerance) + " – " + kgLabel(anchor + draft.tolerance))
            }
            if let burn = proposal?.coach.supportedExpenditure {
                metric("Estimated burn", kcalLabel(Int(burn.rounded())))
            }
            Divider()
            Toggle("Adjust targets automatically", isOn: $draft.automatic)
                .accessibilityIdentifier("goal.automatic")
            note(draft.automatic
                 ? "Inside your range, weekly reviews can update calories and unlocked macros as your estimated burn changes."
                 : "Review changes to calories and macros before they apply.")
        }.panel()
    }

    private var timingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Plan priority", selection: Binding(get: { draft.fixedDate }, set: { fixed in
                if fixed, settings.targetDate == nil, days > 0 { draft.deadline = day(days) }
                if !fixed, let rate { draft.pace = rate }
                draft.fixedDate = fixed
            })) {
                Text("By date").tag(true)
                Text("By pace").tag(false)
            }.pickerStyle(.segmented).accessibilityIdentifier("goal.timing")
            if draft.fixedDate {
                DatePicker("Goal date", selection: $draft.deadline, in: day(1)..., displayedComponents: .date)
                    .accessibilityIdentifier("goal.deadline")
            } else {
                Stepper(value: $draft.pace, in: WeightEquation.paceRange, step: 0.025) {
                    Text("\(Int((draft.pace * 1000).rounded())) g/week").font(.title2.bold()).monospacedDigit()
                }.accessibilityIdentifier("goal.pace")
            }
            if let timing {
                if ready {
                    graph
                    Divider()
                    if draft.fixedDate, let rate {
                        metric("Pace for this date", "\(Int((rate * 1000).rounded())) g/week")
                    } else {
                        metric("Estimated date", goalDate(day(days)))
                    }
                } else if burn != nil {
                    timingWarning(timing)
                }
            }
        }.panel()
    }

    @ViewBuilder private func timingWarning(_ timing: GoalTiming) -> some View {
        if draft.fixedDate, let range = timing.dayRange {
            let alternative = min(range.upperBound, max(range.lowerBound, days))
            note("This date requires a pace outside the supported range.")
            Button("Use " + goalDate(day(alternative))) { draft.deadline = day(alternative) }
                .accessibilityIdentifier("goal.useDate")
        } else if !draft.fixedDate && timing.maximumRate >= WeightEquation.paceRange.lowerBound {
            let grams = Int((timing.maximumRate * 1000).rounded(.down))
            note("A faster pace would exceed the plan’s calorie limits.")
            Button("Use \(grams) g/week") { draft.pace = Double(grams) / 1000 }
                .accessibilityIdentifier("goal.usePace")
        } else {
            note("This goal falls outside the supported range. Try a closer weight, choose a different pace or enter targets manually.")
        }
    }

    private var manualCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Daily targets").font(.title3.bold())
            entry("Calories", text: $draft.values.calories, field: .calories, unit: "kcal")
            Divider()
            entry("Protein", text: $draft.values.protein, field: .protein, color: theme.protein)
            entry("Fat", text: $draft.values.fat, field: .fat, color: theme.fat)
            entry("Carbs", text: $draft.values.carbs, field: .carbs, color: theme.carbs)
            entry("Fibre", text: $draft.values.fibre, field: .fibre, color: theme.fibre)
            Divider()
            if !draft.values.valid {
                note("Enter 1,500–5,000 kcal and 0–1,000 g per nutrient. Leave a nutrient blank to skip its target.")
            } else if let difference = draft.values.difference {
                if abs(difference) <= 1 {
                    note("Your macros match the calorie target.")
                } else {
                    note("\(abs(difference)) kcal " + (difference > 0 ? "over" : "short of") + " your calorie target.")
                    if let fit = draft.values.fit(locks: draft.locks) {
                        Button("Fit fat and carbs to calories") {
                            focus = nil
                            draft.values.fat = PortionUnit.format(fit.fat)
                            draft.values.carbs = PortionUnit.format(fit.carbs)
                        }.accessibilityIdentifier("goal.fit")
                        TargetGuidance()
                    } else {
                        note("Check your protein and locked macros.")
                    }
                }
            } else {
                note("Add protein, fat and carbs to compare their energy with your calorie target.")
            }
        }.panel()
    }

    private func entry(_ title: String, text: Binding<String>, field: Field,
                       unit: String = "g", color: Color? = nil) -> some View {
        HStack(spacing: 8) {
            if let color { Circle().fill(color).frame(width: 9, height: 9) }
            Text(title)
            Spacer(minLength: 0)
            TextField("Set", text: text)
                .keyboardType(field == .calories || field == .baseline ? .numberPad : .decimalPad)
                .multilineTextAlignment(.trailing).focused($focus, equals: field)
                .font(.headline.monospacedDigit()).foregroundStyle(theme.accent)
                .frame(width: 80, height: 44)
                .accessibilityLabel(title + ", " + unit)
                .accessibilityIdentifier("setup." + (field == .start ? "startingWeight" : field.rawValue))
            Text(unit).font(.subheadline).foregroundStyle(theme.muted)
        }
    }

    private var keyboardBar: some View {
        HStack {
            Button {
                switch focus {
                case .weight: if holding { draft.anchor = "" } else { draft.target = "" }
                case .start: draft.start = ""
                case .baseline: draft.baseline = ""
                case .calories: draft.values.calories = ""
                case .protein: draft.values.protein = ""
                case .fat: draft.values.fat = ""
                case .carbs: draft.values.carbs = ""
                case .fibre: draft.values.fibre = ""
                case nil: break
                }
            } label: {
                Label("Clear", systemImage: "delete.left").labelStyle(.iconOnly).frame(width: 44, height: 44)
            }.accessibilityIdentifier("goal.clear")
            Spacer()
            Button("Done") { focus = nil }.font(.headline).accessibilityIdentifier("goal.keyboard.done")
        }.padding(.horizontal, 16).background(.regularMaterial)
    }

    private var policy: String {
        if draft.manual { return "Weekly reviews will keep your manual targets." }
        if holding { return "We’ll flag a sustained change in your 7-day average outside this range." }
        return draft.fixedDate ? "We’ll adjust the pace to keep your date." : "Your estimated date will move with your progress."
    }

    private var balancedPreview: Bool {
        guard let delta = ManualValues(previewTargets).difference else { return true }
        return abs(delta) <= 1
    }

    private var plan: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Starts " + goalDate(startDay)).font(.subheadline).foregroundStyle(theme.muted)
                if regularTargets != nil {
                    Label("Starting this plan ends the temporary adjustment.", systemImage: "clock")
                        .font(.subheadline).foregroundStyle(theme.muted)
                }
                dailyCard
                if draft.manual {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Manual targets", systemImage: "lock").font(.headline)
                        note("Your targets stay fixed until you edit them. You can still review your progress every week.")
                    }.panel()
                } else if let kg = draft.targetKg {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(holding ? "Maintain " + kgLabel(kg) + " ± " + kgLabel(draft.tolerance)
                             : kgLabel(kg) + (draft.fixedDate ? " by " : " around ") + goalDate(day(days))).font(.title3.bold())
                        graph
                        if !holding, let rate {
                            let sign = draft.direction == .lose ? "−" : "+"
                            metric("Weekly pace", sign + "\(Int((rate * 1000).rounded())) g")
                        } else {
                            metric("Automatic adjustments", draft.automatic ? "On" : "Off")
                        }
                        if previewTargets.calories != calculated {
                            note("With custom calories your actual weight change may differ from this plan.")
                        }
                    }.panel()
                }
                weeklyCard
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(theme.bg)
        .foregroundStyle(theme.ink)
        .navigationTitle("Your plan")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer("Start plan", note: nextReview, id: "goal.start", enabled: !saving && previewTargets.isValid && balancedPreview) { save() }
        }
        .sheet(isPresented: $editingPreview) {
            NavigationStack {
                AdvancedTargets(today: today, intent: .goal, preview: previewTargets, previewLocks: draft.locks,
                                onPreview: { value, locks in
                    previewTargets = value
                    draft.locks = locks
                    previewSource = draft
                })
            }.tint(theme.accent)
        }
        .alert("Couldn’t save your plan", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(saveError ?? "") }
    }

    private var dailyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Daily target", systemImage: "scope").font(.title3.bold())
                Spacer(minLength: 4)
                Button("Edit") { editingPreview = true }
                    .ainsiActionStyle().accessibilityIdentifier("goal.customise")
            }
            if let kcal = previewTargets.calories {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(kcal, format: .number.locale(goalLocale))
                        .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                    Text("kcal/day").font(.headline).foregroundStyle(theme.muted)
                }.accessibilityElement(children: .combine).accessibilityIdentifier("goal.daily")
            }
            let macros = previewTargets.macros
            let count = typeSize >= .xLarge ? 2 : 4
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: count), spacing: 6) {
                tile("Protein", macros?.protein, theme.protein)
                tile("Fat", macros?.fat, theme.fat)
                tile("Carbs", macros?.carbs, theme.carbs)
                tile("Fibre", macros?.fiber, theme.fibre)
            }
            if !draft.manual { TargetGuidance() }
            if let burn, let energy = previewTargets.calories {
                Divider()
                metric("Estimated burn", kcalLabel(Int(burn.rounded())))
                let delta = energy - Int(burn.rounded())
                metric(delta == 0 ? "Energy balance" : delta > 0 ? "Daily surplus" : "Daily deficit", "\(abs(delta)) kcal")
            }
            if let delta = ManualValues(previewTargets).difference, abs(delta) > 1 {
                note("Macros add up to " + (delta > 0 ? "\(delta) kcal above" : "\(abs(delta)) kcal below") + " your daily target. Edit the split or unlock a macro.")
            }
            if previewTargets != originalTargets || draft.locks != originalLocks {
                Button(draft.manual ? "Use manual targets" : "Use calculated targets") {
                    draft.locks = originalLocks
                    previewTargets = originalTargets
                    previewSource = draft
                }.font(.subheadline.weight(.semibold)).accessibilityIdentifier("goal.reset")
            }
        }.panel()
    }

    private var weeklyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardPair(alignment: .center) {
                Label("Weekly review", systemImage: "calendar").font(.headline)
            } trailing: {
                Picker("Review day", selection: $draft.weekday) {
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { index in
                        Text(["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][index - 1]).tag(index)
                    }
                }.pickerStyle(.menu).labelsHidden().accessibilityIdentifier("goal.reviewDay")
            }
            DisclosureGroup("How reviews work") {
                VStack(alignment: .leading, spacing: 8) {
                    note("Reviews cover the previous seven complete days. Estimated burn uses up to four weeks of food logs and weigh-ins.")
                    note(policy)
                    if !draft.manual {
                        note("We skip adjustments under 50 kcal/day.")
                        if holding { note("We check the average after at least three weigh-ins in seven days. Three separate weigh-in days outside the range on the same side trigger a review.") }
                    }
                }.padding(.top, 8)
            }.font(.subheadline)
        }.panel()
    }

    private var nextReview: String {
        let config = configuration
        let unchanged = settings.reviewWeekday == draft.weekday && config.goal == settings.goal &&
            config.goalWeight == settings.goalWeight && config.maintenanceWeight == settings.maintenanceWeight &&
            config.tolerance == settings.tolerance && config.targetDate == settings.targetDate &&
            config.manualTargets == settings.manualTargets
        let startsAutomatic = config.automatic == true && settings.automatic != true
        let scheduled = unchanged && !startsAutomatic ? store.weeklyPlan?.nextReviewDay : nil
        let date = scheduled ?? WeeklyPlan.nextReviewDay(after: today, weekday: draft.weekday)
        if date <= today { return "Your weekly review is due." }
        return "Next review on " + Day.date(date).formatted(.dateTime.weekday(.wide).day().month(.abbreviated).locale(goalLocale))
    }

    private func tile(_ title: String, _ value: Double?, _ color: Color) -> some View {
        VStack(spacing: 5) {
            Text(title).font(.caption.weight(.medium))
            Text(value.map { PortionUnit.macroGrams($0) + " g" } ?? "—")
                .font(.system(.subheadline, design: .rounded, weight: .bold)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(color)
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).fontWeight(.semibold).foregroundStyle(theme.ink).monospacedDigit()
        } label: { Text(title).foregroundStyle(theme.muted) }.font(.subheadline)
    }

    private func note(_ value: String) -> some View {
        Text(value).font(.footnote).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func kcalLabel(_ value: Int) -> String {
        value.formatted(.number.locale(goalLocale)) + " kcal/day"
    }

    private func footer(_ title: String, note: String, id: String, enabled: Bool,
                        action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Button(action: action) {
                Text(title).font(.headline).frame(maxWidth: .infinity)
            }.controlSize(.large).modifier(ProminentAction(palette: .positive))
                .disabled(!enabled).accessibilityIdentifier(id)
            Text(note).font(.footnote).foregroundStyle(theme.muted).multilineTextAlignment(.center)
        }.padding(.horizontal, 16).padding(.vertical, 10).background(.regularMaterial)
    }

    private var graph: some View {
        VStack(spacing: 6) {
            GoalPlot(points: proposal?.coach.points ?? [], start: draft.startKg,
                     target: draft.targetKg, days: holding ? 28 : days,
                     tolerance: holding ? draft.tolerance : nil)
            HStack {
                if let start = draft.startKg {
                    Text("Today · " + kgLabel(start)).foregroundStyle(theme.muted)
                }
                Spacer(minLength: 4)
                if let target = draft.targetKg {
                    let label = holding ? "Goal" : day(days).formatted(.dateTime.day().month(.abbreviated).locale(goalLocale))
                    Text(label + " · " + kgLabel(target)).foregroundStyle(theme.positive)
                }
            }.font(.caption.weight(.medium)).monospacedDigit()
        }
    }

    private func load() {
        let value = store.weeklyProposal(today: today)
        let config = store.settings
        var fields = GoalDraft()
        fields.manual = !startMaintaining && config.manualTargets == true && value.current.calories != nil
        regularTargets = store.weeklyPlan?.temporaryReturn?.original
        fields.values = ManualValues(regularTargets ?? value.current)
        fields.direction = startMaintaining ? .maintain : config.goal
        fields.start = PortionUnit.format(value.referenceKg ?? config.planningWeight?.value(on: today, reference: nil))
        fields.anchor = PortionUnit.format(startMaintaining ? value.referenceKg : config.maintenanceWeight ?? value.referenceKg)
        fields.target = PortionUnit.format(config.goalWeight)
        fields.automatic = !startMaintaining && config.automatic == true
        fields.tolerance = config.tolerance ?? 0.5
        fields.pace = config.rate
        fields.fixedDate = config.targetDate != nil
        let defaultDays = GoalTimeline(weight: fields.startKg, goal: fields.targetKg, direction: fields.direction, pace: fields.pace)?.days ?? 56
        fields.deadline = config.targetDate.map(Day.date) ?? day(defaultDays)
        fields.weekday = config.reviewWeekday ?? WeeklyPlan.weekday(on: today)
        fields.baseline = config.baseline.map(String.init) ?? ""
        fields.locks = config.lockedMacros ?? []
        proposal = value
        settings = config
        draft = fields
        initial = fields
    }

    private func save() {
        guard !saving else { return }
        guard Day.key(.now) == today else {
            saveError = "The date has changed. Reopen your goal to start the plan today."
            return
        }
        guard settings == store.settings, proposal == store.weeklyProposal(today: today),
              regularTargets == store.weeklyPlan?.temporaryReturn?.original else {
            saveError = "Your diary changed. Reopen your goal to check the updated targets."
            return
        }
        saving = true
        if store.finishWeeklyReview(.apply, targets: previewTargets, today: today,
                                    configuration: configuration, recordReview: false) {
            dismiss()
        } else {
            saving = false
            saveError = store.error ?? "Check your targets and try again."
        }
    }
}

private struct GoalPlot: View {
    @Environment(\.ainsiTheme) private var theme
    let points: [WeightPoint]
    let start: Double?
    let target: Double?
    let days: Int
    let tolerance: Double?

    var body: some View {
        if let target {
            let from = start ?? target
            let history = points.filter { $0.offset >= -14 }
            let low = min(history.map(\.kg).min() ?? from, from, target - (tolerance ?? 0))
            let high = max(history.map(\.kg).max() ?? from, from, target + (tolerance ?? 0))
            let padding = max(0.2, (high - low) * 0.18)
            Chart {
                if let tolerance {
                    RectangleMark(yStart: .value("Lower", target - tolerance), yEnd: .value("Upper", target + tolerance))
                        .foregroundStyle(theme.positive.opacity(0.15))
                }
                RuleMark(x: .value("Today", 0)).foregroundStyle(theme.muted.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
                RuleMark(y: .value("Goal", target)).foregroundStyle(theme.positive.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                ForEach(history) { point in
                    PointMark(x: .value("Day", point.offset), y: .value("Weigh-in", point.kg))
                        .foregroundStyle(theme.muted.opacity(0.8)).symbolSize(18)
                    LineMark(x: .value("Day", point.offset), y: .value("Weight", point.kg), series: .value("Series", "History"))
                        .foregroundStyle(theme.muted.opacity(0.65)).lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                if tolerance == nil {
                    ForEach([0, days], id: \.self) { offset in
                        let weight = offset == 0 ? from : target
                        AreaMark(x: .value("Day", offset), yStart: .value("Base", low - padding), yEnd: .value("Plan", weight))
                            .foregroundStyle(LinearGradient(colors: [theme.positive.opacity(0.2), .clear],
                                                            startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("Day", offset), y: .value("Plan", weight), series: .value("Series", "Plan"))
                            .foregroundStyle(theme.positive).lineStyle(StrokeStyle(lineWidth: 2.5))
                    }
                    PointMark(x: .value("Day", days), y: .value("Goal", target))
                        .foregroundStyle(theme.positive).symbolSize(65)
                }
                if let start {
                    PointMark(x: .value("Day", 0), y: .value("Start", start))
                        .foregroundStyle(theme.accent).symbolSize(65)
                }
            }
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .chartXScale(domain: (history.first?.offset ?? 0)...max(1, days), range: .plotDimension(startPadding: 7, endPadding: 7))
            .chartYScale(domain: (low - padding)...(high + padding))
            .frame(height: 112)
            .accessibilityLabel("Weight plan")
            .accessibilityIdentifier("goal.plot")
        }
    }
}
