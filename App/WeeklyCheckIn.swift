import SwiftUI

private let checkInLocale = Locale(identifier: "en_GB")

private func dateLabel(_ day: String, year: Bool = false) -> String {
    let style = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(checkInLocale)
    return Day.date(day).formatted(year ? style.year() : style)
}

private func number(_ value: Int) -> String {
    value.formatted(.number.locale(checkInLocale))
}

private func signed(_ value: Int) -> String {
    (value < 0 ? "−" : value > 0 ? "+" : "") + number(abs(value))
}

private func reviewKg(_ value: Double) -> String {
    kg(value) + " kg"
}

private func dateOffset(_ day: String, by days: Int) -> String {
    Day.calendar.date(byAdding: .day, value: days, to: Day.date(day)).map(Day.key) ?? day
}

/// Keep the numbers, explanation and action together until the user confirms them.
/// Automatically applied changes are shown from their saved evidence, even after
/// another weigh-in or an import changes the live estimate.
private struct CheckIn {
    let today: String
    let proposal: WeeklyProposal
    let settings: CoachSettings
    let nextReview: String?
    let last: WeeklyReviewRecord?
    let canUndo: Bool

    var automatic: WeeklyReviewRecord? {
        guard canUndo, !outside, let last, last.day == today, last.context?.auto == true, last.context?.undone != true,
              last.applied == proposal.current else { return nil }
        return last
    }

    var undone: Bool {
        last?.day == today && last?.context?.undone == true && last?.previous == proposal.current
    }

    var review: ReviewContext { automatic?.context ?? proposal.review }
    var reached: Bool { proposal.coach.goalReached && review.goal != .maintain }
    var outside: Bool { proposal.assessment?.status == .outside }
    var due: Bool { nextReview.map { $0 <= today } ?? false }

    var adjustment: DailyTargets? {
        if let automatic { return automatic.applied }
        if review.returning || reached || review.manual || review.macroConflict || review.dateProblem != nil { return nil }
        if outside { return review.returnTargets }
        if undone { return nil }
        if let assessment = proposal.assessment, assessment.status != .within { return nil }
        return proposal.current == proposal.suggested ? nil : proposal.suggested
    }

    var current: DailyTargets { automatic?.previous ?? proposal.current }
    var average: Double? {
        if let assessment = proposal.assessment { return assessment.average }
        return proposal.referenceKg
    }
    var burnLabel: String {
        let coach = automatic?.coach ?? proposal.coach
        return coach.supportedExpenditure == nil && review.burn != nil ? "Starting maintenance" : "Estimated burn"
    }
    func goalDate(_ day: String) -> String {
        dateLabel(day, year: day.prefix(4) != today.prefix(4))
    }
    var period: String { dateLabel(dateOffset(today, by: -7)) + " – " + dateLabel(dateOffset(today, by: -1)) }
    var next: String {
        if let nextReview, nextReview > today { return nextReview }
        return WeeklyPlan.nextReviewDay(after: today, weekday: settings.reviewWeekday ?? WeeklyPlan.weekday(on: today))
    }

    var goal: String {
        if let range = settings.weightRange {
            return "Maintain " + kg(range.lower) + "–" + reviewKg(range.upper)
        }
        if review.goal == .maintain { return "Maintain weight" }
        var title = review.goal == .lose ? "Lose weight" : "Gain weight"
        if let weight = review.goalWeight { title = "Goal " + reviewKg(weight) }
        if let day = review.targetDate { title += " by " + goalDate(day) }
        else if let pace = review.pace, pace > 0 { title += " · " + gramsPerWeek(pace) }
        return title
    }

    func gramsPerWeek(_ pace: Double) -> String {
        number(Int((pace * 1000).rounded())) + " g/week"
    }

    func estimate(_ target: DailyTargets) -> String? {
        guard let burn = review.burn, let calories = target.calories,
              let pace = IntakePace(maintenance: Double(burn), calories: calories) else { return nil }
        let grams = Int((pace.rate * 1000).rounded()) * (pace.direction == .lose ? -1 : 1)
        return grams == 0 ? "Steady" : signed(grams) + " g"
    }
}

struct WeeklyCheckIn: View {
    let today: String
    @EnvironmentObject private var store: Diary
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private enum Editor: Int, Identifiable {
        case custom, goal, maintain
        var id: Int { rawValue }
    }

    @State private var snapshot: CheckIn?
    @State private var editor: Editor?
    @State private var customSaved = false
    @State private var details = false
    @State private var committing = false
    @State private var failure: String?

    var body: some View {
        Group {
            if let snapshot {
                ScrollView {
                    VStack(spacing: 12) {
                        if let new = snapshot.adjustment {
                            changeCard(snapshot, new)
                            macroCard(snapshot, new)
                        } else {
                            statusCard(snapshot)
                            targetsCard(snapshot)
                        }
                        evidenceLink(snapshot)
                    }
                    .padding(MainTabLayout.margin)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    actions(snapshot)
                        .padding(.horizontal, MainTabLayout.margin).padding(.vertical, 10)
                        .background(theme.bg)
                }
            } else { ProgressView() }
        }
        .foregroundStyle(theme.ink)
        .background(theme.bg)
        .navigationTitle("Weekly review")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text("Weekly review").font(.headline)
                    if let snapshot {
                        Text(snapshot.period).font(.caption).foregroundStyle(theme.muted)
                    }
                }
                .accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Review details", systemImage: "info.circle") { details = true }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("weekly.details")
            }
        }
        .navigationDestination(isPresented: $details) {
            if let snapshot { evidence(snapshot) }
        }
        .accessibilityHidden(editor != nil)
        .sheet(item: $editor, onDismiss: editorClosed) { route in
            NavigationStack {
                switch route {
                case .custom: AdvancedTargets(today: today, intent: .review, onSaved: { customSaved = true })
                case .goal: WeeklyReview(today: today, intent: .goal)
                case .maintain: WeeklyReview(today: today, intent: .goal, startMaintaining: true)
                }
            }
        }
        .alert("Review not saved", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) { Button("OK", role: .cancel) {} } message: {
            Text(failure ?? "").accessibilityIdentifier("weekly.error")
        }
        .onAppear { if snapshot == nil { refresh() } }
    }

    private func refresh() {
        snapshot = CheckIn(today: today, proposal: store.weeklyProposal(today: today), settings: store.settings,
                           nextReview: store.weeklyPlan?.nextReviewDay, last: store.weeklyPlan?.reviews.last,
                           canUndo: store.canUndoAutomatic(today: today))
    }

    private func editorClosed() {
        guard let snapshot else { return }
        if customSaved || store.settings != snapshot.settings ||
            store.weeklyProposal(today: today).current != snapshot.proposal.current {
            dismiss()
        } else {
            refresh()
        }
    }

    private func commit(_ shown: CheckIn, _ save: () -> Bool) {
        guard !committing else { return }
        guard Day.key(.now) == today else {
            failure = "The date has changed. Close this review and reopen it for today."
            return
        }
        guard shown.settings == store.settings, shown.last == store.weeklyPlan?.reviews.last,
              shown.nextReview == store.weeklyPlan?.nextReviewDay, shown.proposal == store.weeklyProposal(today: today) else {
            refresh()
            failure = "Your diary changed. Check the updated review before confirming."
            return
        }
        committing = true
        if save() {
            dismiss()
        } else {
            committing = false
            failure = store.error ?? "Check your current targets and try again."
            refresh()
        }
    }

    private func actions(_ check: CheckIn) -> some View {
        VStack(spacing: 8) {
            if let adjustment = check.adjustment, check.automatic == nil {
                Text("Changes start today, " + dateLabel(today))
                    .font(.footnote).foregroundStyle(theme.muted)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { choiceButtons(check, adjustment) }.fixedSize()
                    VStack(spacing: 8) { choiceButtons(check, adjustment) }
                }
            } else {
                Text("Next review on " + dateLabel(check.next)).font(.footnote).foregroundStyle(theme.muted)
                if check.reached {
                    Button("Switch to Maintain") { editor = .maintain }
                        .modifier(ProminentAction(palette: .positive)).accessibilityIdentifier("weekly.maintain")
                } else if check.outside && !check.review.returning && check.review.snoozedUntil == nil {
                    monitorButton(check)
                }
                Button {
                    if check.due {
                        commit(check) { store.finishWeeklyReview(.keep, today: today) }
                    } else { dismiss() }
                } label: {
                    Text(check.reached ? "Keep current" : "Done").frame(maxWidth: .infinity)
                }
                .ainsiActionStyle()
                .accessibilityIdentifier("weekly.keep")
            }
        }
        .controlSize(.large).font(.headline)
        .disabled(committing)
    }

    @ViewBuilder private func choiceButtons(_ check: CheckIn, _ new: DailyTargets) -> some View {
        if check.outside {
            monitorButton(check)
            Button("Return to range") { commit(check) { store.beginReturn(today: today) } }
                .modifier(ProminentAction(palette: .positive)).accessibilityIdentifier("weekly.return")
        } else {
            Button("Keep current") { commit(check) { store.finishWeeklyReview(.keep, today: today) } }
                .ainsiActionStyle().accessibilityIdentifier("weekly.keep")
            let label = new.calories.flatMap { calories in
                calories == check.current.calories ? nil : "Apply " + number(calories) + " kcal"
            } ?? "Apply changes"
            Button(label) { commit(check) { store.finishWeeklyReview(.apply, today: today) } }
                .modifier(ProminentAction(palette: .positive)).accessibilityIdentifier("weekly.apply")
        }
    }

    private func monitorButton(_ check: CheckIn) -> some View {
        Button("Keep monitoring") { commit(check) { store.keepMonitoring(today: today) } }
            .ainsiActionStyle().accessibilityIdentifier("weekly.monitor")
    }

    private func changeCard(_ check: CheckIn, _ new: DailyTargets) -> some View {
        let old = check.current.calories
        let automatic = check.automatic != nil
        return VStack(alignment: .leading, spacing: 12) {
            CardPair {
                Text(automatic ? "Updated automatically" : check.outside ? "Outside your range" : "Suggested target")
                    .font(.headline)
            } trailing: {
                if let old, let calories = new.calories, old != calories {
                    Text(signed(calories - old) + " kcal")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(theme.warning)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(theme.warning.opacity(0.13), in: Capsule())
                }
            }
            energy(old, new.calories)
            TargetGuidance()
            Text(explanation(check))
                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("weekly.change")
            if let old, let calories = new.calories, old != calories {
                Divider()
                reasons(check.review, old: old, new: calories, returning: check.outside && !automatic)
            }
            if check.outside || automatic {
                Divider()
                goalButton(check)
                if automatic, check.canUndo { undoButton(check) }
            }
        }
        .panel()
    }

    private func energy(_ old: Int?, _ new: Int?) -> some View {
        Group {
            if let new {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        energyValues(old, new)
                        Text("kcal/day").font(.subheadline).foregroundStyle(theme.muted)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            energyValues(old, new)
                        }
                        Text("kcal/day").font(.subheadline).foregroundStyle(theme.muted)
                    }
                    Text([old, Optional(new)].compactMap { $0 }.map(number).joined(separator: " → ") + " kcal/day")
                        .font(.title3.bold())
                }
            } else {
                Text("No calorie target").foregroundStyle(theme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func energyValues(_ old: Int?, _ new: Int) -> some View {
        if let old, old != new {
            Text(number(old)).font(.system(.title2, design: .rounded, weight: .semibold)).foregroundStyle(theme.muted)
            Image(systemName: "arrow.right").foregroundStyle(theme.muted).accessibilityLabel("to")
        }
        Text(number(new)).font(.system(.largeTitle, design: .rounded, weight: .bold))
    }

    private func explanation(_ check: CheckIn) -> String {
        let review = check.review
        if check.automatic != nil {
            return "Your estimated burn changed. Ainsi adjusted your maintenance targets on " + dateLabel(today) + "."
        }
        if check.outside {
            return rangeSummary(check) + " Return to range adjusts calories for up to 14 days. Keep monitoring leaves targets unchanged and pauses this reminder for 14 days."
        }
        if check.current.calories == check.adjustment?.calories {
            return "Your calorie target stays the same. Your macro targets reflect your latest average weight."
        }
        if review.goal == .maintain {
            return "Your estimated burn changed. This is an estimate of the calories that could keep your weight steady."
        }
        var parts = [String]()
        if let weight = check.average {
            var summary = "Your 7-day average is " + reviewKg(weight)
            if let planned = review.expectedWeight {
                let gap = weight - planned
                if abs(gap) >= 0.01 {
                    summary += ", " + reviewKg(abs(gap)) + (gap > 0 ? " above plan" : " below plan")
                }
            }
            parts.append(summary + ".")
        }
        let verb = review.goal == .lose ? "losing" : "gaining"
        if let day = review.targetDate, let goal = review.goalWeight, let pace = review.pace {
            parts.append("Reaching " + reviewKg(goal) + " by " + check.goalDate(day) + " would mean " + verb + " " + check.gramsPerWeek(pace) + ".")
        } else if let pace = review.pace {
            parts.append("This estimate uses your planned pace of " + verb + " " + check.gramsPerWeek(pace) + ".")
        }
        if check.proposal.coach.capped {
            return "Your adjustment is limited to 15% of estimated burn. Your pace may be slower than planned."
        }
        return parts.isEmpty ? "This target reflects your updated calorie burn." : parts.joined(separator: " ")
    }

    @ViewBuilder private func reasons(_ review: ReviewContext, old: Int, new: Int, returning: Bool) -> some View {
        if let burn = review.burn {
            let previous = review.previousBurn
            let burnDetail = previous.map { number($0) + " → " } ?? ""
            let change = previous.map { burn - $0 }
            cause("Estimated burn", "flame.fill", .cyan, burnDetail + number(burn) + " kcal/day", change)
            if returning {
                cause("Temporary adjustment", "target", theme.accent, "For up to 14 days", new - burn)
                if let change { remainder(burn - old - change) }
            } else if review.goal != .maintain, let pace = review.pace {
                let oldPace = review.previousPace
                let paceDetail = oldPace.map { number(Int(($0 * 1000).rounded())) + " → " } ?? ""
                let delta = oldPace.map { Int(((pace - $0) * (review.goal == .lose ? -1100 : 1100)).rounded()) }
                cause(review.goal == .lose ? "Planned loss" : "Planned gain", "target", theme.accent,
                      paceDetail + number(Int((pace * 1000).rounded())) + " g/week", delta)
                if let change, let delta { remainder(new - old - change - delta) }
            } else if let change {
                remainder(new - old - change)
            }
        }
    }

    @ViewBuilder private func remainder(_ delta: Int) -> some View {
        if delta != 0 {
            cause("Plan adjustment", "equal", theme.fibre,
                  abs(delta) <= 5 ? "Rounding" : "Difference from your current target", delta)
        }
    }

    private func cause(_ title: String, _ icon: String, _ color: Color, _ detail: String, _ calories: Int?) -> some View {
        CardPair(alignment: .center) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(color).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(detail).font(.footnote).foregroundStyle(theme.muted)
                }
            }
        } trailing: {
            if let calories {
                Text(signed(calories) + " kcal").font(.subheadline.weight(.semibold))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func rangeSummary(_ check: CheckIn) -> String {
        guard let assessment = check.proposal.assessment, let average = assessment.average else { return "" }
        let side = assessment.side == .above ? "above" : "below"
        return "Your 7-day average is " + reviewKg(average) + ". It’s been " + side + " your range on " +
            number(assessment.observations) + " weigh-in days."
    }

    private func status(_ check: CheckIn) -> (icon: String, title: String, message: String) {
        let review = check.review
        if check.reached {
            return ("flag.checkered", "Goal reached", "Your average weight has reached your goal. You can now set a range to maintain.")
        }
        if review.returning {
            let until = review.returnEnd.map { "on " + dateLabel($0) } ?? "after 14 days"
            return ("arrow.uturn.backward.circle", "Returning to range",
                    "Your original targets return " + until + ", or sooner if you’re back in range or have too few weigh-ins.")
        }
        if let range = check.proposal.assessment {
            switch range.status {
            case .insufficient:
                return ("scalemass", "More weigh-ins needed",
                        "You’ve logged weight on " + number(range.weighIns) + " of the past 7 days. We need at least 3 days to check your range.")
            case .watching:
                return ("eye", "Watching your average",
                        "We’ll wait until your 7-day average is outside the same limit on 3 weigh-in days before suggesting a change.")
            case .outside:
                let message: String
                if let until = review.snoozedUntil {
                    message = "Reminders are paused until " + dateLabel(until) + "."
                } else if review.manual {
                    message = "Your manual targets remain fixed."
                } else if review.macroConflict {
                    message = check.proposal.macroMessage
                } else if check.current.calories == nil {
                    message = "Set a calorie target before starting a temporary adjustment."
                } else if check.proposal.coach.supportedExpenditure == nil || !check.proposal.coach.isAdaptive {
                    message = "We need a reliable burn estimate before suggesting a temporary target. Keep monitoring for 14 days or update your goal."
                } else {
                    message = "There’s no different target within the plan limits. Keep monitoring for 14 days or update your goal."
                }
                return ("scalemass", "Outside your range", rangeSummary(check) + " " + message)
            case .within: break
            }
        }
        if let problem = review.dateProblem { return ("calendar", "Review your date", problem) }
        if review.manual {
            return ("slider.horizontal.3", "Manual targets", "Your calorie and macro targets stay fixed until you edit them.")
        }
        if check.undone {
            return ("arrow.uturn.backward.circle", "Update undone", "Your previous targets have been restored.")
        }
        if review.macroConflict { return ("lock", "Review your macros", check.proposal.macroMessage) }
        let state = WeightRange.planStatus(settings: check.settings, proposal: check.proposal, today: today)
        let inRange = check.proposal.assessment?.status == .within
        let steady = inRange || state == .onTrack
        let title = inRange ? "Within your range" : steady ? "You’re on track" : "Targets unchanged"
        let message: String
        if check.proposal.canAdapt, let calories = check.current.calories, let raw = review.rawCalories,
           abs(raw - Double(calories)) < WeeklyProposal.calorieThreshold {
            message = "The calculated target is within 50 kcal/day of your current target."
        } else if !check.proposal.coach.explanation.isEmpty {
            message = check.proposal.coach.explanation
        } else {
            message = "Your calorie and macro targets stay the same this week."
        }
        return (steady ? "checkmark.circle.fill" : "equal.circle", title, message)
    }

    private func statusCard(_ check: CheckIn) -> some View {
        let state = status(check)
        return VStack(spacing: 10) {
            Image(systemName: state.icon).font(.largeTitle)
                .foregroundStyle(check.outside || check.review.dateProblem != nil ? theme.warning : theme.positive)
            Text(state.title).font(.title3.bold())
            Text(state.message).font(.subheadline)
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("weekly.change")
            if check.reached || check.review.returning { TargetGuidance() }
            Divider()
            goalButton(check)
            if check.review.returning {
                Button("Stop temporary adjustment") {
                    commit(check) { store.endReturn(today: today) }
                }.accessibilityIdentifier("weekly.endReturn")
            }
        }
        .multilineTextAlignment(.center)
        .panel()
    }

    private func goalButton(_ check: CheckIn) -> some View {
        Button { editor = .goal } label: {
            HStack(spacing: 8) {
                Image(systemName: "target")
                Text(check.goal).foregroundStyle(theme.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(check.review.dateProblem != nil ? "Change" : "Edit")
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
            .frame(minHeight: 36).contentShape(Rectangle())
        }
        .accessibilityIdentifier("weekly.editGoal")
    }

    private var customise: some View {
        Button("Customise") { editor = .custom }
            .font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
            .accessibilityIdentifier("weekly.customise")
    }

    private func targetsCard(_ check: CheckIn) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CardPair { Text("Daily targets").font(.headline) } trailing: {
                if !check.review.returning { customise }
            }
            energy(nil, check.current.calories)
            let columns = [GridItem(.adaptive(minimum: 62), spacing: 6, alignment: .leading)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(NutritionMetric.macros) { metric in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(metric.name).font(.caption).foregroundStyle(theme[keyPath: metric.color])
                        if let field = metric.targetField, let grams = check.current.macros?[keyPath: field] {
                            let value = metric.fractionDigits == 0 ? PortionUnit.macroGrams(grams) : PortionUnit.format(grams)
                            Text(value + " g").font(.subheadline.bold())
                        } else {
                            Text("—").foregroundStyle(theme.muted)
                        }
                    }.accessibilityElement(children: .combine)
                }
            }
        }
        .panel()
    }

    private func macroCard(_ check: CheckIn, _ new: DailyTargets) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CardPair {
                Text("Macro targets").font(.headline)
            } trailing: {
                if !check.outside { customise }
            }
            macroTable(check.current, new, locks: check.settings.lockedMacros ?? [], historical: check.automatic != nil)
            let message = check.automatic?.macroMessage ?? check.proposal.macroMessage
            if !message.isEmpty {
                Divider()
                Text(message).font(.footnote).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .panel()
    }

    private func macroTable(_ old: DailyTargets, _ new: DailyTargets, locks: Set<MacroLever> = [],
                            historical: Bool = false) -> some View {
        ViewThatFits(in: .horizontal) {
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Grams/day").frame(maxWidth: .infinity, alignment: .leading)
                    Text(historical ? "Before" : "Current")
                    Text(historical ? "After" : "New")
                    Text("Change")
                }.font(.caption).foregroundStyle(theme.muted)
                ForEach(NutritionMetric.macros) { metric in
                    if let field = metric.targetField {
                        let oldValue = old.macros?[keyPath: field]
                        let value = new.macros?[keyPath: field]
                        GridRow {
                            macroName(metric, locks)
                            Text(oldValue.map { PortionUnit.format($0) } ?? "—").foregroundStyle(theme.muted)
                            Text(value.map { PortionUnit.format($0) } ?? "—").fontWeight(.semibold)
                            if let oldValue, let value, value != oldValue {
                                Text((value > oldValue ? "+" : "−") + PortionUnit.format(abs(value - oldValue)))
                            } else {
                                Text("—").foregroundStyle(theme.muted)
                            }
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
            compactMacros(old: old, new: new, locks: locks)
        }
        .font(.subheadline).monospacedDigit()
    }

    private func compactMacros(old: DailyTargets, new: DailyTargets, locks: Set<MacroLever>) -> some View {
        VStack(spacing: 10) {
            ForEach(NutritionMetric.macros) { metric in
                if let field = metric.targetField {
                    let before = old.macros?[keyPath: field].map { PortionUnit.format($0) } ?? "—"
                    let after = new.macros?[keyPath: field].map { PortionUnit.format($0) } ?? "—"
                    CardPair {
                        macroName(metric, locks)
                    } trailing: {
                        Text((before == after ? after : before + " → " + after) + " g")
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func macroName(_ metric: NutritionMetric, _ locks: Set<MacroLever>) -> some View {
        HStack(spacing: 5) {
            Circle().fill(theme[keyPath: metric.color]).frame(width: 8, height: 8)
            Text(metric.name)
            if locks.contains(where: { $0.rawValue == metric.id }) {
                Image(systemName: "lock.fill").font(.caption2).foregroundStyle(theme.muted).accessibilityLabel("Locked")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func evidenceLink(_ check: CheckIn) -> some View {
        let old = check.estimate(check.current)
        let new = check.adjustment.flatMap(check.estimate)
        return Button { details = true } label: {
            VStack(alignment: .leading, spacing: 12) {
                if check.adjustment == nil {
                    CardPair(alignment: .top) {
                        metric("7-day average", check.average.map(reviewKg) ?? "—")
                    } trailing: {
                        metric(check.burnLabel, check.review.burn.map { number($0) + " kcal" } ?? "—")
                    }
                    Divider()
                }
                HStack(spacing: 6) {
                    if let old, let new, old != new {
                        CardPair {
                            Text("Next week’s estimate")
                        } trailing: {
                            Text(old + " → " + new).foregroundStyle(theme.muted)
                        }
                    } else {
                        Text("Review details").foregroundStyle(theme.accent)
                        Spacer()
                    }
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(theme.muted)
                }
                .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(theme.ink).panel()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("weekly.evidence")
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(theme.muted)
            Text(value).font(.headline)
        }.accessibilityElement(children: .combine)
    }

    private func evidence(_ check: CheckIn) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                coverage(check)
                estimateDetails(check)
                nextWeek(check)
                history(check)
            }
            .padding(MainTabLayout.margin)
        }
        .navigationTitle("Review details").navigationBarTitleDisplayMode(.inline)
        .foregroundStyle(theme.ink).background(theme.bg)
    }

    private func row(_ name: String, _ value: String) -> some View {
        CardPair {
            Text(name).foregroundStyle(theme.muted)
        } trailing: {
            Text(value).fontWeight(.medium)
        }
        .font(.subheadline).accessibilityElement(children: .combine)
    }

    private func coverage(_ check: CheckIn) -> some View {
        let days = (-7..<0).map { dateOffset(today, by: $0) }
        let missing = days.filter { store.effectiveFoods($0).isEmpty }
        let intake = store.coachCalories(through: today)
        let values = days.compactMap { intake[$0] }.filter { (0...20_000).contains($0) }
        let proposal = check.proposal
        return VStack(alignment: .leading, spacing: 12) {
            Text(check.period).font(.headline)
            row("Known intake", number(proposal.nutritionDays) + " of 7 days")
                .accessibilityIdentifier("weekly.coverage")
            if !values.isEmpty {
                let mean = values.reduce(0, +) / Double(values.count)
                row("Average intake", number(Int(mean.rounded())) + " kcal/day")
            }
            row("Weigh-ins", number(proposal.weightDays) + " of 7 days")
            if !proposal.incompleteDays.isEmpty {
                row("Incomplete", proposal.incompleteDays.map { dateLabel($0) }.joined(separator: ", "))
                    .accessibilityIdentifier("weekly.incomplete")
            }
            if !missing.isEmpty {
                DisclosureGroup("Days without entries") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(missing, id: \.self) { day in
                            DayStatusActions(status: store.logStatus(day), prefix: "weekly.status",
                                             daySuffix: "." + day, prompt: "Mark " + dateLabel(day) + " as") { status in
                                store.setLogStatus(status, day: day)
                                refresh()
                            }
                        }
                        Text("Fasting counts as zero. Missing and incomplete days are excluded.")
                            .font(.footnote).foregroundStyle(theme.muted)
                    }
                    .padding(.top, 8)
                }
                .accessibilityIdentifier("weekly.unresolved")
            }
            Divider()
            Text("Weight averages").font(.headline)
            if let previous = Coach.referenceKg(weights: store.weights, today: dateOffset(today, by: -7)) {
                row("A week ago", reviewKg(previous))
            }
            row("7 days through today", check.average.map(reviewKg) ?? "—")
            if let planned = check.review.expectedWeight { row("Planned weight", reviewKg(planned)) }
            if let assessment = proposal.assessment {
                row("Weigh-ins through today", number(assessment.weighIns) + " of 7 days")
                if let trend = assessment.trend { row("Weekly change", signed(Int((trend * 1000).rounded())) + " g") }
                Text("The range check needs at least 3 weigh-in days in the past week. We confirm a change after the average stays beyond the same limit on 3 weigh-in days.")
                    .font(.footnote).foregroundStyle(theme.muted)
            }
        }
        .panel()
    }

    private func estimateDetails(_ check: CheckIn) -> some View {
        let coach = check.automatic?.coach ?? check.proposal.coach
        return VStack(alignment: .leading, spacing: 12) {
            Label(check.burnLabel, systemImage: "flame").font(.headline)
            if let burn = check.review.burn {
                energy(check.review.previousBurn, burn)
            }
            if coach.totalDays > 0 {
                row("Known intake", number(coach.intakeDays) + " of " + number(coach.totalDays) + " days")
            }
            if let intake = coach.averageIntake { row("Average intake", number(Int(intake.rounded())) + " kcal/day") }
            if let change = coach.weeklyChange { row("Weight trend", signed(Int((change * 1000).rounded())) + " g/week") }
            if !coach.explanation.isEmpty { Text(coach.explanation).font(.footnote).foregroundStyle(theme.muted) }
            DisclosureGroup("How the estimate works") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("The estimate uses 2–4 weeks of intake and weight data. We need 6 weigh-ins spanning 14 days, no gaps over a week and a weigh-in within 7 days.")
                    Text("We need known intake for at least 80% of days between the first and last morning weigh-ins. Until then we can use your starting maintenance estimate.")
                    Text("Daily burn is average intake minus the daily weight trend in kg multiplied by 7,700. We smooth estimates so the previous estimate carries half the weight after a week.")
                    Text("Water, body composition and logging accuracy affect the estimate. The 7,700 kcal per kg conversion is approximate.")
                }
                .font(.footnote).foregroundStyle(theme.muted).padding(.top, 8)
            }
        }
        .panel()
    }

    private func nextWeek(_ check: CheckIn) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Next 7 days").font(.headline)
            if let calories = check.current.calories, let estimate = check.estimate(check.current) {
                row(number(calories) + " kcal/day", estimate)
            }
            if let new = check.adjustment, new.calories != check.current.calories,
               let calories = new.calories, let estimate = check.estimate(new) {
                row(number(calories) + " kcal/day", estimate)
            }
            if let raw = check.review.rawCalories, let calories = check.current.calories, !check.review.manual {
                row("Calculated target", number(Int(raw.rounded())) + " kcal/day")
                if abs(raw - Double(calories)) < WeeklyProposal.calorieThreshold {
                    Text("We keep your target when the difference is below 50 kcal/day before rounding.")
                        .font(.footnote).foregroundStyle(theme.muted)
                }
            }
            if check.adjustment != nil || (check.review.rawCalories != nil && !check.review.manual && check.current.calories != nil) {
                TargetGuidance()
            }
            if check.review.burn != nil {
                Text("These estimates assume the same daily burn. Actual weight may fluctuate.")
                    .font(.footnote).foregroundStyle(theme.muted)
            }
            Divider()
            goalButton(check)
            row("Next review", dateLabel(check.next))
        }
        .panel()
    }

    @ViewBuilder private func history(_ check: CheckIn) -> some View {
        if let records = store.weeklyPlan?.reviews, !records.isEmpty {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Previous reviews").font(.headline)
                ForEach(records.indices.reversed(), id: \.self) { index in
                    let record = records[index]
                    DisclosureGroup {
                        historyDetail(record)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(dateLabel(record.day, year: true)).font(.subheadline.bold())
                            Text(decision(record)).font(.footnote).foregroundStyle(theme.muted)
                        }
                    }
                    if index == records.indices.last && check.canUndo { undoButton(check) }
                    if index != 0 { Divider() }
                }
            }
            .panel()
            .accessibilityIdentifier("weekly.history")
        }
    }

    private func decision(_ record: WeeklyReviewRecord) -> String {
        if record.context?.undone == true { return "Automatic update undone" }
        if record.context?.auto == true {
            return record.previous == record.applied ? "Automatic review · No changes" : "Updated automatically"
        }
        if record.context?.returning == true, record.previous != record.applied, !record.manualOverride {
            return record.context?.returnTargets == record.applied ? "Temporary adjustment started" : "Previous targets restored"
        }
        if record.context?.snoozedUntil != nil, record.decision == .keep { return "Kept monitoring" }
        if record.manualOverride { return "Custom targets" }
        return record.decision == .keep ? "Targets kept" : "Targets applied"
    }

    private func historyDetail(_ record: WeeklyReviewRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            energy(record.previous.calories, record.applied.calories)
            if let context = record.context, !record.manualOverride,
               !context.returning || context.returnTargets != nil,
               let old = record.previous.calories, let new = record.applied.calories, old != new {
                reasons(context, old: old, new: new, returning: context.returnTargets == record.applied)
            }
            if record.proposed != record.applied, record.proposed != record.previous {
                Text("Suggestion").font(.subheadline.bold())
                Text(record.proposed.reviewChanges(from: record.previous)).font(.footnote).foregroundStyle(theme.muted)
            }
            macroTable(record.previous, record.applied, historical: true)
            if record.context?.undone == true {
                Text("You undid this update and restored the previous targets.").font(.footnote).foregroundStyle(theme.muted)
            }
            if record.previous.macros != record.applied.macros, !record.manualOverride {
                Text(record.macroMessage).font(.footnote).foregroundStyle(theme.muted)
            }
            if let problem = record.context?.dateProblem {
                Text(problem).font(.footnote).foregroundStyle(theme.muted)
            }
            if let date = record.context?.targetDate { row("Goal date", dateLabel(date, year: true)) }
            row("Known intake", number(record.nutritionDays) + " of 7 days")
            row("Weigh-ins", number(record.weightDays) + " of 7 days")
            if let burn = record.coach.supportedExpenditure { row("Estimated burn", number(Int(burn.rounded())) + " kcal/day") }
        }
        .padding(.vertical, 8)
    }

    private func undoButton(_ check: CheckIn) -> some View {
        Button("Undo automatic update", systemImage: "arrow.uturn.backward") {
            commit(check) { store.undoAutomatic(today: today) }
        }
        .ainsiActionStyle().accessibilityIdentifier("weekly.undo")
    }
}
