import Foundation

enum NutrientGuide: Equatable {
    case protein, fat, carbs, fiber

    static let dailyFibreGrams = 30.0

    func grams(kg: Double?, calories: Int?) -> [Double] {
        switch self {
        case .protein:
            guard let kg, Coach.weightRange.contains(kg) else { return [] }
            return [0.8, 1.6].map { ProteinBasis(rate: $0, usedKg: kg).grams }
        case .fat, .carbs:
            guard let calories, Coach.energyRange.contains(calories) else { return [] }
            let percentages = self == .fat ? [20, 35] : [45, 65]
            let caloriesPerGram = self == .fat ? 9.0 : 4.0
            return percentages.map { (Double(calories * $0) / (10 * caloriesPerGram)).rounded() / 10 }
        case .fiber:
            return [Self.dailyFibreGrams]
        }
    }
}

/// The weight and grams used at confirmation stay frozen with the dated target.
struct ProteinBasis: Codable, Equatable {
    let rate: Double
    let usedKg: Double

    var grams: Double { (rate * usedKg * 10).rounded() / 10 }
    var isValid: Bool {
        rate.isFinite && rate > 0 && Coach.weightRange.contains(usedKg) && (0.1...1000).contains(grams)
    }

    static func referenceKg(weights: [String: Double], today: String) -> Double? {
        Coach.referenceKg(weights: weights, today: today)
    }
}

struct DailyTargets: Codable, Equatable {
    var calories: Int? = nil
    var macros: MacroTargets? = nil
    var proteinBasis: ProteinBasis? = nil

    var isValid: Bool {
        if let calories, !Coach.energyRange.contains(calories) { return false }
        if let proteinBasis, !proteinBasis.isValid || macros?.protein != proteinBasis.grams { return false }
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
    var context: ReviewContext?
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
    var referenceKg: Double? = nil
    var assessment: WeightRange.Assessment? = nil
    var review = ReviewContext()

    func proteinBasis(rate: Double?) -> ProteinBasis? {
        guard let rate else { return nil }
        if let referenceKg {
            let candidate = ProteinBasis(rate: rate, usedKg: referenceKg)
            if candidate.isValid { return candidate }
        }
        // With no usable weight, unrelated target edits can keep the frozen grams.
        return current.proteinBasis?.rate == rate ? current.proteinBasis : nil
    }
}

struct LoggedFood {
    var day: String
    var food: Food
}

struct GoalSummary {
    let calories: Int?
    let weekly: ForecastSeries?
    let weeklyRate: Double?
    let balance: Int?
    let goalDay: String?
    let reached: Bool
    let manualStart: Double?
    let planLimited: Bool
    let unavailablePlanMessage: String?

    init(proposal: WeeklyProposal, settings: CoachSettings, today: String) {
        calories = proposal.current.calories
        let maintenance = proposal.coach.forecastMaintenance(baseline: settings.baseline)
        let intake = maintenance.flatMap { value in
            proposal.current.calories.flatMap { IntakePace(maintenance: value, calories: $0) }
        }
        if let calories, let maintenance, intake != nil {
            balance = calories - Int(maintenance.rounded())
        } else {
            balance = nil
        }
        manualStart = settings.planningWeight?.value(on: today, reference: proposal.referenceKg)
        reached = settings.goal.isReached(weight: proposal.referenceKg, goal: settings.goalWeight)
        let matchingPace = settings.targetDate == nil ? settings.rate : proposal.review.pace ?? settings.rate
        let pace = calories == proposal.coach.target ? matchingPace : intake?.planRate(for: settings.goal) ?? 0
        weeklyRate = settings.goal == .maintain ? 0 : (WeightEquation.paceRange.contains(pace) ? pace : nil)
        guard !reached, let goal = settings.goalWeight,
              let scenarios = ForecastScenarios(weight: manualStart ?? proposal.referenceKg, maintenance: maintenance,
                                                calories: calories, goal: goal, direction: settings.goal, pace: pace) else {
            weekly = nil
            goalDay = nil
            planLimited = false
            unavailablePlanMessage = nil
            return
        }
        weekly = scenarios.weekly
        planLimited = scenarios.planLimited
        unavailablePlanMessage = scenarios.unavailablePlanMessage
        goalDay = scenarios.weekly.flatMap { Day.calendar.date(byAdding: .day, value: $0.horizon, to: Day.date(today)) }.map(Day.key)
    }
}

struct WeeklyPlan: Codable, Equatable {
    func isReviewDue(on today: String) -> Bool {
        Self.isValidDay(nextReviewDay) && nextReviewDay <= today
    }

    var snapshots: [TargetSnapshot]
    var reviews: [WeeklyReviewRecord]
    var nextReviewDay: String
    // Missing in older diaries. Once initialised, an empty target is intentional.
    var didSetFibreDefault: Bool?
    var acceptedBurn: Int?
    var monitoring: MonitoringPeriod?
    var temporaryReturn: TemporaryReturn?
    var undoDay: String?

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
            return (macros, "Set protein, fat and carbs to fit fat and carbs to calories.")
        }
        let remaining = Double(calories) - protein * 4
        let previousEnergy = fat * 9 + carbs * 4
        guard remaining > 0, previousEnergy > 0 else {
            return (macros, "These macros cannot fit the proposed calories. Fat and carbs remain unchanged.")
        }
        var updated = macros
        let scale = remaining / previousEnergy
        updated.fat = (fat * scale * 10).rounded() / 10
        updated.carbs = (carbs * scale * 10).rounded() / 10
        guard DailyTargets(macros: updated).isValid else {
            return (macros, "Fat and carbs remain unchanged because the adjusted values would be outside the supported range.")
        }
        return (updated, "After protein, fat and carbs share the remaining calories in their existing ratio. The fibre target stays the same.")
    }
}

/// Editable starting point for adults.
struct MacroSuggestion: Equatable {
    let calories: Int?
    let basis: ProteinBasis?
    let protein: Double
    let fat: Double?
    let carbs: Double?
    let hasWeight: Bool

    init?(calories: Int?, kg: Double?) {
        let candidate = kg.map { ProteinBasis(rate: 1.6, usedKg: $0) }.flatMap { $0.isValid ? $0 : nil }
        hasWeight = candidate != nil
        self.calories = calories
        guard let calories else {
            guard let candidate else { return nil }
            basis = candidate
            protein = candidate.grams
            fat = nil
            carbs = nil
            return
        }
        guard Coach.energyRange.contains(calories) else { return nil }
        let energy = Double(calories)
        basis = candidate.flatMap { (0.10...0.35).contains($0.grams * 4 / energy) ? $0 : nil }
        protein = basis?.grams ?? (energy * 0.2 / 4 * 10).rounded() / 10
        let remaining = energy - protein * 4
        // Closest to 30% fat that leaves 45–65% for carbohydrate.
        let lower = max(energy * 0.20, remaining - energy * 0.65)
        let upper = min(energy * 0.35, remaining - energy * 0.45)
        let fatEnergy = min(upper, max(lower, energy * 0.30))
        fat = (fatEnergy / 9 * 10).rounded() / 10
        carbs = ((remaining - fatEnergy) / 4 * 10).rounded() / 10
    }
}

enum MacroLever: String, Codable, Hashable, CaseIterable {
    case protein, fat, carbs

    fileprivate var cost: Double { self == .fat ? 9 : 4 }

    fileprivate var grams: WritableKeyPath<MacroTargets, Double?> {
        switch self {
        case .protein: \.protein
        case .fat: \.fat
        case .carbs: \.carbs
        }
    }
}

enum MacroPreset: String, CaseIterable, Identifiable {
    case balanced, highProtein, highCarb

    var id: String { rawValue }

    var title: String {
        switch self {
        case .balanced: "Balanced"
        case .highProtein: "High protein"
        case .highCarb: "High carb"
        }
    }

    func split(calories: Int, kg: Double?) -> DailyTargets {
        guard Coach.energyRange.contains(calories) else { return DailyTargets() }
        if self == .balanced, let suggestion = MacroSuggestion(calories: calories, kg: kg) {
            let macros = MacroTargets(protein: suggestion.protein, fat: suggestion.fat, carbs: suggestion.carbs)
            return DailyTargets(calories: calories, macros: macros, proteinBasis: suggestion.basis)
        }

        // Percentage presets save fixed grams. The weight cap can take priority
        // over the 30% protein share, even below 10% for a very high budget.
        let energy = Double(calories)
        var protein = (energy * (self == .highProtein ? 0.30 : 0.20) / 4 * 10).rounded() / 10
        if self == .highProtein, let kg, Coach.weightRange.contains(kg) {
            protein = min(protein, (kg * 20).rounded(.down) / 10)
        }
        // Keep the chosen fat share unless carbohydrate would exceed 65%.
        let remaining = energy - protein * 4
        let fatEnergy = max(energy * (self == .highProtein ? 0.25 : 0.20), remaining - energy * 0.65)
        let macros = MacroTargets(protein: protein, fat: (fatEnergy / 9 * 10).rounded() / 10,
                                  carbs: ((remaining - fatEnergy) / 4 * 10).rounded() / 10)
        return DailyTargets(calories: calories, macros: macros)
    }

    static func fit(_ preferred: MacroTargets, preserving current: MacroTargets,
                    locked: Set<MacroLever>, calories: Int) -> MacroTargets? {
        guard DailyTargets(calories: calories, macros: current).isValid,
              DailyTargets(macros: preferred).isValid else { return nil }
        var result = current
        var remaining = Double(calories)
        let free = MacroLever.allCases.filter { !locked.contains($0) }
        for field in locked {
            guard let grams = current[keyPath: field.grams] else { return nil }
            remaining -= grams * field.cost
        }
        // Rounding each macro by up to 0.05 g can move the total by 0.85 kcal.
        let tolerance = 0.05 * (4 + 9 + 4)
        if free.isEmpty { return abs(remaining) <= tolerance ? current : nil }
        guard remaining >= 0 else { return nil }
        if free.count == 1, let field = free.first {
            result[keyPath: field.grams] = (remaining * 10 / field.cost).rounded() / 10
        } else {
            var preferredEnergy = 0.0
            for field in free {
                guard let grams = preferred[keyPath: field.grams] else { return nil }
                preferredEnergy += grams * field.cost
            }
            if locked.isEmpty, abs(preferredEnergy - remaining) <= tolerance {
                result = preferred
                result.fiber = current.fiber
                return result
            }
            guard preferredEnergy > 0 || remaining == 0 else { return nil }
            let scale = remaining == 0 ? 0 : remaining / preferredEnergy
            for field in free {
                result[keyPath: field.grams] = preferred[keyPath: field.grams].map { ($0 * scale * 10).rounded() / 10 }
            }
        }
        return DailyTargets(macros: result).isValid ? result : nil
    }

    static func adjust(_ field: MacroLever, grams: Double, current: MacroTargets, calories: Int,
                       locked: Set<MacroLever> = []) -> MacroTargets? {
        guard grams.isFinite, grams >= 0, DailyTargets(calories: calories, macros: current).isValid,
              !locked.contains(field), locked.count < 2,
              current.protein != nil, current.fat != nil, current.carbs != nil else { return nil }

        // Without a lock, keep protein fixed unless editing protein itself.
        let fixed = locked.first ?? (field == .protein ? .fat : .protein)
        guard let fixedGrams = current[keyPath: fixed.grams],
              let balancing = MacroLever.allCases.first(where: { $0 != field && $0 != fixed }) else { return nil }
        let available = Double(calories) - fixedGrams * fixed.cost
        guard available >= 0 else { return nil }
        let cost = field.cost
        let otherCost = balancing.cost
        // Round both bounds inward so the balancing macro stays within 0...1000 g.
        let lower = max(0, ((available - 1000 * otherCost) * 10 / cost).rounded(.up) / 10)
        let upper = min(1000, (available * 10 / cost).rounded(.down) / 10)
        let selected = min(upper, max(lower, (grams * 10).rounded() / 10))
        let other = ((available - selected * cost) * 10 / otherCost).rounded() / 10
        var result = current
        result[keyPath: field.grams] = selected
        result[keyPath: balancing.grams] = other
        return result
    }
}

extension MacroTargets {
    /// Apply the same calorie edit from the keyboard, slider or suggestion.
    /// Leave partially entered amounts and infeasible locks for manual editing.
    func adjustedForCalories(_ calories: Int, kg: Double?, preset: MacroPreset?, locked: Set<MacroLever>)
        -> (targets: DailyTargets, preset: MacroPreset?)? {
        guard Coach.energyRange.contains(calories) else { return nil }
        let empty = protein == nil && fat == nil && carbs == nil
        let choice = preset ?? (empty ? MacroPreset.balanced : nil)
        if let choice {
            var result = choice.split(calories: calories, kg: kg)
            guard let preferred = result.macros,
                  let fitted = MacroPreset.fit(preferred, preserving: self, locked: locked, calories: calories) else { return nil }
            result.macros = fitted
            if result.proteinBasis?.grams != fitted.protein { result.proteinBasis = nil }
            return (result, choice)
        }
        guard protein != nil, fat != nil, carbs != nil else { return nil }
        let fitted = locked.isEmpty ? WeeklyPlan.adaptingMacros(self, to: calories).macros
                                    : MacroPreset.fit(self, preserving: self, locked: locked, calories: calories)
        guard let fitted else { return nil }
        return (DailyTargets(calories: calories, macros: fitted), nil)
    }
}

/// One-time adult maintenance estimate. Only the resulting baseline enters the diary.
struct StartingMaintenance {
    enum Sex: String, CaseIterable { case female = "Female", male = "Male" }
    enum Activity: Double, CaseIterable {
        case sedentary = 1.4, light = 1.6, active = 1.8, veryActive = 2.0
        var title: String {
            switch self {
            case .sedentary: "Sedentary"
            case .light: "Lightly active"
            case .active: "Active"
            case .veryActive: "Very active"
            }
        }
        var detail: String {
            switch self {
            case .sedentary: "Mostly sitting, with little exercise."
            case .light: "Mostly sitting, with some walking, cycling or exercise each week."
            case .active: "On your feet much of the day or exercising regularly."
            case .veryActive: "Physically demanding work or intensive daily training."
            }
        }
    }

    let age: Int
    let height: Double
    let weight: Double
    let sex: Sex
    let activity: Activity

    var kcal: Int? {
        guard (18...120).contains(age), (100...250).contains(height),
              Coach.weightRange.contains(weight) else { return nil }
        // Simplified Mifflin–St Jeor REE (PMID 2305711) × approximate physical activity level.
        let resting = 10 * weight + 6.25 * height - 5 * Double(age) + (sex == .male ? 5 : -161)
        let total = Int((resting * activity.rawValue).rounded())
        return Coach.energyRange.contains(total) ? total : nil
    }
}
