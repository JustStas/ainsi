import Foundation

enum CoachGoal: String, Codable, CaseIterable {
    case lose, maintain, gain

    func isReached(weight: Double?, goal: Double?) -> Bool {
        guard let weight, let goal, Coach.weightRange.contains(weight), Coach.weightRange.contains(goal) else { return false }
        switch self {
        case .lose: return weight <= goal
        case .gain: return weight >= goal
        case .maintain: return false
        }
    }

    var name: String {
        switch self {
        case .lose: return "Lose"
        case .maintain: return "Maintain"
        case .gain: return "Gain"
        }
    }
}

struct MacroTargets: Codable, Equatable {
    var protein: Double?
    var fat: Double?
    var carbs: Double?
    var fiber: Double?

    var knownCalories: Double {
        (protein ?? 0) * 4 + (fat ?? 0) * 9 + (carbs ?? 0) * 4
    }

    var isEmpty: Bool { protein == nil && fat == nil && carbs == nil && fiber == nil }

    static func parse(_ text: String) -> Double? {
        let number = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(number), value.isFinite, (0...1000).contains(value) else { return nil }
        return value
    }

    static func isValid(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parse(text) != nil
    }
}

struct PlanningWeight: Codable, Equatable {
    let day: String
    let kg: Double
    let reference: Double?

    func value(on today: String, reference current: Double?) -> Double? {
        day == today && reference == current && Coach.weightRange.contains(kg) ? kg : nil
    }
}

struct CoachSettings: Codable, Equatable {
    var goal: CoachGoal = .maintain
    var rate = 0.2
    var baseline: Int?
    var goalWeight: Double?
    var macroTargets: MacroTargets?
    var reviewWeekday: Int?
    var planningWeight: PlanningWeight?
    // Optional so an older plan keeps its original pace and opt-in state.
    var maintenanceWeight: Double?
    var tolerance: Double?
    var automatic: Bool?
    var targetDate: String?
    var manualTargets: Bool?
    var lockedMacros: Set<MacroLever>?
    var startDay: String?
    var startWeight: Double?
}

struct WeightPoint: Identifiable, Codable, Equatable {
    let day: String
    let offset: Int
    let kg: Double
    var id: String { day }
}

struct CoachResult: Codable, Equatable {
    var target: Int?
    var isAdaptive = false
    var points: [WeightPoint] = []
    var trend: [WeightPoint] = []
    var weeklyChange: Double?
    var averageIntake: Double?
    var expenditure: Double?
    var intakeDays = 0
    var totalDays = 0
    var goalReached = false
    var capped = false
    var explanation = ""

    var recentWeighIns: Int { points.filter { (-6...0).contains($0.offset) }.count }

    var supportedExpenditure: Double? {
        guard let expenditure, (Double(Coach.energyRange.lowerBound)...Double(Coach.energyRange.upperBound)).contains(expenditure)
        else { return nil }
        return expenditure
    }

    // Manual maintenance can still drive a preview when the diary estimate
    // is unusable. The coach must keep withholding an automatic target.
    func forecastMaintenance(baseline: Int?) -> Double? {
        supportedExpenditure ?? baseline.flatMap { Coach.energyRange.contains($0) ? Double($0) : nil }
    }
}

enum Coach {
    static let weightRange = 35.0...350.0
    static let energyRange = 1500...5000
    private static let kcalPerKg = 7700.0

    // Use the same two-decimal average as the editable starting weight.
    static func referenceKg(weights: [String: Double], today: String) -> Double? {
        let date = Day.date(today)
        let recent = (-6...0).compactMap { offset -> Double? in
            guard let day = Day.calendar.date(byAdding: .day, value: offset, to: date),
                  let kg = weights[Day.key(day)], weightRange.contains(kg) else { return nil }
            return kg
        }
        guard !recent.isEmpty else { return nil }
        return (recent.reduce(0, +) / Double(recent.count) * 100).rounded() / 100
    }

    // Up to six days since the latest weigh-in, then two 28-day windows.
    static let observationOffsets = -62...0

    static func result(weights: [String: Double], calories: [String: Double],
                       settings: CoachSettings, today: String) -> CoachResult {
        var history = [WeightPoint]()
        let calendar = Calendar(identifier: .gregorian)
        let date = Day.date(today)
        var meals = [Int: Double]()
        for offset in observationOffsets {
            let day = Day.key(calendar.date(byAdding: .day, value: offset, to: date)!)
            if let weight = weights[day], weightRange.contains(weight) {
                history.append(WeightPoint(day: day, offset: offset, kg: weight))
            }
            if let intake = calories[day], (0...20_000).contains(intake) {
                meals[offset] = intake
            }
        }

        let anchor = max(history.last?.offset ?? 0, -6)
        var result = observation(points: history.filter { $0.offset >= anchor - 28 }, meals: meals, end: 0)
        // Progress is based on recorded weigh-ins, even if the longer trend
        // rules out a calorie recommendation or the user previews a different start.
        if settings.goalWeight != nil, settings.goal != .maintain {
            result.goalReached = settings.goal.isReached(weight: referenceKg(weights: weights, today: today),
                                                         goal: settings.goalWeight)
        }
        if !result.explanation.isEmpty { return result }
        if let current = result.expenditure, let latest = result.points.last {
            result.expenditure = smoothed(current, latest: latest, history: history) { point in
                let points = history.filter { ($0.offset >= point.offset - 28) && ($0.offset <= point.offset) }
                return observation(points: points, meals: meals, end: point.offset).supportedExpenditure
            }
        }
        if let goalWeight = settings.goalWeight, settings.goal != .maintain {
            // A planning weight can seed today's suggestion, never the recorded progress.
            let recent = result.points.last.map { $0.offset >= -6 } ?? false
            let start = settings.planningWeight?.value(on: today, reference: nil)
            let canStart = settings.baseline != nil && start.map {
                weightRange.contains($0) && !settings.goal.isReached(weight: $0, goal: goalWeight)
            } == true
            guard weightRange.contains(goalWeight), recent || canStart else {
                result.explanation = "To check your progress toward your goal weight, add a weigh-in from the past week."
                return result
            }
        }
        guard let maintenance = result.expenditure ?? settings.baseline.map(Double.init) else {
            result.explanation = "Estimate maintenance or enter it in plan settings."
            return result
        }
        let goal = result.goalReached ? .maintain : settings.goal
        guard goal == .maintain || (0.1...0.4).contains(settings.rate) else {
            result.explanation = "Choose a rate of weight change in your goal settings."
            return result
        }
        let adjustment = goal == .maintain ? 0 : settings.rate * kcalPerKg / 7
        let capped = min(adjustment, 0.15 * maintenance)
        let target = maintenance + (goal == .lose ? -capped : capped)
        let limits = Double(energyRange.lowerBound)...Double(energyRange.upperBound)
        guard limits.contains(maintenance), limits.contains(target) else {
            result.explanation = "The estimate is outside the model's range (1,500–5,000 kcal). Check your entries and selected rate."
            return result
        }
        result.target = Int((target / 10).rounded()) * 10
        result.capped = capped < adjustment
        result.isAdaptive = result.expenditure != nil
        if !result.isAdaptive {
            result.explanation = "Your goal uses your starting maintenance calories."
        }
        return result
    }

    // Same estimate as result for each date, without recomputing the previous
    // 28 observations per weigh-in. Offsets are relative to today. A new weigh-in
    // supersedes the previous one, even when it cannot support a fresh estimate.
    static func expenditureHistory(points: [WeightPoint], meals: [Int: Double]) -> [Int: Double] {
        guard !meals.isEmpty else { return [:] }
        let readings = points.filter { $0.offset < 0 && weightRange.contains($0.kg) }
            .sorted { $0.offset < $1.offset }
        var raw = [Int: Double](), result = [Int: Double]()
        var first = 0
        for (i, point) in readings.enumerated() {
            if Task.isCancelled { return [:] }
            while readings[first].offset < point.offset - 28 { first += 1 }
            let history = Array(readings[first...i])
            guard let current = observation(points: history, meals: meals, end: point.offset).supportedExpenditure
            else { continue }
            raw[point.offset] = current
            let estimate = smoothed(current, latest: point, history: history) { raw[$0.offset] }
            let next = i + 1 < readings.count ? readings[i + 1].offset : 0
            for offset in point.offset..<min(point.offset + 7, next) {
                result[offset] = estimate
            }
        }
        return result
    }

    // Replay up to four weeks of estimates from the diary. Only a fresh weigh-in closes
    // a new observation, so opening a review or editing a goal never advances the filter.
    private static func smoothed(_ current: Double, latest: WeightPoint, history: [WeightPoint],
                                 priorObservation: (WeightPoint) -> Double?) -> Double {
        let bounds = Double(energyRange.lowerBound)...Double(energyRange.upperBound)
        guard bounds.contains(current) else { return current }
        var recent = [(day: Int, value: Double)]()
        var next = latest.offset
        for point in history.reversed() where point.offset < latest.offset {
            guard point.offset >= latest.offset - 28, next - point.offset <= 7 else { break }
            guard let value = priorObservation(point) else { continue }
            recent.append((point.offset, value))
            next = point.offset
        }
        guard var estimate = recent.popLast() else { return current }
        // A seven-day half-life gives a week of new data half the weight, regardless
        // of whether the user weighed themselves daily or just once that week.
        for sample in recent.reversed() + [(day: latest.offset, value: current)] {
            let alpha = 1 - pow(0.5, Double(sample.day - estimate.day) / 7)
            estimate = (sample.day, estimate.value + alpha * (sample.value - estimate.value))
        }
        return estimate.value
    }

    private static func observation(points: [WeightPoint], meals: [Int: Double], end: Int) -> CoachResult {
        var result = CoachResult(points: points)
        // Use the longest well-covered period ending on a recent morning weigh-in.
        var series = result.points
        if let last = series.last, last.offset >= end - 6 {
            for index in result.points.indices {
                let candidate = Array(result.points[index...])
                let start = candidate[0].offset
                let days = last.offset - start
                guard days >= 14, candidate.count >= 6 else { break }
                guard zip(candidate, candidate.dropFirst()).allSatisfy({ $1.offset - $0.offset <= 7 }) else {
                    continue
                }
                let intake = (start..<last.offset).compactMap { meals[$0] }
                guard intake.count * 5 >= days * 4 else { continue }
                series = candidate
                result.totalDays = days
                result.intakeDays = intake.count
                result.averageIntake = intake.reduce(0, +) / Double(intake.count)
                break
            }
        }
        if let first = series.first, let last = series.last,
           series.count >= 6, last.offset - first.offset >= 14, let slope = dailySlope(series) {
            let intercept = median(series.map { $0.kg - slope * Double($0.offset) })
            result.trend = [first, last].map {
                WeightPoint(day: $0.day, offset: $0.offset, kg: intercept + slope * Double($0.offset))
            }
            result.weeklyChange = slope * 7
            if abs(slope * 7) > median(series.map(\.kg)) * 0.01 {
                result.explanation = "Your weight is changing too quickly for this model. Check your entries and discuss the trend with a healthcare professional."
                return result
            }
            if let intake = result.averageIntake {
                result.expenditure = intake - slope * kcalPerKg
            }
        }
        return result
    }

    // Median of longer-interval slopes resists single-day spikes. The burn
    // estimate and progress use different windows, but the same estimator.
    static func dailySlope(_ series: [WeightPoint]) -> Double? {
        var slopes = [Double]()
        for a in series {
            for b in series where b.offset - a.offset >= 7 {
                slopes.append((b.kg - a.kg) / Double(b.offset - a.offset))
            }
        }
        return slopes.isEmpty ? nil : median(slopes)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }
}
