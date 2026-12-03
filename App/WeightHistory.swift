import Foundation

struct WeightHistory {
    enum Range: Int { case month = 29, quarter = 90 }
    struct DayValue: Identifiable {
        let day: String
        let weight: Double?
        let average: Double?
        var id: String { day }
    }

    struct Segment: Identifiable {
        let start: DayValue
        let end: DayValue
        var isDashed: Bool { start.weight == nil || end.weight == nil }
        var id: String { start.day }
    }

    let days: [DayValue]
    let segments: [Segment]

    var weeklyDifference: Double? {
        guard let current = days.last?.average, let previous = days.dropLast(7).last?.average else { return nil }
        return current - previous
    }

    init(weights: [String: Double], through: String, range: Range = .month) {
        let calendar = Day.calendar
        let last = Day.date(through)
        let visibleDays = range.rawValue
        let previousDaysInAverage = 6
        let firstOffset = -(visibleDays - 1 + previousDaysInAverage)
        let keys = (firstOffset...0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: last).map(Day.key)
        }
        let measurements = keys.map { day in
            weights[day].flatMap { Coach.weightRange.contains($0) ? $0 : nil }
        }
        days = keys.indices.dropFirst(previousDaysInAverage).map { index in
            let window = measurements[(index - previousDaysInAverage)...index].compactMap { $0 }
            let average = window.isEmpty ? nil : window.reduce(0, +) / Double(window.count)
            return DayValue(day: keys[index], weight: measurements[index], average: average)
        }
        segments = zip(days, days.dropFirst()).compactMap { start, end in
            guard start.average != nil, end.average != nil else { return nil }
            return Segment(start: start, end: end)
        }
    }
}

struct WeightEquation {
    static let paceRange = 0.1...0.4

    private static func distance(start: Double?, goal: Double?, direction: CoachGoal) -> Double? {
        guard let start, let goal, Coach.weightRange.contains(start), Coach.weightRange.contains(goal),
              direction != .maintain, direction == .lose ? start > goal : start < goal else { return nil }
        return abs(goal - start)
    }

    static func weeks(start: Double?, goal: Double?, pace: Double, direction: CoachGoal) -> Double? {
        guard paceRange.contains(pace),
              let kg = distance(start: start, goal: goal, direction: direction) else { return nil }
        return kg / pace
    }

    static func pace(start: Double?, goal: Double?, weeks: Double, direction: CoachGoal) -> Double? {
        guard weeks.isFinite, weeks > 0,
              let kg = distance(start: start, goal: goal, direction: direction) else { return nil }
        let rate = kg / weeks
        // Decimal weights can put an exact endpoint just outside the allowed range.
        if abs(rate - paceRange.lowerBound) < 1e-12 { return paceRange.lowerBound }
        if abs(rate - paceRange.upperBound) < 1e-12 { return paceRange.upperBound }
        return paceRange.contains(rate) ? rate : nil
    }

    static func weekBounds(start: Double?, goal: Double?, direction: CoachGoal) -> ClosedRange<Double>? {
        guard let kg = distance(start: start, goal: goal, direction: direction) else { return nil }
        return (kg / paceRange.upperBound)...(kg / paceRange.lowerBound)
    }
}

/// Calendar time at the requested pace, independent of the calorie simulation.
struct GoalTimeline {
    let days: Int

    init?(weight: Double?, goal: Double?, direction: CoachGoal, pace: Double) {
        guard let weeks = WeightEquation.weeks(start: weight, goal: goal, pace: pace, direction: direction) else { return nil }
        // Cancel floating-point noise at whole-day boundaries (e.g. 77.2 − 77).
        days = max(1, Int(ceil(weeks * 7 - 1e-9)))
    }
}

// Hall's linearised energy balance model for a sustained change in intake.
// https://pmc.ncbi.nlm.nih.gov/articles/PMC4127345/
struct WeightForecast {
    enum Outcome: Equatable {
        case crossing(Int), reached, steady, away, plateau, later, open, shortTerm
    }

    let start: Double
    let goal: Double?
    let outcome: Outcome
    private let asymptoticChange: Double
    private static let timeConstant = 9100.0 / 22
    private static let limit = 730

    var horizon: Int {
        switch outcome {
        case .shortTerm: return 7
        case .crossing(let day): return max(84, day)
        case .later: return Self.limit
        default: return 84
        }
    }

    func kg(at day: Int) -> Double {
        start - asymptoticChange * expm1(-Double(day) / Self.timeConstant)
    }

    init?(weight: Double?, maintenance: Double?, calories: Int?, goal: Double?, direction: CoachGoal) {
        guard let weight, Coach.weightRange.contains(weight),
              let maintenance, (Double(Coach.energyRange.lowerBound)...Double(Coach.energyRange.upperBound)).contains(maintenance),
              let calories, Coach.energyRange.contains(calories) else { return nil }

        start = weight
        self.goal = direction == .maintain ? nil : goal
        if let target = self.goal, !Coach.weightRange.contains(target) { return nil }
        let difference = Double(calories) - maintenance
        asymptoticChange = difference / 22
        // Beyond 1% per week, show only a short scenario without a goal date.
        if abs(difference) * 7 / 9100 > weight * 0.01 {
            outcome = .shortTerm
        } else if let target = self.goal {
            let delta = target - weight
            if direction == .lose ? delta >= 0 : delta <= 0 {
                outcome = .reached
            } else if difference == 0 {
                outcome = .steady
            } else if delta * difference < 0 {
                outcome = .away
            } else if abs(delta) >= abs(asymptoticChange) {
                outcome = .plateau
            } else {
                let days = -Self.timeConstant * log1p(-delta / asymptoticChange)
                outcome = days > Double(Self.limit) ? .later : .crossing(max(1, Int(ceil(days))))
            }
        } else {
            outcome = difference == 0 ? .steady : .open
        }
        guard Coach.weightRange.contains(kg(at: horizon)) else { return nil }
    }
}

import Charts
import SwiftUI

struct WeightForecastView<GoalField: View>: View {
    let today: String
    let weight: Double?
    let maintenance: Double?
    let calories: Int?
    let goal: Double?
    let direction: CoachGoal
    let pace: Double

    @Binding var showPlan: Bool
    @ViewBuilder let goalField: () -> GoalField
    @State private var showDetails = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let forecast = WeightForecast(weight: weight, maintenance: maintenance, calories: calories,
                                      goal: goal, direction: direction)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Weight forecast").font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    showPlan.toggle()
                } label: {
                    Label("Settings", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
                .accessibilityLabel("Plan settings")
                .accessibilityValue(showPlan ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("goal.settings")
                Button {
                    showDetails.toggle()
                } label: {
                    Image(systemName: showDetails ? "info.circle.fill" : "info.circle")
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
                .accessibilityLabel("How the forecast works")
                .accessibilityValue(showDetails ? "Expanded" : "Collapsed")
            }
            if showDetails {
                Text("The plan divides the weight left to change by your weekly pace. Keeping that pace may require adjustments at weekly reviews. The chart uses [Chow and Hall’s model](https://pmc.ncbi.nlm.nih.gov/articles/PMC4127345/) with fixed calories and activity. As your weight changes, so do your energy needs. Both dates are estimates.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            let dates = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            dates {
                if let plan = GoalTimeline(weight: weight, goal: goal, direction: direction, pace: pace) {
                    estimate("Plan", days: plan.days)
                        .accessibilityIdentifier("forecast.plan")
                }
                if let forecast {
                    headline(forecast.outcome)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("forecast.summary")
                }
            }
            if let forecast {
                if forecast.outcome == .shortTerm {
                    Text("At this intake, the estimated rate of change exceeds 1% of your weight per week. Longer forecasts are unreliable at this rate.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("forecast.warning")
                }
                graph(forecast)
            } else {
                Text(missingMessage).font(.footnote).foregroundStyle(Theme.muted)
            }
            // Keep the goal field mounted while an incomplete input changes the forecast.
            if direction != .maintain {
                goalField()
            } else if let forecast {
                HStack(alignment: .top, spacing: 6) {
                    reading("Today", forecast.start)
                    Spacer(minLength: 0)
                    reading(forecast.outcome == .shortTerm ? "After 7 days" : "Forecast · " + date(after: forecast.horizon),
                            forecast.kg(at: forecast.horizon), alignment: .trailing)
                }
            }
        }
        .foregroundStyle(Theme.ink)
    }

    private var missingMessage: String {
        if weight == nil {
            return direction == .maintain ? "Add a recent weigh-in to see your forecast."
                : "Enter your starting weight below or add a recent weigh-in to see your forecast."
        }
        if maintenance == nil { return "Add your maintenance calories to see your forecast." }
        if calories == nil { return "Choose a daily calorie target to see your forecast." }
        return "This change is outside the forecast range. Check your weight and calorie settings."
    }

    private func date(after days: Int) -> String {
        let start = Day.date(today)
        let end = Day.calendar.date(byAdding: .day, value: days, to: start) ?? start
        let style = Date.FormatStyle().day().month(.abbreviated).locale(journalLocale)
        return end.formatted(Day.calendar.isDate(start, equalTo: end, toGranularity: .year) ? style : style.year())
    }

    private func estimate(_ title: String, days: Int) -> some View {
        let value = date(after: days)
        let caption = Text(title).font(.caption).foregroundStyle(Theme.muted)
        return Text("\(caption)\n\(value)")
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(title + ", " + value)
    }

    @ViewBuilder private func headline(_ outcome: WeightForecast.Outcome) -> some View {
        switch outcome {
        case .shortTerm: Text("7-day scenario")
        case .crossing(let day): estimate("Fixed intake", days: day)
        case .later: Text("Goal more than 2 years away")
        case .reached: Text("Goal already reached")
        case .steady: Text("Weight likely to stay steady")
        case .away: Text("Moving away from your goal")
        case .plateau: Text("Weight levels off before your goal")
        case .open: Text("Estimated change over 12 weeks")
        }
    }

    private func reading(_ label: String, _ value: Double, alignment: HorizontalAlignment = .leading) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(Theme.muted)
            Text(value.formatted(.number.precision(.fractionLength(1)).locale(journalLocale)) + " kg")
                .font(.subheadline.weight(.semibold)).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }

    private func graph(_ forecast: WeightForecast) -> some View {
        let end = forecast.kg(at: forecast.horizon)
        let values = [forecast.start, end, forecast.goal ?? end]
        let low = values.min() ?? end
        let high = values.max() ?? end
        let padding = max(0.3, (high - low) * 0.15)
        let floor = low - padding
        let intervals = min(24, forecast.horizon)
        let days = (0...intervals).map { $0 * forecast.horizon / intervals }
        return Chart {
            ForEach(days, id: \.self) { day in
                AreaMark(x: .value("Day", day), yStart: .value("Base", floor),
                         yEnd: .value("Weight", forecast.kg(at: day)))
                    .foregroundStyle(LinearGradient(colors: [Theme.lime.opacity(0.65), Theme.lime.opacity(0.04)],
                                                    startPoint: .top, endPoint: .bottom))
            }
            if let goal = forecast.goal {
                RuleMark(y: .value("Goal", goal))
                    .foregroundStyle(Theme.muted.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            }
            ForEach(days, id: \.self) { day in
                LineMark(x: .value("Day", day), y: .value("Weight", forecast.kg(at: day)))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(Theme.accent)
            }
            PointMark(x: .value("Day", 0), y: .value("Today", forecast.start))
                .symbolSize(44).foregroundStyle(Theme.accent)
            PointMark(x: .value("Day", forecast.horizon), y: .value("Forecast", end))
                .symbolSize(66).foregroundStyle(Theme.accent)
            if case .crossing(let day) = forecast.outcome, let target = forecast.goal {
                PointMark(x: .value("Day", day), y: .value("Goal", target))
                    .symbolSize(92).foregroundStyle(Theme.accent)
                PointMark(x: .value("Day", day), y: .value("Goal", target))
                    .symbolSize(32).foregroundStyle(Theme.lime)
            }
        }
        .chartXScale(domain: 0...forecast.horizon, range: .plotDimension(padding: 6))
        .chartYScale(domain: floor...(high + padding))
        .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
        .frame(height: 100)
        .accessibilityHidden(true)
    }
}
