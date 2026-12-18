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

extension DailyTargets {
    /// Describe the values currently in the editor, including presets applied
    /// after loading a suggestion and changes made by hand.
    func reviewChanges(from previous: DailyTargets) -> String {
        guard self != previous else { return "No target changes" }
        let energy: String
        switch (previous.calories, calories) {
        case let (old?, new?) where old == new:
            energy = new.formatted(.number.locale(weeklyLocale)) + " kcal unchanged"
        case let (old?, new?):
            energy = old.formatted(.number.locale(weeklyLocale)) + " → " + new.formatted(.number.locale(weeklyLocale)) + " kcal"
        case let (nil, new?): energy = "Set " + new.formatted(.number.locale(weeklyLocale)) + " kcal"
        case (_?, nil): energy = "Remove calorie target"
        case (nil, nil): energy = "No calorie target"
        }
        var added = [String](), changed = [String]()
        for (name, old, new) in [("protein", previous.macros?.protein, macros?.protein),
                                 ("fat", previous.macros?.fat, macros?.fat),
                                 ("carbs", previous.macros?.carbs, macros?.carbs),
                                 ("fibre", previous.macros?.fiber, macros?.fiber)] where old != new {
            if let old, let new {
                changed.append(name.capitalized + " " + PortionUnit.format(old) + " → " + PortionUnit.format(new) + " g")
            } else if let new {
                added.append(PortionUnit.format(new) + " g " + name)
            } else {
                changed.append("Remove " + name)
            }
        }
        if proteinBasis != previous.proteinBasis, macros?.protein != nil, macros?.protein == previous.macros?.protein {
            changed.append(proteinBasis.map { "Protein " + PortionUnit.format($0.rate) + " g/kg" } ?? "Fixed daily protein")
        }
        if !added.isEmpty { changed.insert("Add " + added.joined(separator: ", "), at: 0) }
        return changed.isEmpty ? energy : energy + "\n" + changed.joined(separator: " · ")
    }
}

struct ReviewReminder: View {
    @Environment(\.ainsiTheme) private var theme
    let today: String
    @State private var reviewing = false

    var body: some View {
        Button("Weekly review") { reviewing = true }
            .font(.subheadline.bold()).controlSize(.large)
            .ainsiActionStyle(prominent: true)
            .accessibilityHint("Weekly review due")
            .accessibilityIdentifier("weekly.open")
        .sheet(isPresented: $reviewing) {
            NavigationStack { WeeklyReview(today: today, intent: .review) }
                .tint(theme.accent)
                .environment(\.locale, weeklyLocale)
        }
    }
}

struct ProgrammeCard: View {
    @Environment(\.ainsiTheme) private var theme
    @EnvironmentObject private var store: Diary
    @State private var editing = false
    let today: String

    var body: some View {
        let settings = store.settings
        let proposal = store.weeklyProposal(today: today)
        let summary = GoalSummary(proposal: proposal, settings: settings, today: today)
        VStack(alignment: .leading, spacing: 12) {
            CardPair(alignment: .center) {
                Label("My goal", systemImage: "scope").font(.headline)
            } trailing: {
                Button("Edit") { editing = true }
                    .font(.subheadline.weight(.semibold))
                    .ainsiActionStyle()
                    .accessibilityIdentifier("goal.edit")
            }
            if let calories = summary.calories {
                CardPair(spacing: 4) {
                    Text("\(calories.formatted(.number.locale(weeklyLocale))) kcal/day")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .accessibilityIdentifier("goal.summary.calories")
                } trailing: {
                    if let delta = summary.balance {
                        Text(delta == 0 ? "Maintenance" : "\(abs(delta)) kcal " + (delta < 0 ? "deficit" : "surplus"))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
                            .accessibilityIdentifier("goal.summary.balance")
                    }
                }
            } else {
                Text("Set a daily calorie target").font(.subheadline).foregroundStyle(theme.muted)
            }
            if settings.goal != .maintain, let goal = settings.goalWeight {
                CardPair(spacing: 4) {
                    Text((summary.reached ? "Reached " : "Reach ") + PortionUnit.format(goal) + " kg")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("goal.summary.weight")
                } trailing: {
                    if let day = settings.targetDate ?? summary.goalDay {
                        let label = settings.targetDate != nil ? "Goal date · " : "Estimated · "
                        Text(label + Day.date(day).formatted(.dateTime.day().month(.abbreviated).year().locale(weeklyLocale)))
                            .font(.subheadline).foregroundStyle(theme.muted)
                            .accessibilityIdentifier("goal.summary.date")
                    }
                }
                if summary.reached {
                    Text(proposal.coach.recentWeighIns == 1
                         ? "Based on one weigh-in in the past 7 days. Your saved calories stay in place until you change them."
                         : "Based on your 7-day average. Your saved calories stay in place until you change them.")
                        .font(.footnote).foregroundStyle(theme.muted)
                } else if let manual = summary.manualStart {
                    Text("Planning from " + PortionUnit.format(manual) + " kg. Progress uses recorded weigh-ins.")
                        .font(.footnote).foregroundStyle(theme.muted)
                }
                if let reason = summary.unavailablePlanMessage {
                    Text(reason)
                        .font(.footnote).foregroundStyle(theme.muted)
                        .accessibilityIdentifier("goal.summary.unavailable")
                }
            } else if settings.manualTargets == true, summary.calories != nil {
                Label("Manual targets", systemImage: "lock").font(.subheadline).foregroundStyle(theme.muted)
            } else if let range = settings.weightRange {
                CardPair(spacing: 4) {
                    Text("Maintain " + PortionUnit.format(range.centre) + " ± " + PortionUnit.format(range.tolerance) + " kg")
                        .font(.subheadline.weight(.semibold)).accessibilityIdentifier("goal.summary.weight")
                } trailing: {
                    Text(proposal.assessment?.status.title ?? "Not enough data")
                        .font(.subheadline).foregroundStyle(theme.muted)
                }
            } else if settings.goal != .maintain || (summary.calories != nil && summary.balance != 0) {
                Text(settings.goal == .maintain ? "Maintain weight" : settings.goal == .lose ? "Lose weight" : "Gain weight")
                    .font(.subheadline).foregroundStyle(theme.muted)
            }
        }
        .panel()
        .sheet(isPresented: $editing) {
            NavigationStack { WeeklyReview(today: today, intent: .goal) }
                .tint(theme.accent)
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

    @discardableResult
    mutating func select(perKg: Bool, weight: Double?) -> Bool {
        guard perKg != self.perKg else { return false }
        self.perKg = perKg
        guard let weight, Coach.weightRange.contains(weight) else { return true }
        if perKg && !enteredRate {
            guard let g = MacroTargets.parse(grams), g > 0 else { rate = ""; return true }
            // A confirmed rate produces grams to the nearest 0.1 g.
            let daily = (g * 10).rounded() / 10
            rate = PortionUnit.format((daily / weight * 10_000).rounded() / 10_000)
        } else if !perKg, enteredRate, let r = MacroTargets.parse(rate) {
            let basis = ProteinBasis(rate: r, usedKg: weight)
            if basis.isValid { grams = PortionUnit.format(basis.grams) }
        }
        return true
    }
}

struct ReviewDismissalProtection: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    let needsConfirmation: Bool

    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            content.dismissalConfirmationDialog("Discard changes?", shouldPresent: needsConfirmation) {
                Button("Keep editing", role: .cancel) {}
                Button("Discard changes", role: .destructive) { dismiss() }
            }
        } else {
            content.interactiveDismissDisabled(needsConfirmation)
        }
        #else
        content.interactiveDismissDisabled(needsConfirmation)
        #endif
    }
}

struct TargetGuidance: View {
    @Environment(\.ainsiTheme) private var theme

    var body: some View {
        Text("Use this as a guide. It isn’t medical advice.")
            .font(.caption)
            .foregroundStyle(theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("targets.guidance")
    }
}

struct WeeklyReview: View {
    enum Intent { case goal, macros, review }

    let today: String
    let intent: Intent
    var startMaintaining = false

    var body: some View {
        switch intent {
        case .goal: GoalSetup(today: today, startMaintaining: startMaintaining)
        case .macros: AdvancedTargets(today: today, intent: .macros)
        case .review: WeeklyCheckIn(today: today)
        }
    }
}

struct AdvancedTargets: View {
    @Environment(\.ainsiTheme) private var theme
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

    let intent: WeeklyReview.Intent
    // Editing a preview must never write to the diary before Start plan.
    var preview: DailyTargets? = nil
    var previewLocks: Set<MacroLever> = []
    var onPreview: ((DailyTargets, Set<MacroLever>) -> Void)? = nil
    var onSaved: (() -> Void)? = nil
    private var editingGoal: Bool { intent != .review }
    private var title: String {
        if preview != nil { return "Customise targets" }
        switch intent {
        case .goal: return "Edit goal"
        case .macros: return "Macro targets"
        case .review: return "Customise targets"
        }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var committing = false
    @State private var positioned = false
    @State private var direction: CoachGoal = .maintain
    @State private var pace = 0.2
    @State private var weight = ""
    @State private var startText = ""
    @State private var rateDraft: String?
    @State private var weeksDraft: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var baseline = ""
    @State private var estimating = false
    @State private var weekday = 2
    @State private var showGoal = false
    @State private var showEvidence = false
    @State private var selected: MacroPreset?
    @State private var locked: Set<MacroLever> = []
    private struct SliderStart {
        let macros: MacroTargets
        let protein: ProteinTargetInput
        let basis: ProteinBasis?
        let fat, carbs: String
    }
    @State private var sliderStart: SliderStart?

    private func isLocked(_ field: Field) -> Bool {
        field.lever.map(locked.contains) ?? false
    }

    private var editingActions: some View {
        HStack(spacing: 12) {
            Button {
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
            } label: {
                Label("Clear value", systemImage: "delete.left").labelStyle(.iconOnly).frame(width: 44, height: 44)
            }.accessibilityIdentifier("weekly.clearValue")
            Spacer()
            if let next = nextField {
                Button { editingField = next } label: {
                    Label("Next", systemImage: "chevron.down").labelStyle(.iconOnly).frame(width: 44, height: 44)
                }.accessibilityIdentifier("weekly.nextField")
            }
            Button { editingField = nil } label: {
                Text("Done").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier(prefix + ".keyboard.done")
        }
        .font(.body.weight(.semibold)).padding(.horizontal, 16)
        .background(.regularMaterial)
    }

    private var nextField: Field? {
        guard let editingField else { return nil }
        return Field.allCases.drop(while: { $0 != editingField }).dropFirst().first {
            !isLocked($0) && ($0 != .baseline || (preview == nil && showGoal && proposal?.coach.supportedExpenditure == nil)) &&
                ($0 != .weeks || bounds != nil)
        }
    }
    @State private var customEnergy = false
    @State private var initialSettings: CoachSettings?
    @State private var lastConfiguration: CoachSettings?
    // Compare with the populated form, including automatic review suggestions.
    // Keep raw text so invalid and partial values are protected as well.
    private struct Draft: Equatable {
        let calories, protein, fat, carbs, fiber, baseline, weight, start: String
        let perKg: Bool
        let basis: ProteinBasis?
        let direction: CoachGoal
        let pace: Double
        let rateDraft, weeksDraft: String?
        let weekday: Int
        let locked: Set<MacroLever>
    }
    private var draft: Draft {
        Draft(calories: calories, protein: protein.value, fat: fat, carbs: carbs, fiber: fiber,
              baseline: baseline, weight: weight, start: startText, perKg: perKg, basis: savedBasis,
              direction: direction, pace: pace, rateDraft: rateDraft, weeksDraft: weeksDraft, weekday: weekday, locked: locked)
    }
    @State private var initialDraft: Draft?
    @State private var confirmDiscard = false
    @State private var confirmReplacement = false
    @State private var originalTargets: DailyTargets?
    private var replacement: String? {
        if preview != nil || !editingGoal { return nil }
        if originalTargets != nil { return "Saving ends the temporary adjustment and applies the targets shown here." }
        if initialSettings?.targetDate != nil && configuration.targetDate == nil {
            return "The new goal or pace replaces your saved goal date. Weekly reviews will use your new pace."
        }
        if initialSettings?.manualTargets == true && configuration.manualTargets != true {
            return "Saving a weight goal ends manual mode. Weekly reviews can suggest changes to your targets."
        }
        return nil
    }
    private var hasEdits: Bool { initialDraft.map { $0 != draft } ?? false }
    private var prefix: String { intent == .goal ? "goal" : "weekly" }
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
        var value = initialSettings ?? store.settings
        if locked != (value.lockedMacros ?? []) { value.lockedMacros = locked }
        guard preview == nil else { return value }
        if let initialDraft, direction == initialDraft.direction, weight == initialDraft.weight,
           pace == initialDraft.pace, startText == initialDraft.start, baseline == initialDraft.baseline,
           weekday == initialDraft.weekday { return value }
        let changedGoal = direction != value.goal || targetWeight != value.goalWeight || pace != value.rate
        if changedGoal {
            value.manualTargets = false
            value.targetDate = nil
            if direction == .maintain {
                value.maintenanceWeight = value.maintenanceWeight ?? proposal?.referenceKg
            } else {
                value.maintenanceWeight = nil
                value.automatic = false
            }
        }
        value.goal = direction
        value.rate = pace
        value.baseline = Int(baseline)
        value.goalWeight = targetWeight
        if weekday != (value.reviewWeekday ?? WeeklyPlan.weekday(on: today)) { value.reviewWeekday = weekday }
        if changedGoal || initialDraft.map({ startText != $0.start }) == true {
            value.planningWeight = planningWeight
        }
        return value
    }
    private var validSettings: Bool {
        if preview != nil { return daily != nil }
        return (baseline.isEmpty || Coach.energyRange.contains(Int(baseline) ?? 0)) &&
        (direction == .maintain || equationError == nil)
    }
    private var maintenance: Double? {
        proposal?.coach.forecastMaintenance(baseline: Int(baseline))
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
                        if originalTargets != nil {
                            Label("You’re editing your regular targets. Saving ends the temporary adjustment.", systemImage: "clock")
                                .font(.subheadline).foregroundStyle(theme.muted)
                        }
                        if intent == .review {
                            let changes = validCalories && validMacros && validSettings
                                ? editedTargets.reviewChanges(from: proposal.current)
                                : "Check the highlighted values."
                            Text("\(proposal.nutritionDays) of 7 days logged · \(changes)")
                                .font(.subheadline.weight(.medium)).foregroundStyle(theme.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("weekly.change")
                        }
                        energyCard(proposal, proxy: proxy).id("energy")
                        macrosCard(proposal).id("macros")
                            .onAppear {
                                if intent == .macros && !positioned {
                                    positioned = true
                                    proxy.scrollTo("macros", anchor: .top)
                                }
                            }
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Additional").font(.title3.bold())
                            nutrient(.fiber, title: "Fibre", color: theme.fibre, text: $fiber)
                        }.panel()
                        Text(preview == nil ? "Targets apply from today." : "Changes update your preview. Start the plan to save them.")
                            .font(.footnote).foregroundStyle(theme.muted)
                    }.padding(.horizontal, 16).padding(.vertical, 10)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: editingField) { old, field in
                if let field, field.isEquation {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                        proxy.scrollTo(field, anchor: .center)
                    }
                } else if old?.isEquation == true && field == nil && !typeSize.isAccessibilitySize {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo("energy", anchor: .top) }
                }
            }
        }
        .background(theme.bg)
        .foregroundStyle(theme.ink)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") {
                    if hasEdits { confirmDiscard = true }
                    else { dismiss() }
                }.accessibilityIdentifier("targets.close")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showEvidence = true } label: { Image(systemName: "info.circle") }
                    .accessibilityLabel("Weekly review and calculations")
            }
            if editingGoal {
                ToolbarItem(placement: .confirmationAction) {
                    Button(preview == nil ? "Save" : "Update preview") {
                        if replacement != nil { confirmReplacement = true } else { finish(.apply) }
                    }
                        .disabled(!validSettings || !validCalories || !validMacros)
                        .accessibilityIdentifier("goal.save")
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if editingField != nil { editingActions.background { QuantityEditingArea() } }
            else if !editingGoal { actions }
            else if let saveError { Text(saveError).font(.footnote).foregroundStyle(.red).padding().background(.regularMaterial) }
        }
        .modifier(ReviewDismissalProtection(needsConfirmation: hasEdits && !committing))
        .alert("Discard changes?", isPresented: $confirmDiscard) {
            Button("Keep editing", role: .cancel) {}
            Button("Discard changes", role: .destructive) { dismiss() }
        }
        .alert("Change your saved goal?", isPresented: $confirmReplacement) {
            Button("Cancel", role: .cancel) {}
            Button("Save") { finish(.apply) }
        } message: { Text(replacement ?? "") }
        .onAppear { if proposal == nil { refresh() } }
        .onChange(of: configuration) { _, value in
            let previous = lastConfiguration
            lastConfiguration = value
            guard validSettings, let proposal, let previous,
                  previous.goal != value.goal || previous.rate != value.rate || previous.baseline != value.baseline ||
                  previous.goalWeight != value.goalWeight || (proposal.referenceKg == nil && previous.planningWeight != value.planningWeight) else { return }
            let next = value == initialSettings ? proposal.coach.target :
                Coach.result(weights: store.weights, calories: store.coachCalories(through: today),
                             settings: value, today: today).target
            let preserveIntake = previous.goalWeight != value.goalWeight && daily != nil && daily != recommendation
            recommendation = next
            if !customEnergy && !preserveIntake {
                let candidate = next ?? proposal.current.calories
                if let candidate, daily != candidate { setEnergy(candidate, manual: false) }
                if candidate == nil { calories = "" }
            }
        }
        .sheet(isPresented: $estimating) {
            MaintenanceCalculator(weight: startKg ?? proposal?.referenceKg) { estimate, kg in
                baseline = String(estimate)
                if startKg == nil && direction != .maintain { startText = PortionUnit.format(kg) }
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
                            Text("Changing calories adjusts unlocked macros. Enter individual grams for a custom split. Fibre stays separate.")
                        }
                        Section("Slider guides") {
                            Text("The adult protein allowance is 0.8 g/kg per day. Around 1.6 g/kg is a reference for muscle gain with resistance training. Individual needs vary.")
                            Text("Adult reference ranges are 20–35% of calories from fat and 45–65% from carbs. The UK fibre target is 30 g a day.")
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
        showGoal = intent == .goal && (settings.goalWeight == nil || settings.baseline == nil)
        recommendation = preview?.calories ?? value.coach.target
        originalTargets = editingGoal && preview == nil ? store.weeklyPlan?.temporaryReturn?.original : nil
        let start = preview ?? originalTargets ?? (editingGoal ? value.current : value.suggested)
        calories = start.calories.map(String.init) ?? ""
        customEnergy = start.calories != nil && start.calories != recommendation
        locked = preview == nil ? settings.lockedMacros ?? [] : previewLocks
        savedBasis = start.proteinBasis
        protein = ProteinTargetInput(grams: start.macros?.protein)
        fat = PortionUnit.format(start.macros?.fat)
        carbs = PortionUnit.format(start.macros?.carbs)
        fiber = PortionUnit.format(start.macros?.fiber)
        selected = nil
        lastConfiguration = configuration
        initialDraft = draft
    }

    @ScaledMetric(relativeTo: .largeTitle) private var calorieFieldWidth: CGFloat = 86
    @ScaledMetric(relativeTo: .body) private var equationColumnWidth: CGFloat = 60
    @State private var cardWidth: CGFloat = 0

    private var targetRow: AnyLayout {
        typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
    }

    private func energyCard(_ proposal: WeeklyProposal, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            targetRow {
                Text("Calories").font(.title3.bold())
                if typeSize < .xxLarge { Spacer(minLength: 0) }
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
            let stackBalance = typeSize >= .xxLarge || cardWidth < 280
            let balanceLayout = stackBalance ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : targetRow
            balanceLayout {
                let unitsLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
                unitsLayout {
                    TextField("Set", text: Binding(get: { calories }, set: { input in
                        guard input != calories else { return }
                        calories = input
                        customEnergy = true
                        rateDraft = nil
                        weeksDraft = nil
                        if let number = Int(input), Coach.energyRange.contains(number) {
                            setEnergy(number, manual: true)
                        }
                    }))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .keyboardType(.numberPad).focused($editingField, equals: .calories)
                    .frame(width: typeSize.isAccessibilitySize ? nil : calorieFieldWidth)
                    .minimumScaleFactor(0.75)
                    .accessibilityLabel("Daily calories").accessibilityIdentifier(prefix + ".calories")
                    Text("kcal/day").font(.subheadline).foregroundStyle(theme.muted)
                }
                if preview == nil, let daily, let maintenance {
                    if !stackBalance { Spacer(minLength: 0) }
                    let delta = daily - Int(maintenance.rounded())
                    Text(delta == 0 ? "Maintenance" : "\(abs(delta)) " + (delta > 0 ? "surplus" : "deficit"))
                        .font(.subheadline.bold()).foregroundStyle(theme.accent)
                        .accessibilityIdentifier("targets.balance")
                }
            }.monospacedDigit()
            VStack(spacing: 0) {
                Slider(value: Binding(get: { Double(daily ?? recommendation ?? 2200) },
                                      set: { setEnergy(Int($0.rounded()), manual: true) }),
                       in: 1500...5000, step: 10, onEditingChanged: { dragging in
                           if dragging { editingField = nil }
                           // Repeatedly scaling already rounded grams can change the split during a drag.
                           sliderStart = dragging ? SliderStart(macros: editedTargets.macros ?? MacroTargets(),
                                                               protein: protein, basis: savedBasis, fat: fat, carbs: carbs) : nil
                       })
                    .accessibilityLabel("Daily calories")
                    .accessibilityValue(daily.map { "\($0) kcal" } ?? "Not set")
                    .accessibilityIdentifier("targets.energySlider")
                let limits = HStack {
                    Text("1,500")
                    Spacer()
                    Text("5,000")
                }
                Group {
                    if let maintenance, !showGoal || proposal.coach.supportedExpenditure != nil {
                        let label = Text("Maintenance \(Int(maintenance.rounded())) kcal")
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text("1,500")
                                Spacer(minLength: 4)
                                label
                                Spacer(minLength: 4)
                                Text("5,000")
                            }
                            VStack(spacing: 4) {
                                limits
                                label
                            }
                        }
                    } else { limits }
                }.font(.caption).foregroundStyle(theme.muted)
            }
            if intent != .macros { TargetGuidance() }
            if !validCalories { Text("Enter 1,500–5,000 kcal or clear the field.").font(.footnote).foregroundStyle(.red) }
            if preview == nil && proposal.coach.expenditure != nil && proposal.coach.supportedExpenditure == nil {
                Text("Diary estimate outside 1,500–5,000 kcal/day. Check your entries or set manual maintenance for the forecast.")
                    .font(.footnote).foregroundStyle(theme.muted)
                    .accessibilityIdentifier("goal.maintenanceRange")
            }
            if intent == .review && (initialSettings?.targetDate != nil || initialSettings?.manualTargets == true) {
                Text(initialSettings?.manualTargets == true ? "Your plan stays in manual mode." : "Your saved goal date stays the same.")
                    .font(.footnote).foregroundStyle(theme.muted)
            } else if preview == nil {
                WeightForecastView(today: today, weight: direction == .maintain ? proposal.referenceKg : startKg,
                                   maintenance: maintenance, calories: daily, goal: targetWeight,
                                   direction: direction, pace: forecastPace, manualStart: planningWeight != nil,
                                   showPlan: $showGoal) {
                    // A partial edit can remove or restore the graph above the focused field.
                    // Measure in card coordinates so scrolling itself never triggers another scroll.
                    equation.onGeometryChange(for: CGFloat.self) {
                        $0.frame(in: .named("energyCard")).minY
                    } action: { _ in
                        if let field = editingField, field.isEquation {
                            proxy.scrollTo(field, anchor: .center)
                        }
                    }
                }
                if showGoal {
                    Divider()
                    goalControls
                }
            }
        }
        .coordinateSpace(name: "energyCard")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
        .panel()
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
        guard customEnergy, direction != .maintain, let daily, daily != recommendation, let maintenance else { return nil }
        return IntakePace(maintenance: maintenance, calories: daily)
    }

    private var forecastPace: Double {
        guard equationError == nil, !direction.isReached(weight: proposal?.referenceKg, goal: targetWeight) else { return 0 }
        if let intakePace { return intakePace.planRate(for: direction) ?? 0 }
        return pace
    }

    private func setEquationPace(_ newRate: Double) {
        pace = newRate
        customEnergy = false
        let reached = direction.isReached(weight: proposal?.referenceKg, goal: targetWeight)
        guard let maintenance, let target = IntakePace.calories(maintenance: maintenance, rate: newRate,
                                                               direction: reached ? .maintain : direction) else { return }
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
        return abs(abs(startKg - targetWeight) - g * n / 1000) < 1e-8 ? "=" : "→"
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
            Text(label).font(.caption2.weight(.medium)).foregroundStyle(theme.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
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
        .background(theme.accent.opacity(field == .weight ? 0.13 : 0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay { if editingField == field { RoundedRectangle(cornerRadius: 12).stroke(theme.accent, lineWidth: 1.5) } }
        .contentShape(Rectangle()).onTapGesture { editingField = field }
        .id(field)
    }

    private var equation: some View {
        VStack(alignment: .leading, spacing: 6) {
            let inline = AnyLayout(HStackLayout(spacing: 4))
            let stacked = AnyLayout(VStackLayout(spacing: 4))
            let compact = typeSize >= .xxLarge || cardWidth < 4 * equationColumnWidth + 60
            let pair = typeSize.isAccessibilitySize || cardWidth < 2 * equationColumnWidth + 24 ? stacked : inline
            let start = equationField(.start, "Start · kg", "Starting weight in kilograms", startText) { updateEndpoint(.start, $0) }
            let goal = equationField(.weight, "Goal · kg", "Goal weight in kilograms", weight) { updateEndpoint(.weight, $0) }
            let sign = (intakePace?.direction ?? direction) == .gain ? "+" : "−"
            let rate = equationField(.pace, "g/week", "Grams per week", shownPace) { text in
                rateDraft = text
                weeksDraft = nil
                if let grams = decimal(text), WeightEquation.paceRange.contains(grams / 1000) { setEquationPace(grams / 1000) }
            }
            let weeks = equationField(.weeks, "Weeks", "Weeks to goal", shownWeeks) { text in
                weeksDraft = text
                rateDraft = nil
                if let n = decimal(text), let solved = WeightEquation.pace(start: startKg, goal: targetWeight, weeks: n, direction: direction) {
                    setEquationPace(solved)
                }
            }.disabled(bounds == nil)
            Group {
                if compact {
                    if typeSize.isAccessibilitySize, let startKg, let targetWeight {
                        Text(PortionUnit.format(startKg) + " kg → " + PortionUnit.format(targetWeight) + " kg")
                            .font(.subheadline.bold()).monospacedDigit()
                    }
                    pair { start; Image(systemName: "arrow.right").accessibilityHidden(true); goal }
                    pair { HStack(spacing: 4) { Text(sign); rate }; Text("×"); weeks }
                } else {
                    inline { start; Text(sign); rate; Text("×"); weeks; Text(equality); goal }
                }
            }.font(.subheadline.weight(.semibold))
            if let equationError {
                Text(equationError).font(.footnote).foregroundStyle(.red)
            }
            if let intakePace, intakePace.direction == direction, intakePace.planRate(for: direction) == nil, equationError == nil {
                Text("This pace is outside your plan’s range.")
                    .font(.footnote).foregroundStyle(theme.muted)
            }
            if planningWeight != nil {
                targetRow {
                    Text("Planning weight only. Progress uses recorded weigh-ins.").foregroundStyle(theme.muted)
                    if typeSize < .xxLarge { Spacer(minLength: 4) }
                    Button("Reset") { updateEndpoint(.start, PortionUnit.format(proposal?.referenceKg)) }
                        .buttonStyle(.plain).foregroundStyle(theme.accent)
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
            let goalPicker = Picker("Goal", selection: $direction) {
                ForEach([CoachGoal.lose, .maintain, .gain], id: \.self) { Text($0.name).tag($0) }
            }
            if typeSize.isAccessibilitySize {
                goalPicker.pickerStyle(.menu).accessibilityLabel("Goal")
            } else {
                goalPicker.pickerStyle(.segmented)
            }
            if proposal?.coach.supportedExpenditure == nil {
                input("Maintenance, kcal/day", $baseline, .baseline, "goal.baseline")
                Button {
                    editingField = nil
                    estimating = true
                } label: {
                    Label("Estimate maintenance", systemImage: "function")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
                .accessibilityIdentifier("goal.estimate")
            }
            targetRow {
                Text("Review day").font(.subheadline)
                if typeSize < .xxLarge { Spacer(minLength: 0) }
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
        targetRow {
            Text(title).font(.subheadline)
            if typeSize < .xxLarge { Spacer(minLength: 0) }
            TextField("Optional", text: text)
                .multilineTextAlignment(typeSize >= .xxLarge ? .leading : .trailing)
                .frame(width: typeSize >= .xxLarge ? nil : 100)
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
            let buttons = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
            let unchanged = proposal != nil && validCalories && validMacros && validSettings && !hasChanges
            buttons {
                Button { finish(.keep) } label: {
                    Text(unchanged ? "Finish review" : "Keep current").frame(maxWidth: .infinity)
                }
                .ainsiActionStyle(prominent: unchanged)
                .accessibilityIdentifier("targets.keep")
                if !unchanged {
                    Button { finish(.apply) } label: {
                        Text("Apply targets").frame(maxWidth: .infinity)
                    }
                    .modifier(ProminentAction(palette: .positive))
                    .disabled(!validCalories || !validMacros || proposal == nil || !validSettings || !hasChanges)
                    .accessibilityIdentifier("targets.apply")
                }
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
        guard validMacros else { return }
        apply(selected, at: value)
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

    private func apply(_ choice: MacroPreset?, at energy: Int) {
        let current = sliderStart?.macros ?? editedTargets.macros ?? MacroTargets()
        guard let result = current.adjustedForCalories(energy, kg: proposal?.referenceKg, preset: choice, locked: locked),
              let macros = result.targets.macros else {
            // A drag can pass through a feasible split before ending at an
            // impossible one. Restore the user's inputs, not an intermediate step.
            if let sliderStart {
                protein = sliderStart.protein
                savedBasis = sliderStart.basis
                fat = sliderStart.fat
                carbs = sliderStart.carbs
            }
            return
        }
        selected = result.preset
        updateUnlocked(macros, preset: result.preset == nil ? nil : result.targets)
    }

    private func macrosCard(_ proposal: WeeklyProposal) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Macros").font(.title3.bold())
                Spacer()
                if selected == nil, !protein.value.isEmpty || !fat.isEmpty || !carbs.isEmpty {
                    Text("Custom").font(.caption.bold()).foregroundStyle(theme.muted)
                }
            }
            if let daily {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { presetButtons(daily) }.fixedSize()
                    VStack(alignment: .leading, spacing: 6) { presetButtons(daily) }
                }
                if !locked.isEmpty {
                    let names = [(.protein as MacroLever, "protein"), (.fat, "fat"), (.carbs, "carbs")]
                        .filter { locked.contains($0.0) }.map { $0.1 }.joined(separator: " and ")
                    Text(locked.count >= 2 ? "Unlock one of the locked macros (\(names)) to adjust the sliders." : "Unlock \(names) to extend the other sliders’ range.")
                        .font(.footnote).foregroundStyle(theme.muted)
                } else if protein.value.isEmpty && fat.isEmpty && carbs.isEmpty {
                    Text("Choose a preset or enter grams below.").font(.footnote).foregroundStyle(theme.muted)
                } else if locked.isEmpty, selected == .balanced, proteinBasis == nil {
                    Text(proposal.referenceKg == nil ? "Log your weight for a protein target in g/kg." : "Protein starts at 20% to stay within the reference range.")
                        .font(.footnote).foregroundStyle(theme.muted)
                }
            } else if let idea = MacroSuggestion(calories: nil, kg: proposal.referenceKg) {
                Button("Use 1.6 g/kg · " + PortionUnit.macroGrams(idea.protein) + " g protein") {
                    editingField = nil
                    savedBasis = idea.basis
                    protein = ProteinTargetInput(grams: idea.protein)
                }.font(.subheadline.bold()).ainsiActionStyle().disabled(locked.contains(.protein))
                Text("Set calories to use presets.").font(.footnote).foregroundStyle(theme.muted)
            } else {
                Text("Set calories to use presets.").font(.footnote).foregroundStyle(theme.muted)
            }
            // The macro editor opens scrolled past the calories card.
            if intent == .macros { TargetGuidance() }
            nutrient(.protein, title: "Protein", color: theme.protein, text: $protein.value)
            Divider()
            nutrient(.fat, title: "Fat", color: theme.fat, text: $fat)
            Divider()
            nutrient(.carbs, title: "Carbs", color: theme.carbs, text: $carbs)
            if !validMacros {
                Text(perKg && proteinBasis == nil ? "Log a recent weight or switch to grams and enter a daily amount." : "Use 0–1,000 g or clear the field.")
                    .foregroundStyle(.red).font(.footnote)
            }
            if let m = editedTargets.macros, let p = m.protein, let f = m.fat, let c = m.carbs {
                let total = Int((4 * p + 9 * f + 4 * c).rounded())
                if daily.map({ abs($0 - total) > 1 }) ?? true {
                    CardPair(spacing: 4) {
                        Text("Energy from macros")
                    } trailing: {
                        Text("\(total) kcal").bold()
                    }.font(.subheadline).foregroundStyle(theme.muted)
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

    private func presetButtons(_ energy: Int) -> some View {
        ForEach(MacroPreset.allCases) { choice in
            Button {
                editingField = nil
                apply(choice, at: energy)
            } label: {
                Text(choice.title).font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 10).frame(minHeight: 44)
                    .foregroundStyle(selected == choice ? theme.heroInk : theme.accent)
                    .background(selected == choice ? theme.hero : theme.bg, in: Capsule())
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
            targetRow {
                HStack(spacing: 5) {
                    Text(title).font(.headline)
                    if let lever = field.lever {
                        Button {
                            editingField = nil
                            if pinned { locked.remove(lever) } else { locked.insert(lever) }
                            selected = nil
                        } label: {
                            Image(systemName: pinned ? "lock.fill" : "lock.open")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(pinned ? theme.accent : theme.muted)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(amount == nil && !pinned)
                        .accessibilityLabel((pinned ? "Unlock " : "Lock ") + title)
                        .accessibilityIdentifier(prefix + "." + field.rawValue + ".lock")
                    }
                }
                if typeSize < .xxLarge { Spacer(minLength: 0) }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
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
                    .minimumScaleFactor(0.75)
                    .frame(minWidth: 60, maxWidth: typeSize >= .xxLarge ? nil : 104, minHeight: 44)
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
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .disabled(pinned)
                        .accessibilityLabel("Protein unit")
                        .accessibilityValue(byKg ? "Grams per kilogram" : "Grams per day")
                        .accessibilityIdentifier("weekly.protein.unit")
                    } else {
                        HStack(spacing: 3) {
                            Text("g").font(.subheadline).foregroundStyle(theme.muted)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2).hidden()
                        }.frame(minWidth: 44)
                    }
                }
            }
            if let secondary {
                Text(secondary).font(.subheadline).monospacedDigit().foregroundStyle(theme.muted)
                    .accessibilityIdentifier(prefix + "." + field.rawValue + ".reference")
            }
            GuidedSlider(value: Binding(get: { min(maxValue, amount ?? 0) },
                                        set: { changeMacro(field, grams: $0) }),
                         maximum: maxValue, guide: guide, marks: marks, color: color,
                         identifier: prefix + "." + field.rawValue,
                         label: title, reading: (amount.map { (field == .fiber ? PortionUnit.format($0) : PortionUnit.macroGrams($0)) + " g" } ?? "not set"),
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
        guard protein.select(perKg: rate, weight: proteinBasis?.usedKg ?? proposal?.referenceKg) else { return }
        selected = nil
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
            let source = proposal?.coach.recentWeighIns == 1 ? " kg (1 weigh-in)" : " kg average"
            return other + " · " + PortionUnit.format(kg) + source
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
            CardPair(alignment: .top) {
                coverageMetric("Nutrition", days: proposal.nutritionDays)
            } trailing: {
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
                        .disabled(!validCalories || !validMacros || hasEdits)
                    }
                    Text("Mark these days before editing targets.")
                        .font(.caption).foregroundStyle(theme.muted)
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
            Text("Fasting counts as zero. Missing and incomplete days are excluded.")
        }
    }

    private func coverageMetric(_ label: String, days: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(days) of 7 days").font(.headline)
            Text(label).font(.caption).foregroundStyle(theme.muted)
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
                    .font(.footnote).foregroundStyle(theme.muted)
            }
            DisclosureGroup("How the estimate works") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The model uses 2–4 weeks of data, not just the seven days above. It needs at least 6 weigh-ins spanning 14 days, gaps of no more than a week, and a weigh-in from the past 7 days.")
                    Text("Intake must be known for at least 80% of the days between the first and last morning weigh-ins. Missing and incomplete days are excluded. Days marked Fasting count as zero.")
                    Text("Daily expenditure starts with average intake minus daily weight change in kg × 7,700. We smooth these estimates so a single day has less impact. After a week of new data, the previous estimate carries half the weight.")
                    Text("Until there’s enough history, we use your starting maintenance calories. Goal progress uses your average weight over the past 7 days.")
                    Text("Water, body composition and logging accuracy affect the estimate. The 7,700 factor is approximate. If you enable automatic adjustments while maintaining, weekly reviews can update your targets inside the range.")
                }
                .font(.footnote).foregroundStyle(theme.muted).padding(.vertical, 8)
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
                            Text(summary(entry.applied)).font(.footnote).foregroundStyle(theme.muted)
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
        if let onPreview {
            onPreview(editedTargets, locked)
            dismiss()
            return
        }
        guard initialSettings == store.settings,
              !editingGoal || originalTargets == store.weeklyPlan?.temporaryReturn?.original else {
            saveError = "Your settings changed. Close and reopen to see your latest targets."
            return
        }
        if let proposal, proposal != store.weeklyProposal(today: today) {
            let preserveEdits = hasEdits
            if preserveEdits { self.proposal = store.weeklyProposal(today: today) }
            else { refresh() }
            saveError = preserveEdits ? "Your diary changed. Check the updated estimate and your edits before confirming." :
                "Your diary changed. Check the refreshed proposal before confirming."
            return
        }
        var chosen = configuration
        if editingGoal, chosen.targetDate == nil, chosen.manualTargets != true,
           editedTargets.calories != (originalTargets ?? proposal?.current)?.calories,
           let linkedRate = intakePace?.planRate(for: direction) {
            chosen.rate = linkedRate
        }
        guard !committing else { return }
        committing = true
        if store.finishWeeklyReview(decision, targets: decision == .apply ? editedTargets : nil, today: today,
                                    configuration: chosen, recordReview: !editingGoal) {
            onSaved?()
            dismiss()
        } else {
            committing = false
            saveError = store.error ?? "Your review could not be saved. Please try again."
        }
    }
}

/// Keep reference marks independent of target selection, editing and macro locks.
private struct GuidedSlider: View {
    @Environment(\.ainsiTheme) private var theme
    @Binding var value: Double
    let maximum: Double
    let guide: NutrientGuide
    let marks: [Double]
    let color: Color
    let identifier: String
    let label: String
    let reading: String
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
        Circle().fill(filled ? color : theme.panel)
            .overlay(Circle().strokeBorder(color, lineWidth: 1.5))
            .frame(width: 8, height: 8).accessibilityHidden(true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            control.tint(color).disabled(disabled)
                .accessibilityLabel(label)
                .accessibilityValue(reading)
                .accessibilityIdentifier(identifier + ".slider")
            if let first = marks.first, let last = marks.last {
                let display = guide == .fiber ? PortionUnit.format : PortionUnit.macroGrams
                legend(first: display(first), last: display(last))
                    .font(.caption).monospacedDigit().foregroundStyle(theme.muted)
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
            CardPair(spacing: 4) {
                Text(guide == .fat ? "20–35% of calories" : "45–65% of calories")
            } trailing: {
                Text(first + "–" + last + " g").fontWeight(.semibold)
            }
        case .fiber:
            CardPair(spacing: 4) {
                Text("UK adult target")
            } trailing: {
                Text(first + " g/day").fontWeight(.semibold)
            }
        }
    }

    private func proteinMark(_ name: String, _ rate: String, _ grams: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                marker(filled: rate == "1.6")
                Text(name).fontWeight(.semibold).foregroundStyle(theme.ink)
            }
            Text(rate + " g/kg · " + grams + " g")
        }.fixedSize(horizontal: false, vertical: true)
    }
}

struct MaintenanceCalculator: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sex: StartingMaintenance.Sex?
    @State private var age = ""
    @State private var height = ""
    @State private var weight: String
    @State private var activity = StartingMaintenance.Activity.light
    let apply: (Int, Double) -> Void

    init(weight: Double?, apply: @escaping (Int, Double) -> Void) {
        _weight = State(initialValue: PortionUnit.format(weight))
        self.apply = apply
    }

    private var inputs: StartingMaintenance? {
        guard let sex, let age = Int(age), let cm = MacroTargets.parse(height),
              let kg = MacroTargets.parse(weight) else { return nil }
        return StartingMaintenance(age: age, height: cm, weight: kg, sex: sex, activity: activity)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Sex", selection: $sex) {
                        Text("Choose").tag(StartingMaintenance.Sex?.none)
                        ForEach(StartingMaintenance.Sex.allCases, id: \.self) { value in
                            Text(value.rawValue).tag(Optional(value))
                        }
                    }
                    .pickerStyle(.menu).accessibilityIdentifier("maintenance.sex")
                    number("Age", "years", $age, "age")
                    number("Height", "cm", $height, "height")
                    number("Weight", "kg", $weight, "weight")
                } footer: {
                    Text("For adults. Only the calorie estimate is saved as maintenance.")
                }
                Section {
                    Picker("Activity", selection: $activity) {
                        ForEach(StartingMaintenance.Activity.allCases, id: \.self) { value in
                            Text(value.title).tag(value)
                        }
                    }
                    .pickerStyle(.menu).accessibilityIdentifier("maintenance.activity")
                } footer: {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(activity.detail)
                        Text("Mifflin–St Jeor estimates resting energy. Your activity multiplier is ×\(activity.rawValue, specifier: "%.1f"). Diary estimates take over once you have enough data.")
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Group {
                    if let kcal = inputs?.kcal {
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent("Maintenance", value: "\(kcal) kcal/day")
                                .accessibilityIdentifier("maintenance.preview")
                                .font(.headline).monospacedDigit()
                            TargetGuidance()
                        }
                    } else if !age.isEmpty && !height.isEmpty && !weight.isEmpty && sex != nil {
                        Text(validationMessage).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding().frame(maxWidth: .infinity).background(.regularMaterial)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Estimate maintenance").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") {
                        guard let inputs, let kcal = inputs.kcal else { return }
                        apply(kcal, inputs.weight)
                        dismiss()
                    }
                    .disabled(inputs?.kcal == nil).accessibilityIdentifier("maintenance.use")
                }
            }
        }
    }

    private var validationMessage: String {
        if !(18...120).contains(Int(age) ?? 0) { return "Enter an age between 18 and 120." }
        if !(100...250).contains(MacroTargets.parse(height) ?? 0) { return "Enter a height between 100 and 250 cm." }
        if !Coach.weightRange.contains(MacroTargets.parse(weight) ?? 0) { return "Enter a weight between 35 and 350 kg." }
        return "This estimate falls outside the supported range of 1,500–5,000 kcal/day."
    }

    private func number(_ name: String, _ unit: String, _ text: Binding<String>, _ id: String) -> some View {
        LabeledContent(name) {
            HStack {
                TextField("Required", text: text)
                    .keyboardType(id == "age" ? .numberPad : .decimalPad)
                    .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                    .accessibilityLabel("\(name), \(unit)").accessibilityIdentifier("maintenance." + id)
                Text(unit).foregroundStyle(.secondary).fixedSize()
            }
        }
    }
}
