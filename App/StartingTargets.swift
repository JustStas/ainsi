import SwiftUI

/// Inputs intentionally have no persistence. Only a confirmed plan leaves this screen.
struct StartingTargetsDraft {
    var age = "", height = "", weight = "", goalWeight = ""
    var sex: StartingMaintenance.Sex?
    var activity: StartingMaintenance.Activity?
    var direction = CoachGoal.maintain
    var gramsPerWeek = 200
    var manual = ManualValues()

    var profile: StartingMaintenance? {
        guard let age = Int(age), let cm = MacroTargets.parse(height), let kg = MacroTargets.parse(weight),
              let sex, let activity else { return nil }
        return StartingMaintenance(age: age, height: cm, weight: kg, sex: sex, activity: activity)
    }

    var profileIssue: String? {
        if !age.isEmpty, !(18...120).contains(Int(age) ?? 0) {
            return "This estimate is available for ages 18–120. You can still log meals or enter your own targets."
        }
        if !height.isEmpty, !(100...250).contains(MacroTargets.parse(height) ?? 0) {
            return "Enter a height from 100 to 250 cm."
        }
        if !weight.isEmpty, !Coach.weightRange.contains(MacroTargets.parse(weight) ?? 0) {
            return "Enter a weight from 35 to 350 kg."
        }
        if let profile, profile.kcal == nil {
            return "This estimate falls outside the app’s 1,500–5,000 kcal range. Check your entries or skip the estimate."
        }
        return nil
    }

    var pace: Double { Double(gramsPerWeek) / 1000 }
    var goal: Double? { direction == .maintain ? profile?.weight : MacroTargets.parse(goalWeight) }
    var timing: GoalTiming? {
        guard let profile, let kcal = profile.kcal else { return nil }
        return GoalTiming(start: profile.weight, goal: goal, direction: direction, burn: Double(kcal))
    }
    var goalIssue: String? {
        guard direction != .maintain, !goalWeight.isEmpty else { return nil }
        guard let goal, Coach.weightRange.contains(goal) else { return "Enter a goal from 35 to 350 kg." }
        guard let timing else {
            return direction == .lose ? "Choose a goal below your current weight." : "Choose a goal above your current weight."
        }
        if timing.maximumRate < WeightEquation.paceRange.lowerBound {
            return "This goal is outside the plan’s calorie limits. Try a closer weight or start with maintenance."
        }
        if pace > timing.maximumRate + 1e-10 {
            let limit = Int((timing.maximumRate * 1000 + 1e-7).rounded(.down)) / 25 * 25
            return "Choose a slower pace of up to \(limit) g/week to stay within the plan’s calorie limits."
        }
        return nil
    }

    var manualPlan: StartingPlan? {
        guard manual.valid, abs(manual.difference ?? 0) <= 1 else { return nil }
        return StartingPlan(targets: manual.targets)
    }

    var calculatedPlan: StartingPlan? {
        guard let profile, let baseline = profile.kcal, let goal, goalIssue == nil,
              let kcal = IntakePace.calories(maintenance: Double(baseline), rate: pace, direction: direction)
        else { return nil }
        var targets = MacroPreset.balanced.split(calories: kcal, kg: nil)
        targets.macros?.fiber = NutrientGuide.dailyFibreGrams
        return StartingPlan(targets: targets, baseline: baseline, start: profile.weight, goal: goal,
                            direction: direction, pace: pace)
    }
}

struct StartingPlan {
    let targets: DailyTargets
    var baseline: Int?
    var start: Double?
    var goal: Double?
    var direction = CoachGoal.maintain
    var pace = 0.2

    // An explicitly blank manual plan stays blank even after a Health import.
    static let logOnly = StartingPlan(targets: DailyTargets())

    func configuration(today: String, reference: Double?) -> CoachSettings {
        var settings = CoachSettings()
        settings.manualTargets = baseline == nil
        settings.automatic = false
        settings.reviewWeekday = WeeklyPlan.weekday(on: today)
        settings.macroTargets = targets.macros
        settings.baseline = baseline
        settings.goal = direction
        if direction == .maintain {
            settings.maintenanceWeight = goal
            if goal != nil { settings.tolerance = 0.5 }
        } else {
            settings.rate = pace
            settings.goalWeight = goal
            if let start, start != reference {
                settings.planningWeight = PlanningWeight(day: today, kg: start, reference: reference)
            }
        }
        return settings
    }

    enum SaveResult: Equatable {
        case saved, existingPlan(revision: UInt64), failed
    }

    @MainActor
    func save(in store: Diary, today: String, replacing revision: UInt64? = nil) -> SaveResult {
        if (store.weeklyPlan != nil || store.settings != CoachSettings()), revision != store.stateRevision {
            return .existingPlan(revision: store.stateRevision)
        }
        let reference = Coach.referenceKg(weights: store.weights, today: today)
        let settings = configuration(today: today, reference: reference)
        return store.startInitialPlan(targets: targets, today: today, configuration: settings) ? .saved : .failed
    }
}

struct StartingTargetsScreen: View {
    let onStart: () -> Void
    let onSkip: () -> Void

    @EnvironmentObject private var store: Diary
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Step: String, Hashable { case profile, goal, manual, calculatedPreview, manualPreview, explanation }
    private enum Field: String { case age, height, weight, goalWeight, calories, protein, fat, carbs, fibre }
    private struct Pending {
        let plan: StartingPlan
        let showSetup: Bool
        let revision: UInt64
    }

    @State private var draft = StartingTargetsDraft()
    @State private var path = [Step]()
    @State private var pending: Pending?
    @State private var finished = false
    @FocusState private var focused: Field?
    // Only the entry route may survive an interruption. The questionnaire starts empty.
    @SceneStorage("onboarding.targetEntry") private var entry = ""
    @State private var resumed = false

    var body: some View {
        NavigationStack(path: $path) {
            page {
                welcome
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Step.self) { step in
                page {
                    switch step {
                    case .profile: profile
                    case .goal: goal
                    case .manual: manual
                    case .manualPreview:
                        if let plan = draft.manualPlan { preview(plan) }
                    case .calculatedPreview:
                        if let plan = draft.calculatedPlan { preview(plan) }
                    case .explanation: explanation
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        if let title = stepLabel(step) {
                            Text(title).font(.subheadline).foregroundStyle(theme.muted)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        if focused != nil {
                            Button("Done") { focused = nil }
                        } else if step == .profile || step == .manual {
                            Button("Skip") { commit(.logOnly, showSetup: false) }
                                .accessibilityIdentifier("onboarding.skip")
                        }
                    }
                }
            }
        }
        .tint(theme.accent)
        .onAppear {
            guard !resumed else { return }
            resumed = true
            if let first = Step(rawValue: entry), first == .manual || first == .profile { path = [first] }
        }
        .onChange(of: path) { _, steps in
            focused = nil
            if !finished { entry = steps.first?.rawValue ?? "" }
        }
        .alert("Keep your existing plan?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { choice in
            Button("Keep existing plan") { complete(showSetup: choice.showSetup) }
                .keyboardShortcut(.defaultAction)
            Button(choice.plan.targets.calories == nil ? "Continue without targets" : "Use new plan", role: .destructive) {
                commit(choice.plan, showSetup: choice.showSetup, replacing: choice.revision)
            }
            Button("Cancel", role: .cancel) {}
        } message: { choice in
            Text(choice.plan.targets.calories == nil
                 ? "A plan is already in your diary. Continuing without targets will clear its current goals."
                 : "A plan is already in your diary. Starting this plan will replace its current goals.")
        }
    }

    private func commit(_ plan: StartingPlan, showSetup: Bool = true, replacing revision: UInt64? = nil) {
        guard !finished else { return }
        focused = nil
        switch plan.save(in: store, today: Day.key(.now), replacing: revision) {
        case .saved: complete(showSetup: showSetup)
        case .existingPlan(let revision):
            pending = Pending(plan: plan, showSetup: showSetup, revision: revision)
        case .failed:
            if store.error == nil { store.error = "Couldn’t save your targets. Check your entries and try again." }
        }
    }

    private func complete(showSetup: Bool) {
        finished = true
        entry = ""
        if showSetup { onStart() } else { onSkip() }
    }

    private func stepLabel(_ step: Step) -> String? {
        switch step {
        case .profile: "1 of 3"
        case .goal: "2 of 3"
        case .calculatedPreview: "3 of 3"
        default: nil
        }
    }

    private func page<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16, content: content)
                .frame(maxWidth: 520, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(theme.ink)
        .background(theme.bg.ignoresSafeArea())
    }

    private func heading(_ title: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).foregroundStyle(theme.muted) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var welcome: some View {
        Group {
            HStack(spacing: 12) {
                Image(AppIconChoice.current.previewName)
                    .resizable().frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)).accessibilityHidden(true)
                Text("Ainsi").font(.largeTitle.bold())
            }.padding(.vertical, 8)

            heading("How do you want to start?", detail: "Track meals, water and weight with or without a goal. No account needed.")
            VStack(spacing: 12) {
                OnboardingChoice("Calculate my targets", detail: "Estimate calories for my goal.", icon: "scope",
                                 color: theme.positive, id: "calculate") { path = [.profile] }
                OnboardingChoice("I know my targets", detail: "Enter my own numbers.", icon: "square.and.pencil",
                                 color: theme.accent, id: "manual") { path = [.manual] }
                OnboardingChoice("Just log food", detail: "Start without a target.", icon: "book",
                                 color: theme.protein, id: "logOnly") { commit(.logOnly, showSetup: false) }
                Button("Set up connections or take a tour") { commit(.logOnly) }
                    .font(.footnote.weight(.semibold)).foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("onboarding.setup")
            }

            VStack(alignment: .leading, spacing: 4) {
                Label("Your diary is stored on this iPhone and syncs with your private iCloud when available. The developer has no server that receives your diary or photos.",
                      systemImage: "lock.shield")
                    .font(.footnote).foregroundStyle(theme.muted)
                Link("Privacy Policy", destination: .ainsiPrivacyPolicy)
                    .frame(minHeight: 44).foregroundStyle(theme.accent)
                    .accessibilityIdentifier("onboarding.targetsPrivacy")
            }
        }
    }

    private func note(_ title: String, detail: String, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            OnboardingIcon(icon: icon, color: color, size: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.panel, in: Theme.panelShape)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var profile: some View {
        heading("A little about you", detail: "This iPhone calculates your targets without ChatGPT. Your age, height, sex and activity are used once and aren’t saved.")
        VStack(spacing: 0) {
            number("Age", field: .age, text: $draft.age, unit: "years")
            Divider()
            number("Height", field: .height, text: $draft.height, unit: "cm")
            Divider()
            number("Current weight", field: .weight, text: $draft.weight, unit: "kg")
            Divider()
            CardPair(alignment: .center) {
                OnboardingLabel(title: "Sex for the formula", icon: "person", color: theme.fibre)
            } trailing: {
                Picker("Sex for the formula", selection: $draft.sex) {
                    Text("Choose").tag(StartingMaintenance.Sex?.none)
                    ForEach(StartingMaintenance.Sex.allCases, id: \.self) { sex in
                        Text(sex.rawValue).tag(Optional(sex))
                    }
                }
                .labelsHidden().pickerStyle(.menu).frame(minHeight: 44)
                .accessibilityIdentifier("onboarding.sex")
            }
        }.panel()

        VStack(alignment: .leading, spacing: 4) {
            CardPair(alignment: .center) {
                OnboardingLabel(title: "Usual activity", icon: "figure.walk", color: theme.positive)
            } trailing: {
                Picker("Usual activity", selection: $draft.activity) {
                    Text("Choose").tag(StartingMaintenance.Activity?.none)
                    ForEach(StartingMaintenance.Activity.allCases, id: \.self) { activity in
                        Text(activity.title).tag(Optional(activity))
                    }
                }
                .labelsHidden().pickerStyle(.menu).frame(minHeight: 44)
                .accessibilityIdentifier("onboarding.activity")
            }
            Text(draft.activity?.detail ?? "Think about a typical week, including work, walking and exercise.")
                .font(.subheadline).foregroundStyle(theme.muted)
        }.panel()

        Text("For adults 18+ only. Skip this estimate during pregnancy or breastfeeding. Your planning weight won’t create a weigh-in.")
            .font(.footnote).foregroundStyle(theme.muted)
        if let issue = draft.profileIssue { warning(issue) }
        actions("Choose a weight goal", id: "goal", enabled: draft.profile?.kcal != nil,
                action: { path.append(.goal) }, alternative: "Enter targets manually") { path = [.manual] }
    }

    @ViewBuilder private var goal: some View {
        if let profile = draft.profile {
            heading("Your weight goal", detail: "What’s your goal at " + kg(profile.weight) + "?")
            Picker("Weight goal", selection: $draft.direction) {
                ForEach(CoachGoal.allCases, id: \.self) { direction in
                    Text(direction.name).tag(direction)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("onboarding.direction")
            .onChange(of: draft.direction) { _, _ in focused = nil }

            if draft.direction == .maintain {
                VStack(alignment: .leading, spacing: 12) {
                    OnboardingLabel(title: "Stay around", icon: "scope", color: theme.positive)
                    CardPair {
                        Text(kg(profile.weight)).font(.system(.largeTitle, design: .rounded, weight: .bold))
                    } trailing: {
                        Text("± 0.5 kg").font(.headline).foregroundStyle(theme.positive)
                    }
                    Divider()
                    fact("Target range", kg(profile.weight - 0.5) + " to " + kg(profile.weight + 0.5))
                }.panel()
                note("Unsure what weight to aim for?",
                     detail: "You can start at your current weight. We’ll use your 7-day average to track the range. Change your goal anytime in Progress.",
                     icon: "lightbulb", color: theme.accent)
            } else {
                VStack(spacing: 10) {
                    number("Goal weight", field: .goalWeight, text: $draft.goalWeight, unit: "kg")
                    Divider()
                    CardPair(alignment: .center) {
                        OnboardingLabel(title: "Weekly pace", icon: "calendar", color: theme.accent)
                    } trailing: {
                        Picker("Weekly pace", selection: $draft.gramsPerWeek) {
                            ForEach(Array(stride(from: 100, through: 400, by: 25)), id: \.self) { grams in
                                Text("\(grams) g/week").tag(grams)
                            }
                        }
                        .labelsHidden().pickerStyle(.menu).frame(minHeight: 44)
                        .accessibilityIdentifier("onboarding.pace")
                    }
                }.panel()
                if let issue = draft.goalIssue {
                    warning(issue)
                } else if let timeline = GoalTimeline(weight: profile.weight, goal: draft.goal,
                                                       direction: draft.direction, pace: draft.pace) {
                    note(duration(timeline.days),
                         detail: "This is a rough timeline. You can adjust your goal weight and pace later.",
                         icon: "clock", color: theme.positive)
                        .accessibilityIdentifier("onboarding.timeline")
                } else {
                    Text("Choose a weight and pace to see an estimated timeline. You can adjust both later.")
                        .font(.subheadline).foregroundStyle(theme.muted)
                }
                Button("Not sure? Start with maintenance") { draft.direction = .maintain }
                    .foregroundStyle(theme.positive).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .accessibilityIdentifier("onboarding.maintain")
            }
            actions("Preview my plan", id: "preview", enabled: draft.calculatedPlan != nil,
                    action: { path.append(.calculatedPreview) }, alternative: "Continue without a target") {
                commit(.logOnly, showSetup: false)
            }
        }
    }

    @ViewBuilder private var manual: some View {
        heading("Your own targets", detail: "Use numbers you already have. You can leave the nutrient targets blank.")
        number("Calories", field: .calories, text: $draft.manual.calories, unit: "kcal/day").panel()
        Text("Nutrient targets · Optional").font(.headline)
        VStack(spacing: 0) {
            number("Protein", field: .protein, text: $draft.manual.protein, unit: "g")
            Divider()
            number("Fat", field: .fat, text: $draft.manual.fat, unit: "g")
            Divider()
            number("Carbs", field: .carbs, text: $draft.manual.carbs, unit: "g")
            Divider()
            number("Fibre", field: .fibre, text: $draft.manual.fibre, unit: "g")
        }.panel()
        if !draft.manual.valid {
            Text("Enter 1,500–5,000 kcal per day and 0–1,000 g for each nutrient you want to track.")
                .font(.footnote).foregroundStyle(theme.muted)
        } else if let difference = draft.manual.difference, abs(difference) > 1 {
            warning("Your macros add up to \(abs(difference)) kcal " +
                    (difference > 0 ? "above" : "below") + " your daily target. Edit the amounts or leave a field blank.")
        }
        Label("These targets stay fixed until you edit them. No profile or weigh-in needed.", systemImage: "lock.shield")
            .font(.footnote).foregroundStyle(theme.muted)
        actions("Preview my plan", id: "preview", enabled: draft.manualPlan != nil,
                action: { path.append(.manualPreview) }, alternative: "Help me calculate instead") { path = [.profile] }
    }

    private func number(_ label: String, field: Field, text: Binding<String>, unit: String) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 8))
        let style: (icon: String, color: Color) = switch field {
        case .age: ("calendar", theme.accent)
        case .height: ("ruler", theme.positive)
        case .weight: ("scalemass", theme.protein)
        case .goalWeight: ("scope", theme.positive)
        case .calories: ("flame", theme.accent)
        case .protein: ("figure.strengthtraining.traditional", theme.protein)
        case .fat: ("drop", theme.fat)
        case .carbs: ("bolt", theme.carbs)
        case .fibre: ("leaf", theme.fibre)
        }
        return layout {
            OnboardingLabel(title: label, icon: style.icon, color: style.color)
                .layoutPriority(1).accessibilityHidden(true)
            HStack(spacing: 6) {
                TextField(label, text: text, prompt: Text("Set"))
                    .keyboardType(field == .age || field == .calories ? .numberPad : .decimalPad)
                    .multilineTextAlignment(.trailing).monospacedDigit().fontWeight(.semibold)
                    .foregroundStyle(theme.accent).frame(minWidth: 60, minHeight: 44)
                    .focused($focused, equals: field)
                    .accessibilityLabel(label + " in " + unit)
                    .accessibilityIdentifier("onboarding." + field.rawValue)
                Text(unit).font(.subheadline).foregroundStyle(theme.muted).accessibilityHidden(true)
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.footnote).foregroundStyle(theme.warning)
            .accessibilityIdentifier("onboarding.validation")
    }

    private func actions(_ title: String, id: String, enabled: Bool, action: @escaping () -> Void,
                         alternative: String, secondary: @escaping () -> Void) -> some View {
        VStack(spacing: 4) {
            PrimaryActionButton(title: title, action: action)
                .disabled(!enabled).accessibilityIdentifier("onboarding." + id)
            Button(alternative, action: secondary)
                .font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier(id == "goal" ? "onboarding.toManual" :
                                         path.last == .manual ? "onboarding.toProfile" : "onboarding.skip")
        }
    }

    @ViewBuilder private func preview(_ plan: StartingPlan) -> some View {
        if let calories = plan.targets.calories {
            heading("Your starting plan")
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    if plan.baseline != nil {
                        Button { path.append(.explanation) } label: {
                            HStack {
                                OnboardingLabel(title: "Daily target", icon: "scope", color: theme.positive)
                                Image(systemName: "info.circle")
                            }
                            .frame(minHeight: 44)
                        }
                        .accessibilityLabel("How we estimated your daily target")
                        .accessibilityIdentifier("onboarding.why")
                    } else {
                        OnboardingLabel(title: "Daily target", icon: "scope", color: theme.positive)
                    }
                    Spacer()
                    Button("Edit") { path.removeLast() }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("onboarding.edit")
                }
                .font(.headline).foregroundStyle(theme.positive)
                CardPair {
                    Text(calories.formatted(.number.locale(Locale(identifier: "en_GB"))))
                        .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                        .accessibilityIdentifier("onboarding.daily")
                } trailing: {
                    Text("kcal / day").font(.headline).foregroundStyle(theme.muted)
                }
                Divider()
                if let maintenance = plan.baseline, let start = plan.start, let goal = plan.goal {
                    if plan.direction == .maintain {
                        fact("Maintain around", kg(goal) + " ± 0.5 kg")
                    } else {
                        fact("Weight goal", kg(start) + " → " + kg(goal))
                    }
                    fact("Estimated maintenance", energy(maintenance))
                    if plan.direction != .maintain {
                        fact(plan.direction == .lose ? "Daily reduction" : "Daily increase", energy(abs(calories - maintenance)))
                    }
                } else {
                    fact("Source", "Manual entry")
                    fact("Weight goal", "None")
                }
                fact("Automatic changes", "Off")
                if let macros = plan.targets.macros {
                    Divider()
                    DisclosureGroup(plan.baseline == nil ? "Nutrient targets" : "Balanced nutrient targets") {
                        VStack(spacing: 10) {
                            if let protein = macros.protein { fact("Protein", PortionUnit.format(protein) + " g") }
                            if let fat = macros.fat { fact("Fat", PortionUnit.format(fat) + " g") }
                            if let carbs = macros.carbs { fact("Carbs", PortionUnit.format(carbs) + " g") }
                            if let fibre = macros.fiber { fact("Fibre", PortionUnit.format(fibre) + " g") }
                        }.padding(.top, 12)
                    }.accessibilityIdentifier("onboarding.macroDetails")
                }
            }.panel()

            note("Weekly review", detail: plan.baseline == nil
                 ? "You can review progress each week. These targets stay fixed until you edit them."
                 : "Log meals and weigh in regularly. After at least two weeks of consistent data, we may suggest a change. You decide.",
                 icon: "calendar", color: theme.accent)
            actions("Start plan", id: "start", enabled: true, action: { commit(plan) },
                    alternative: "Continue without a target") { commit(.logOnly, showSetup: false) }
        }
    }

    @ViewBuilder private var explanation: some View {
        if let profile = draft.profile, let baseline = profile.kcal,
           let target = draft.calculatedPlan?.targets.calories {
            heading("How we estimated it", detail: "We used the Mifflin–St Jeor equation to estimate the energy your body uses at rest.")
            VStack(spacing: 10) {
                fact("At rest", energy(Int(profile.resting.rounded())))
                fact(profile.activity.title, "× " + PortionUnit.format(profile.activity.rawValue))
                Divider()
                fact("To maintain weight", energy(baseline))
                let delta = target - baseline
                fact("Change for your goal", (delta > 0 ? "+" : delta < 0 ? "−" : "") + energy(abs(delta)))
                Divider()
                CardPair(alignment: .center) {
                    OnboardingLabel(title: "Daily target", icon: "scope", color: theme.positive)
                } trailing: {
                    Text(energy(target)).font(.headline).monospacedDigit().foregroundStyle(theme.positive)
                }
                .accessibilityElement(children: .combine)
            }.panel()
            Text("We multiply your unrounded resting estimate by your activity factor. We round maintenance to the nearest calorie and your target to the nearest 10 kcal.")
                .font(.subheadline).foregroundStyle(theme.muted)
            if draft.direction != .maintain {
                let change = PortionUnit.format(draft.pace * 7_700 / 7)
                Text("Your chosen pace of \(draft.gramsPerWeek) g/week changes your daily target by \(change) kcal before rounding.")
                    .font(.subheadline).foregroundStyle(theme.muted)
            }
            note("Refining the estimate",
                 detail: "With at least six weigh-ins spanning 14–28 days, gaps of no more than a week and calories logged on at least 80% of days, your diary can help refine the estimate.",
                 icon: "chart.xyaxis.line", color: theme.accent)
            Link(destination: .ainsiCalculations) {
                Label("How Ainsi calculates targets", systemImage: "arrow.up.right.square").frame(minHeight: 44)
            }.foregroundStyle(theme.accent).accessibilityIdentifier("onboarding.calculations")
            PrimaryActionButton(title: "Back to plan") { path.removeLast() }
                .accessibilityIdentifier("onboarding.backToPlan")
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        CardPair {
            Text(label).foregroundStyle(theme.muted)
        } trailing: {
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func duration(_ days: Int) -> String {
        if days < 14 { return days == 1 ? "About one day" : "About \(days) days" }
        return "About \(Int((Double(days) / 7).rounded())) weeks"
    }

    private func kg(_ weight: Double) -> String { PortionUnit.format(weight) + " kg" }
    private func energy(_ kcal: Int) -> String { kcal.formatted(.number.locale(Locale(identifier: "en_GB"))) + " kcal" }
}
