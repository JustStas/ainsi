import Foundation

/// Frozen with each decision so later edits to the diary cannot change its explanation.
struct ReviewContext: Codable, Equatable {
    var previousBurn: Int?
    var burn: Int?
    var previousPace: Double?
    var pace: Double?
    var expectedWeight: Double?
    var targetDate: String?
    var dateProblem: String?
    var rawCalories: Double?
    var macroConflict = false
    var manual = false
    var returning = false
    var returnTargets: DailyTargets?
    var snoozedUntil: String?
    var auto = false
    var undone = false
    var goal: CoachGoal = .maintain
    var goalWeight: Double?
    var returnEnd: String?
}

struct MonitoringPeriod: Codable, Equatable {
    let episode: String
    let side: WeightRange.Side
    let until: String
}

struct TemporaryReturn: Codable, Equatable {
    let started: String
    let original: DailyTargets
    let side: WeightRange.Side
    let until: String
}

struct ReviewNotice: Equatable {
    let title: String
    let detail: String
    var needsAttention = true
    var showOnToday = true
    var showsTargetChange = false
}

extension WeeklyProposal {
    static let calorieThreshold = 50.0

    /// The historical anchor stays fixed. Recalculate only the remaining slope.
    mutating func evaluate(settings: CoachSettings, plan: WeeklyPlan?, today: String) {
        let maintaining = settings.goal == .maintain
        review.manual = settings.manualTargets == true
        review.goal = settings.goal
        review.goalWeight = maintaining ? settings.maintenanceWeight : settings.goalWeight
        review.targetDate = maintaining ? nil : settings.targetDate
        review.previousBurn = plan?.acceptedBurn ?? settings.baseline
        review.previousPace = maintaining ? 0 : settings.rate
        review.pace = coach.goalReached ? 0 : review.previousPace
        review.expectedWeight = WeightRange.expectedWeight(settings: settings, today: today)
        let burn = coach.forecastMaintenance(baseline: settings.baseline)
        review.burn = burn.map { Int($0.rounded()) }
        review.returning = plan?.temporaryReturn != nil
        review.returnEnd = plan?.temporaryReturn?.until
        if let monitor = plan?.monitoring, monitor.until > today,
           monitor.episode == assessment?.episodeStart, monitor.side == assessment?.side {
            review.snoozedUntil = monitor.until
        }
        guard !review.manual, !review.returning else { canAdapt = false; return }
        if let deadline = review.targetDate, !coach.goalReached {
            guard WeeklyPlan.isValidDay(deadline), deadline > today else {
                review.dateProblem = "Your target date has passed. Choose a new date or switch to a weekly pace."
                canAdapt = false
                return
            }
            guard let referenceKg else { canAdapt = false; return }
            let days = Day.calendar.dateComponents([.day], from: Day.date(today), to: Day.date(deadline)).day ?? 0
            review.pace = WeightEquation.pace(start: referenceKg, goal: settings.goalWeight,
                                               weeks: Double(days) / 7, direction: settings.goal)
            guard review.pace != nil else {
                review.dateProblem = "Keeping this date would take a pace outside 100–400 g/week. Review your date or pace."
                canAdapt = false
                return
            }
        }
        if let assessment, assessment.status != .within {
            canAdapt = false
            if assessment.status == .outside, review.snoozedUntil == nil,
               let side = assessment.side, let burn = coach.supportedExpenditure, coach.isAdaptive,
               current.calories != nil {
                let raw = burn + (side == .above ? -110 : 110)
                if let value = Self.roundedCalories(raw), value != current.calories {
                    let temporary = fittedTargets(calories: value, settings: settings)
                    if !review.macroConflict { review.returnTargets = temporary }
                }
            }
            return
        }
        guard let burn, let pace = review.pace else {
            // A protein-only plan can be reviewed independently of energy.
            if current.calories == nil { suggested = fittedTargets(calories: nil, settings: settings) }
            return
        }
        let adjustment = pace * 7700 / 7
        let raw = burn + (settings.goal == .lose ? -1 : 1) * min(adjustment, 0.15 * burn)
        review.rawCalories = raw
        guard let target = Self.roundedCalories(raw) else {
            if review.targetDate != nil { review.dateProblem = "The required calories are outside the plan limits. Review your date." }
            canAdapt = false
            return
        }
        if review.targetDate != nil, !coach.goalReached {
            guard ForecastScenarios(weight: referenceKg, maintenance: burn, calories: target, goal: settings.goalWeight,
                                    direction: settings.goal, pace: pace)?.weekly != nil else {
                review.dateProblem = "Keeping this date would exceed the plan limits. Review your date or pace."
                canAdapt = false
                return
            }
            coach.target = target
            coach.capped = false
            canAdapt = coach.supportedExpenditure != nil
        }
        guard canAdapt || coach.goalReached || (current.calories == nil && coach.target != nil) else { return }
        // Compare with the last accepted value, before rounding, so 49 kcal never becomes a 50 kcal alert.
        if let previous = current.calories, !coach.goalReached, abs(raw - Double(previous)) < Self.calorieThreshold {
            return
        }
        suggested = fittedTargets(calories: target, settings: settings)
    }

    private static func roundedCalories(_ raw: Double) -> Int? {
        guard (Double(Coach.energyRange.lowerBound)...Double(Coach.energyRange.upperBound)).contains(raw) else { return nil }
        return Int((raw / 10).rounded()) * 10
    }

    private mutating func fittedTargets(calories: Int?, settings: CoachSettings) -> DailyTargets {
        var next = current
        next.calories = calories
        let locks = settings.lockedMacros ?? []
        if !locks.contains(.protein), let previous = current.proteinBasis, let referenceKg {
            let updated = ProteinBasis(rate: previous.rate, usedKg: referenceKg)
            if updated.isValid, updated.grams != previous.grams {
                next.proteinBasis = updated
                next.macros?.protein = updated.grams
                macroMessage = "Protein uses your latest 7-day average weight."
            }
        }
        guard let calories, let macros = next.macros else { return next }
        if macros.protein == nil || macros.fat == nil || macros.carbs == nil {
            if macros.knownCalories > Double(calories) + 1 {
                review.macroConflict = true
                macroMessage = "The macros you set already exceed the proposed calories. Review your targets."
                return current
            }
            return next
        }
        guard let fitted = MacroPreset.fit(macros, preserving: macros, locked: locks.union([.protein]), calories: calories) else {
            review.macroConflict = true
            macroMessage = "These macros cannot fit the proposed calories. Review the amounts or unlock a macro."
            // Keep the proposed energy visible in the editor but never auto-apply this combination.
            var conflict = current
            conflict.calories = calories
            return conflict
        }
        next.macros = fitted
        let protein = current.proteinBasis != next.proteinBasis ? "Protein follows your 7-day average. " : ""
        macroMessage = protein + (locks.isDisjoint(with: [.fat, .carbs])
            ? "Fat and carbs share the remaining calories in their existing ratio. Fibre stays the same."
            : "Locked amounts and fibre stay the same. The unlocked macro takes the remaining calories.")
        return next
    }
}
