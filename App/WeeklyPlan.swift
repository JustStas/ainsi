import Foundation

struct DailyTargets: Codable, Equatable {
    var calories: Int? = nil
    var macros: MacroTargets? = nil

    var isValid: Bool {
        if let calories, !Coach.energyRange.contains(calories) { return false }
        guard let macros else { return true }
        return [macros.protein, macros.fat, macros.carbs, macros.fiber].compactMap { $0 }
            .allSatisfy { $0.isFinite && (0...1000).contains($0) }
    }
}

struct TargetSnapshot: Codable, Equatable {
    var effectiveDay: String
    var targets: DailyTargets
}

enum WeeklyReviewDecision: String, Codable {
    case apply, keep
}

struct WeeklyReviewRecord: Codable, Equatable {
    var day: String
    var decision: WeeklyReviewDecision
    var previous: DailyTargets
    var proposed: DailyTargets
    var applied: DailyTargets
    var manualOverride: Bool
    // Keep the evidence that informed this decision even after diary corrections.
    var coach: CoachResult
    var nutritionDays: Int
    var weightDays: Int
    var unresolvedDays: [String]
    var incompleteDays: [String]
    var canAdapt: Bool
    var macroMessage: String
}

struct WeeklyProposal: Equatable {
    var current: DailyTargets
    var suggested: DailyTargets
    var coach: CoachResult
    var nutritionDays: Int
    var weightDays: Int
    var unresolvedDays: [String]
    var incompleteDays: [String]
    var canAdapt: Bool
    var macroMessage: String
}

struct LoggedFood {
    var day: String
    var food: Food
}

struct WeeklyPlan: Codable, Equatable {
    var snapshots: [TargetSnapshot]
    var reviews: [WeeklyReviewRecord]
    var nextReviewDay: String

    func targets(on day: String) -> DailyTargets? {
        snapshots.filter { $0.effectiveDay <= day }
            .max { $0.effectiveDay < $1.effectiveDay }?.targets
    }

    mutating func setTargets(_ targets: DailyTargets, on day: String) {
        guard self.targets(on: day) != targets else { return }
        snapshots.removeAll { $0.effectiveDay == day }
        snapshots.append(TargetSnapshot(effectiveDay: day, targets: targets))
        snapshots.sort { $0.effectiveDay < $1.effectiveDay }
    }

    static func isValidDay(_ day: String) -> Bool {
        let components = day.split(separator: "-", omittingEmptySubsequences: false)
        guard components.count == 3, components[0].count == 4,
              components[1].count == 2, components[2].count == 2,
              let year = Int(components[0]), (1...9999).contains(year),
              let month = Int(components[1]), let date = Int(components[2]),
              let value = Day.calendar.date(from: DateComponents(year: year, month: month, day: date)) else { return false }
        return Day.key(value) == day
    }

    static func weekday(on day: String) -> Int {
        Day.calendar.component(.weekday, from: Day.date(day))
    }

    static func nextReviewDay(after day: String, weekday: Int) -> String {
        let offset = (weekday - self.weekday(on: day) + 7) % 7
        let date = Day.calendar.date(byAdding: .day, value: offset == 0 ? 7 : offset, to: Day.date(day))!
        return Day.key(date)
    }

    static func adaptingMacros(_ macros: MacroTargets?, to calories: Int) -> (macros: MacroTargets?, message: String) {
        guard let macros, DailyTargets(macros: macros).isValid,
              let protein = macros.protein, let fat = macros.fat, let carbs = macros.carbs else {
            return (macros, "Set protein, fat and carbs to adjust macros with calories. Your existing macro targets are unchanged.")
        }
        let remaining = Double(calories) - protein * 4
        let previousEnergy = fat * 9 + carbs * 4
        guard remaining > 0, previousEnergy > 0 else {
            return (macros, "These macro targets cannot fit the proposed calories. They remain unchanged until you edit them.")
        }
        var updated = macros
        let scale = remaining / previousEnergy
        updated.fat = (fat * scale * 10).rounded() / 10
        updated.carbs = (carbs * scale * 10).rounded() / 10
        guard DailyTargets(macros: updated).isValid else {
            return (macros, "The adjusted macros would be outside the supported range. Your targets remain unchanged until you edit them.")
        }
        return (updated, "Protein and fibre stay the same. Fat and carbs share the remaining calories in their existing ratio.")
    }
}
