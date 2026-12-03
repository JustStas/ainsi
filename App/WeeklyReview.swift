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

struct ProgrammeCard: View {
    @EnvironmentObject private var store: Diary
    @State private var sheet: Sheet?
    let today: String

    private enum Sheet: String, Identifiable {
        case review, goal
        var id: String { rawValue }
    }

    private var goalDescription: String {
        let settings = store.settings
        if settings.goal == .maintain { return "Weight maintenance" }
        let goal = settings.goal == .lose ? "Weight loss" : "Weight gain"
        let weight = settings.goalWeight.map { " to \(PortionUnit.format($0)) kg" } ?? ""
        return "\(goal)\(weight) · \(PortionUnit.format(settings.rate)) kg/week"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Weekly review", systemImage: "scope").font(.headline)
                Spacer()
                Button("Edit goal") { sheet = .goal }
                    .font(.subheadline.weight(.semibold))
                    .ritmActionStyle()
                    .accessibilityIdentifier("goal.edit")
            }
            Text(goalDescription).font(.subheadline).foregroundStyle(Theme.muted)
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    if let next = store.weeklyPlan?.nextReviewDay {
                        Text(next == today ? "Due today" : next < today ? "Due \(reviewDate(next))" : "Next review \(reviewDate(next))")
                            .font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("weekly.next")
                    } else {
                        Text("Review your targets weekly").font(.subheadline.weight(.semibold))
                    }
                    if let last = store.weeklyPlan?.reviews.last {
                        Text("\(reviewDecision(last.decision)) · \(reviewDate(last.day))")
                            .font(.caption).foregroundStyle(Theme.muted)
                            .accessibilityIdentifier("weekly.last")
                    }
                }
                Spacer(minLength: 12)
                Button(store.targets(on: today)?.calories == nil ? "Set targets" : "Review") { sheet = .review }
                    .font(.subheadline.weight(.semibold))
                    .ritmActionStyle(prominent: (store.weeklyPlan?.nextReviewDay ?? today) <= today)
                    .accessibilityIdentifier("weekly.open")
            }
        }
        .panel()
        .sheet(item: $sheet) { item in
            NavigationStack {
                switch item {
                case .review: WeeklyReview(today: today)
                case .goal: GoalEditor(settings: store.settings)
                }
            }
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
        case calories, protein, fat, carbs, fiber

        var next: Field? { Self.allCases.drop(while: { $0 != self }).dropFirst().first }
    }

    private var calorieInput: String { calories.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validCalories: Bool {
        calorieInput.isEmpty || Coach.energyRange.contains(Int(calorieInput) ?? 0)
    }
    private var perKg: Bool { protein.perKg }
    private var proteinBasis: ProteinBasis? {
        perKg ? proposal?.proteinBasis(rate: MacroTargets.parse(protein.value)) : nil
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

    var body: some View {
        Form {
            if let proposal {
                recommendation(proposal)
                targetSection(proposal)
                coverageSection(proposal)
                coachSection(proposal)
                scheduleSection
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("Weekly review")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItemGroup(placement: .keyboard) {
                Button("Clear value") {
                    switch editingField {
                    case .calories: calories = ""
                    case .protein: protein.value = ""
                    case .fat: fat = ""
                    case .carbs: carbs = ""
                    case .fiber: fiber = ""
                    case nil: break
                    }
                }.accessibilityIdentifier("weekly.clearValue")
                Spacer()
                if let next = editingField?.next {
                    Button("Next") { editingField = next }.accessibilityIdentifier("weekly.nextField")
                }
                Button("Done") { editingField = nil }
                    .accessibilityIdentifier("weekly.keyboard.done")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if editingField == nil { actions }
        }
        .onAppear {
            guard proposal == nil else { return }
            refresh()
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
                .disabled(!validCalories || !validMacros || proposal == nil || editedTargets == proposal?.current)
                .accessibilityIdentifier("weekly.apply")
            }
            .controlSize(.large)
            .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.regularMaterial)
    }

    private func refresh() {
        let value = store.weeklyProposal(today: today)
        proposal = value
        calories = value.suggested.calories.map(String.init) ?? ""
        protein = ProteinTargetInput(grams: value.suggested.macros?.protein, rate: value.suggested.proteinBasis?.rate)
        fat = PortionUnit.format(value.suggested.macros?.fat)
        carbs = PortionUnit.format(value.suggested.macros?.carbs)
        fiber = PortionUnit.format(value.suggested.macros?.fiber)
    }

    private func recommendation(_ proposal: WeeklyProposal) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if proposal.canAdapt, let next = proposal.suggested.calories {
                    let change = next - (proposal.current.calories ?? next)
                    Text(proposal.current.calories == nil ? "Suggested: \(next) kcal/day" :
                         change == 0 ? "Keep your current calories" : "Suggested: \(change > 0 ? "+" : "")\(change) kcal/day")
                        .font(.headline)
                    if let expenditure = proposal.coach.expenditure {
                        let goal = proposal.coach.goalReached ? "Goal reached. Maintenance is suggested." :
                            store.settings.goal == .maintain ? "Your goal is maintenance." :
                            "Your goal is to \(store.settings.goal == .lose ? "lose" : "gain") \(PortionUnit.format(store.settings.rate)) kg/week."
                        Text("Estimated maintenance is \(Int(expenditure.rounded())) kcal/day. " + goal)
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                } else if proposal.current.calories == nil, let starting = proposal.suggested.calories {
                    Text("Starting target · \(starting) kcal/day").font(.headline)
                    Text("Based on your maintenance calories and weight goal. A diary-based estimate needs more records.")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                } else {
                    Text("No calorie adjustment").font(.headline)
                    Text(proposal.coach.explanation.hasPrefix("There isn't enough data")
                         ? "A calorie suggestion needs at least two weeks of food and weight records. You can set your own targets now."
                         : proposal.coach.explanation)
                        .font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            .accessibilityIdentifier("weekly.reason")
        } footer: {
            Text("Applying updates calories and macros from today. Both choices schedule your next review.")
        }
    }

    private func targetSection(_ proposal: WeeklyProposal) -> some View {
        Section {
            targetField("Calories, kcal", current: proposal.current.calories.map(String.init),
                        text: $calories, field: .calories)
            if validCalories {
                MacroSuggestionRow(suggestion: MacroSuggestion(calories: Int(calorieInput), kg: proposal.referenceKg),
                                   prefix: "weekly") { split in
                    editingField = nil
                    protein = ProteinTargetInput(grams: split.protein, rate: split.basis?.rate)
                    if let f = split.fat, let c = split.carbs {
                        fat = PortionUnit.format(f)
                        carbs = PortionUnit.format(c)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                targetField(perKg ? "Protein, g/kg" : "Protein, g/day",
                            current: grams(perKg ? proposal.current.proteinBasis?.rate : proposal.current.macros?.protein),
                            text: $protein.value, field: .protein)
                if perKg {
                    Text(referenceDescription(proposal))
                        .font(.footnote)
                        .foregroundStyle(proteinBasis == nil && !protein.value.isEmpty ? Color.red : Theme.muted)
                        .accessibilityIdentifier("weekly.protein.reference")
                }
            }
            targetField("Fat, g", current: grams(proposal.current.macros?.fat), text: $fat, field: .fat)
            targetField("Carbs, g", current: grams(proposal.current.macros?.carbs), text: $carbs, field: .carbs)
            targetField("Fibre, g", current: grams(proposal.current.macros?.fiber), text: $fiber, field: .fiber)
            if validCalories, validMacros, let macros = editedTargets.macros,
               let p = macros.protein, let f = macros.fat, let c = macros.carbs {
                let energy = Int((4 * p + 9 * f + 4 * c).rounded())
                LabeledContent("Energy from macros", value: "≈\(energy) kcal")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                if let kcal = editedTargets.calories, abs(kcal - energy) > 1,
                   let fit = WeeklyPlan.adaptingMacros(macros, to: kcal).macros, fit != macros {
                    Button("Fit fat and carbs to \(kcal) kcal") {
                        editingField = nil
                        fat = PortionUnit.format(fit.fat)
                        carbs = PortionUnit.format(fit.carbs)
                    }.accessibilityIdentifier("weekly.fit")
                }
            }
        } header: {
            Text("Daily targets · Current → Proposed")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if !validCalories {
                    Text("Enter whole calories from 1,500 to 5,000, or leave the field blank.")
                        .foregroundStyle(.red)
                }
                if !validGramInputs {
                    Text("Enter a number from 0 to 1,000 g for each nutrient, or leave the field blank.")
                        .foregroundStyle(.red)
                }
                Text(perKg ? "Protein in g/kg changes only when you apply targets. To remove it, switch to g/day and clear the value."
                     : "Tap the protein unit to use g/kg. A blank removes a target. Changes apply from today.")
                if editedTargets != proposal.suggested {
                    Text("Custom values stay independent. Fitting to calories preserves protein, fibre and the fat-to-carb ratio.")
                } else if proposal.suggested != proposal.current { Text(proposal.macroMessage) }
            }
        }
    }

    private func targetField(_ label: String, current: String?, text: Binding<String>, field: Field) -> some View {
        HStack(spacing: 10) {
            if field == .protein {
                Menu {
                    Button("g/day") {
                        editingField = nil
                        protein.select(perKg: false, weight: proposal?.referenceKg)
                    }.accessibilityIdentifier("weekly.protein.grams")
                    Button("g/kg") {
                        editingField = nil
                        protein.select(perKg: true, weight: proposal?.referenceKg)
                    }.accessibilityIdentifier("weekly.protein.kg")
                } label: {
                    HStack(spacing: 4) {
                        Text(label)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                }
                .accessibilityLabel("Protein unit, \(perKg ? "g/kg" : "g/day")")
                .accessibilityIdentifier("weekly.protein.unit")
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(label).frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(current ?? "—")
                .foregroundStyle(Theme.muted)
                .accessibilityLabel("Current \(label): \(current ?? "not set")")
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
            TextField(field == .protein && perKg ? "Rate" : "Optional", text: text)
                .keyboardType(field == .calories ? .numberPad : .decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 85)
                .focused($editingField, equals: field)
                .accessibilityLabel("Proposed \(label)")
                .accessibilityIdentifier(field == .protein && perKg ? "weekly.protein.rate" : "weekly.\(field.rawValue)")
        }
        .monospacedDigit()
    }

    private func referenceDescription(_ proposal: WeeklyProposal) -> String {
        guard let reference = proposal.referenceKg else {
            if let basis = proteinBasis {
                return "No weight in the past 7 days. Keeping \(PortionUnit.format(basis.grams)) g/day based on \(PortionUnit.format(basis.usedKg)) kg."
            }
            return "Log a weight from the past 7 days to set a rate, or choose g/day."
        }
        let average = "7-day average through today · \(PortionUnit.format(reference)) kg"
        guard let basis = proteinBasis else {
            return average + (protein.value.isEmpty ? ". Enter your rate in g/kg." : ". Enter a positive rate that gives 0.1–1,000 g/day.")
        }
        guard basis.usedKg == reference else {
            return average + ". The result is outside 0.1–1,000 g/day. Keeping \(PortionUnit.format(basis.grams)) g/day based on \(PortionUnit.format(basis.usedKg)) kg."
        }
        let previous = proposal.current.macros?.protein.map { "\(PortionUnit.format($0)) → " } ?? ""
        return "\(average)\nDaily protein · \(previous)\(PortionUnit.format(basis.grams)) g/day"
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
            if !proposal.unresolvedDays.isEmpty {
                DisclosureGroup("Days without entries") {
                    ForEach(proposal.unresolvedDays, id: \.self) { day in
                        HStack {
                            Text(reviewDate(day)).font(.subheadline)
                            Spacer()
                            EmptyDayStatusActions(status: .unresolved, prefix: "weekly.status", daySuffix: "." + day) { status in
                                store.setLogStatus(status, day: day)
                                refresh()
                            }
                            .disabled(!validCalories || !validMacros || editedTargets != proposal.suggested)
                        }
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
                var text = "\(name) \(PortionUnit.format(grams)) g"
                if name == "Protein", let basis = targets.proteinBasis {
                    text += " (\(PortionUnit.format(basis.rate)) g/kg × \(PortionUnit.format(basis.usedKg)) kg)"
                }
                values.append(text)
            }
        }
        return values.isEmpty ? "No targets set" : values.joined(separator: " · ")
    }

    private func grams(_ value: Double?) -> String? { value.map { PortionUnit.format($0) } }

    private func dateList(_ days: [String]) -> String { days.map(reviewDate).joined(separator: ", ") }

    private func finish(_ decision: WeeklyReviewDecision) {
        editingField = nil
        guard Day.key(.now) == today else {
            saveError = "The date has changed. Close this review and reopen it for today."
            return
        }
        if let proposal, proposal != store.weeklyProposal(today: today) {
            let preserveEdits = editedTargets != proposal.suggested
            if preserveEdits { self.proposal = store.weeklyProposal(today: today) }
            else { refresh() }
            saveError = preserveEdits ? "Your diary changed. Check the updated estimate and your edits before confirming." :
                "Your diary changed. Check the refreshed proposal before confirming."
            return
        }
        if store.finishWeeklyReview(decision, targets: decision == .apply ? editedTargets : nil, today: today) {
            dismiss()
        } else {
            saveError = store.error ?? "Your review could not be saved. Please try again."
        }
    }
}

struct MacroSuggestionRow: View {
    let suggestion: MacroSuggestion?
    let prefix: String
    let use: (MacroSuggestion) -> Void
    @State private var explaining = false

    var body: some View {
        if let suggestion {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(suggestion.calories.map { "Suggested split · \($0) kcal" } ?? "Suggested protein")
                        .font(.subheadline.bold())
                    Spacer()
                    Button { explaining = true } label: {
                        Image(systemName: "info.circle").frame(minWidth: 36, minHeight: 36)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("How macro suggestions work")
                }
                .sheet(isPresented: $explaining) { explanation }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 18) { numbers(suggestion) }.fixedSize()
                    VStack(alignment: .leading, spacing: 10) { numbers(suggestion) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(prefix + ".suggestedMacros")
                Text(detail(suggestion)).font(.footnote).foregroundStyle(Theme.muted)
                Button(suggestion.calories == nil ? "Use protein target" : "Use suggested split") { use(suggestion) }
                    .font(.subheadline.bold())
                    .ritmActionStyle()
                    .accessibilityIdentifier(prefix + ".useMacros")
            }
            .padding(.bottom, 4)
            .listRowBackground(Theme.accent.opacity(0.07))
        } else {
            Text("Set daily calories for a suggested split, or log a weight for a protein target.")
                .font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    @ViewBuilder private func numbers(_ value: MacroSuggestion) -> some View {
        metric("Protein", value.protein)
        if let fat = value.fat, let carbs = value.carbs {
            metric("Fat", fat)
            metric("Carbs", carbs)
        }
    }

    private func metric(_ title: String, _ amount: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(Theme.muted)
            Text(PortionUnit.format(amount) + " g").font(.headline).monospacedDigit()
        }
    }

    private func detail(_ value: MacroSuggestion) -> String {
        if let basis = value.basis {
            let description = "1.6 g/kg × " + PortionUnit.format(basis.usedKg) + " kg (7-day average)."
            return value.calories == nil ? description + " Set calories for fat and carbs." : description
        }
        return value.hasWeight
            ? "1.6 g/kg falls outside 10–35% of calories. This option uses 20% for protein."
            : "No weight in the past 7 days. This option uses 20% of calories for protein."
    }

    private var explanation: some View {
        NavigationStack {
            List {
                Section("Protein") {
                    Text("1.6 g/kg is a starting point for healthy adults who train for strength. We use the mean of your recorded weights over the last 7 days, including today.")
                    Text("Without a recent weight, or if that amount falls outside 10–35% of your calories, we suggest 20% as a fixed target in grams.")
                    Link("Morton et al. · Resistance training review", destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/28698222/")!)
                }
                Section("Fat and carbs") {
                    Text("We start with 30% of calories from fat and adjust within 20–35% so carbs supply 45–65%. We use about 4 kcal per gram of protein or carbs and 9 per gram of fat. Fibre stays unchanged.")
                    Link("Health Canada · Adult reference ranges", destination: URL(string: "https://www.canada.ca/en/health-canada/services/food-nutrition/healthy-eating/dietary-reference-intakes/tables/reference-values-macronutrients.html")!)
                }
                Text("These are editable starting points for adults aged 19 and over. Follow your clinician’s advice if you have specific dietary needs.")
                    .font(.footnote)
            }
            .navigationTitle("Macro suggestions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { explaining = false } }
        }
    }
}
