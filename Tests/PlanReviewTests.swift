import XCTest
@testable import Ainsi

@MainActor final class PlanReviewTests: XCTestCase {
    private let today = "2026-12-12"
    private let original = DailyTargets(calories: 2200, macros: MacroTargets(protein: 150, fat: 80, carbs: 220, fiber: 30))

    private func day(_ days: Int) -> String {
        Day.key(Day.calendar.date(byAdding: .day, value: days, to: Day.date(today))!)
    }

    private func withDiary(_ run: (Diary, URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try run(Diary(url: url), url)
    }

    private func setup(_ diary: Diary, centre: Double = 80, weight: Double = 80, intake: Double = 2400,
                       automatic: Bool = true, locks: Set<MacroLever> = [], manual: Bool = false) {
        var settings = CoachSettings(baseline: 2200, maintenanceWeight: centre, tolerance: 0.5,
                                     automatic: automatic, manualTargets: manual, lockedMacros: locks)
        if manual { settings.maintenanceWeight = nil }
        XCTAssertTrue(diary.preparePlan(today: day(-28)))
        XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: original, today: day(-28),
                                               configuration: settings, recordReview: false))
        for offset in -28...0 {
            diary.setWeight(weight, day: day(offset))
            if offset < 0 { diary.save([Food(name: "Daily food", kcal: intake)], day: day(offset)) }
        }
    }

    func testThresholdUsesUnroundedEnergyInBothDirections() {
        for delta in [-50.0, -49.99, -1, 0, 1, 49.99, 50] {
            let burn = 2200 + delta
            var proposal = WeeklyProposal(current: original, suggested: original,
                                          coach: CoachResult(target: Int(burn), isAdaptive: true, expenditure: burn),
                                          nutritionDays: 7, weightDays: 7, unresolvedDays: [], incompleteDays: [],
                                          canAdapt: true, macroMessage: "")
            proposal.evaluate(settings: CoachSettings(), plan: nil, today: today)
            XCTAssertEqual(proposal.review.rawCalories, burn)
            if abs(delta) < 50 { XCTAssertEqual(proposal.suggested, original) }
            else { XCTAssertEqual(proposal.suggested.calories, Int(burn)) }
        }
    }

    func testAutomaticUpdateIsOnceOnlyPersistsAndCanBeUndoneToday() throws {
        try withDiary { diary, url in
            setup(diary, locks: [.fat])
            XCTAssertTrue(diary.processPlan(today: today))
            XCTAssertFalse(diary.processPlan(today: today))
            let saved = Diary(url: url)
            let record = try XCTUnwrap(saved.weeklyPlan?.reviews.last)
            XCTAssertEqual(record.previous, original)
            XCTAssertEqual(record.context?.previousBurn, 2200)
            XCTAssertEqual(record.context?.burn, 2400)
            XCTAssertEqual(record.applied.calories, 2400)
            XCTAssertEqual(record.applied.macros, MacroTargets(protein: 150, fat: 80, carbs: 270, fiber: 30))
            XCTAssertEqual(saved.reviewNotice(today: today)?.needsAttention, false)
            XCTAssertFalse(saved.canUndoAutomatic(today: day(1)))
            XCTAssertTrue(saved.undoAutomatic(today: today))
            XCTAssertFalse(saved.undoAutomatic(today: today))
            XCTAssertFalse(saved.processPlan(today: today))
            let restored = Diary(url: url)
            XCTAssertEqual(restored.targets(on: today), original)
            XCTAssertEqual(restored.targets(on: day(-1)), original)
            XCTAssertEqual(restored.weeklyPlan?.reviews.last?.context?.undone, true)
            XCTAssertEqual(restored.weeklyPlan?.acceptedBurn, 2200)
            XCTAssertNil(restored.reviewNotice(today: today))
        }
    }

    func testBelowThresholdKeepsAllTargetsAndNoNotice() throws {
        try withDiary { diary, _ in
            setup(diary, intake: 2249)
            XCTAssertTrue(diary.processPlan(today: today))
            XCTAssertEqual(diary.targets(on: today), original)
            XCTAssertFalse(diary.canUndoAutomatic(today: today))
            XCTAssertNil(diary.reviewNotice(today: today))
            XCTAssertEqual(diary.weeklyPlan?.reviews.last?.decision, .keep)
        }
    }

    func testManualOptOutAndImpossibleLocksNeverSilentlyChangeTargets() throws {
        for mode in 0...2 {
            try withDiary { diary, _ in
                setup(diary, automatic: mode != 0, locks: mode == 1 ? [.fat, .carbs] : [], manual: mode == 2)
                XCTAssertFalse(diary.processPlan(today: today))
                let proposal = diary.weeklyProposal(today: today)
                XCTAssertEqual(proposal.review.macroConflict, mode == 1)
                XCTAssertEqual(proposal.suggested.calories, mode == 2 ? 2200 : 2400)
                XCTAssertEqual(diary.targets(on: today), original)
                XCTAssertNil(diary.reviewNotice(today: today))
            }
        }
    }

    func testConfirmedDriftRequiresConsentAndReturnsToFrozenTargets() throws {
        for weight in [79.0, 81.0] {
            try withDiary { diary, url in
                setup(diary, weight: weight)
                XCTAssertFalse(diary.processPlan(today: today))
                XCTAssertEqual(diary.reviewNotice(today: today)?.needsAttention, true)
                XCTAssertTrue(diary.beginReturn(today: today))
                XCTAssertFalse(diary.beginReturn(today: today))
                XCTAssertEqual(diary.targets(on: today)?.calories, weight > 80 ? 2290 : 2510)
                XCTAssertEqual(diary.weeklyPlan?.temporaryReturn?.until, day(14))
                let saved = Diary(url: url)
                XCTAssertNil(saved.reviewNotice(today: today))
                XCTAssertFalse(saved.processPlan(today: today))
                for offset in 1...4 { saved.setWeight(80, day: day(offset)) }
                XCTAssertTrue(saved.processPlan(today: day(4)))
                XCTAssertEqual(saved.targets(on: day(4)), original)
                XCTAssertEqual(saved.settings.maintenanceWeight, 80)
                XCTAssertNil(saved.weeklyPlan?.temporaryReturn)
                XCTAssertFalse(saved.processPlan(today: day(4)))
            }
        }
    }

    func testTemporaryReturnExpiresEvenIfAverageRemainsOutside() throws {
        try withDiary { diary, _ in
            setup(diary, weight: 81)
            XCTAssertTrue(diary.beginReturn(today: today))
            for offset in 1...14 { diary.setWeight(81, day: day(offset)) }
            XCTAssertFalse(diary.processPlan(today: day(13)))
            XCTAssertTrue(diary.processPlan(today: day(14)))
            XCTAssertEqual(diary.targets(on: day(14)), original)
        }
    }

    func testReturnEndsAtItsDeadlineEvenAfterALateLaunchAndCannotLeakIntoCustomReview() throws {
        try withDiary { diary, _ in
            setup(diary, weight: 81)
            XCTAssertTrue(diary.beginReturn(today: today))
            var edit = try XCTUnwrap(diary.targets(on: today))
            edit.macros?.fiber = 33
            XCTAssertFalse(diary.finishWeeklyReview(.apply, targets: edit, today: today))
            XCTAssertFalse(diary.processPlan(today: day(8), canUseEstimates: false))
            XCTAssertTrue(diary.processPlan(today: day(21), canUseEstimates: false))
            XCTAssertEqual(diary.targets(on: day(13))?.calories, 2290)
            XCTAssertEqual(diary.targets(on: day(14)), original)
            XCTAssertEqual(diary.targets(on: day(21)), original)
        }
    }

    func testRestartsAfterAWeightGapCannotExtendTemporaryTargets() throws {
        try withDiary { diary, _ in
            setup(diary, weight: 81)
            XCTAssertTrue(diary.beginReturn(today: today))
            for offset in 7...12 { diary.setWeight(81, day: day(offset)) }
            XCTAssertTrue(diary.processPlan(today: day(12)))
            XCTAssertEqual(diary.targets(on: day(12)), original)
        }
    }

    func testAutomaticChangeWaitsForHealthAndChecksPartialMacros() throws {
        try withDiary { diary, _ in
            setup(diary, intake: 1750)
            XCTAssertFalse(diary.processPlan(today: today, canUseEstimates: false))
            XCTAssertEqual(diary.targets(on: today), original)
            let partial = DailyTargets(calories: 2100, macros: MacroTargets(protein: 200, fat: 120))
            XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: partial, today: today, recordReview: false))
            XCTAssertTrue(diary.weeklyProposal(today: today).review.macroConflict)
            XCTAssertFalse(diary.processPlan(today: today))
            XCTAssertEqual(diary.targets(on: today), partial)
            XCTAssertFalse(diary.finishWeeklyReview(.apply, today: today))
        }
    }

    func testMonitoringSnoozesOnlyThisEpisodeForFourteenDays() throws {
        try withDiary { diary, _ in
            setup(diary, weight: 81)
            XCTAssertTrue(diary.keepMonitoring(today: today))
            XCTAssertNil(diary.reviewNotice(today: today))
            XCTAssertFalse(diary.beginReturn(today: today))
            for offset in 1...14 { diary.setWeight(81, day: day(offset)) }
            XCTAssertNil(diary.reviewNotice(today: day(13)))
            XCTAssertEqual(diary.reviewNotice(today: day(14))?.needsAttention, true)
            for offset in 1...9 { diary.setWeight(78, day: day(offset)) }
            XCTAssertEqual(diary.reviewNotice(today: day(9))?.needsAttention, true)
        }
    }

    func testFixedDateUsesRemainingTimePreservesAnchorAndExplainsInfeasibleDate() throws {
        for direction in [CoachGoal.lose, .gain] {
            try withDiary { diary, _ in
                let losing = direction == .lose
                let start = day(-28)
                let goal = CoachSettings(goal: direction, rate: 0.2, baseline: 2400,
                                         goalWeight: losing ? 78 : 82, targetDate: day(56))
                diary.setWeight(losing ? 80.4 : 79.6, day: start)
                XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: DailyTargets(calories: losing ? 2180 : 2620),
                                                       today: start, configuration: goal, recordReview: false))
                for offset in -27...0 {
                    diary.setWeight(80, day: day(offset))
                    if offset < 0 { diary.save([Food(name: "Daily food", kcal: 2400)], day: day(offset)) }
                }
                let proposal = diary.weeklyProposal(today: today)
                XCTAssertEqual(proposal.review.pace, 0.25)
                XCTAssertNil(proposal.review.dateProblem)
                XCTAssertEqual(try XCTUnwrap(proposal.review.expectedWeight), losing ? 79.6 : 80.4, accuracy: 0.001)
                XCTAssertNotEqual(proposal.suggested.calories, proposal.current.calories)
                XCTAssertTrue(diary.finishWeeklyReview(.apply, today: today))
                XCTAssertEqual(diary.settings.startDay, start)
                XCTAssertEqual(diary.settings.rate, 0.25)
                XCTAssertEqual(diary.settings.targetDate, day(56))
                diary.setWeight(80, day: day(54))
                let tooFast = diary.weeklyProposal(today: day(54))
                XCTAssertNotNil(tooFast.review.dateProblem)
                XCTAssertEqual(tooFast.current, tooFast.suggested)
                XCTAssertNotNil(diary.weeklyProposal(today: day(57)).review.dateProblem)
            }
        }
    }

    func testOldDiaryDoesNotAcquireAnAutomaticRange() throws {
        try withDiary { _, url in
            let legacy = #"{"meals":{},"weights":{},"settings":{"goal":"maintain","rate":0.2,"baseline":2200},"weeklyPlan":{"reviews":[],"snapshots":[{"effectiveDay":"2026-11-01","targets":{"calories":2130}}],"nextReviewDay":"2026-12-01"}}"#
            try Data(legacy.utf8).write(to: url)
            let diary = Diary(url: url)
            XCTAssertTrue(diary.preparePlan(today: today))
            XCTAssertNil(diary.settings.weightRange)
            XCTAssertFalse(diary.processPlan(today: today))
            XCTAssertEqual(diary.targets(on: today)?.calories, 2130)
            XCTAssertEqual(Diary(url: url).targets(on: today)?.calories, 2130)
        }
    }
}
