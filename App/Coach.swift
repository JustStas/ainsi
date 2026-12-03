import Foundation

enum CoachGoal: String, Codable, CaseIterable {
    case lose, maintain, gain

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
}

enum Coach {
    static let weightRange = 35.0...350.0
    static let energyRange = 1500...5000
    private static let kcalPerKg = 7700.0

    static func result(weights: [String: Double], calories: [String: Double],
                       settings: CoachSettings, today: String) -> CoachResult {
        var result = CoachResult()
        let calendar = Calendar(identifier: .gregorian)
        let date = Day.date(today)
        var meals = [Int: Double]()
        for offset in -28...0 {
            let day = Day.key(calendar.date(byAdding: .day, value: offset, to: date)!)
            if let weight = weights[day], weightRange.contains(weight) {
                result.points.append(WeightPoint(day: day, offset: offset, kg: weight))
            }
            if let intake = calories[day], (0...20_000).contains(intake) {
                meals[offset] = intake
            }
        }

        // Use the longest well-covered period ending on a recent morning weigh-in.
        var series = result.points
        if let last = series.last, last.offset >= -6 {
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
           series.count >= 6, last.offset - first.offset >= 14 {
            // Median of longer-interval slopes resists single-day spikes.
            var slopes = [Double]()
            for a in series {
                for b in series where b.offset - a.offset >= 7 {
                    slopes.append((b.kg - a.kg) / Double(b.offset - a.offset))
                }
            }
            let slope = median(slopes)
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
        if let goalWeight = settings.goalWeight, settings.goal != .maintain {
            guard weightRange.contains(goalWeight), let last = series.last, last.offset >= -6 else {
                result.explanation = "To check your progress toward your goal weight, add a weigh-in from the past week."
                return result
            }
            let reference = result.trend.last?.kg ?? median(series.filter { $0.offset >= -6 }.map(\.kg))
            result.goalReached = settings.goal == .lose ? reference <= goalWeight : reference >= goalWeight
        }
        guard let maintenance = result.expenditure ?? settings.baseline.map(Double.init) else {
            result.explanation = "There isn't enough data yet. You can enter a starting maintenance calorie target."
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
            result.explanation = "There isn't enough data yet. Your goal uses the maintenance calories you entered."
        }
        return result
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }
}
