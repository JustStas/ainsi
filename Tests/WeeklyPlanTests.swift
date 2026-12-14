import XCTest
@testable import Ainsi

final class NutrientGuideTests: XCTestCase {
    func testGuidesUseOnlyTheirOwnInputsAndRoundToTenths() {
        XCTAssertEqual(NutrientGuide.protein.grams(kg: 77, calories: nil), [61.6, 123.2])
        XCTAssertEqual(NutrientGuide.fat.grams(kg: nil, calories: 2030), [45.1, 78.9])
        XCTAssertEqual(NutrientGuide.carbs.grams(kg: nil, calories: 2030), [228.4, 329.9])
        XCTAssertEqual(NutrientGuide.fiber.grams(kg: nil, calories: nil), [30])
    }

    func testMissingOrOutOfRangeInputsHideDependentGuides() {
        for kg: Double? in [nil, .nan, 34.9, 350.1] {
            XCTAssertEqual(NutrientGuide.protein.grams(kg: kg, calories: 2030), [])
        }
        for calories: Int? in [nil, 1499, 5001] {
            XCTAssertEqual(NutrientGuide.fat.grams(kg: 77, calories: calories), [])
            XCTAssertEqual(NutrientGuide.carbs.grams(kg: 77, calories: calories), [])
        }
    }
}

final class ProteinTargetInputTests: XCTestCase {
    func testSelectingVisibleUnitAgainPreservesWeightBasedProtein() {
        let basis = ProteinBasis(rate: 1.6, usedKg: 75)
        var input = ProteinTargetInput(grams: basis.grams)
        XCTAssertFalse(input.select(perKg: false, weight: 75))
        XCTAssertEqual(input.value, "120")
        XCTAssertTrue(input.select(perKg: true, weight: 75))
        XCTAssertEqual(input.value, "1.6")
        XCTAssertFalse(input.select(perKg: true, weight: 75))
    }

    func testFlippingUnitsPreservesTheLatestExplicitInput() throws {
        var input = ProteinTargetInput()
        input.value = "144,45"
        for _ in 0..<8 {
            input.select(perKg: true, weight: 81.67)
            let rate = try XCTUnwrap(MacroTargets.parse(input.value))
            XCTAssertEqual(ProteinBasis(rate: rate, usedKg: 81.67).grams, 144.5)
            input.select(perKg: false, weight: 81.67)
            XCTAssertEqual(input.value, "144,45")
        }
        input.select(perKg: true, weight: 80)
        input.value = "1,801"
        input.select(perKg: false, weight: 80)
        XCTAssertEqual(input.value, "144.1")
        input.select(perKg: true, weight: 80)
        XCTAssertEqual(input.value, "1,801")
        input.select(perKg: false, weight: 80)
        input.value = "160"
        input.select(perKg: true, weight: 80)
        XCTAssertEqual(input.value, "2")
    }

    func testNoWeightKeepsFrozenRateAndGramsWithoutInventingARate() {
        var input = ProteinTargetInput(grams: 128, rate: 1.6)
        input.select(perKg: false, weight: nil)
        XCTAssertEqual(input.value, "128")
        input.select(perKg: true, weight: nil)
        XCTAssertEqual(input.value, "1.6")
        var fixed = ProteinTargetInput(grams: 161)
        fixed.select(perKg: true, weight: nil)
        XCTAssertEqual(fixed.value, "")
        fixed.select(perKg: false, weight: nil)
        XCTAssertEqual(fixed.value, "161")
    }
}

@MainActor final class WeeklyPlanTests: XCTestCase {
    private let today = "2026-12-02"

    func testReachedGoalSuggestsMaintenanceWithoutRewritingAcceptedCalories() throws {
        for direction in [CoachGoal.lose, .gain] {
            try withDiary { diary, _ in
                let losing = direction == .lose
                diary.setWeight(losing ? 80.2 : 79.8, day: "2026-11-30")
                diary.setWeight(losing ? 80.2 : 79.8, day: "2026-12-01")
                let settings = CoachSettings(goal: direction, baseline: 2200, goalWeight: 80)
                XCTAssertTrue(diary.setSettings(settings, today: today))
                diary.setWeight(losing ? 79.3 : 80.7, day: today)
                let proposal = diary.weeklyProposal(today: today)
                let summary = GoalSummary(proposal: proposal, settings: settings, today: today)
                XCTAssertTrue(summary.reached)
                XCTAssertTrue(proposal.coach.goalReached)
                XCTAssertEqual(proposal.coach.target, 2200)
                XCTAssertEqual(proposal.suggested.calories, 2200)
                XCTAssertEqual(summary.calories, losing ? 1980 : 2420)
                XCTAssertNil(summary.goalDay)
            }
        }
    }

    func testManualStartingWeightCannotMarkRecordedGoalAsReached() throws {
        try withDiary { diary, _ in
            diary.setWeight(80, day: today)
            let settings = CoachSettings(goal: .lose, baseline: 2200, goalWeight: 76,
                                         planningWeight: PlanningWeight(day: today, kg: 75, reference: 80))
            XCTAssertTrue(diary.setSettings(settings, today: today))
            let proposal = diary.weeklyProposal(today: today)
            let summary = GoalSummary(proposal: proposal, settings: settings, today: today)
            XCTAssertFalse(summary.reached)
            XCTAssertFalse(proposal.coach.goalReached)
            XCTAssertNil(summary.goalDay)
        }
    }

    func testSummaryOnlyDatesPlansThatCanBeDrawnThroughTheFinalReview() throws {
        for (rate, maintenance, supported) in [(0.4, 2000, false), (0.2, 2000, true), (0.2, 1750, false)] {
            try withDiary { diary, _ in
                diary.setWeight(80, day: today)
                let settings = CoachSettings(goal: .lose, rate: rate, baseline: maintenance, goalWeight: 76)
                XCTAssertTrue(diary.setSettings(settings, today: today))
                let proposal = diary.weeklyProposal(today: today)
                XCTAssertEqual(proposal.coach.capped, rate == 0.4)
                let summary = GoalSummary(proposal: proposal, settings: settings, today: today)
                XCTAssertEqual(summary.goalDay != nil, supported)
                XCTAssertEqual(summary.planLimited, !supported)
                let calories = try XCTUnwrap(summary.calories)
                let forecast = try XCTUnwrap(WeightForecast(weight: 80, maintenance: Double(maintenance),
                                                            calories: calories, goal: 76, direction: .lose))
                let plan = GoalTimeline(weight: 80, goal: 76, direction: .lose, pace: rate)
                let series = ForecastSeries(forecast: forecast, plan: plan, maintenance: Double(maintenance),
                                            calories: calories, pace: rate, direction: .lose, planned: true)
                XCTAssertEqual(series != nil, supported)
            }
        }
    }

    func testGoalSummaryMatchesPlanAndUsesAcceptedCalories() throws {
        try withDiary { diary, _ in
            diary.setWeight(77, day: today)
            let settings = CoachSettings(goal: .lose, rate: 0.2, baseline: 2228, goalWeight: 72)
            XCTAssertTrue(diary.setSettings(settings, today: today))
            var proposal = diary.weeklyProposal(today: today)
            proposal.suggested.calories = 1800
            let summary = GoalSummary(proposal: proposal, settings: settings, today: today)
            XCTAssertEqual(summary.calories, 2010)
            XCTAssertEqual(summary.balance, -218)
            XCTAssertEqual(summary.goalDay, "2027-05-26")
            proposal.current.calories = 2448
            let reversed = GoalSummary(proposal: proposal, settings: settings, today: today)
            XCTAssertEqual(reversed.balance, 220)
            XCTAssertNil(reversed.goalDay)
            proposal.current.calories = 2008
            proposal.coach.expenditure = 1788
            let gain = GoalSummary(proposal: proposal, settings: CoachSettings(goal: .gain, goalWeight: 82), today: today)
            XCTAssertEqual(gain.balance, 220)
            XCTAssertEqual(gain.goalDay, "2027-05-26")
        }
    }

    func testGoalSummaryDoesNotInventDatesOrMaintenance() throws {
        try withDiary { diary, _ in
            var proposal = diary.weeklyProposal(today: today)
            let settings = CoachSettings(goal: .lose, goalWeight: 72)
            let empty = GoalSummary(proposal: proposal, settings: settings, today: today)
            XCTAssertNil(empty.balance)
            XCTAssertNil(empty.goalDay)
            proposal.referenceKg = 71
            XCTAssertTrue(GoalSummary(proposal: proposal, settings: settings, today: today).reached)
            XCTAssertNil(GoalSummary(proposal: proposal, settings: CoachSettings(), today: today).goalDay)
        }
    }

    func testReviewIsDueUntilADecisionEvenAfterOrdinaryEdit() throws {
        try withDiary { diary, _ in
            XCTAssertTrue(diary.preparePlan(today: today))
            let day = try XCTUnwrap(diary.weeklyPlan?.nextReviewDay)
            XCTAssertFalse(try XCTUnwrap(diary.weeklyPlan).isReviewDue(on: today))
            XCTAssertTrue(try XCTUnwrap(diary.weeklyPlan).isReviewDue(on: day))
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: DailyTargets(calories: 2150), today: day, recordReview: false))
            XCTAssertTrue(try XCTUnwrap(diary.weeklyPlan).isReviewDue(on: "2026-12-10"))
            XCTAssertTrue(diary.finishWeeklyReview(.keep, today: "2026-12-10"))
            XCTAssertFalse(try XCTUnwrap(diary.weeklyPlan).isReviewDue(on: "2026-12-10"))
        }
    }

    func testPreviewUsesActualGoalAndSavesConfirmedRateOnly() throws {
        try withDiary { diary, url in
            diary.setWeight(80, day: today)
            var settings = diary.settings
            settings.baseline = 2200
            settings.goal = .lose
            settings.rate = 0.2
            XCTAssertEqual(diary.goalCalories(for: settings, today: today), 1980)
            XCTAssertNil(diary.targets(on: today)?.macros)
            let basis = ProteinBasis(rate: 1.6, usedKg: 80)
            settings.macroTargets = MacroTargets(protein: 128, fat: 66, carbs: 218.5)
            XCTAssertTrue(diary.setSettings(settings, today: today, suggestion: MacroSuggestion(calories: 1980, kg: 80)))
            let loaded = Diary(url: url)
            XCTAssertEqual(loaded.targets(on: today)?.proteinBasis, basis)
            XCTAssertEqual(loaded.targets(on: today)?.calories, 1980)
            diary.setWeight(81, day: today)
            XCTAssertFalse(diary.setSettings(settings, today: today, suggestion: MacroSuggestion(calories: 1980, kg: 80)))
            XCTAssertEqual(diary.targets(on: today)?.proteinBasis, basis)
        }
    }

    func testFixedSuggestionReplacesAnEqualFrozenRate() throws {
        try withDiary { diary, url in
            diary.setWeight(75, day: today)
            let targets = DailyTargets(calories: 2400, macros: MacroTargets(protein: 120, fat: 80, carbs: 300),
                                       proteinBasis: ProteinBasis(rate: 1.6, usedKg: 75))
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: targets, today: today))
            let later = "2026-12-10"
            let fixed = try XCTUnwrap(MacroSuggestion(calories: 2400, kg: nil))
            XCTAssertEqual(fixed.protein, 120)
            XCTAssertTrue(diary.setSettings(diary.settings, today: later, suggestion: fixed))
            let loaded = Diary(url: url)
            XCTAssertNil(loaded.targets(on: later)?.proteinBasis)
            XCTAssertEqual(loaded.targets(on: later)?.macros?.protein, 120)
            XCTAssertEqual(loaded.targets(on: today)?.proteinBasis, targets.proteinBasis)
        }
    }

    func testChangingAbsoluteProteinInGoalEditorDisablesOnlyFutureRateTargets() throws {
        try withDiary { diary, url in
            diary.setWeight(80, day: today)
            let basis = ProteinBasis(rate: 2, usedKg: 80)
            let targets = DailyTargets(macros: MacroTargets(protein: 160), proteinBasis: basis)
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: targets, today: today))
            var settings = diary.settings
            settings.macroTargets?.fat = 70
            XCTAssertTrue(diary.setSettings(settings, today: "2026-12-03"))
            XCTAssertEqual(diary.targets(on: "2026-12-03")?.proteinBasis, basis)
            settings.macroTargets?.protein = 155
            XCTAssertTrue(diary.setSettings(settings, today: "2026-12-04"))
            let loaded = Diary(url: url)
            XCTAssertNil(loaded.targets(on: "2026-12-04")?.proteinBasis)
            XCTAssertEqual(loaded.targets(on: today)?.proteinBasis, basis)
            XCTAssertEqual(loaded.weeklyProposal(today: "2026-12-04").suggested.macros?.protein, 155)
        }
    }

    func testWithoutRecentWeightFreezeExistingRateOrChangeToGrams() throws {
        try withDiary { diary, _ in
            XCTAssertNil(diary.weeklyProposal(today: today).proteinBasis(rate: 1.6))
            diary.setWeight(80, day: today)
            let basis = ProteinBasis(rate: 1.6, usedKg: 80)
            var targets = DailyTargets(macros: MacroTargets(protein: 128), proteinBasis: basis)
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: targets, today: today))
            let next = "2026-12-09"
            let proposal = diary.weeklyProposal(today: next)
            XCTAssertNil(proposal.referenceKg)
            XCTAssertEqual(proposal.suggested, targets)
            XCTAssertEqual(proposal.proteinBasis(rate: 1.6), basis)
            XCTAssertNil(proposal.proteinBasis(rate: 1.8))
            targets.macros?.fat = 70
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: targets, today: next))
            XCTAssertEqual(diary.targets(on: next)?.proteinBasis, basis)
            targets.proteinBasis = nil
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: targets, today: next))
            XCTAssertNil(diary.targets(on: next)?.proteinBasis)
            XCTAssertEqual(diary.targets(on: next)?.macros?.protein, 128)
        }
    }

    func testAdaptiveCaloriesUseNewProteinBeforeFittingOtherMacros() throws {
        try withDiary { diary, _ in
            let start = "2026-10-31"
            diary.setWeight(90, day: start)
            let initial = DailyTargets(calories: 2200, macros: MacroTargets(protein: 180, fat: 80, carbs: 180),
                                       proteinBasis: ProteinBasis(rate: 2, usedKg: 90))
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: initial, today: start))
            seedEvidence(diary, intake: 2600)
            let proposal = diary.weeklyProposal(today: today)
            XCTAssertEqual(proposal.suggested.calories, 2600)
            XCTAssertEqual(proposal.suggested.macros, MacroTargets(protein: 160, fat: 108.9, carbs: 245))
            var edited = proposal.suggested
            edited.macros?.fat = 100
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: edited, today: today))
            XCTAssertEqual(diary.targets(on: today), edited)
        }
    }

    func testRejectsStaleOrInconsistentProteinBasisWithoutChangingHistory() throws {
        try withDiary { diary, _ in
            diary.setWeight(80, day: today)
            XCTAssertTrue(diary.preparePlan(today: today))
            let original = diary.weeklyPlan
            for json in [
                #"{"macros":{"protein":160},"proteinBasis":{"rate":2,"usedKg":79}}"#,
                #"{"macros":{"protein":158},"proteinBasis":{"rate":2,"usedKg":79}}"#,
                #"{"macros":{"protein":0},"proteinBasis":{"rate":0,"usedKg":80}}"#,
                #"{"proteinBasis":{"rate":2,"usedKg":80}}"#
            ] {
                let invalid = try JSONDecoder().decode(DailyTargets.self, from: Data(json.utf8))
                XCTAssertFalse(diary.finishWeeklyReview(.apply, targets: invalid, today: today))
                XCTAssertEqual(diary.weeklyPlan, original)
            }
        }
    }

    func testProteinRateUsesOnlyObservedWeightsInSevenDaysIncludingToday() throws {
        try withDiary { diary, url in
            diary.setWeight(80, day: today)
            let targets = try JSONDecoder().decode(DailyTargets.self, from:
                Data(#"{"macros":{"protein":144,"fat":70,"carbs":200},"proteinBasis":{"rate":1.8,"usedKg":80}}"#.utf8))
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: targets, today: today))
            let next = "2026-12-09"
            diary.setWeight(100, day: today) // Outside the review's weight window.
            diary.setWeight(81, day: "2026-12-03")
            diary.setWeight(82, day: "2026-12-08")
            diary.setWeight(82, day: next)
            diary.setWeight(90, day: "2026-12-10")
            let review = diary.weeklyProposal(today: next)
            XCTAssertEqual(review.referenceKg, 81.67)
            XCTAssertEqual(review.suggested.proteinBasis?.usedKg, 81.67)
            XCTAssertFalse(review.canAdapt)
            XCTAssertNil(review.suggested.calories)
            XCTAssertEqual(review.current.macros?.protein, 144)
            XCTAssertEqual(review.suggested.macros, MacroTargets(protein: 147, fat: 70, carbs: 200))
            XCTAssertTrue(diary.finishWeeklyReview(.keep, today: next))
            XCTAssertEqual(diary.targets(on: next), targets)
            XCTAssertTrue(diary.finishWeeklyReview(.apply, today: next))
            let loaded = Diary(url: url)
            XCTAssertEqual(loaded.targets(on: today), targets)
            XCTAssertEqual(loaded.settings.macroTargets?.protein, 147)
            XCTAssertEqual(loaded.weeklyPlan?.reviews.last?.previous, targets)
            XCTAssertEqual(loaded.weeklyPlan?.reviews.last?.applied, review.suggested)
        }
    }

    func testFirstWeighInUnlocksStartingProposalWithoutChangingAcceptedTargets() throws {
        try withDiary { diary, _ in
            XCTAssertTrue(diary.setSettings(CoachSettings(goal: .lose, baseline: 2200, goalWeight: 70), today: today))
            diary.setWeight(80, day: today)
            let proposal = diary.weeklyProposal(today: today)
            XCTAssertFalse(proposal.canAdapt)
            XCTAssertNil(proposal.current.calories)
            XCTAssertEqual(proposal.suggested.calories, 1980)
            XCTAssertTrue(diary.finishWeeklyReview(.apply, today: today))
            XCTAssertEqual(diary.targets(on: today)?.calories, 1980)
        }
    }

    func testDefaultFibreStartsTodayAndRespectsChanges() throws {
        try withDiary { diary, url in
            XCTAssertTrue(diary.preparePlan(today: today))
            XCTAssertEqual(diary.targets(on: today)?.macros?.fiber, 30)
            XCTAssertEqual(diary.settings.macroTargets?.fiber, 30)
            XCTAssertNil(diary.targets(on: "2026-12-01"))
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: DailyTargets(), today: today))
            let reopened = Diary(url: url)
            XCTAssertTrue(reopened.preparePlan(today: "2026-12-03"))
            XCTAssertNil(reopened.targets(on: "2026-12-03")?.macros?.fiber)
        }
        for prior in [nil, 0.0, 38.0] {
            try withDiary { diary, url in
                let original = DailyTargets(calories: 2120, macros: MacroTargets(protein: 140, fiber: prior))
                XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: original, today: "2026-12-01"))
                let previous = try XCTUnwrap(diary.weeklyPlan)
                let reopened = Diary(url: url)
                XCTAssertTrue(reopened.preparePlan(today: today))
                XCTAssertEqual(reopened.targets(on: "2026-12-01"), original)
                var expected = original
                expected.macros?.fiber = prior ?? 30
                XCTAssertEqual(reopened.weeklyProposal(today: today).current, expected)
                XCTAssertEqual(reopened.weeklyPlan?.reviews, previous.reviews)
                XCTAssertEqual(reopened.weeklyPlan?.nextReviewDay, previous.nextReviewDay)
            }
        }
    }

    func testLegacyPreparationSeedsTodayOnlyAndPersistsWeekday() throws {
        try withDiary(legacy: true) { diary, url in
            XCTAssertNil(diary.weeklyPlan)
            XCTAssertTrue(diary.preparePlan(today: today))
            XCTAssertEqual(diary.targets(on: today), DailyTargets(calories: 2200, macros: MacroTargets(protein: 150, fat: 70, carbs: 200, fiber: 30)))
            XCTAssertNil(diary.targets(on: "2026-12-01"))
            XCTAssertEqual(diary.settings.reviewWeekday, 4)
            XCTAssertEqual(diary.weeklyPlan?.nextReviewDay, "2026-12-09")
            let prepared = diary.weeklyPlan
            XCTAssertTrue(diary.preparePlan(today: "2026-12-10"))
            XCTAssertEqual(diary.weeklyPlan, prepared)
            XCTAssertEqual(Diary(url: url).weeklyPlan, prepared)
        }
    }

    func testFoodAndWeightEditsCannotChangeAcceptedTargets() throws {
        try withDiary(legacy: true) { diary, url in
            XCTAssertTrue(diary.preparePlan(today: today))
            seedEvidence(diary, intake: 2600)
            XCTAssertEqual(diary.targets(on: today)?.calories, 2200)
            XCTAssertEqual(diary.weeklyProposal(today: today).suggested.calories, 2600)
            XCTAssertEqual(Diary(url: url).targets(on: today)?.calories, 2200)
        }
    }

    func testApplyFreezesSuggestionAndEvidenceWithoutChangingPast() throws {
        try withDiary(legacy: true) { diary, url in
            XCTAssertTrue(diary.preparePlan(today: "2026-11-01"))
            seedEvidence(diary, intake: 2600)
            XCTAssertTrue(diary.finishWeeklyReview(.apply, today: today))
            XCTAssertEqual(diary.targets(on: "2026-12-01")?.calories, 2200)
            XCTAssertEqual(diary.targets(on: today)?.calories, 2600)
            XCTAssertEqual(diary.weeklyPlan?.nextReviewDay, "2026-12-06")
            let review = try XCTUnwrap(diary.weeklyPlan?.reviews.last)
            XCTAssertEqual(review.decision, .apply)
            XCTAssertEqual(review.previous.calories, 2200)
            XCTAssertEqual(review.proposed.calories, 2600)
            XCTAssertEqual(review.applied.calories, 2600)
            XCTAssertEqual(review.coach.averageIntake, 2600)
            seedEvidence(diary, intake: 3000)
            XCTAssertEqual(diary.weeklyPlan?.reviews.last, review)
            XCTAssertEqual(Diary(url: url).weeklyPlan, diary.weeklyPlan)
        }
    }

    func testKeepRecordsProposalAndAdvancesToStrictlyFutureWeekday() throws {
        try withDiary(legacy: true) { diary, _ in
            XCTAssertTrue(diary.preparePlan(today: today))
            seedEvidence(diary, intake: 2600)
            XCTAssertTrue(diary.finishWeeklyReview(.keep, today: today))
            let review = try XCTUnwrap(diary.weeklyPlan?.reviews.last)
            XCTAssertEqual(review.decision, .keep)
            XCTAssertEqual(review.proposed.calories, 2600)
            XCTAssertEqual(review.applied.calories, 2200)
            XCTAssertEqual(diary.targets(on: today)?.calories, 2200)
            XCTAssertEqual(diary.weeklyPlan?.nextReviewDay, "2026-12-09")
        }
    }

    func testInsufficientEvidenceHoldsManualTargetInsteadOfBaseline() throws {
        try withDiary(legacy: true) { diary, _ in
            XCTAssertTrue(diary.preparePlan(today: today))
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: DailyTargets(calories: 2400), today: today))
            let proposal = diary.weeklyProposal(today: "2026-12-09")
            XCTAssertEqual(proposal.coach.target, 2200)
            XCTAssertFalse(proposal.canAdapt)
            XCTAssertEqual(proposal.suggested, DailyTargets(calories: 2400))
            XCTAssertTrue(diary.finishWeeklyReview(.apply, today: "2026-12-09"))
            XCTAssertEqual(diary.targets(on: "2026-12-09")?.calories, 2400)
        }
    }

    func testMacroOnlyAndWeekdayOnlySettingsPreserveAcceptedCalories() throws {
        try withDiary(legacy: true) { diary, _ in
            XCTAssertTrue(diary.preparePlan(today: today))
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: DailyTargets(calories: 2400), today: today))
            var settings = diary.settings
            settings.macroTargets = MacroTargets(protein: 170)
            XCTAssertTrue(diary.setSettings(settings, today: "2026-12-03"))
            XCTAssertEqual(diary.targets(on: "2026-12-03"), DailyTargets(calories: 2400, macros: MacroTargets(protein: 170)))
            settings.reviewWeekday = 5
            XCTAssertTrue(diary.setSettings(settings, today: "2026-12-03"))
            XCTAssertEqual(diary.targets(on: "2026-12-03")?.calories, 2400)
            XCTAssertEqual(diary.weeklyPlan?.nextReviewDay, "2026-12-10")
            XCTAssertEqual(diary.targets(on: today), DailyTargets(calories: 2400))
        }
    }

    func testGoalChangeStartsTodayAndMissingCandidateDoesNotEraseTarget() throws {
        try withDiary(legacy: true) { diary, _ in
            XCTAssertTrue(diary.preparePlan(today: today))
            var settings = diary.settings
            settings.goal = .lose
            XCTAssertTrue(diary.setSettings(settings, today: "2026-12-03"))
            XCTAssertEqual(diary.targets(on: today)?.calories, 2200)
            XCTAssertEqual(diary.targets(on: "2026-12-03")?.calories, 1980)
            settings.goalWeight = 70
            XCTAssertTrue(diary.setSettings(settings, today: "2026-12-04"))
            XCTAssertEqual(diary.targets(on: "2026-12-04")?.calories, 1980)
        }
    }

    func testMacroAdaptationPreservesProteinFiberAndEnergyRatio() throws {
        try withDiary(legacy: true) { diary, _ in
            XCTAssertTrue(diary.preparePlan(today: today))
            seedEvidence(diary, intake: 2600)
            let proposal = diary.weeklyProposal(today: today)
            let macros = try XCTUnwrap(proposal.suggested.macros)
            XCTAssertTrue(proposal.canAdapt)
            XCTAssertEqual(macros.protein, 150)
            XCTAssertEqual(macros.fiber, 30)
            let fat = try XCTUnwrap(macros.fat)
            let carbs = try XCTUnwrap(macros.carbs)
            XCTAssertEqual(fat, 97.9)
            XCTAssertEqual(carbs, 279.7)
            XCTAssertEqual(fat / carbs, 70.0 / 200.0, accuracy: 0.0001)
            XCTAssertEqual(600 + fat * 9 + carbs * 4, 2600, accuracy: 0.65)
        }
    }

    func testMissingOrImpossibleMacrosAreKeptWithExplanation() throws {
        let unchanged: [MacroTargets?] = [nil, MacroTargets(protein: 150), MacroTargets(protein: 700, fat: 40, carbs: 100), MacroTargets(protein: 150, fat: 0, carbs: 0)]
        for macros in unchanged {
            try withDiary { diary, _ in
                XCTAssertTrue(diary.setSettings(CoachSettings(baseline: 2200, macroTargets: macros), today: today))
                seedEvidence(diary, intake: 2600)
                let proposal = diary.weeklyProposal(today: today)
                XCTAssertEqual(proposal.suggested.macros, macros)
                XCTAssertFalse(proposal.macroMessage.isEmpty)
                XCTAssertEqual(proposal.suggested.calories, 2600)
            }
        }
    }

    func testZeroFatOrCarbsIsAValidRatioWhenOtherEnergyIsPositive() throws {
        try withDiary { diary, _ in
            XCTAssertTrue(diary.setSettings(CoachSettings(baseline: 2200, macroTargets: MacroTargets(protein: 150, fat: 0, carbs: 200)), today: today))
            seedEvidence(diary, intake: 2600)
            XCTAssertEqual(diary.weeklyProposal(today: today).suggested.macros, MacroTargets(protein: 150, fat: 0, carbs: 500))
        }
    }

    func testUnknownPartialAndFastingDaysAreCountedHonestly() throws {
        try withDiary { diary, _ in
            diary.setLogStatus(.fasting, day: "2026-12-01")
            diary.setLogStatus(.notLogged, day: "2026-11-30")
            diary.save([Food(name: "Partial", kcal: 400)], day: "2026-11-29")
            diary.setLogStatus(.incomplete, day: "2026-11-29")
            diary.save([Food(name: "Unknown")], day: "2026-11-28")
            diary.setWeight(80, day: "2026-12-01")
            diary.setWeight(.infinity, day: today)
            let proposal = diary.weeklyProposal(today: today)
            XCTAssertEqual(proposal.nutritionDays, 1)
            XCTAssertEqual(proposal.weightDays, 1)
            XCTAssertTrue(proposal.incompleteDays.contains("2026-11-29"))
            XCTAssertTrue(proposal.incompleteDays.contains("2026-11-28"))
            XCTAssertFalse(proposal.unresolvedDays.contains("2026-11-30"))
            XCTAssertFalse(proposal.unresolvedDays.contains("2026-12-01"))
            XCTAssertTrue(proposal.unresolvedDays.contains("2026-11-27"))
        }
    }

    func testIncompleteSnackDayIsExcludedFromIntakeAndExpenditureUntilCleared() throws {
        try withDiary { diary, _ in
            seedEvidence(diary, intake: 2400)
            let yesterday = "2026-12-01"
            var snack = try XCTUnwrap(diary.foods(yesterday).first)
            snack.name = "Snack"
            snack.kcal = 160
            diary.save([snack], day: yesterday)
            diary.setLogStatus(.incomplete, day: yesterday)

            let excluded = diary.weeklyProposal(today: today)
            XCTAssertEqual(diary.foods(yesterday).first?.kcal, 160)
            XCTAssertNil(diary.dailyCalories[yesterday])
            XCTAssertEqual(excluded.nutritionDays, 6)
            XCTAssertEqual(excluded.coach.intakeDays, 27)
            XCTAssertEqual(excluded.coach.averageIntake, 2400)
            XCTAssertEqual(excluded.coach.expenditure, 2400)

            diary.setLogStatus(nil, day: yesterday)
            let restored = diary.weeklyProposal(today: today)
            XCTAssertEqual(restored.nutritionDays, 7)
            XCTAssertEqual(restored.coach.intakeDays, 28)
            XCTAssertEqual(restored.coach.averageIntake, 2320)
            XCTAssertEqual(try XCTUnwrap(restored.coach.expenditure), 2400 - 80 * (1 - pow(0.5, 1.0 / 7)), accuracy: 0.001)
        }
    }

    func testReviewCoverageIsOnlyThePreviousSevenCompletedDays() throws {
        try withDiary { diary, _ in
            seedEvidence(diary, intake: 2600)
            let proposal = diary.weeklyProposal(today: today)
            XCTAssertEqual(proposal.nutritionDays, 7)
            XCTAssertEqual(proposal.weightDays, 7)
            diary.setLogStatus(.incomplete, day: "2026-11-24")
            diary.setLogStatus(.incomplete, day: today)
            XCTAssertTrue(diary.weeklyProposal(today: today).incompleteDays.isEmpty)
        }
    }

    func testAcceptedMacrosAreAlsoTheMacrosShownByGoalSettings() throws {
        try withDiary(legacy: true) { diary, url in
            XCTAssertTrue(diary.preparePlan(today: today))
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: DailyTargets(calories: 2500, macros: MacroTargets(protein: 180)), today: today))
            XCTAssertEqual(diary.settings.macroTargets, MacroTargets(protein: 180))
            XCTAssertEqual(diary.settings.baseline, 2200)
            XCTAssertEqual(Diary(url: url).settings.macroTargets, MacroTargets(protein: 180))
        }
    }

    func testAReviewOrGoalEditCannotRewriteBeforeTheLatestPlanDecision() throws {
        try withDiary(legacy: true) { diary, _ in
            XCTAssertTrue(diary.preparePlan(today: today))
            XCTAssertTrue(diary.finishWeeklyReview(.keep, today: "2026-12-09"))
            let plan = diary.weeklyPlan
            XCTAssertFalse(diary.finishWeeklyReview(.apply, targets: DailyTargets(calories: 2500), today: "2026-12-08"))
            var settings = diary.settings
            settings.baseline = 2600
            XCTAssertFalse(diary.setSettings(settings, today: "2026-12-01"))
            XCTAssertEqual(diary.weeklyPlan, plan)
            XCTAssertEqual(diary.settings.baseline, 2200)
            XCTAssertNil(diary.targets(on: "2026-12-01"))
        }
    }

    func testFirstPreparationFailureDoesNotPartiallySetWeekdayOrPlan() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let diary = Diary(url: directory.appendingPathComponent("diary.json"))
        XCTAssertFalse(diary.preparePlan(today: today))
        XCTAssertNil(diary.settings.reviewWeekday)
        XCTAssertNil(diary.weeklyPlan)
        XCTAssertNotNil(diary.error)
    }

    func testInvalidManualOverridesCannotPartiallyChangePlanOrReviewHistory() throws {
        try withDiary(legacy: true) { diary, _ in
            XCTAssertTrue(diary.preparePlan(today: today))
            let original = diary.weeklyPlan
            let invalid = [DailyTargets(calories: 1499), DailyTargets(calories: 5001), DailyTargets(calories: 2400, macros: MacroTargets(protein: .nan)), DailyTargets(macros: MacroTargets(fat: -.infinity)), DailyTargets(macros: MacroTargets(carbs: -1)), DailyTargets(macros: MacroTargets(fiber: 1001))]
            for target in invalid {
                XCTAssertFalse(diary.finishWeeklyReview(.apply, targets: target, today: today))
                XCTAssertEqual(diary.weeklyPlan, original)
                XCTAssertNotNil(diary.error)
            }
        }
    }

    func testManualOverrideIsDistinguishedFromProposalAndKeep() throws {
        try withDiary(legacy: true) { diary, _ in
            XCTAssertTrue(diary.preparePlan(today: today))
            seedEvidence(diary, intake: 2600)
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: DailyTargets(calories: 2500, macros: MacroTargets(protein: 180)), today: today))
            let review = try XCTUnwrap(diary.weeklyPlan?.reviews.last)
            XCTAssertTrue(review.manualOverride)
            XCTAssertEqual(review.proposed.calories, 2600)
            XCTAssertEqual(review.applied.calories, 2500)
            XCTAssertEqual(review.applied.macros?.protein, 180)
        }
    }

    func testFailedPersistenceKeepsTargetsReviewAndScheduleUnchanged() throws {
        try withDiary(legacy: true) { diary, url in
            XCTAssertTrue(diary.preparePlan(today: today))
            let original = diary.weeklyPlan
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            XCTAssertFalse(diary.finishWeeklyReview(.apply, targets: DailyTargets(calories: 2500), today: today))
            XCTAssertEqual(diary.weeklyPlan, original)
            var settings = diary.settings
            settings.baseline = 2500
            XCTAssertFalse(diary.setSettings(settings, today: today))
            XCTAssertEqual(diary.settings.baseline, 2200)
            XCTAssertEqual(diary.weeklyPlan, original)
        }
    }

    func testPlanChangesDoNotCreateHealthExportsOrRefreshLocalRecords() throws {
        try withDiary { diary, _ in
            var health = diary.healthSettings
            health.enabled = true
            diary.setHealthSettings(health)
            diary.save([Food(name: "Lunch", kcal: 600)], day: today)
            diary.setWeight(80, day: today)
            let writes = diary.healthPendingWrites
            let revision = diary.localRevision
            XCTAssertTrue(diary.preparePlan(today: today))
            XCTAssertTrue(diary.setSettings(CoachSettings(baseline: 2200), today: today))
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: DailyTargets(calories: 2400), today: today))
            XCTAssertTrue(diary.finishWeeklyReview(.keep, today: today))
            XCTAssertEqual(diary.healthPendingWrites, writes)
            XCTAssertEqual(diary.localRevision, revision)
        }
    }

    func testScheduleCrossesMonthYearAndLeapDayWithoutBeingDueToday() {
        XCTAssertEqual(WeeklyPlan.nextReviewDay(after: "2026-12-30", weekday: 4), "2027-01-06")
        XCTAssertEqual(WeeklyPlan.nextReviewDay(after: "2028-02-28", weekday: 3), "2028-02-29")
        XCTAssertEqual(WeeklyPlan.nextReviewDay(after: "2026-12-02", weekday: 5), "2026-12-03")
    }

    func testInvalidDateAndWeekdayCannotCreatePlan() throws {
        try withDiary { diary, _ in
            XCTAssertFalse(diary.preparePlan(today: "2026-02-30"))
            XCTAssertNil(diary.weeklyPlan)
            XCTAssertFalse(diary.setSettings(CoachSettings(baseline: 2200, reviewWeekday: 8), today: today))
            XCTAssertNil(diary.weeklyPlan)
            XCTAssertNil(diary.settings.baseline)
        }
    }

    private func seedEvidence(_ diary: Diary, intake: Double) {
        for offset in -28...0 {
            let day = Day.key(Day.calendar.date(byAdding: .day, value: offset, to: Day.date(today))!)
            for food in diary.foods(day) { diary.delete(food, day: day) }
            diary.save([Food(name: "Daily intake", kcal: intake)], day: day)
            diary.setWeight(80, day: day)
        }
    }

    private func withDiary(legacy: Bool = false, _ run: (Diary, URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        if legacy {
            let json = #"{"meals":{},"weights":{},"settings":{"goal":"maintain","rate":0.2,"baseline":2200,"macroTargets":{"protein":150,"fat":70,"carbs":200,"fiber":30}}}"#
            try Data(json.utf8).write(to: url)
        }
        try run(Diary(url: url), url)
    }
}

final class MacroSuggestionTests: XCTestCase {
    func testUsesWeightAndBalancesCalories() throws {
        let value = try XCTUnwrap(MacroSuggestion(calories: 2200, kg: 80))
        XCTAssertEqual(value.basis, ProteinBasis(rate: 1.6, usedKg: 80))
        XCTAssertEqual(value.protein, 128)
        XCTAssertEqual(value.fat, 73.3)
        XCTAssertEqual(value.carbs, 257)
        XCTAssertNil(MacroSuggestion(calories: nil, kg: nil))
        XCTAssertNil(MacroSuggestion(calories: 1499, kg: 80))
        let only = try XCTUnwrap(MacroSuggestion(calories: nil, kg: 75))
        XCTAssertEqual(only.protein, 120)
        XCTAssertNil(only.fat)
        XCTAssertNil(only.carbs)
    }

    func testUsesExplicitGramAlternativeForMissingOrOutlyingWeights() throws {
        for kg: Double? in [nil, 350, 35, .nan] {
            let result = try XCTUnwrap(MacroSuggestion(calories: 2500, kg: kg))
            XCTAssertNil(result.basis)
            XCTAssertEqual(result.protein, 125)
            XCTAssertEqual(result.carbs, 312.5)
        }
    }

    func testSuggestedSplitStaysWithinAdultRangesAllowingRounding() throws {
        for kcal in stride(from: 1500, through: 5000, by: 25) {
            for kg in stride(from: 35, through: 350, by: 3) {
                let value = try XCTUnwrap(MacroSuggestion(calories: kcal, kg: Double(kg)))
                let p = value.protein * 4
                let f = try XCTUnwrap(value.fat) * 9
                let c = try XCTUnwrap(value.carbs) * 4
                let total = Double(kcal)
                XCTAssertEqual(p + f + c, total, accuracy: 0.7)
                XCTAssertTrue((0.099...0.351).contains(p / total))
                XCTAssertTrue((0.199...0.351).contains(f / total))
                XCTAssertTrue((0.449...0.651).contains(c / total))
            }
        }
    }
}

final class MacroPresetTests: XCTestCase {
    func testWeeklyReviewShowsFirstMacroTargetsEvenWhenCaloriesAreUnchanged() throws {
        let current = DailyTargets(calories: 2280, macros: MacroTargets(fiber: 30))
        let proposed = try XCTUnwrap(current.macros?.adjustedForCalories(2280, kg: 80, preset: nil, locked: [])?.targets)
        XCTAssertEqual(proposed.reviewChanges(from: current),
                       "2,280 kcal unchanged\nAdd 128 g protein, 76 g fat, 271 g carbs")
        XCTAssertEqual(proposed.reviewChanges(from: proposed), "No target changes")
        var changed = proposed
        changed.macros?.fat = 76.2
        changed.macros?.fiber = nil
        XCTAssertEqual(changed.reviewChanges(from: proposed), "2,280 kcal unchanged\nFat 76 → 76.2 g · Remove fibre")
    }

    func testCalorieEditSeedsOnlyAnEmptySplitAndRespectsManualValues() throws {
        let empty = MacroTargets(fiber: 30)
        let seeded = try XCTUnwrap(empty.adjustedForCalories(2200, kg: 80, preset: nil, locked: []))
        XCTAssertEqual(seeded.preset, .balanced)
        XCTAssertEqual(seeded.targets.proteinBasis, ProteinBasis(rate: 1.6, usedKg: 80))
        XCTAssertEqual(seeded.targets.macros, MacroTargets(protein: 128, fat: 73.3, carbs: 257, fiber: 30))
        let manual = MacroTargets(protein: 100, fat: 60, carbs: 265, fiber: 31)
        let adjusted = try XCTUnwrap(manual.adjustedForCalories(2400, kg: 80, preset: nil, locked: []))
        XCTAssertNil(adjusted.preset)
        XCTAssertEqual(adjusted.targets.macros, MacroTargets(protein: 100, fat: 75, carbs: 331.3, fiber: 31))
        let partial = MacroTargets(protein: 120, fiber: 26)
        XCTAssertNil(partial.adjustedForCalories(2200, kg: 80, preset: nil, locked: []))
    }

    func testCalorieEditHonoursLocksAndDoesNotForceAnImpossibleSplit() throws {
        let manual = MacroTargets(protein: 100, fat: 60, carbs: 265, fiber: 31)
        let adjusted = try XCTUnwrap(manual.adjustedForCalories(2200, kg: 80, preset: nil, locked: [.protein, .fat]))
        XCTAssertEqual(adjusted.targets.macros, MacroTargets(protein: 100, fat: 60, carbs: 315, fiber: 31))
        XCTAssertNil(manual.adjustedForCalories(1500, kg: 80, preset: nil, locked: [.fat, .carbs]))
        let high = try XCTUnwrap(manual.adjustedForCalories(2200, kg: 80, preset: .highCarb, locked: [.protein]))
        XCTAssertEqual(high.preset, .highCarb)
        XCTAssertEqual(high.targets.macros?.protein, 100)
        XCTAssertEqual(high.targets.macros?.fiber, 31)
    }

    func testBalancedRetainsWeightBasisAndUsesGramsWithoutWeight() {
        XCTAssertEqual(MacroPreset.balanced.split(calories: 2200, kg: 80),
                       DailyTargets(calories: 2200, macros: MacroTargets(protein: 128, fat: 73.3, carbs: 257),
                                    proteinBasis: ProteinBasis(rate: 1.6, usedKg: 80)))
        XCTAssertEqual(MacroPreset.balanced.split(calories: 1800, kg: nil).macros,
                       MacroTargets(protein: 90, fat: 60, carbs: 225))
    }

    func testPercentagePresetsUseEnergySharesAndRespectProteinCap() {
        for kg: Double? in [nil, .nan, 0, 80] {
            XCTAssertEqual(MacroPreset.highProtein.split(calories: 1800, kg: kg).macros,
                           MacroTargets(protein: 135, fat: 50, carbs: 202.5))
        }
        XCTAssertEqual(MacroPreset.highCarb.split(calories: 1800, kg: 80).macros,
                       MacroTargets(protein: 90, fat: 40, carbs: 270))
        XCTAssertEqual(MacroPreset.highProtein.split(calories: 1800, kg: 60.03),
                       DailyTargets(calories: 1800, macros: MacroTargets(protein: 120, fat: 50, carbs: 217.5)))
    }

    func testPresetsFitSupportedBudgetsAfterRounding() throws {
        for preset in MacroPreset.allCases {
            XCTAssertNil(preset.split(calories: 1499, kg: 80).macros)
            for calories in [1500, 1981, 2500, 5000] {
                for kg in [35.0, 70.99, 350.0] {
                    let target = preset.split(calories: calories, kg: kg)
                    XCTAssertTrue(target.isValid)
                    let protein = try XCTUnwrap(target.macros?.protein)
                    let fat = try XCTUnwrap(target.macros?.fat)
                    let carbs = try XCTUnwrap(target.macros?.carbs)
                    XCTAssertEqual(protein * 4 + fat * 9 + carbs * 4, Double(calories), accuracy: 0.7)
                    if preset == .highProtein {
                        XCTAssertLessThanOrEqual(protein, kg * 2)
                        XCTAssertLessThanOrEqual(carbs * 4, Double(calories) * 0.65 + 0.2)
                    }
                }
            }
        }
    }

    private let current = MacroTargets(protein: 100, fat: 60, carbs: 265, fiber: 31)

    func testEachLockRedirectsChangesToTheRemainingMacro() {
        XCTAssertEqual(MacroPreset.adjust(.fat, grams: 80, current: current, calories: 2000, locked: [.carbs]),
                       MacroTargets(protein: 55, fat: 80, carbs: 265, fiber: 31))
        XCTAssertEqual(MacroPreset.adjust(.protein, grams: 145, current: current, calories: 2000, locked: [.carbs]),
                       MacroTargets(protein: 145, fat: 40, carbs: 265, fiber: 31))
        XCTAssertEqual(MacroPreset.adjust(.carbs, grams: 220, current: current, calories: 2000, locked: [.fat]),
                       MacroTargets(protein: 145, fat: 60, carbs: 220, fiber: 31))
        XCTAssertEqual(MacroPreset.adjust(.fat, grams: 80, current: current, calories: 2000, locked: [.protein]),
                       MacroTargets(protein: 100, fat: 80, carbs: 220, fiber: 31))
    }

    func testSliderRequiresBothAnEditableAndABalancingMacro() {
        XCTAssertNil(MacroPreset.adjust(.protein, grams: 150, current: current, calories: 2000, locked: [.protein]))
        XCTAssertNil(MacroPreset.adjust(.protein, grams: 150, current: current, calories: 2000, locked: [.carbs, .fat]))
    }

    func testPresetFitsUnlockedSharesAroundExactLockedGramsAndFibre() {
        let preferred = MacroTargets(protein: 90, fat: 40, carbs: 270)
        XCTAssertEqual(MacroPreset.fit(preferred, preserving: current, locked: [], calories: 1800),
                       MacroTargets(protein: 90, fat: 40, carbs: 270, fiber: 31))
        var precise = current
        precise.fat = 60.01
        XCTAssertEqual(MacroPreset.fit(preferred, preserving: precise, locked: [.fat], calories: 2140),
                       MacroTargets(protein: 100, fat: 60.01, carbs: 300, fiber: 31))
        XCTAssertEqual(MacroPreset.fit(preferred, preserving: current, locked: [.protein, .fat], calories: 1800),
                       MacroTargets(protein: 100, fat: 60, carbs: 215, fiber: 31))
        XCTAssertEqual(MacroPreset.fit(preferred, preserving: current, locked: [.protein, .carbs], calories: 1800),
                       MacroTargets(protein: 100, fat: 37.8, carbs: 265, fiber: 31))
        XCTAssertEqual(MacroPreset.fit(preferred, preserving: current, locked: [.fat, .carbs], calories: 1800),
                       MacroTargets(protein: 50, fat: 60, carbs: 265, fiber: 31))
    }

    func testFittingDoesNotRescaleAnAlreadyRoundedPreset() {
        let rounded = MacroTargets(protein: 75.1, fat: 33.4, carbs: 225.2, fiber: 31)
        XCTAssertEqual(MacroPreset.fit(rounded, preserving: current, locked: [], calories: 1501), rounded)
        XCTAssertEqual(MacroPreset.fit(current, preserving: rounded, locked: Set(MacroLever.allCases), calories: 1501), rounded)
    }

    func testFittingRejectsImpossibleLocksAndLeavesMatchingFullyLockedTargetsAlone() {
        let all: Set<MacroLever> = [.protein, .fat, .carbs]
        XCTAssertEqual(MacroPreset.fit(current, preserving: current, locked: all, calories: 2000), current)
        XCTAssertNil(MacroPreset.fit(current, preserving: current, locked: all, calories: 2100))
        XCTAssertNil(MacroPreset.fit(current, preserving: current, locked: [.fat, .carbs], calories: 1500))
        XCTAssertNil(MacroPreset.fit(current, preserving: current, locked: [.protein, .fat], calories: 5000))
        XCTAssertNil(MacroPreset.fit(current, preserving: MacroTargets(), locked: [.fat], calories: 2000))
    }

    func testAdjustingOneMacroSpendsRemainingCaloriesAndPreservesFibre() {
        XCTAssertEqual(MacroPreset.adjust(.protein, grams: 120, current: current, calories: 2000),
                       MacroTargets(protein: 120, fat: 60, carbs: 245, fiber: 31))
        XCTAssertEqual(MacroPreset.adjust(.fat, grams: 80, current: current, calories: 2000),
                       MacroTargets(protein: 100, fat: 80, carbs: 220, fiber: 31))
        XCTAssertEqual(MacroPreset.adjust(.carbs, grams: 220, current: current, calories: 2000),
                       MacroTargets(protein: 100, fat: 80, carbs: 220, fiber: 31))
    }

    func testSlidersStopAtFeasibleLimitsWithoutChangingFixedMacro() throws {
        XCTAssertEqual(MacroPreset.adjust(.protein, grams: 500, current: current, calories: 2000),
                       MacroTargets(protein: 365, fat: 60, carbs: 0, fiber: 31))
        XCTAssertEqual(MacroPreset.adjust(.carbs, grams: 500, current: current, calories: 2000),
                       MacroTargets(protein: 100, fat: 0, carbs: 400, fiber: 31))
        let limit = try XCTUnwrap(MacroPreset.adjust(.fat, grams: 500, current: current, calories: 2000))
        XCTAssertEqual(limit, MacroTargets(protein: 100, fat: 177.7, carbs: 0.2, fiber: 31))
        let large = try XCTUnwrap(MacroPreset.adjust(.fat, grams: 0, current: current, calories: 5000))
        XCTAssertEqual(large, MacroTargets(protein: 100, fat: 66.7, carbs: 999.9, fiber: 31))
    }

    func testSliderRejectsInvalidOrIncompleteInputsAndImpossibleFixedMacro() {
        for grams: Double in [.nan, .infinity, -1] {
            XCTAssertNil(MacroPreset.adjust(.fat, grams: grams, current: current, calories: 2000))
        }
        XCTAssertNil(MacroPreset.adjust(.fat, grams: 60, current: current, calories: 5001))
        XCTAssertNil(MacroPreset.adjust(.fat, grams: 60, current: MacroTargets(protein: 100), calories: 2000))
        let impossible = MacroTargets(protein: 600, fat: 50, carbs: 20)
        XCTAssertNil(MacroPreset.adjust(.carbs, grams: 90, current: impossible, calories: 2000))
    }
}

final class StartingMaintenanceTests: XCTestCase {
    func testRestingEnergyAndActivityAreAppliedOnce() {
        let male = StartingMaintenance(age: 30, height: 180, weight: 77, sex: .male, activity: .light)
        XCTAssertEqual(male.kcal, 2800)
        let female = StartingMaintenance(age: 30, height: 180, weight: 77, sex: .female, activity: .sedentary)
        XCTAssertEqual(female.kcal, 2218)
        XCTAssertNil(StartingMaintenance(age: 17, height: 180, weight: 77, sex: .male, activity: .light).kcal)
        XCTAssertNil(StartingMaintenance(age: 30, height: .nan, weight: 77, sex: .male, activity: .light).kcal)
        XCTAssertNil(StartingMaintenance(age: 30, height: 180, weight: .infinity, sex: .male, activity: .light).kcal)
        XCTAssertNil(StartingMaintenance(age: 30, height: 180, weight: 330, sex: .male, activity: .active).kcal)
    }

    func testStartingEstimateFeedsGoalAndYieldsToDiary() throws {
        let today = "2026-12-02"
        let estimate = StartingMaintenance(age: 30, height: 180, weight: 77, sex: .male, activity: .light)
        let settings = CoachSettings(goal: .lose, rate: 0.2, baseline: try XCTUnwrap(estimate.kcal))
        let start = Coach.result(weights: [:], calories: [:], settings: settings, today: today)
        XCTAssertEqual(start.target, 2580)
        XCTAssertFalse(start.isAdaptive)
        let days = (-28...0).map { Day.key(Day.calendar.date(byAdding: .day, value: $0, to: Day.date(today))!) }
        let learned = Coach.result(weights: Dictionary(uniqueKeysWithValues: days.map { ($0, 77.0) }),
                                   calories: Dictionary(uniqueKeysWithValues: days.map { ($0, 2400.0) }),
                                   settings: settings, today: today)
        XCTAssertTrue(learned.isAdaptive)
        XCTAssertEqual(learned.target, 2180)
    }
}

final class GoalTimingTests: XCTestCase {
    func testDateBoundsIncludeExactWeeklyEndpoints() throws {
        let plan = try XCTUnwrap(GoalTiming(start: 77.2, goal: 75.2, direction: .lose, burn: 3200))
        XCTAssertEqual(plan.dayRange, 35...140)
        XCTAssertEqual(plan.maximumRate, WeightEquation.paceRange.upperBound)
    }

    func testEndpointBurnLimitsPaceAndProvidesFeasibleAlternative() throws {
        let plan = try XCTUnwrap(GoalTiming(start: 78, goal: 76, direction: .lose, burn: 2200))
        XCTAssertEqual(plan.maximumRate, 2156 * 0.15 / 1100, accuracy: 1e-9)
        let first = try XCTUnwrap(plan.dayRange?.lowerBound)
        XCTAssertEqual(first, 48)
        let pace = try XCTUnwrap(WeightEquation.pace(start: 78, goal: 76, weeks: Double(first) / 7, direction: .lose))
        let kcal = try XCTUnwrap(IntakePace.calories(maintenance: 2200, rate: pace, direction: .lose))
        let forecast = ForecastScenarios(weight: 78, maintenance: 2200, calories: kcal,
                                         goal: 76, direction: .lose, pace: pace)
        XCTAssertEqual(forecast?.weekly?.horizon, first)
    }

    func testInvalidDirectionAndUnattainableTargetsHaveNoDates() throws {
        XCTAssertNil(GoalTiming(start: 78, goal: 78, direction: .maintain, burn: 2200))
        XCTAssertNil(GoalTiming(start: 78, goal: 80, direction: .lose, burn: 2200))
        XCTAssertNil(GoalTiming(start: nil, goal: 80, direction: .gain, burn: 2200))
        let gain = try XCTUnwrap(GoalTiming(start: 78, goal: 80, direction: .gain, burn: 4900))
        let loss = try XCTUnwrap(GoalTiming(start: 78, goal: 76, direction: .lose, burn: 1600))
        XCTAssertNil(gain.dayRange)
        XCTAssertNil(loss.dayRange)
    }
}
