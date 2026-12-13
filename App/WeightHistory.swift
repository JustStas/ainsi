import Foundation

struct WeightHistory {
    enum Range: Int, CaseIterable {
        case week = 7, month = 28, quarter = 90, year = 365, all = 0

        var title: String {
            switch self {
            case .week: "7 days"
            case .month: "4 weeks"
            case .quarter: "3 months"
            case .year: "1 year"
            case .all: "All time"
            }
        }
    }
    struct DayValue: Identifiable {
        let day: String
        let offset: Int
        let weight: Double?
        let average: Double?
        let measurementCount: Int
        var averageTitle: String { measurementCount == 1 ? "1 weigh-in in 7 days" : "7-day average" }
        var id: String { day }
    }

    struct Segment: Identifiable {
        let start: DayValue
        let end: DayValue
        var isDashed: Bool { start.weight == nil || end.weight == nil }
        var id: String { start.day }
    }

    let range: Range
    let days: [DayValue]
    var elapsedDays: Int { days.last?.offset ?? 0 }
    var segments: [Segment] {
        zip(days, days.dropFirst()).compactMap { start, end in
            guard start.average != nil, end.average != nil else { return nil }
            return Segment(start: start, end: end)
        }
    }

    func reading(at offset: Int) -> DayValue? {
        guard (0...elapsedDays).contains(offset), let last = days.last else { return nil }
        if days.indices.contains(offset), days[offset].offset == offset { return days[offset] }
        if let existing = days.first(where: { $0.offset == offset }) { return existing }
        guard let date = Day.calendar.date(byAdding: .day, value: offset - elapsedDays, to: Day.date(last.day)) else { return nil }
        return DayValue(day: Day.key(date), offset: offset, weight: nil, average: nil, measurementCount: 0)
    }

    var latest: DayValue? { days.last { $0.weight != nil } }

    var measuredChange: (from: String, kg: Double)? {
        guard let first = days.first(where: { $0.weight != nil }), let start = first.weight,
              let last = latest, first.day != last.day, let end = last.weight else { return nil }
        return (from: first.day, kg: end - start)
    }

    var weeklyDifference: Double? {
        guard let current = days.last?.average, let previous = reading(at: elapsedDays - 7)?.average else { return nil }
        return current - previous
    }

    // Compare the same two seven-day averages used by the chart. Short or
    // stale histories must not imply a flat trend or a full year of progress.
    var trend: (change: Double, weekly: Double)? {
        let elapsed = elapsedDays
        guard elapsed >= 7, let start = days.first?.average, let end = days.last?.average else { return nil }
        return (end - start, (end - start) * 7 / Double(elapsed))
    }

    init(weights: [String: Double], through: String, range: Range = .month) {
        let calendar = Day.calendar
        let last = Day.date(through)
        self.range = range
        // N elapsed days have N + 1 boundaries, including today's weigh-in.
        if range == .all {
            // A distant import can precede years of empty dates. Keep the
            // seven affected days plus one gap marker per measurement. Plot
            // positions and inspection still use real elapsed calendar days.
            var readings = [Int: Double]()
            var offsets: Set<Int> = [0, -1]
            for (day, weight) in weights where day <= through && Coach.weightRange.contains(weight) {
                guard WeeklyPlan.isValidDay(day),
                      let n = calendar.dateComponents([.day], from: last, to: Day.date(day)).day else { continue }
                readings[n] = weight
                offsets.formUnion(n...min(n + 7, 0))
            }
            let first = offsets.min() ?? 0
            days = offsets.sorted().compactMap { n in
                guard let date = calendar.date(byAdding: .day, value: n, to: last) else { return nil }
                let window = ((n - 6)...n).compactMap { readings[$0] }
                return DayValue(day: Day.key(date), offset: n - first, weight: readings[n],
                                average: window.isEmpty ? nil : window.reduce(0, +) / Double(window.count),
                                measurementCount: window.count)
            }
            return
        }
        let previousDaysInAverage = 6
        let firstOffset = -(range.rawValue + previousDaysInAverage)
        let keys = (firstOffset...0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: last).map(Day.key)
        }
        let measurements = keys.map { day in
            weights[day].flatMap { Coach.weightRange.contains($0) ? $0 : nil }
        }
        days = keys.indices.dropFirst(previousDaysInAverage).map { index in
            let window = measurements[(index - previousDaysInAverage)...index].compactMap { $0 }
            let average = window.isEmpty ? nil : window.reduce(0, +) / Double(window.count)
            return DayValue(day: keys[index], offset: index - previousDaysInAverage, weight: measurements[index],
                            average: average, measurementCount: window.count)
        }
    }
}

struct WeightEquation {
    static let paceRange = 0.1...0.4

    fileprivate static func distance(start: Double?, goal: Double?, direction: CoachGoal) -> Double? {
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

/// The starting pace implied by the selected daily intake. A manual intake
/// can be previewed even when it is outside the coach's adjustment limits.
struct IntakePace {
    private static let energy = Double(Coach.energyRange.lowerBound)...Double(Coach.energyRange.upperBound)
    private static let kcalPerKg = 7700.0
    private let maintenance: Double
    private let adjustment: Double
    let direction: CoachGoal
    let rate: Double

    init?(maintenance: Double, calories: Int) {
        guard Self.energy.contains(maintenance), Coach.energyRange.contains(calories) else { return nil }
        self.maintenance = maintenance
        let delta = Double(calories) == maintenance.rounded() ? 0 : Double(calories) - maintenance
        direction = delta == 0 ? .maintain : (delta < 0 ? .lose : .gain)
        adjustment = abs(delta)
        rate = adjustment * 7 / Self.kcalPerKg
    }

    func weeks(start: Double?, goal: Double?) -> Double? {
        guard let start, rate > 0, rate <= start * 0.01,
              let kg = WeightEquation.distance(start: start, goal: goal, direction: direction) else { return nil }
        return kg / rate
    }

    func planRate(for goal: CoachGoal) -> Double? {
        guard goal == direction, WeightEquation.paceRange.contains(rate),
              adjustment <= 0.15 * maintenance else { return nil }
        return rate
    }

    static func calories(maintenance: Double, rate: Double, direction: CoachGoal) -> Int? {
        guard energy.contains(maintenance), rate.isFinite,
              direction == .maintain || WeightEquation.paceRange.contains(rate) else { return nil }
        let adjustment = direction == .maintain ? 0 : min(rate * kcalPerKg / 7, 0.15 * maintenance)
        let target = maintenance + (direction == .lose ? -adjustment : adjustment)
        guard energy.contains(target) else { return nil }
        return Int((target / 10).rounded()) * 10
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
            if direction.isReached(weight: weight, goal: target) {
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

/// A fixed-intake simulation or a constant-pace plan with weekly calorie estimates.
struct ForecastSeries {
    let horizon: Int
    private let forecast: WeightForecast
    private let weeklyChange: Double?
    private let targets: [Int]

    init?(forecast: WeightForecast, plan: GoalTimeline?, maintenance: Double, calories: Int,
          pace: Double, direction: CoachGoal, planned: Bool) {
        let limits = Double(Coach.energyRange.lowerBound)...Double(Coach.energyRange.upperBound)
        guard limits.contains(maintenance), Coach.energyRange.contains(calories) else { return nil }
        self.forecast = forecast
        guard planned else {
            horizon = forecast.horizon
            weeklyChange = nil
            targets = [calories]
            return
        }

        guard let plan, let goal = forecast.goal,
              GoalTimeline(weight: forecast.start, goal: goal, direction: direction, pace: pace)?.days == plan.days
        else { return nil }
        horizon = plan.days
        let change = direction == .lose ? -pace : pace
        weeklyChange = change
        let adjustment = change * 7700 / 7
        var reviews = [Int]()
        for week in 0...(plan.days / 7) {
            let kg = min(Double(week) * pace, abs(goal - forecast.start))
            let expenditure = maintenance + (direction == .lose ? -kg : kg) * 22
            let target = expenditure + adjustment
            // A capped target cannot support a straight line at the requested pace.
            guard limits.contains(expenditure), limits.contains(target),
                  abs(adjustment) <= 0.15 * expenditure else { return nil }
            reviews.append(Int((target / 10).rounded()) * 10)
        }
        targets = reviews
    }

    func kg(at day: Int) -> Double {
        let day = min(max(0, day), horizon)
        guard let weeklyChange, let goal = forecast.goal else { return forecast.kg(at: day) }
        return day == horizon ? goal : forecast.start + weeklyChange * Double(day) / 7
    }

    func kcal(at day: Int) -> Int {
        targets[min(max(0, day) / 7, targets.count - 1)]
    }
}

/// Both the goal summary and the editor derive the saved date from the
/// weekly plan. Inspecting fixed calories only changes the displayed graph.
struct ForecastScenarios {
    let forecast: WeightForecast
    let weekly: ForecastSeries?
    let planLimited: Bool
    private let fixed: ForecastSeries

    init?(weight: Double?, maintenance: Double?, calories: Int?, goal: Double?, direction: CoachGoal, pace: Double) {
        guard let maintenance, let calories,
              let forecast = WeightForecast(weight: weight, maintenance: maintenance, calories: calories,
                                            goal: goal, direction: direction) else { return nil }
        let aligned = IntakePace(maintenance: maintenance, calories: calories)?.direction == direction
        let plan = aligned ? GoalTimeline(weight: weight, goal: goal, direction: direction, pace: pace) : nil
        guard let fixed = ForecastSeries(forecast: forecast, plan: plan, maintenance: maintenance, calories: calories,
                                        pace: pace, direction: direction, planned: false) else { return nil }
        self.forecast = forecast
        self.fixed = fixed
        weekly = ForecastSeries(forecast: forecast, plan: plan, maintenance: maintenance, calories: calories,
                                pace: pace, direction: direction, planned: true)
        planLimited = plan != nil && weekly == nil
    }

    func display(showComparison: Bool) -> ForecastSeries {
        showComparison ? fixed : (weekly ?? fixed)
    }

    var unavailablePlanMessage: String? {
        guard weekly == nil, forecast.goal != nil else { return nil }
        if planLimited { return "No plan date at this pace. Weekly targets would exceed the calorie or adjustment limits." }
        switch forecast.outcome {
        case .away: return "At this intake, weight moves away from your goal."
        case .steady: return "At this intake, weight is likely to stay steady."
        case .plateau: return "At this intake, weight levels off before your goal."
        case .crossing, .later, .shortTerm: return "No weekly plan date is available at this intake."
        case .open, .reached: return nil
        }
    }
}

/// A reversal can pass through the original x with a nonzero y offset.
/// Decide the axis once per contact, then track absolute positions to the last sample.
struct ForecastDrag {
    private var horizontal: Bool?
    private(set) var day: Int?

    mutating func update(translation: CGSize, x: CGFloat, width: CGFloat, horizon: Int, bins: Bool = false) {
        if horizontal == nil { horizontal = abs(translation.width) > abs(translation.height) }
        guard horizontal == true else { return }
        day = Self.plotDay(x, width: width, horizon: horizon, bins: bins)
    }

    static func plotDay(_ x: CGFloat, width: CGFloat, horizon: Int, bins: Bool = false) -> Int {
        if bins {
            // A bar owns its entire interval, unlike a point on a continuous axis.
            return min(horizon, Int(max(0, x) / max(1, width) * CGFloat(horizon + 1)))
        }
        let fraction = min(1, max(0, (x - 6) / max(1, width - 12)))
        return Int((fraction * CGFloat(horizon)).rounded())
    }
}

import SwiftUI

/// Let the enclosing scroll view take vertical pans before the chart accepts them.
struct ChartDayTouchSurface: UIViewRepresentable {
    let horizon: Int
    @Binding var selection: Int?
    var bins = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let handler = context.coordinator
        let pan = UIPanGestureRecognizer(target: handler, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = handler
        view.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: handler, action: #selector(Coordinator.tap(_:)))
        tap.require(toFail: pan)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.surface = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var surface: ChartDayTouchSurface
        private var drag = ForecastDrag()
        private var previous: Int?

        init(_ surface: ChartDayTouchSurface) { self.surface = surface }

        private func sample(_ pan: UIPanGestureRecognizer) {
            guard let view = pan.view else { return }
            let delta = pan.translation(in: view)
            drag.update(translation: CGSize(width: delta.x, height: delta.y),
                        x: pan.location(in: view).x, width: view.bounds.width, horizon: surface.horizon, bins: surface.bins)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            drag = ForecastDrag()
            sample(pan)
            return drag.day != nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let scroll = other.view as? UIScrollView else { return false }
            return other === scroll.panGestureRecognizer
        }

        @objc func pan(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began:
                previous = surface.selection
                fallthrough
            case .changed, .ended:
                sample(pan)
                if let day = drag.day, day != surface.selection { surface.selection = day }
            case .cancelled:
                surface.selection = previous
            default: break
            }
        }

        @objc func tap(_ tap: UITapGestureRecognizer) {
            guard let view = tap.view else { return }
            let next = ForecastDrag.plotDay(tap.location(in: view).x, width: view.bounds.width,
                                            horizon: surface.horizon, bins: surface.bins)
            surface.selection = surface.bins && surface.selection == next ? nil : next
        }
    }
}

struct WeightForecastView<GoalField: View>: View {
    @Environment(\.ainsiTheme) private var theme
    let today: String
    let weight: Double?
    let maintenance: Double?
    let calories: Int?
    let goal: Double?
    let direction: CoachGoal
    let pace: Double
    let manualStart: Bool

    @Binding var showPlan: Bool
    @ViewBuilder let goalField: () -> GoalField
    @State private var showDetails = false
    @State private var showComparison = false
    @State private var inspectedDay: Int?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let scenarios = ForecastScenarios(weight: weight, maintenance: maintenance, calories: calories,
                                          goal: goal, direction: direction, pace: pace)
        VStack(alignment: .leading, spacing: 8) {
            let header = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: 4))
            header {
                Text(scenarios?.weekly == nil ? "Weight forecast" : "Compare forecasts").font(.subheadline.weight(.semibold))
                if typeSize < .xxLarge { Spacer(minLength: 0) }
                HStack(spacing: 4) {
                    Button {
                        showPlan.toggle()
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            Label("Settings", systemImage: "slider.horizontal.3").fixedSize()
                            Image(systemName: "slider.horizontal.3")
                        }
                        .font(.subheadline.weight(.medium))
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(theme.accent)
                    .accessibilityLabel("Plan settings")
                    .accessibilityValue(showPlan ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier("goal.settings")
                    Button {
                        showDetails.toggle()
                    } label: {
                        Image(systemName: showDetails ? "info.circle.fill" : "info.circle")
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(theme.accent)
                    .accessibilityLabel("How the forecast works")
                    .accessibilityValue(showDetails ? "Expanded" : "Collapsed")
                }
            }
            if showDetails {
                Text("Plan adjusts calories each week to maintain your chosen pace. Fixed intake uses [Chow and Hall’s model](https://pmc.ncbi.nlm.nih.gov/articles/PMC4127345/) to project weight at constant calories and activity. The grey line has its own calorie scale.")
                    .font(.footnote).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            let isPlan = !showComparison && scenarios?.weekly != nil
            let dates = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
            dates {
                if let weekly = scenarios?.weekly {
                    scenario(true, selected: isPlan) { estimate("Plan", days: weekly.horizon, selected: isPlan) }
                }
                if let forecast = scenarios?.forecast {
                    scenario(false, selected: !isPlan) { headline(forecast.outcome, selected: !isPlan) }
                }
            }
            if let scenarios {
                let forecast = scenarios.forecast
                if scenarios.weekly != nil {
                    Text("My goal uses the weekly plan. Fixed intake is for comparison.")
                        .font(.footnote).foregroundStyle(theme.muted)
                } else if !isPlan, case .crossing = forecast.outcome {
                    Text("Fixed intake is a comparison. No weekly plan date is available.")
                        .font(.footnote).foregroundStyle(theme.muted)
                }
                if !isPlan && forecast.outcome == .shortTerm {
                    Text("At over 1% body weight change per week, forecasts beyond seven days are unreliable.")
                        .font(.footnote).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("forecast.warning")
                }
                graph(scenarios.display(showComparison: showComparison), forecast: forecast, isPlan: isPlan)
                if scenarios.planLimited {
                    Text("Weekly steps exceed the calorie or adjustment limits. Try a slower pace.")
                        .font(.footnote).foregroundStyle(theme.muted)
                }
            } else {
                Text(missingMessage).font(.footnote).foregroundStyle(theme.muted)
            }
            // Keep the goal field mounted while an incomplete input changes the forecast.
            if direction != .maintain {
                goalField()
            }
        }
        .foregroundStyle(theme.ink)
        .onChange(of: calories) { _, _ in inspectedDay = nil }
        .onChange(of: [weight, goal, maintenance, pace]) { _, _ in inspectedDay = nil }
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

    private func estimate(_ title: String, days: Int, selected: Bool) -> some View {
        let value = date(after: days)
        return VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(value).font(.subheadline.weight(selected ? .bold : .regular)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + ", " + value)
    }

    @ViewBuilder private func headline(_ outcome: WeightForecast.Outcome, selected: Bool) -> some View {
        switch outcome {
        case .shortTerm: Text("7-day scenario")
        case .crossing(let day): estimate("Fixed intake", days: day, selected: selected)
        case .later: Text("Goal more than 2 years away")
        case .reached: Text(manualStart ? "Planning weight meets goal" : "Goal already reached")
        case .steady: Text("Weight likely to stay steady")
        case .away: Text("Moving away from your goal")
        case .plateau: Text("Weight levels off before your goal")
        case .open: Text("12-week forecast")
        }
    }

    private func scenario<Content: View>(_ plan: Bool, selected: Bool, @ViewBuilder content: () -> Content) -> some View {
        Button {
            showComparison = !plan
            inspectedDay = nil
        } label: {
            HStack(spacing: 5) {
                if selected {
                    Image(systemName: "checkmark").imageScale(.small).accessibilityHidden(true)
                }
                content()
            }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? theme.accent : theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 2)
                .background(theme.accent.opacity(selected ? 0.11 : 0.035),
                            in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(plan ? "forecast.plan" : "forecast.summary")
    }

    private func graph(_ series: ForecastSeries, forecast: WeightForecast, isPlan: Bool) -> some View {
        let day = min(series.horizon, max(0, inspectedDay ?? 0))
        let kg = series.kg(at: day).formatted(.number.precision(.fractionLength(1)).locale(journalLocale))
        let kcal = String(series.kcal(at: day))
        let reading = date(after: day) + " · " + kg + " kg · " + kcal + " kcal"
        return VStack(spacing: 4) {
            Canvas { context, size in
                drawPlot(&context, size: size, series: series, forecast: forecast, isPlan: isPlan, day: day)
            }
            .frame(height: 118)
            .overlay { ChartDayTouchSurface(horizon: series.horizon, selection: $inspectedDay) }
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("forecast.plot")
            .accessibilityLabel(isPlan ? "Planned weight and daily calories" : "Weight at fixed daily calories")
            .accessibilityValue(reading)
            .accessibilityAdjustableAction { adjustment in
                inspectedDay = min(series.horizon, max(0, day + (adjustment == .increment ? 1 : -1)))
            }
            endpoints(series, isPlan: isPlan)
            if inspectedDay != nil {
                HStack(spacing: 4) {
                    Text(reading).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("forecast.reading")
                    Button { inspectedDay = nil } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain).foregroundStyle(theme.muted)
                    .accessibilityLabel("Clear selected day")
                    .accessibilityIdentifier("forecast.clear")
                }
            }
        }
    }

    private func endpoints(_ series: ForecastSeries, isPlan: Bool) -> some View {
        let last = series.horizon
        func kg(_ day: Int) -> String {
            series.kg(at: day).formatted(.number.precision(.fractionLength(1)).locale(journalLocale))
        }
        return VStack(alignment: .leading, spacing: 4) {
            CardPair(spacing: 2) {
                Text("Separate scales")
            } trailing: {
                Text("Today → " + date(after: last))
            }
            CardPair(spacing: 2) {
                HStack(spacing: 5) {
                    Capsule().fill(theme.accent).frame(width: 18, height: 3).accessibilityHidden(true)
                    Text("Weight")
                }
            } trailing: {
                Text(kg(0) + " → " + kg(last) + " kg").foregroundStyle(theme.ink)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("forecast.weightEndpoints")
            CardPair(spacing: 2) {
                HStack(spacing: 5) {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: 1))
                        p.addLine(to: CGPoint(x: 18, y: 1))
                    }
                    .stroke(theme.muted, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    .frame(width: 18, height: 2).accessibilityHidden(true)
                    Text(isPlan ? "Weekly steps" : "Fixed intake")
                }
            } trailing: {
                Text(String(series.kcal(at: 0)) + " → " + String(series.kcal(at: last)) + " kcal/day")
                    .foregroundStyle(theme.ink)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("forecast.energyEndpoints")
        }
        .font(.caption).monospacedDigit().foregroundStyle(theme.muted)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func drawPlot(_ context: inout GraphicsContext, size: CGSize, series: ForecastSeries,
                          forecast: WeightForecast, isPlan: Bool, day: Int) {
        let last = series.horizon
        let end = series.kg(at: last)
        let span = max(0.6, abs(forecast.start - end))
        let mid = (forecast.start + end) / 2
        let width = max(1, size.width - 12)
        let height = max(1, size.height - 20)
        func x(_ d: Int) -> CGFloat { 6 + width * CGFloat(d) / CGFloat(last) }
        func weightPoint(_ d: Int) -> CGPoint {
            CGPoint(x: x(d), y: 10 + height * (0.5 - (series.kg(at: d) - mid) / span))
        }
        // Separate vertical scale for energy. Fit the weekly range so small steps stay visible.
        let firstKcal = Double(series.kcal(at: 0))
        let lastKcal = Double(series.kcal(at: last))
        let center = isPlan ? (firstKcal + lastKcal) / 2 : 3250
        let range = isPlan ? max(100, abs(firstKcal - lastKcal) * 1.6) : 3500
        func energyY(_ d: Int) -> CGFloat {
            10 + height * (0.5 - (Double(series.kcal(at: d)) - center) / range)
        }
        func dot(_ point: CGPoint, _ radius: CGFloat, _ color: Color) {
            let rect = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
            context.fill(Path(ellipseIn: rect), with: .color(color))
        }
        var curve = Path()
        curve.move(to: weightPoint(0))
        let samples = min(100, last)
        for index in 1...samples { curve.addLine(to: weightPoint(index * last / samples)) }
        var fill = curve
        fill.addLine(to: CGPoint(x: x(last), y: size.height))
        fill.addLine(to: CGPoint(x: x(0), y: size.height))
        fill.closeSubpath()
        context.fill(fill, with: .linearGradient(Gradient(colors: [theme.lime.opacity(0.62), theme.lime.opacity(0.02)]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        var energy = Path()
        var y = energyY(0)
        energy.move(to: CGPoint(x: x(0), y: y))
        if isPlan {
            for d in stride(from: 7, through: last, by: 7) {
                let next = energyY(d)
                guard next != y else { continue }
                energy.addLine(to: CGPoint(x: x(d), y: y))
                energy.addLine(to: CGPoint(x: x(d), y: next))
                y = next
            }
        }
        energy.addLine(to: CGPoint(x: x(last), y: y))
        context.stroke(energy, with: .color(.gray.opacity(0.72)),
                       style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: [4, 3.5]))
        context.stroke(curve, with: .color(theme.accent), lineWidth: 2.5)
        dot(weightPoint(0), 3.5, theme.accent)
        let goalDay: Int?
        if isPlan { goalDay = last } else if case .crossing(let d) = forecast.outcome { goalDay = d } else { goalDay = nil }
        dot(weightPoint(last), 3.5, theme.accent)
        if let goalDay {
            dot(weightPoint(goalDay), 5, theme.accent)
            dot(weightPoint(goalDay), 3, theme.lime)
        }
        if inspectedDay != nil {
            var cursor = Path()
            cursor.move(to: CGPoint(x: x(day), y: 0))
            cursor.addLine(to: CGPoint(x: x(day), y: size.height))
            context.stroke(cursor, with: .color(theme.ink.opacity(0.35)), lineWidth: 1)
            let kcalPoint = CGPoint(x: x(day), y: energyY(day))
            dot(kcalPoint, 5.5, .white)
            dot(kcalPoint, 4, .gray)
            dot(weightPoint(day), 6, .white)
            dot(weightPoint(day), 4.5, theme.accent)
        }
    }
}
