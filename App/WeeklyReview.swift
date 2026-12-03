import SwiftUI

private let weeklyLocale = Locale(identifier: "en_GB")

private func reviewDate(_ day: String) -> String {
    Day.date(day).formatted(.dateTime.day().month(.abbreviated).locale(weeklyLocale))
}

private func reviewDecision(_ decision: WeeklyReviewDecision) -> String {
    switch decision {
    case .apply: return "Targets applied"
    case .keep: return "Targets kept"
    }
}

struct ReviewReminder: View {
    let today: String
    @State private var reviewing = false

    var body: some View {
        HStack {
            Label("Weekly review due", systemImage: "calendar.badge.clock")
                .font(.subheadline.weight(.medium))
            Spacer(minLength: 4)
            Button("Review") { reviewing = true }
                .ritmActionStyle(prominent: true)
                .accessibilityIdentifier("weekly.open")
        }
        .panel()
        .sheet(isPresented: $reviewing) {
            NavigationStack { WeeklyReview(today: today) }
                .tint(Theme.accent)
                .environment(\.locale, weeklyLocale)
        }
    }
}

struct ProgrammeCard: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editing = false
    let today: String

    var body: some View {
        let settings = store.settings
        let summary = GoalSummary(proposal: store.weeklyProposal(today: today), settings: settings, today: today)
        let row = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("My goal", systemImage: "scope").font(.headline)
                Spacer()
                Button("Edit") { editing = true }
                    .font(.subheadline.weight(.semibold))
                    .ritmActionStyle()
                    .accessibilityIdentifier("goal.edit")
            }
            if let calories = summary.calories {
                row {
                    Text("\(calories.formatted(.number.locale(weeklyLocale))) kcal/day")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .accessibilityIdentifier("goal.summary.calories")
                    if let delta = summary.balance {
                        if typeSize < .xxLarge { Spacer(minLength: 0) }
                        Text(delta == 0 ? "Maintenance" : "\(abs(delta)) kcal " + (delta < 0 ? "deficit" : "surplus"))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                            .accessibilityIdentifier("goal.summary.balance")
                    }
                }
            } else {
                Text("Set a daily calorie target").font(.subheadline).foregroundStyle(Theme.muted)
            }
            if settings.goal != .maintain, let goal = settings.goalWeight {
                row {
                    Text((summary.reached ? "Reached " : "Reach ") + PortionUnit.format(goal) + " kg")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("goal.summary.weight")
                    if let day = summary.goalDay {
                        if typeSize < .xxLarge { Spacer(minLength: 0) }
                        Text("Plan · " + Day.date(day).formatted(.dateTime.day().month(.abbreviated).year().locale(weeklyLocale)))
                            .font(.subheadline).foregroundStyle(Theme.muted)
                            .accessibilityIdentifier("goal.summary.date")
                    }
                }
            } else if settings.goal != .maintain || summary.balance != 0 {
                Text(settings.goal == .maintain ? "Maintain weight" : settings.goal == .lose ? "Lose weight" : "Gain weight")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
        .panel()
        .sheet(isPresented: $editing) {
            NavigationStack { WeeklyReview(today: today, editingGoal: true) }
                .tint(Theme.accent)
                .environment(\.locale, weeklyLocale)
        }
    }
}

/// Convert only the derived field so toggling units cannot round the last
/// explicit input, even when the current weight changes.
struct ProteinTargetInput {
    private(set) var perKg: Bool
    private var enteredRate: Bool
    private var grams: String
    private var rate: String

    init(grams: Double? = nil, rate: Double? = nil) {
        func exactText(_ value: Double?) -> String {
            value.map { $0.rounded() == $0 ? PortionUnit.format($0) : String($0) } ?? ""
        }
        self.grams = exactText(grams)
        self.rate = exactText(rate)
        perKg = rate != nil
        enteredRate = perKg
    }

    var value: String {
        get { perKg ? rate : grams }
        set {
            guard newValue != value else { return }
            enteredRate = perKg
            if perKg { rate = newValue } else { grams = newValue }
        }
    }

    mutating func select(perKg: Bool, weight: Double?) {
        guard perKg != self.perKg else { return }
        self.perKg = perKg
        guard let weight, Coach.weightRange.contains(weight) else { return }
        if perKg && !enteredRate {
            guard let g = MacroTargets.parse(grams), g > 0 else { rate = ""; return }
            // A confirmed rate produces grams to the nearest 0.1 g.
            let daily = (g * 10).rounded() / 10
            rate = PortionUnit.format((daily / weight * 10_000).rounded() / 10_000)
        } else if !perKg, enteredRate, let r = MacroTargets.parse(rate) {
            let basis = ProteinBasis(rate: r, usedKg: weight)
            if basis.isValid { grams = PortionUnit.format(basis.grams) }
        }
    }
}

struct WeeklyReview: View {
    @EnvironmentObject private var store: Diary
    @Environment(\.dismiss) private var dismiss
    @State private var proposal: WeeklyProposal?
    @State private var calories = ""
    @State private var protein = ProteinTargetInput()
    @State private var fat = ""
    @State private var carbs = ""
    @State private var fiber = ""
    @State private var saveError: String?
    @FocusState private var editingField: Field?
    let today: String

    private enum Field: String, CaseIterable {
        case start, pace, weeks, weight, baseline, calories, protein, fat, carbs, fiber

        var isEquation: Bool { [.start, .pace, .weeks, .weight].contains(self) }

        var lever: MacroLever? {
            switch self {
            case .protein: .protein
            case .fat: .fat
            case .carbs: .carbs
            default: nil
            }
        }
    }

    private var calorieInput: String { calories.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validCalories: Bool {
        calorieInput.isEmpty || Coach.energyRange.contains(Int(calorieInput) ?? 0)
    }
    private var perKg: Bool { protein.perKg }
    @State private var savedBasis: ProteinBasis?
    private var proteinBasis: ProteinBasis? {
        // Display units and the saved weight-relative calculation are independent.
        guard perKg else { return savedBasis }
        guard let rate = MacroTargets.parse(protein.value) else { return nil }
        if let savedBasis, savedBasis.rate == rate { return savedBasis }
        return proposal?.proteinBasis(rate: rate)
    }
    private var validGramInputs: Bool {
        (perKg || MacroTargets.isValid(protein.value)) && [fat, carbs, fiber].allSatisfy(MacroTargets.isValid)
    }
    private var validMacros: Bool { validGramInputs && (!perKg || proteinBasis != nil) }
    private var editedTargets: DailyTargets {
        let macros = MacroTargets(protein: perKg ? proteinBasis?.grams : MacroTargets.parse(protein.value), fat: MacroTargets.parse(fat),
                                  carbs: MacroTargets.parse(carbs), fiber: MacroTargets.parse(fiber))
        return DailyTargets(calories: Int(calorieInput), macros: macros.isEmpty ? nil : macros, proteinBasis: proteinBasis)
    }

    var editingGoal = false
    @State private var direction: CoachGoal = .maintain
    @State private var pace = 0.2
    @State private var weight = ""
    @State private var startText = ""
    @State private var rateDraft: String?
    @State private var weeksDraft: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var baseline = ""
    @State private var weekday = 2
    @State private var showGoal = false
    @State private var showEvidence = false
    @State private var selected: MacroPreset?
    @State private var locked: Set<MacroLever> = []

    private func isLocked(_ field: Field) -> Bool {
        field.lever.map(locked.contains) ?? false
    }

    private var nextField: Field? {
        guard let editingField else { return nil }
        return Field.allCases.drop(while: { $0 != editingField }).dropFirst().first {
            !isLocked($0) && ($0 != .baseline || (showGoal && proposal?.coach.expenditure == nil)) &&
                ($0 != .weeks || bounds != nil)
        }
    }
    @State private var customEnergy = false
    @State private var initialSettings: CoachSettings?
    @State private var lastConfiguration: CoachSettings?
    @State private var startingTargets: DailyTargets?
    private var prefix: String { editingGoal ? "goal" : "weekly" }
    private var targetWeight: Double? {
        guard direction != .maintain, let n = Double(weight.replacingOccurrences(of: ",", with: ".")),
              Coach.weightRange.contains(n) else { return nil }
        return (n * 100).rounded() / 100
    }
    private var planningWeight: PlanningWeight? {
        guard direction != .maintain, let startKg, startKg != proposal?.referenceKg else { return nil }
        return PlanningWeight(day: today, kg: startKg, reference: proposal?.referenceKg)
    }
    private var configuration: CoachSettings {
        CoachSettings(goal: direction, rate: pace, baseline: Int(baseline), goalWeight: targetWeight,
                      macroTargets: store.settings.macroTargets, reviewWeekday: weekday,
                      planningWeight: planningWeight ?? (store.settings.planningWeight?.day == today ? nil : store.settings.planningWeight))
    }
    private var validSettings: Bool {
        (baseline.isEmpty || Coach.energyRange.contains(Int(baseline) ?? 0)) &&
        (direction == .maintain || equationError == nil)
    }
    private var maintenance: Double? {
        if let value = proposal?.coach.expenditure {
            return (1500...5000).contains(value) ? value : nil
        }
        return Int(baseline).flatMap { Coach.energyRange.contains($0) ? Double($0) : nil }
    }
    @State private var recommendation: Int?
    private var daily: Int? { validCalories ? Int(calorieInput) : nil }
    private var hasChanges: Bool {
        editedTargets != proposal?.current || configuration != store.settings
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if let proposal {
                    VStack(spacing: 16) {
                        energyCard(proposal).id("energy")
                        macrosCard(proposal)
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Additional").font(.title3.bold())
                            nutrient(.fiber, title: "Fibre", color: Theme.accent, text: $fiber)
                        }.panel()
                        Text("Changes apply from today. Existing diary entries stay unchanged.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }.padding(.horizontal, 16).padding(.vertical, 10)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: editingField) { old, field in
                if let field, field.isEquation {
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo("weightEquation", anchor: UnitPoint(x: 0.5, y: 0.4))
                    }
                } else if old?.isEquation == true && field == nil {
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("energy", anchor: .top) }
                }
            }
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
        .navigationTitle(editingGoal ? "Edit goal" : "Daily targets")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showEvidence = true } label: { Image(systemName: "info.circle") }
                    .accessibilityLabel("Weekly review and calculations")
            }
            if editingGoal {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { finish(.apply) }
                        .disabled(!validSettings || !validCalories || !validMacros)
                        .accessibilityIdentifier("goal.save")
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Button("Clear value") {
                    switch editingField {
                    case .calories: calories = ""; customEnergy = true
                    case .protein: protein.value = ""; savedBasis = nil; selected = nil
                    case .fat: fat = ""; selected = nil
                    case .carbs: carbs = ""; selected = nil
                    case .fiber: fiber = ""
                    case .start: startText = ""; weeksDraft = nil
                    case .pace: rateDraft = ""; weeksDraft = nil
                    case .weeks: weeksDraft = ""; rateDraft = nil
                    case .weight: weight = ""; weeksDraft = nil
                    case .baseline: baseline = ""
                    case nil: break
                    }
                }.accessibilityIdentifier("weekly.clearValue")
                Spacer()
                if let next = nextField {
                    Button("Next") { editingField = next }.accessibilityIdentifier("weekly.nextField")
                }
                Button("Done") { editingField = nil }
                    .accessibilityIdentifier(prefix + ".keyboard.done")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if editingField == nil && !editingGoal { actions }
            else if let saveError { Text(saveError).font(.footnote).foregroundStyle(.red).padding().background(.regularMaterial) }
        }
        .onAppear { if proposal == nil { refresh() } }
        .onChange(of: configuration) { _, value in
            let previous = lastConfiguration
            lastConfiguration = value
            guard validSettings, let proposal, let previous,
                  previous.goal != value.goal || previous.rate != value.rate || previous.baseline != value.baseline ||
                  previous.goalWeight != value.goalWeight else { return }
            let next = value == initialSettings ? proposal.coach.target :
                Coach.result(weights: store.weights, calories: store.dailyCalories, settings: value, today: today).target
            let preserveIntake = previous.goalWeight != value.goalWeight && daily != nil && daily != recommendation
            recommendation = next
            if !customEnergy && !preserveIntake {
                let candidate = next ?? proposal.current.calories
                if let candidate, daily != candidate { setEnergy(candidate, manual: false) }
                if candidate == nil { calories = "" }
            }
        }
        .sheet(isPresented: $showEvidence) {
            NavigationStack {
                Form {
                    if let proposal {
                        if let old = summaryOrNil(proposal.current) {
                            Section("Current targets") { Text(old).font(.subheadline) }
                        }
                        coverageSection(proposal)
                        coachSection(proposal)
                        scheduleSection
                        Section("Presets") {
                            Text("Balanced starts at 1.6 g/kg for strength training. Without recent weight or outside 10–35% of energy it uses 20% protein. Fat starts at 30% and carbs fill the rest.")
                            Text("High protein aims for 30% of calories from protein, up to 2 g/kg when weight is available. High carb uses 60% carbs and 20% each from protein and fat.")
                            Text("Sliders balance energy using 4 kcal per gram of protein and carbohydrate and 9 for fat. Typed values can be independent. Fibre stays separate.")
                        }
                        Section("Slider guides") {
                            Text("The adult protein allowance is 0.8 g/kg per day. Around 1.6 g/kg is a reference for muscle gain with resistance training. Individual needs vary.")
                            Text("Adult reference ranges are 20–35% of calories from fat and 45–65% from carbs. The UK fibre target is 30 g a day. Only marks within the slider range are shown.")
                            Link("NHS fibre guidance", destination: URL(string: "https://www.nhs.uk/live-well/eat-well/digestive-health/good-foods-to-help-your-digestion/")!)
                            Link("Protein and resistance training", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/28698222/")!)
                            Link("Adult reference ranges", destination: URL(string: "https://www.canada.ca/en/health-canada/services/food-nutrition/healthy-eating/dietary-reference-intakes/tables/reference-values-macronutrients.html")!)
                        }
                        Text("For adults. If you are pregnant, breastfeeding, underweight or have an eating disorder, discuss your nutrition with a clinician.")
                    }
                }
                .navigationTitle("Weekly review").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { showEvidence = false } }
            }
        }
    }

    private func summaryOrNil(_ targets: DailyTargets) -> String? {
        targets == DailyTargets() ? nil : summary(targets)
    }

    private func refresh() {
        let value = store.weeklyProposal(today: today)
        proposal = value
        let settings = store.settings
        initialSettings = settings
        direction = settings.goal
        pace = settings.rate
        weekday = settings.reviewWeekday ?? Day.calendar.component(.weekday, from: Day.date(today))
        baseline = settings.baseline.map(String.init) ?? ""
        weight = PortionUnit.format(settings.goalWeight)
        startText = PortionUnit.format(settings.planningWeight?.value(on: today, reference: value.referenceKg) ?? value.referenceKg)
        rateDraft = nil
        weeksDraft = nil
        showGoal = editingGoal && (settings.goalWeight == nil || settings.baseline == nil)
        recommendation = value.coach.target
        let start = editingGoal ? value.current : value.suggested
        calories = start.calories.map(String.init) ?? ""
        customEnergy = start.calories != nil && start.calories != recommendation
        locked.removeAll()
        savedBasis = start.proteinBasis
        protein = ProteinTargetInput(grams: start.macros?.protein)
        fat = PortionUnit.format(start.macros?.fat)
        carbs = PortionUnit.format(start.macros?.carbs)
        fiber = PortionUnit.format(start.macros?.fiber)
        selected = nil
        if let daily, protein.value.isEmpty && fat.isEmpty && carbs.isEmpty && !editingGoal {
            apply(.balanced, at: daily)
        }
        lastConfiguration = configuration
        startingTargets = editedTargets
    }

    private func energyCard(_ proposal: WeeklyProposal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Calories").font(.title3.bold())
                Spacer()
                if let recommendation, recommendation != daily {
                    Button {
                        editingField = nil
                        setEnergy(recommendation, manual: false)
                    } label: {
                        Label("Suggested \(String(recommendation))", systemImage: "arrow.uturn.backward")
                            .font(.caption.bold())
                    }.accessibilityIdentifier("targets.suggested")
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField("Set", text: Binding(get: { calories }, set: { input in
                    guard input != calories else { return }
                    calories = input
                    customEnergy = true
                    rateDraft = nil
                    weeksDraft = nil
                    if let number = Int(input), Coach.energyRange.contains(number), selected != nil || !locked.isEmpty {
                        setEnergy(number, manual: true)
                    }
                }))
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .keyboardType(.numberPad).focused($editingField, equals: .calories)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("Daily calories").accessibilityIdentifier(prefix + ".calories")
                Text("kcal/day").font(.subheadline).foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                if let daily, let maintenance {
                    let delta = daily - Int(maintenance.rounded())
                    Text(delta == 0 ? "Maintenance" : "\(abs(delta)) " + (delta > 0 ? "surplus" : "deficit"))
                        .font(.subheadline.bold()).foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("targets.balance")
                }
            }.monospacedDigit()
            VStack(spacing: 0) {
                Slider(value: Binding(get: { Double(daily ?? recommendation ?? 2200) },
                                      set: { setEnergy(Int($0.rounded()), manual: true) }),
                       in: 1500...5000, step: 10, onEditingChanged: { if $0 { editingField = nil } })
                    .accessibilityLabel(daily.map { "Daily calories, \($0) kcal" } ?? "Daily calories, not set")
                    .accessibilityIdentifier("targets.energySlider")
                HStack {
                    Text("1,500")
                    Spacer()
                    if let maintenance, !showGoal || proposal.coach.expenditure != nil { Text("Maintenance ≈ \(Int(maintenance.rounded())) kcal") }
                    Spacer()
                    Text("5,000")
                }.font(.caption).foregroundStyle(Theme.muted)
            }
            if !validCalories { Text("Enter 1,500–5,000 kcal or clear the field.").font(.footnote).foregroundStyle(.red) }
            WeightForecastView(today: today, weight: direction == .maintain ? proposal.referenceKg : startKg,
                               maintenance: maintenance, calories: daily, goal: targetWeight,
                               direction: direction, pace: forecastPace, showPlan: $showGoal) {
                equation.id("weightEquation")
            }
            if showGoal {
                Divider()
                goalControls
            }
        }.panel()
    }

    private func decimal(_ text: String) -> Double? {
        guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return nil }
        return value
    }

    private var startKg: Double? {
        guard let kg = decimal(startText), Coach.weightRange.contains(kg) else { return nil }
        return (kg * 100).rounded() / 100
    }

    private var bounds: ClosedRange<Double>? {
        WeightEquation.weekBounds(start: startKg, goal: targetWeight, direction: direction)
    }

    private var equationError: String? {
        if (!startText.isEmpty && startKg == nil) || (!weight.isEmpty && targetWeight == nil) {
            return "Enter a weight between 35 and 350 kg."
        }
        if let rateDraft, !WeightEquation.paceRange.contains((decimal(rateDraft) ?? 0) / 1000) {
            return "Choose a pace between 100 and 400 g/week."
        }
        if let weeksDraft, let bounds,
           WeightEquation.pace(start: startKg, goal: targetWeight, weeks: decimal(weeksDraft) ?? 0, direction: direction) == nil {
            return "Choose \(PortionUnit.format(bounds.lowerBound))–\(PortionUnit.format(bounds.upperBound)) weeks for this goal."
        }
        return nil
    }

    private func roundedText(_ value: Double) -> String {
        PortionUnit.format((value * 100).rounded() / 100)
    }

    // Manual calories drive a preview. Keep the original recommendation available for Reset.
    private var intakePace: IntakePace? {
        guard customEnergy, direction != .maintain, let daily, let maintenance else { return nil }
        return IntakePace(maintenance: maintenance, calories: daily)
    }

    private var forecastPace: Double {
        guard equationError == nil else { return 0 }
        if let intakePace { return intakePace.planRate(for: direction) ?? 0 }
        return pace
    }

    private func setEquationPace(_ newRate: Double) {
        pace = newRate
        customEnergy = false
        guard let maintenance, let target = IntakePace.calories(maintenance: maintenance, rate: newRate, direction: direction) else { return }
        recommendation = target
        if daily != target { setEnergy(target, manual: false) }
    }

    private var shownPace: String {
        if let rateDraft { return rateDraft }
        if weeksDraft != nil && equationError != nil { return "" }
        return roundedText((intakePace?.rate ?? pace) * 1000)
    }

    private var shownWeeks: String {
        if let weeksDraft { return weeksDraft }
        guard equationError == nil else { return "" }
        if let intakePace {
            return intakePace.weeks(start: startKg, goal: targetWeight).map(roundedText) ?? ""
        }
        return WeightEquation.weeks(start: startKg, goal: targetWeight, pace: pace, direction: direction)
            .map(roundedText) ?? ""
    }

    private var equality: String {
        if let intakePace, intakePace.direction != direction, rateDraft == nil && weeksDraft == nil { return "≠" }
        guard let startKg, let targetWeight, let g = decimal(shownPace), let n = decimal(shownWeeks) else { return "=" }
        return abs(abs(startKg - targetWeight) - g * n / 1000) < 1e-8 ? "=" : "≈"
    }

    private func updateEndpoint(_ field: Field, _ value: String) {
        if field == .start { startText = value } else { weight = value }
        weeksDraft = nil
        if let startKg, let targetWeight, startKg != targetWeight {
            direction = targetWeight > startKg ? .gain : .lose
        }
    }

    private func equationField(_ field: Field, _ label: String, _ description: String,
                               _ text: String, set: @escaping (String) -> Void) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.caption2.weight(.medium)).foregroundStyle(Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.75).accessibilityHidden(true)
            TextField(field == .weeks && intakePace != nil ? "—" : "Set", text: Binding(get: { text }, set: { input in
                // Focusing a rounded value can write the displayed string back to the binding.
                if input != text { set(input) }
            }))
                .font(.system(.body, design: .rounded, weight: .bold)).monospacedDigit()
                .minimumScaleFactor(0.7).multilineTextAlignment(.center).keyboardType(.decimalPad)
                .focused($editingField, equals: field)
                .accessibilityLabel(description).accessibilityIdentifier("goal." + field.rawValue)
        }
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(Theme.accent.opacity(field == .weight ? 0.13 : 0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay { if editingField == field { RoundedRectangle(cornerRadius: 12).stroke(Theme.accent, lineWidth: 1.5) } }
        .contentShape(Rectangle()).onTapGesture { editingField = field }
    }

    private var equation: some View {
        VStack(alignment: .leading, spacing: 6) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
            layout {
                HStack(spacing: 4) {
                    equationField(.start, "Now · kg", "Starting weight in kilograms", startText) { updateEndpoint(.start, $0) }
                    Text((intakePace?.direction ?? direction) == .gain ? "+" : "−")
                    equationField(.pace, "g/week", "Grams per week", shownPace) { text in
                        rateDraft = text
                        weeksDraft = nil
                        if let grams = decimal(text), WeightEquation.paceRange.contains(grams / 1000) { setEquationPace(grams / 1000) }
                    }
                }
                Text("×")
                HStack(spacing: 4) {
                    equationField(.weeks, "Weeks", "Weeks to goal", shownWeeks) { text in
                        weeksDraft = text
                        rateDraft = nil
                        if let n = decimal(text), let solved = WeightEquation.pace(start: startKg, goal: targetWeight, weeks: n, direction: direction) {
                            setEquationPace(solved)
                        }
                    }.disabled(bounds == nil)
                    Text(equality)
                    equationField(.weight, "Goal · kg", "Goal weight in kilograms", weight) { updateEndpoint(.weight, $0) }
                }
            }.font(.subheadline.weight(.semibold))
            if let equationError {
                Text(equationError).font(.footnote).foregroundStyle(.red)
            }
            if let intakePace, intakePace.direction == direction, intakePace.planRate(for: direction) == nil, equationError == nil {
                Text("Estimated pace only. Your weekly plan stays unchanged.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            if planningWeight != nil {
                HStack {
                    Text("Starting weight for today’s plan only.").foregroundStyle(Theme.muted)
                    Spacer(minLength: 4)
                    Button("Reset") { updateEndpoint(.start, PortionUnit.format(proposal?.referenceKg)) }
                        .buttonStyle(.plain).foregroundStyle(Theme.accent)
                }.font(.footnote)
            }
        }
        .onChange(of: direction) { _, _ in weeksDraft = nil }
        .onChange(of: editingField) { old, _ in
            if old == .start && startText.isEmpty { startText = PortionUnit.format(proposal?.referenceKg) }
        }
    }

    private var goalControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Goal", selection: $direction) {
                ForEach([CoachGoal.lose, .maintain, .gain], id: \.self) { Text($0.name).tag($0) }
            }.pickerStyle(.segmented)
            if proposal?.coach.expenditure == nil {
                input("Maintenance, kcal/day", $baseline, .baseline, "goal.baseline")
            } else {
                Text("Your diary currently supplies the maintenance estimate.").font(.footnote).foregroundStyle(Theme.muted)
            }
            HStack {
                Text("Review day").font(.subheadline)
                Spacer()
                Picker("Review day", selection: $weekday) {
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) {
                        Text(["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][$0 - 1]).tag($0)
                    }
                }.labelsHidden()
            }
            if !baseline.isEmpty && !Coach.energyRange.contains(Int(baseline) ?? 0) {
                Text("Enter maintenance between 1,500 and 5,000 kcal.").foregroundStyle(.red).font(.footnote)
            }
        }.padding(.top, 10)
    }

    private func input(_ title: String, _ text: Binding<String>, _ field: Field, _ id: String) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            TextField("Optional", text: text)
                .multilineTextAlignment(.trailing).frame(width: 100)
                .focused($editingField, equals: field)
                .keyboardType(field == .baseline ? .numberPad : .decimalPad)
                .accessibilityLabel(title).accessibilityIdentifier(id)
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if let saveError {
                Text(saveError).font(.footnote).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("weekly.error")
            }
            HStack(spacing: 12) {
                Button { finish(.keep) } label: {
                    Text("Keep current").frame(maxWidth: .infinity)
                }
                .ritmActionStyle()
                .accessibilityIdentifier("weekly.keep")
                Button { finish(.apply) } label: {
                    Text("Apply targets").frame(maxWidth: .infinity)
                }
                .ritmActionStyle(prominent: true)
                .disabled(!validCalories || !validMacros || proposal == nil || !validSettings || !hasChanges)
                .accessibilityIdentifier("weekly.apply")
            }
            .controlSize(.large)
            .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.regularMaterial)
    }

    private func setEnergy(_ value: Int, manual: Bool) {
        customEnergy = manual
        if manual {
            rateDraft = nil
            weeksDraft = nil
        }
        calories = String(value)
        if let selected { apply(selected, at: value) }
        else if protein.value.isEmpty && fat.isEmpty && carbs.isEmpty { apply(.balanced, at: value) }
        else if let current = editedTargets.macros, let fitted = fit(current, at: value) {
            updateUnlocked(fitted)
        }
    }

    private func fit(_ current: MacroTargets, at energy: Int) -> MacroTargets? {
        if locked.isEmpty { return WeeklyPlan.adaptingMacros(current, to: energy).macros }
        return MacroPreset.fit(current, preserving: current, locked: locked, calories: energy)
    }

    private func updateUnlocked(_ values: MacroTargets, preset: DailyTargets? = nil) {
        if !locked.contains(.protein), preset != nil || values.protein != editedTargets.macros?.protein {
            savedBasis = preset?.proteinBasis?.grams == values.protein ? preset?.proteinBasis : nil
            protein = ProteinTargetInput(grams: values.protein)
        }
        if !locked.contains(.fat) { fat = PortionUnit.format(values.fat) }
        if !locked.contains(.carbs) { carbs = PortionUnit.format(values.carbs) }
    }

    private func apply(_ choice: MacroPreset, at energy: Int) {
        let result = choice.split(calories: energy, kg: proposal?.referenceKg)
        guard var macros = result.macros else { return }
        if !locked.isEmpty {
            guard let current = editedTargets.macros,
                  let fitted = MacroPreset.fit(macros, preserving: current, locked: locked, calories: energy)
            else { return }
            macros = fitted
        }
        selected = choice
        updateUnlocked(macros, preset: result)
    }

    private func macrosCard(_ proposal: WeeklyProposal) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Macros").font(.title3.bold())
                Spacer()
                if selected == nil, !protein.value.isEmpty || !fat.isEmpty || !carbs.isEmpty {
                    Text("Custom").font(.caption.bold()).foregroundStyle(Theme.muted)
                }
            }
            if let daily {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { presetButtons(daily) }.fixedSize()
                    VStack(alignment: .leading, spacing: 6) { presetButtons(daily) }
                }
                Text(presetNote).font(.footnote).foregroundStyle(Theme.muted)
            } else if let idea = MacroSuggestion(calories: nil, kg: proposal.referenceKg) {
                Button("Use 1.6 g/kg · " + PortionUnit.macroGrams(idea.protein) + " g protein") {
                    editingField = nil
                    savedBasis = idea.basis
                    protein = ProteinTargetInput(grams: idea.protein)
                }.font(.subheadline.bold()).ritmActionStyle().disabled(locked.contains(.protein))
                Text("Choose calories to unlock the three presets.").font(.footnote).foregroundStyle(Theme.muted)
            } else {
                Text("Choose calories for presets or set individual targets below.").font(.footnote).foregroundStyle(Theme.muted)
            }
            nutrient(.protein, title: "Protein", color: Theme.accent, text: $protein.value)
            Divider()
            nutrient(.fat, title: "Fat", color: Color(red: 0.88, green: 0.49, blue: 0.12), text: $fat)
            Divider()
            nutrient(.carbs, title: "Carbs", color: Color(red: 0.12, green: 0.54, blue: 0.68), text: $carbs)
            if !validMacros {
                Text(perKg && proteinBasis == nil ? "Log a recent weight or switch to grams and enter a daily amount." : "Use 0–1,000 g or clear the field.")
                    .foregroundStyle(.red).font(.footnote)
            }
            if let m = editedTargets.macros, let p = m.protein, let f = m.fat, let c = m.carbs {
                let total = Int((4 * p + 9 * f + 4 * c).rounded())
                if daily.map({ abs($0 - total) > 1 }) ?? true {
                    HStack {
                        Text("Energy from macros")
                        Spacer()
                        Text("≈\(total) kcal").bold()
                    }.font(.subheadline).foregroundStyle(Theme.muted)
                }
                if let daily, abs(daily - total) > 1 {
                    if let fit = fit(m, at: daily), fit != m {
                        Button(locked.isEmpty ? "Fit fat and carbs to \(daily) kcal" : "Fit unlocked macros to \(daily) kcal") {
                            editingField = nil
                            selected = nil
                            updateUnlocked(fit)
                        }.accessibilityIdentifier("weekly.fit")
                    } else {
                        Text(locked.isEmpty ? "Check your protein and calorie targets." : "Unlock a macro or change calories to fit these targets.").font(.footnote).foregroundStyle(.orange)
                    }
                }
            }
        }.panel()
    }

    private var presetNote: String {
        if locked.count >= 2 { return "Unlock a macro to move the sliders. Calories can still be changed." }
        if !locked.isEmpty { return "Locked grams stay fixed. Only unlocked macros share the remaining calories." }
        switch selected {
        case .balanced:
            if proteinBasis != nil { return "1.6 g/kg of protein. Fat starts at 30% of daily calories." }
            return proposal?.referenceKg == nil ? "No recent weight. Protein uses 20% of calories." : "1.6 g/kg falls outside 10–35% of calories. Protein uses 20%."
        case .highProtein:
            return "Up to 30% protein, capped at 2 g/kg when weight is available."
        case .highCarb:
            return "60% carbs, 20% protein and 20% fat."
        case nil:
            return "Choose a preset or fine-tune below. Sliders balance calories. Typing sets individual values."
        }
    }

    private func presetButtons(_ energy: Int) -> some View {
        ForEach(MacroPreset.allCases) { choice in
            Button {
                editingField = nil
                apply(choice, at: energy)
            } label: {
                Text(choice.title).font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 10).frame(minHeight: 44)
                    .foregroundStyle(selected == choice ? Color.white : Theme.accent)
                    .background(selected == choice ? Theme.accent : Theme.bg, in: Capsule())
            }.buttonStyle(.plain)
            .disabled(locked.count >= 2)
            .accessibilityAddTraits(selected == choice ? .isSelected : [])
            .accessibilityIdentifier(choice == .balanced ? prefix + ".useMacros" : prefix + "." + choice.rawValue)
        }
    }

    private func nutrient(_ field: Field, title: String, color: Color, text: Binding<String>) -> some View {
        let guide: NutrientGuide = switch field {
        case .protein: .protein
        case .fat: .fat
        case .carbs: .carbs
        default: .fiber
        }
        let marks = guide.grams(kg: proteinBasis?.usedKg ?? proposal?.referenceKg, calories: daily)
        let pinned = isLocked(field)
        let byKg = field == .protein && perKg
        let amount = byKg ? proteinBasis?.grams : MacroTargets.parse(text.wrappedValue)
        let maxValue = sliderLimit(field, value: amount)
        let secondary = subtitle(field, amount: amount)
        let displayed = field.lever != nil && !byKg && editingField != field && amount != nil
            ? PortionUnit.macroGrams(amount) : text.wrappedValue
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(title).font(.headline)
                if let lever = field.lever {
                    Button {
                        editingField = nil
                        if pinned { locked.remove(lever) } else { locked.insert(lever) }
                        selected = nil
                    } label: {
                        Image(systemName: pinned ? "lock.fill" : "lock.open")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(pinned ? Theme.accent : Theme.muted)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(amount == nil && !pinned)
                    .accessibilityLabel((pinned ? "Unlock " : "Lock ") + title)
                    .accessibilityIdentifier(prefix + "." + field.rawValue + ".lock")
                }
                Spacer(minLength: 4)
                TextField("Set", text: Binding(get: { displayed }, set: {
                    guard $0 != displayed, $0 != text.wrappedValue else { return }
                    if field == .protein { savedBasis = nil }
                    text.wrappedValue = $0
                    if field != .fiber { selected = nil }
                    balanceTypedValue(field)
                }))
                .keyboardType(.decimalPad).focused($editingField, equals: field)
                .multilineTextAlignment(.trailing)
                .font(.system(.title3, design: .rounded, weight: .bold)).monospacedDigit()
                .frame(minWidth: 66, maxWidth: 104, minHeight: 40)
                .disabled(pinned)
                .accessibilityLabel(title + (byKg ? " per kilogram" : " in grams"))
                .accessibilityIdentifier(byKg ? prefix + ".protein.rate" : prefix + "." + field.rawValue)
                if field == .protein {
                    Menu {
                        Button("g/day") { changeUnit(false) }.accessibilityIdentifier("weekly.protein.grams")
                        Button("g/kg") { changeUnit(true) }.accessibilityIdentifier("weekly.protein.kg")
                    } label: {
                        HStack(spacing: 3) {
                            Text(byKg ? "g/kg" : "g")
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }.font(.subheadline.bold())
                    }.disabled(pinned).accessibilityIdentifier("weekly.protein.unit")
                } else { Text("g").font(.subheadline).foregroundStyle(Theme.muted) }
            }
            if let secondary {
                Text(secondary).font(.subheadline).monospacedDigit().foregroundStyle(Theme.muted)
                    .accessibilityIdentifier(prefix + "." + field.rawValue + ".reference")
            }
            GuidedSlider(value: Binding(get: { min(maxValue, amount ?? 0) },
                                        set: { changeMacro(field, grams: $0) }),
                         maximum: maxValue, guide: guide, marks: marks, color: color,
                         identifier: prefix + "." + field.rawValue,
                         label: title + ", " + (amount.map { (field == .fiber ? PortionUnit.format($0) : PortionUnit.macroGrams($0)) + " g" } ?? "not set"),
                         disabled: pinned || (field.lever != nil && daily != nil && locked.count >= 2),
                         editing: { if $0 { editingField = nil } })
        }
    }

    private func balanceTypedValue(_ field: Field) {
        // Leave the text being edited intact, including a trailing decimal separator.
        guard locked.count == 1, let daily, let lever = field.lever, !locked.contains(lever),
              let current = editedTargets.macros,
              let fitted = MacroPreset.fit(current, preserving: current, locked: locked.union([lever]), calories: daily)
        else { return }
        if lever != .protein, !locked.contains(.protein) {
            savedBasis = nil
            protein = ProteinTargetInput(grams: fitted.protein)
        }
        if lever != .fat, !locked.contains(.fat) { fat = PortionUnit.format(fitted.fat) }
        if lever != .carbs, !locked.contains(.carbs) { carbs = PortionUnit.format(fitted.carbs) }
    }

    private func changeUnit(_ rate: Bool) {
        editingField = nil
        selected = nil
        protein.select(perKg: rate, weight: proteinBasis?.usedKg ?? proposal?.referenceKg)
        savedBasis = nil
    }

    private func subtitle(_ field: Field, amount: Double?) -> String? {
        guard let amount else { return nil }
        if field == .protein {
            if let basis = proteinBasis, basis.usedKg != proposal?.referenceKg {
                let other = perKg ? PortionUnit.macroGrams(amount) + " g/day" : PortionUnit.format(basis.rate) + " g/kg"
                return other + " · Saved at " + PortionUnit.format(basis.usedKg) + " kg"
            }
            guard let kg = proposal?.referenceKg else {
                return perKg ? "\(PortionUnit.macroGrams(amount)) g/day · Based on your last review" : "Log a weight for g/kg."
            }
            let other = perKg ? PortionUnit.macroGrams(amount) + " g/day" :
                (amount / kg).formatted(.number.precision(.fractionLength(2)).locale(weeklyLocale)) + " g/kg"
            return other + " · " + PortionUnit.format(kg) + " kg average"
        }
        guard field != .fiber, let daily else { return nil }
        let share = amount * (field == .fat ? 9 : 4) / Double(daily)
        return share.formatted(.percent.precision(.fractionLength(0)).locale(weeklyLocale)) + " of daily calories"
    }

    private func sliderLimit(_ field: Field, value: Double?) -> Double {
        let base: Double
        let m = editedTargets.macros
        let total = Double(daily ?? 2400)
        let p = (m?.protein ?? 0) * 4, f = (m?.fat ?? 0) * 9, c = (m?.carbs ?? 0) * 4
        switch field {
        case .protein: base = min(350, (total - (locked.contains(.carbs) ? c : f)) / 4)
        case .fat: base = (total - (locked.contains(.carbs) ? c : p)) / 9
        case .carbs: base = (total - (locked.contains(.fat) ? f : p)) / 4
        default: base = 60
        }
        return min(1000, max(1, base, value ?? 0).rounded(.up))
    }

    private func changeMacro(_ field: Field, grams: Double) {
        if field == .fiber { fiber = PortionUnit.format(grams); return }
        guard let lever = field.lever, !locked.contains(lever), daily == nil || locked.count < 2 else { return }
        selected = nil
        var values = editedTargets.macros ?? MacroTargets()
        if let daily {
            let defaults = MacroPreset.balanced.split(calories: daily, kg: proposal?.referenceKg).macros
            values.protein = values.protein ?? defaults?.protein
            values.fat = values.fat ?? defaults?.fat
            values.carbs = values.carbs ?? defaults?.carbs
        }
        // Keep a weight-relative target weight-relative while dragging its slider.
        let rateBasis: ProteinBasis? = {
            guard field == .protein, perKg, let kg = proposal?.referenceKg else { return nil }
            let candidate = ProteinBasis(rate: (grams / kg * 100).rounded() / 100, usedKg: kg)
            return candidate.isValid ? candidate : nil
        }()
        let requested = rateBasis?.grams ?? grams
        if let balanced = daily.flatMap({ MacroPreset.adjust(lever, grams: requested, current: values, calories: $0, locked: locked) }) {
            values = balanced
        } else {
            guard daily == nil || locked.isEmpty else { return }
            if field == .protein { values.protein = requested }
            if field == .fat { values.fat = grams }
            if field == .carbs { values.carbs = grams }
        }
        if field == .protein {
            savedBasis = nil
            protein = ProteinTargetInput(grams: values.protein, rate: rateBasis?.grams == values.protein ? rateBasis?.rate : nil)
        }
        updateUnlocked(values)
    }

    private func coverageSection(_ proposal: WeeklyProposal) -> some View {
        Section {
            HStack(alignment: .top) {
                coverageMetric("Nutrition", days: proposal.nutritionDays)
                Spacer()
                coverageMetric("Weight", days: proposal.weightDays)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("weekly.coverage")
            let emptyDays = (-7..<0).compactMap { offset in
                Day.calendar.date(byAdding: .day, value: offset, to: Day.date(today)).map { Day.key($0) }
            }.filter { store.effectiveFoods($0).isEmpty }
            if !emptyDays.isEmpty {
                DisclosureGroup("Days without entries") {
                    ForEach(emptyDays, id: \.self) { day in
                        DayStatusActions(status: store.logStatus(day), prefix: "weekly.status",
                                              daySuffix: "." + day, prompt: "Mark " + reviewDate(day) + " as") { status in
                            store.setLogStatus(status, day: day)
                            refresh()
                        }
                        .disabled(!validCalories || !validMacros || editedTargets != startingTargets || configuration != initialSettings)
                    }
                    Text("Decisions update your diary and refresh the proposal. Resolve these days before editing targets.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                .accessibilityIdentifier("weekly.unresolved")
            }
            if !proposal.incompleteDays.isEmpty {
                LabeledContent("Incomplete", value: dateList(proposal.incompleteDays))
                    .accessibilityIdentifier("weekly.incomplete")
            }
        } header: {
            Text("Previous 7 completed days")
        } footer: {
            Text("Missing and incomplete intake are not counted as zero. Days marked as fasting count as known intake.")
        }
    }

    private func coverageMetric(_ label: String, days: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(days) of 7 days").font(.headline)
            Text(label).font(.caption).foregroundStyle(Theme.muted)
        }
    }

    private func coachSection(_ proposal: WeeklyProposal) -> some View {
        Section {
            if proposal.coach.totalDays > 0 {
                LabeledContent("Known intake", value: "\(proposal.coach.intakeDays) of \(proposal.coach.totalDays) days")
            }
            if let intake = proposal.coach.averageIntake {
                LabeledContent("Average daily intake", value: "\(Int(intake.rounded())) kcal")
            }
            if let expenditure = proposal.coach.expenditure {
                LabeledContent("Estimated expenditure", value: "\(Int(expenditure.rounded())) kcal")
            }
            if let trend = proposal.coach.weeklyChange {
                LabeledContent("Weight trend", value: trend.formatted(.number.precision(.fractionLength(2)).sign(strategy: .always()).locale(weeklyLocale)) + " kg/week")
            }
            if proposal.coach.capped {
                Text("The proposed adjustment is limited to 15% of expenditure, so your pace may be slower than selected.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            DisclosureGroup("How the estimate works") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The model uses 2–4 weeks of data, not just the seven days above. It needs at least 6 weigh-ins spanning 14 days, gaps of no more than a week, and a weigh-in from the past 7 days.")
                    Text("Intake must be known for at least 80% of the days between the first and last morning weigh-ins. Missing and incomplete days are excluded. Days marked Fasting count as zero.")
                    Text("Estimated daily expenditure is average daily intake minus daily weight change in kg × 7,700. Your goal and pace determine the adjustment. The weight chart shows a separate 7-day moving average.")
                    Text("Water, body composition and logging accuracy affect the estimate. The 7,700 factor is approximate. Targets change only when you apply a review or save a goal edit.")
                }
                .font(.footnote).foregroundStyle(Theme.muted).padding(.vertical, 8)
            }
        } header: {
            Text("Estimate · 2–4 weeks")
        }
    }

    private var scheduleSection: some View {
        Section {
            if let history = store.weeklyPlan?.reviews, !history.isEmpty {
                DisclosureGroup("Previous reviews") {
                    ForEach(history.indices.reversed(), id: \.self) { index in
                        let entry = history[index]
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Day.date(entry.day).formatted(.dateTime.day().month(.abbreviated).year().locale(weeklyLocale))
                                 + " · " + (entry.manualOverride ? "Custom targets" : reviewDecision(entry.decision))).font(.subheadline.bold())
                            Text(summary(entry.applied)).font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
            if let next = store.weeklyPlan?.nextReviewDay {
                LabeledContent("Scheduled review", value: "\(reviewDate(next))\(next <= today ? " · due" : "")")
            }
        }
    }

    private func summary(_ targets: DailyTargets) -> String {
        var values: [String] = []
        if let calories = targets.calories { values.append("\(calories) kcal") }
        for (name, grams) in [("Protein", targets.macros?.protein), ("Fat", targets.macros?.fat),
                              ("Carbs", targets.macros?.carbs), ("Fibre", targets.macros?.fiber)] {
            if let grams {
                let display = name == "Fibre" ? PortionUnit.format(grams) : PortionUnit.macroGrams(grams)
                var text = "\(name) \(display) g"
                if name == "Protein", let basis = targets.proteinBasis {
                    text += " (\(PortionUnit.format(basis.rate)) g/kg × \(PortionUnit.format(basis.usedKg)) kg)"
                }
                values.append(text)
            }
        }
        return values.isEmpty ? "No targets set" : values.joined(separator: " · ")
    }

    private func dateList(_ days: [String]) -> String { days.map(reviewDate).joined(separator: ", ") }

    private func finish(_ decision: WeeklyReviewDecision) {
        editingField = nil
        guard Day.key(.now) == today else {
            saveError = "The date has changed. Close this review and reopen it for today."
            return
        }
        if let proposal, proposal != store.weeklyProposal(today: today) {
            let preserveEdits = editedTargets != startingTargets || configuration != initialSettings
            if preserveEdits { self.proposal = store.weeklyProposal(today: today) }
            else { refresh() }
            saveError = preserveEdits ? "Your diary changed. Check the updated estimate and your edits before confirming." :
                "Your diary changed. Check the refreshed proposal before confirming."
            return
        }
        var chosen = configuration
        if let linkedRate = intakePace?.planRate(for: direction) { chosen.rate = linkedRate }
        if store.finishWeeklyReview(decision, targets: decision == .apply ? editedTargets : nil, today: today,
                                    configuration: chosen, recordReview: !editingGoal) {
            dismiss()
        } else {
            saveError = store.error ?? "Your review could not be saved. Please try again."
        }
    }
}

/// Keep reference marks independent of target selection, editing and macro locks.
private struct GuidedSlider: View {
    @Binding var value: Double
    let maximum: Double
    let guide: NutrientGuide
    let marks: [Double]
    let color: Color
    let identifier: String
    let label: String
    let disabled: Bool
    let editing: (Bool) -> Void

    private var visible: [Double] { marks.filter { (0...maximum).contains($0) } }
    // Native SliderTick restricts the thumb to the listed values. Draw the
    // references outside the track so one-gram steps and VoiceOver still work.
    private var control: some View {
        Slider(value: $value, in: 0...maximum, step: 1, onEditingChanged: editing)
            .overlay(alignment: .bottom) {
                if !visible.isEmpty {
                    GeometryReader { proxy in
                        let inset: CGFloat = if #available(iOS 26, *) { 19 } else { 15 }
                        let length = max(0, proxy.size.width - 2 * inset)
                        if guide == .fat || guide == .carbs, let low = marks.first, let high = marks.last {
                            let span = (min(high, maximum) - low) / maximum
                            Capsule().fill(color.opacity(0.30))
                                .frame(width: max(0, length * span), height: 4)
                                .offset(x: inset + length * low / maximum, y: 2)
                        }
                        ForEach(visible, id: \.self) { point in
                            if guide == .protein {
                                marker(filled: point == marks.last)
                                    .position(x: inset + length * point / maximum, y: 4)
                            } else {
                                Capsule().fill(color).frame(width: 2.5, height: 8)
                                    .position(x: inset + length * point / maximum, y: 4)
                            }
                        }
                    }
                    .frame(height: 8).offset(y: 4)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .padding(.bottom, visible.isEmpty ? 0 : 9)
    }

    private func marker(filled: Bool) -> some View {
        Circle().fill(filled ? color : Color.white)
            .overlay(Circle().strokeBorder(color, lineWidth: 1.5))
            .frame(width: 8, height: 8).accessibilityHidden(true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            control.tint(color).disabled(disabled)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier + ".slider")
            if let first = marks.first, let last = marks.last {
                let display = guide == .fiber ? PortionUnit.format : PortionUnit.macroGrams
                legend(first: display(first), last: display(last))
                    .font(.caption).monospacedDigit().foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(identifier + ".guide")
            }
        }
    }

    @ViewBuilder private func legend(first: String, last: String) -> some View {
        switch guide {
        case .protein:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    proteinMark("Adult RDA", "0.8", first)
                    Spacer(minLength: 0)
                    proteinMark("Strength training", "1.6", last)
                }.fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    proteinMark("Adult RDA", "0.8", first)
                    proteinMark("Strength training", "1.6", last)
                }
            }
        case .fat, .carbs:
            HStack {
                Text(guide == .fat ? "20–35% of calories" : "45–65% of calories")
                Spacer()
                Text(first + "–" + last + " g").fontWeight(.semibold)
            }
        case .fiber:
            HStack {
                Text("UK adult target")
                Spacer()
                Text(first + " g/day").fontWeight(.semibold)
            }
        }
    }

    private func proteinMark(_ name: String, _ rate: String, _ grams: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                marker(filled: rate == "1.6")
                Text(name).fontWeight(.semibold).foregroundStyle(Theme.ink)
            }
            Text(rate + " g/kg · " + grams + " g")
        }.fixedSize(horizontal: true, vertical: true)
    }
}
