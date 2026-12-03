import XCTest
@testable import Ritm

@MainActor final class WeeklyPlanTests: XCTestCase {
    private let today = "2026-12-02"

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
