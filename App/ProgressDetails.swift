import SwiftUI

private func signedWeight(_ value: Double, rate: Bool = false) -> String {
    let sign = abs(value) < 0.005 ? "" : value > 0 ? "+" : "−"
    let precision = rate ? 2...2 : 1...2
    return sign + abs(value).formatted(.number.precision(.fractionLength(precision)).locale(progressLocale)) + " kg"
}

struct ProgressChangesCard: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var explaining = false
    let histories: [WeightHistory.Range: WeightHistory]
    let selected: WeightHistory.Range
    let choose: (WeightHistory.Range) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Weight changes").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { explaining = true } label: {
                    Image(systemName: "info.circle").foregroundStyle(theme.accent)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("How weight changes are calculated")
                .accessibilityIdentifier("progress.changes.info")
                .padding(.trailing, -10)
            }
            .padding(.top, -14)
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 0) {
                    Text("Period")
                    Spacer(minLength: 0)
                    Text("Change").frame(width: column, alignment: .trailing)
                    Text("Per week").frame(width: column, alignment: .trailing)
                }
                .font(.footnote.weight(.medium)).foregroundStyle(theme.muted)
                .padding(.bottom, 3)
            }
            ForEach(WeightHistory.Range.allCases, id: \.self) { period in
                if let history = histories[period] {
                    row(history)
                    if period != .all { Divider().opacity(period == selected ? 0 : 1) }
                }
            }
        }
        .padding(.bottom, -11)
        .panel()
        .buttonStyle(.plain)
        .alert("Weight changes", isPresented: $explaining) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Change compares the 7-day weight averages at the start and end of each period. Weekly pace uses the actual number of days between them. A dash means there isn’t a week of history or one of the averages is missing.\n\nChoose a row to see that period on the chart.")
        }
    }

    @ScaledMetric(relativeTo: .subheadline) private var column: CGFloat = 86

    private func row(_ history: WeightHistory) -> some View {
        let period = history.range
        let active = selected == period
        let change = history.trend.map { signedWeight($0.change) } ?? "—"
        let weekly = history.trend.map { signedWeight($0.weekly, rate: true) } ?? "—"
        return Button { choose(period) } label: {
            let name = Text(period.title).fontWeight(active ? .bold : .medium)
                .foregroundStyle(active ? theme.positive : theme.ink)
            let total = Text(change).fontWeight(.semibold)
            let rate = Text(weekly).foregroundStyle(theme.muted)
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        name
                        LabeledContent("Change") { total }
                        LabeledContent("Per week") { rate }
                    }
                    .padding(.vertical, 8)
                } else {
                    HStack(spacing: 0) {
                        name.frame(maxWidth: .infinity, alignment: .leading)
                        if typeSize <= .xLarge {
                            sparkline(history).frame(maxWidth: 56).padding(.leading, 5)
                        }
                        total.frame(maxWidth: column, alignment: .trailing)
                        rate.frame(maxWidth: column, alignment: .trailing)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .font(.subheadline).monospacedDigit()
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 14).fill(theme.positive.opacity(0.11)).padding(.horizontal, -9)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(period.title)
        .accessibilityValue(history.trend == nil ? "Insufficient data" : change + ", " + weekly + " per week")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("progress.changes.\(period.rawValue)")
    }

    private func sparkline(_ history: WeightHistory) -> some View {
        Canvas { context, size in
            let points = history.days.compactMap(\.average)
            guard let low = points.min(), let high = points.max(), history.elapsedDays > 0 else { return }
            let span = max(0.1, high - low)
            let center = (low + high) / 2
            for run in history.days.split(whereSeparator: { $0.average == nil }) {
                var path = Path()
                for i in run.indices {
                    guard let average = run[i].average else { continue }
                    let x = size.width * CGFloat(run[i].offset) / CGFloat(history.elapsedDays)
                    let y = size.height * (0.44 - 0.72 * CGFloat((average - center) / span))
                    if i == run.startIndex { path.move(to: CGPoint(x: x, y: y)) }
                    else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                context.stroke(path, with: .color(theme.positive), style: StrokeStyle(lineWidth: 1.7, lineJoin: .round))
                let firstX = size.width * CGFloat(run[run.startIndex].offset) / CGFloat(history.elapsedDays)
                path.addLine(to: CGPoint(x: path.currentPoint?.x ?? firstX, y: size.height))
                path.addLine(to: CGPoint(x: firstX, y: size.height))
                path.closeSubpath()
                let gradient = Gradient(colors: [theme.positive.opacity(0.24), theme.positive.opacity(0.01)])
                context.fill(path, with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }
}

struct ProgressGoalSummary: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let report: ProgressReport

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: MainTabLayout.gap) {
                    ProgrammeCard(today: report.today)
                    VStack(alignment: .leading, spacing: 10) {
                        if let reference = report.proposal.referenceKg {
                            LabeledContent("7-day average", value: kg(reference) + " kg")
                            if let goal = report.settings.goalWeight, report.settings.goal != .maintain, !report.goal.reached {
                                LabeledContent("Remaining", value: kg(abs(reference - goal)) + " kg")
                            }
                        }
                        if report.settings.manualTargets == true, report.goal.calories != nil {
                            Text("Your calorie and macro targets stay fixed until you edit them.")
                                .foregroundStyle(theme.muted)
                        } else if let band = report.settings.weightRange, let maintenance = report.maintenance {
                            LabeledContent("Target range", value: "\(kg(band.lower))–\(kg(band.upper)) kg")
                            if let mean = maintenance.average {
                                LabeledContent("From \(kg(band.centre)) kg", value: signedWeight(mean - band.centre))
                            }
                            if let trend = maintenance.trend {
                                LabeledContent("Change this week", value: signedWeight(trend))
                            }
                            Text(rangeExplanation(maintenance)).foregroundStyle(theme.muted)
                            Text("Time in range compares each day’s 7-day average with your current range. We skip days with fewer than 3 weigh-in days in that window.")
                                .foregroundStyle(theme.muted)
                        } else if report.settings.goal != .maintain, !report.goal.reached {
                            scheduleDetails
                        } else if report.settings.goal == .maintain {
                            Text("Choose a target weight and range in Edit to track maintenance.")
                        }
                        if report.goal.calories == nil {
                            Text("Set your daily targets in Edit to start comparing them with your diary.")
                        } else if report.settings.goal != .maintain && !report.goal.reached {
                            if report.proposal.referenceKg == nil {
                                Text("Log a weight from the last seven days to see your progress.")
                            } else if report.goal.manualStart != nil && report.forecast == nil {
                                Text("The forecast uses a different starting weight. Open Edit to see that scenario.")
                            } else if report.settings.goalWeight == nil {
                                Text("Choose a goal weight in Edit to see a forecast.")
                            } else if report.forecast == nil && report.goal.unavailablePlanMessage == nil {
                                Text("A weekly forecast needs a maintenance estimate and a plan that moves toward your goal.")
                            }
                        }
                    }
                    .font(.subheadline)
                    .panel()
                }
                .padding(.vertical, MainTabLayout.top)
            }
            .mainTabPage()
            .navigationTitle("Goal progress").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .tint(theme.accent)
        .presentationDetents([.medium, .large])
    }

    private func rangeExplanation(_ assessment: WeightRange.Assessment) -> String {
        switch assessment.status {
        case .insufficient:
            return "Weigh in on 3 separate days within 7 days to see your status."
        case .within:
            return "Your 7-day average is in range. Individual weigh-ins can fall outside it."
        case .watching:
            return "Your 7-day average is beyond the range. We’ll check whether it stays on the same side over 3 separate weigh-in days."
        case .outside:
            return "Your 7-day average has stayed outside on at least 3 weigh-in days. Open Weekly review to see your options."
        }
    }

    @ViewBuilder private var scheduleDetails: some View {
        if report.settings.targetDate != nil {
            if let expected = report.expectedWeight {
                LabeledContent("Planned today", value: kg(expected) + " kg")
                Text("On track means your 7-day average is within 0.3 kg of today’s planned weight, based on your start and target dates. We need at least 3 weigh-in days this week.")
                    .foregroundStyle(theme.muted)
            } else {
                Text("Check your starting weight and deadline in Edit to compare your weight with the plan.")
            }
        } else if WeightEquation.paceRange.contains(report.settings.rate) {
            let signed = report.settings.goal == .lose ? -report.settings.rate : report.settings.rate
            let margin = Int((WeightRange.paceTolerance(report.settings.rate) * 1000).rounded())
            LabeledContent("Planned pace", value: signedWeight(signed, rate: true) + "/week")
            if let actual = WeightRange.measuredPace(report.proposal.coach) {
                LabeledContent("Recent pace", value: signedWeight(actual, rate: true) + "/week")
            }
            Text("On track means your pace over the last 3–4 weeks is within \(margin) g/week of your plan. We need at least 6 weigh-in days spanning 3 weeks, including 3 in the past 7 days.")
                .foregroundStyle(theme.muted)
        }
    }
}

struct ProgressGoalsCard: View {
    @Environment(\.ainsiTheme) private var theme
    @State private var selected: Metric?
    @State private var showGoal = false
    @State private var reviewing = false
    let report: ProgressReport
    let range: WeightHistory.Range
    let reviewDue: Bool

    @ViewBuilder private var reviewDetail: some View {
        let proposal = report.proposal
        if proposal.review.returning, let end = proposal.review.returnEnd {
            Text("Temporary target until " + Day.date(end).formatted(.dateTime.day().month(.abbreviated).locale(progressLocale)))
        } else if let until = proposal.review.snoozedUntil {
            Text("Monitoring until " + Day.date(until).formatted(.dateTime.day().month(.abbreviated).locale(progressLocale)))
        } else if reviewDue, proposal.assessment?.status == .within, !proposal.review.manual {
            if proposal.review.macroConflict {
                Text("Review locked macros")
            } else if let old = proposal.current.calories, let new = proposal.suggested.calories, old != new {
                Text("Suggested change · " + old.formatted(.number.locale(progressLocale)) +
                     " → " + new.formatted(.number.locale(progressLocale)) + " kcal")
                TargetGuidance()
            }
        }
    }

    private struct Metric: Identifiable {
        let id: String
        let name: String
        let color: Color
        let target: Double?
        let average: KeyPath<ProgressNutrition, Double?>
        let days: KeyPath<ProgressNutrition, Int>

        var unit: String { id == "calories" ? "kcal" : "g" }

        func amount(_ number: Double?, signed: Bool = false) -> String {
            guard let number else { return "—" }
            let sign = signed && number.rounded() > 0 ? "+" : ""
            return sign + number.rounded().formatted(.number.precision(.fractionLength(0)).locale(progressLocale))
        }
    }

    private var metrics: [Metric] {
        let t = report.proposal.current
        return [
            Metric(id: "calories", name: "Calories", color: theme.warning, target: t.calories.map(Double.init),
                   average: \.intake, days: \.logged),
            Metric(id: "protein", name: "Protein", color: theme.protein, target: t.macros?.protein,
                   average: \.protein, days: \.proteinDays),
            Metric(id: "fat", name: "Fat", color: theme.fat, target: t.macros?.fat,
                   average: \.fat, days: \.fatDays),
            Metric(id: "carbs", name: "Carbs", color: theme.carbs, target: t.macros?.carbs,
                   average: \.carbs, days: \.carbsDays)
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { showGoal = true } label: {
                VStack(alignment: .leading, spacing: 6) {
                    CardPair(alignment: .center) {
                        Text("Goal progress").font(.title3.bold())
                    } trailing: {
                        status
                    }
                    summary.font(.footnote).monospacedDigit()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("progress.goal.details")
            .padding(.bottom, 3)
            goalRows
            Divider()
            Button { reviewing = true } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Weekly review", systemImage: "calendar.badge.clock")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(theme.accent)
                        reviewDetail.font(.footnote).foregroundStyle(theme.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(theme.muted)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityHint("Review your targets and previous decisions")
            .accessibilityIdentifier("progress.checkin")
        }
        .padding(.top, -5).padding(.bottom, -11).panel()
        .buttonStyle(.plain)
        .sheet(item: $selected) { metric in detail(metric) }
        .sheet(isPresented: $showGoal) { ProgressGoalSummary(report: report) }
        .sheet(isPresented: $reviewing) {
            NavigationStack { WeeklyReview(today: report.today, intent: .review) }
                .tint(theme.accent).environment(\.locale, progressLocale)
        }
    }

    @ViewBuilder private var summary: some View {
        if let assessment = report.maintenance, let band = report.settings.weightRange {
            if let average = assessment.average {
                CardPair(spacing: 2) {
                    Text(signedWeight(average - band.centre) + " vs \(kg(band.centre)) kg")
                        .fontWeight(.medium)
                } trailing: {
                    if let trend = assessment.trend {
                        Text(signedWeight(trend) + " this week").foregroundStyle(theme.muted)
                    }
                }
            } else {
                Text("Weigh in on 3 days in the past week.").foregroundStyle(theme.muted)
            }
        } else if report.settings.goal != .maintain, !report.goal.reached {
            if let expected = report.expectedWeight {
                CardPair {
                    if let actual = report.proposal.referenceKg { Text("7-day avg " + kg(actual) + " kg") }
                } trailing: {
                    Text("Plan today " + kg(expected) + " kg").foregroundStyle(theme.muted)
                }
            } else if report.settings.targetDate == nil, WeightEquation.paceRange.contains(report.settings.rate) {
                let planned = report.settings.goal == .lose ? -report.settings.rate : report.settings.rate
                CardPair {
                    if let pace = WeightRange.measuredPace(report.proposal.coach) {
                        Text(signedWeight(pace, rate: true) + "/week").fontWeight(.medium)
                    } else {
                        Text("No recent trend")
                    }
                } trailing: {
                    Text("Plan " + signedWeight(planned, rate: true) + "/week").foregroundStyle(theme.muted)
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        if report.settings.manualTargets == true, report.goal.calories != nil {
            Label("Manual targets", systemImage: "slider.horizontal.3").font(.footnote).foregroundStyle(theme.muted)
        } else if let assessment = report.maintenance {
            badge(assessment.status.title, good: assessment.status == .within,
                  alert: assessment.status == .outside)
        } else if report.settings.goal != .maintain {
            let state = report.planStatus
            badge(state.title, good: state == .onTrack || state == .reached, alert: state == .behind)
        } else {
            Label(report.goal.calories == nil ? "Set targets" : "Set range", systemImage: "target")
                .foregroundStyle(theme.accent).font(.subheadline.weight(.medium))
        }
    }

    private func badge(_ title: String, good: Bool, alert: Bool) -> some View {
        let tint = good ? theme.positive : alert ? theme.accent : theme.muted
        return Label(title, systemImage: good ? "checkmark.circle" : alert ? "scope" : "info.circle")
            .font(.footnote.weight(.semibold)).foregroundStyle(tint)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private var goalRows: some View {
        let period = report.nutrition[range] ?? .empty
        let items = metrics
        let scale = items.reduce(1.2) { upper, metric in
            guard let target = metric.target, target > 0, let value = period[keyPath: metric.average] else { return upper }
            return max(upper, value / target)
        }
        func name(_ metric: Metric) -> Text {
            Text(metric.name).fontWeight(.medium)
        }
        func amount(_ metric: Metric) -> Text {
            Text(metric.amount(period[keyPath: metric.average])).fontWeight(.semibold)
                + Text(" / " + metric.amount(metric.target) + " " + metric.unit).foregroundColor(theme.muted)
        }

        // Size both columns to the widest label so every button switches layout together.
        let names = ZStack { ForEach(items) { name($0) } }.fixedSize().hidden()
        let amounts = ZStack { ForEach(items) { amount($0) } }.fixedSize().hidden()
        return ForEach(items) { metric in
            let current = period[keyPath: metric.average]
            let bar = track(metric, value: current, scale: scale)
            Button { selected = metric } label: {
                HStack(spacing: 9) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            names.overlay(alignment: .leading) { name(metric) }
                            bar.frame(minWidth: 38)
                            amounts.overlay(alignment: .trailing) { amount(metric) }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            CardPair { name(metric) } trailing: { amount(metric) }
                            bar
                        }
                        .padding(.vertical, 8)
                    }
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(theme.muted)
                }
                .font(.subheadline).monospacedDigit()
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(metric.name)
            .accessibilityValue(metric.amount(current) + " of " + metric.amount(metric.target) + " " + metric.unit)
            .accessibilityIdentifier("progress.goals." + metric.id)
        }
    }

    private func track(_ metric: Metric, value: Double?, scale: Double) -> some View {
        GeometryReader { proxy in
            let targetX = proxy.size.width / scale
            Capsule().fill(metric.color.opacity(0.16))
            if let goal = metric.target, goal > 0 {
                if let value {
                    Capsule().fill(metric.color).frame(width: targetX * (value / goal))
                }
                Capsule().fill(theme.ink.opacity(0.75)).frame(width: 1.5, height: 13)
                    .offset(x: targetX - 0.75, y: -3.5)
            }
        }
        .frame(height: 6)
    }

    private func detail(_ metric: Metric) -> some View {
        let current = report.nutrition[range] ?? .empty
        let average = current[keyPath: metric.average]
        let suffix = " " + metric.unit
        return NavigationStack {
            Form {
                Section {
                    LabeledContent("Daily target", value: metric.amount(metric.target) + suffix)
                    LabeledContent("Daily average", value: metric.amount(average) + suffix)
                    if let average, let target = metric.target {
                        LabeledContent("Difference", value: metric.amount(average - target, signed: true) + suffix)
                    }
                    LabeledContent("Days with data", value: "\(current[keyPath: metric.days]) of \(current.days)")
                } header: { Text(range.title) } footer: {
                    Text("Averages include completed days with full \(metric.name.lowercased()) data. Targets are your current plan.")
                }
                .listRowBackground(theme.panel)
                Section("Daily averages by period") {
                    ForEach(WeightHistory.Range.allCases, id: \.self) { period in
                        let value = report.nutrition[period]?[keyPath: metric.average]
                        LabeledContent(period.title, value: metric.amount(value) + suffix)
                            .fontWeight(range == period ? .semibold : .regular)
                    }
                }
                .listRowBackground(theme.panel)
            }
            .scrollContentBackground(.hidden).background(theme.bg)
            .navigationTitle(metric.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { selected = nil } }
        }
        .tint(theme.accent)
        .presentationDetents([.large])
    }
}
