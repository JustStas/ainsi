import Foundation

extension CoachSettings {
    /// Legacy plans without a saved weight must not silently move with every weigh-in.
    var weightRange: WeightRange? {
        guard goal == .maintain, manualTargets != true, let maintenanceWeight,
              Coach.weightRange.contains(maintenanceWeight) else { return nil }
        let width = tolerance ?? 0.5
        guard (0.1...2.0).contains(width) else { return nil }
        return WeightRange(centre: maintenanceWeight, tolerance: width)
    }
}

struct WeightRange: Equatable {
    let centre: Double
    let tolerance: Double
    var lower: Double { centre - tolerance }
    var upper: Double { centre + tolerance }

    enum Status: String, Codable {
        case insufficient, within, watching, outside

        var title: String {
            switch self {
            case .insufficient: "Not enough data"
            case .within: "Within range"
            case .watching: "Watching"
            case .outside: "Outside range"
            }
        }
    }
    enum Side: String, Codable { case above, below }
    struct Assessment: Codable, Equatable {
        let status: Status
        let weighIns: Int
        let average: Double?
        let trend: Double?
        let side: Side?
        let episodeStart: String?
        let observations: Int
    }

    private func side(of weight: Double) -> Side? {
        if weight > upper + 1e-9 { return .above }
        if weight < lower - 1e-9 { return .below }
        return nil
    }

    private func qualified(_ point: WeightHistory.DayValue?) -> Double? {
        guard let point, point.measurementCount >= 3, let average = point.average else { return nil }
        // Match the reference weight shown to the user at either boundary.
        return (average * 100).rounded() / 100
    }

    func assessment(weights: [String: Double], today: String) -> Assessment {
        let week = WeightHistory(weights: weights, through: today, range: .week)
        let count = week.days.last?.measurementCount ?? 0
        guard let average = qualified(week.days.last) else {
            return Assessment(status: .insufficient, weighIns: count, average: nil, trend: nil,
                              side: nil, episodeStart: nil, observations: 0)
        }
        let trend = qualified(week.days.first).map { average - $0 }
        guard let side = side(of: average) else {
            return Assessment(status: .within, weighIns: count, average: average, trend: trend,
                              side: nil, episodeStart: nil, observations: 0)
        }

        // Scan only the current episode, in calendar order backwards. Expiring
        // readings can interrupt it, but only a fresh weigh-in can confirm it.
        var observations = 0
        var start: String?
        var page = week
        episode: while true {
            for point in page.days.reversed() {
                guard let value = qualified(point), self.side(of: value) == side else { break episode }
                if point.weight != nil {
                    start = point.day
                    observations += 1
                }
            }
            guard let first = page.days.first,
                  let prior = Day.calendar.date(byAdding: .day, value: -1, to: Day.date(first.day)) else { break }
            page = WeightHistory(weights: weights, through: Day.key(prior), range: .month)
        }
        return Assessment(status: observations >= 3 ? .outside : .watching, weighIns: count,
                          average: average, trend: trend, side: side, episodeStart: start, observations: observations)
    }

    struct Coverage: Equatable {
        let days: Int
        var assessed = 0
        var within = 0
        var percent: Int? {
            assessed == 0 ? nil : Int((Double(within) * 100 / Double(assessed)).rounded())
        }
    }

    struct Comparison: Equatable {
        let current: Coverage
        let previous: Coverage?
    }

    /// The chart has N + 1 boundaries. The two N-day periods must not share
    /// an endpoint. Use real offsets so even decades of gaps stay sparse.
    func coverage(history: WeightHistory, period: WeightHistory.Range) -> Comparison {
        let elapsed = history.elapsedDays
        let days = period == .all ? elapsed + 1 : period.rawValue
        var current = Coverage(days: days)
        var previous = Coverage(days: days)
        for point in history.days.reversed() {
            let age = elapsed - point.offset
            if age >= 2 * days { break }
            guard let average = qualified(point) else { continue }
            let inside = side(of: average) == nil ? 1 : 0
            if age < days {
                current.assessed += 1
                current.within += inside
            } else {
                previous.assessed += 1
                previous.within += inside
            }
        }
        return Comparison(current: current, previous: period == .all ? nil : previous)
    }
}

extension WeightRange {
    enum PlanStatus: String, Codable {
        case onTrack, ahead, behind, insufficient, reached

        var title: String {
            switch self {
            case .onTrack: "On track"
            case .ahead: "Ahead of schedule"
            case .behind: "Behind schedule"
            case .insufficient: "Not enough data"
            case .reached: "Goal reached"
            }
        }
    }

    /// A deadline is anchored to the original plan. Re-projecting from the
    /// current average would place the user exactly on schedule every day.
    static func expectedWeight(settings: CoachSettings, today: String) -> Double? {
        guard settings.goal != .maintain, let start = settings.startDay, let end = settings.targetDate,
              let initial = settings.startWeight, let target = settings.goalWeight,
              Coach.weightRange.contains(initial), Coach.weightRange.contains(target),
              settings.goal == .lose ? initial > target : initial < target,
              WeeklyPlan.isValidDay(start), WeeklyPlan.isValidDay(end), WeeklyPlan.isValidDay(today),
              start <= today, end > start else { return nil }
        let date = Day.date(start)
        guard let total = Day.calendar.dateComponents([.day], from: date, to: Day.date(end)).day, total > 0,
              let elapsed = Day.calendar.dateComponents([.day], from: date, to: Day.date(today)).day else { return nil }
        let fraction = min(1, Double(elapsed) / Double(total))
        return initial + fraction * (target - initial)
    }

    /// Coach keeps the most recent 28 days of weigh-ins. Its energy estimate
    /// can use a shorter window with enough meals. Keep the weight-only
    /// assessment independent of food logging and chart zoom.
    static func measuredPace(_ coach: CoachResult) -> Double? {
        guard coach.points.count >= 6, coach.recentWeighIns >= 3,
              let first = coach.points.first, let last = coach.points.last,
              last.offset - first.offset >= 21 else { return nil }
        if first.offset == coach.trend.first?.offset, last.offset == coach.trend.last?.offset {
            return coach.weeklyChange
        }
        return Coach.dailySlope(coach.points).map { $0 * 7 }
    }

    static func paceTolerance(_ rate: Double) -> Double { max(0.05, rate * 0.2) }

    static func planStatus(settings: CoachSettings, proposal: WeeklyProposal, today: String) -> PlanStatus {
        guard settings.goal != .maintain, let average = proposal.referenceKg else { return .insufficient }
        if settings.goal.isReached(weight: average, goal: settings.goalWeight) { return .reached }
        guard proposal.coach.recentWeighIns >= 3 else { return .insufficient }
        let direction = settings.goal == .lose ? -1.0 : 1.0
        let delta: Double
        let margin: Double
        if let deadline = settings.targetDate {
            guard let expected = expectedWeight(settings: settings, today: today) else { return .insufficient }
            if deadline < today { return .behind }
            delta = (average - expected) * direction
            margin = 0.3
        } else {
            guard let pace = measuredPace(proposal.coach), WeightEquation.paceRange.contains(settings.rate)
            else { return .insufficient }
            delta = pace * direction - settings.rate
            margin = paceTolerance(settings.rate)
        }
        if abs(delta) <= margin + 1e-9 { return .onTrack }
        return delta > 0 ? .ahead : .behind
    }
}
