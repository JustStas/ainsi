import XCTest
@testable import Ainsi

final class WeightRangeTests: XCTestCase {
    private let band = WeightRange(centre: 75, tolerance: 0.5)
    private let today = "2026-04-08"

    private func day(_ offset: Int) -> String {
        Day.key(Day.calendar.date(byAdding: .day, value: offset, to: Day.date(today))!)
    }

    private func series(_ offsets: ClosedRange<Int>, weight: Double) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: offsets.map { (day($0), weight) })
    }

    func testOnlySavedMaintenanceWeightCreatesABand() {
        var settings = CoachSettings(goal: .maintain, goalWeight: 72)
        XCTAssertNil(settings.weightRange)
        settings.maintenanceWeight = 75
        XCTAssertEqual(settings.weightRange, band)
        settings.manualTargets = true
        XCTAssertNil(settings.weightRange)
        settings.manualTargets = false
        settings.tolerance = 1
        XCTAssertEqual(settings.weightRange?.upper, 76)
        settings.tolerance = -1
        XCTAssertNil(settings.weightRange)
        settings.tolerance = nil
        settings.maintenanceWeight = .nan
        XCTAssertNil(settings.weightRange)
        settings.maintenanceWeight = 75
        settings.goal = .lose
        XCTAssertNil(settings.weightRange)
    }

    func testRangeUsesThreeRecentWeighInDaysAndIncludesBothEdges() {
        var weights = [day(-7): 76.0, day(-6): 75.5, day(-1): 75.5, day(1): 80, today: 500]
        let sparse = band.assessment(weights: weights, today: today)
        XCTAssertEqual(sparse.status, .insufficient)
        XCTAssertEqual(sparse.weighIns, 2)
        XCTAssertNil(sparse.average)
        weights[today] = 75.5
        XCTAssertEqual(band.assessment(weights: weights, today: today).status, .within)
        weights[today] = 75.51
        XCTAssertEqual(band.assessment(weights: weights, today: today).status, .within)
        weights[today] = 75.52
        XCTAssertEqual(band.assessment(weights: weights, today: today).status, .watching)
        let lower = band.assessment(weights: series(-2...0, weight: 74.5), today: today)
        XCTAssertEqual(lower.status, .within)
        XCTAssertNil(lower.side)
        XCTAssertNil(lower.trend)
        var spike = series(-6...0, weight: 75)
        spike[today] = 77
        XCTAssertEqual(band.assessment(weights: spike, today: today).status, .within)
    }

    func testConfirmationNeedsTwoMoreDistinctDaysAndNoGapInCoverage() {
        var weights = series(-6 ... -4, weight: 76)
        let first = band.assessment(weights: weights, today: today)
        XCTAssertEqual(first.status, .watching)
        XCTAssertEqual(first.episodeStart, day(-4))
        XCTAssertEqual(first.observations, 1)
        weights[day(-2)] = 76
        XCTAssertEqual(band.assessment(weights: weights, today: today).status, .watching)
        weights[today] = 76
        let third = band.assessment(weights: weights, today: today)
        XCTAssertEqual(third.side, .above)
        XCTAssertEqual(third.status, .outside)
        XCTAssertEqual(third.episodeStart, first.episodeStart)
        var interrupted = series(-17 ... -8, weight: 76)
        interrupted.merge(series(-2...0, weight: 76)) { _, new in new }
        let restarted = band.assessment(weights: interrupted, today: today)
        XCTAssertEqual(restarted.status, .watching)
        XCTAssertEqual(restarted.episodeStart, today)
    }

    func testReturningInsideOrCrossingToOppositeSideRearmsConfirmation() {
        var weights = series(-50 ... -1, weight: 76)
        let sustained = band.assessment(weights: weights, today: day(-1))
        XCTAssertEqual(sustained.status, .outside)
        XCTAssertEqual(sustained.episodeStart, day(-48))
        XCTAssertEqual(sustained.trend, 0)
        weights[today] = 72
        let restored = band.assessment(weights: weights, today: today)
        XCTAssertEqual(restored.status, .within)
        XCTAssertNil(restored.episodeStart)
        weights[day(1)] = 77
        let fresh = band.assessment(weights: weights, today: day(1))
        XCTAssertEqual(fresh.status, .watching)
        XCTAssertEqual(fresh.episodeStart, day(1))
        weights[today] = 65
        let crossed = band.assessment(weights: weights, today: today)
        XCTAssertEqual(crossed.status, .watching)
        XCTAssertEqual(crossed.side, .below)
        XCTAssertEqual(crossed.episodeStart, today)
    }

    func testTimeInRangeCountsOnlyQualifiedDaysWithoutSharedBoundaries() {
        var weights = series(-4...0, weight: 75)
        weights["1980-06-01"] = 70
        let sparse = WeightHistory(weights: weights, through: today, range: .all)
        let week = band.coverage(history: sparse, period: .week)
        XCTAssertEqual(week.current.days, 7)
        XCTAssertEqual(week.current.assessed, 3)
        XCTAssertEqual(week.current.within, 3)
        XCTAssertEqual(week.current.percent, 100)
        XCTAssertNil(week.previous?.percent)
        let lifetime = band.coverage(history: sparse, period: .all)
        XCTAssertGreaterThan(lifetime.current.days, 16_000)
        XCTAssertEqual(lifetime.current.assessed, 3)
        XCTAssertNil(lifetime.previous)
        weights = series(-34...0, weight: 75)
        weights[today] = 79
        weights[day(-1)] = 79
        let full = WeightHistory(weights: weights, through: today, range: .all)
        let month = band.coverage(history: full, period: .month)
        XCTAssertEqual(month.current.within, 26)
        XCTAssertEqual(month.current.assessed, 28)
        XCTAssertEqual(month.current.percent, 93)
        XCTAssertEqual(month.previous?.assessed, 5)
        XCTAssertEqual(month.previous?.percent, 100)
    }

    func testCoverageAndTrendUseRollingMeansEvenOnMissingWeighInDays() throws {
        var weights = series(-13 ... -11, weight: 74.9)
        weights.merge(series(-6 ... -4, weight: 75.2)) { _, new in new }
        let now = band.assessment(weights: weights, today: today)
        XCTAssertEqual(now.status, .within)
        XCTAssertEqual(try XCTUnwrap(now.trend), 0.3, accuracy: 1e-8)
        let history = WeightHistory(weights: weights, through: today, range: .all)
        let report = band.coverage(history: history, period: .week)
        XCTAssertEqual(report.current.assessed, 7)
        XCTAssertEqual(report.current.within, 7)
        XCTAssertEqual(report.previous?.assessed, 5)
    }

    private func proposal(average: Double, pace: Double, span: Int = 28) -> WeeklyProposal {
        let points = [-span, -16, -12, -5, -2, 0].map { WeightPoint(day: day($0), offset: $0, kg: average) }
        let coach = CoachResult(points: points, trend: [points[0], points[5]], weeklyChange: pace)
        return WeeklyProposal(current: DailyTargets(), suggested: DailyTargets(), coach: coach, nutritionDays: 0,
                              weightDays: 3, unresolvedDays: [], incompleteDays: [], canAdapt: false,
                              macroMessage: "", referenceKg: average)
    }

    func testDeadlineUsesFixedInitialScheduleAndDirectionNotRecommendation() {
        var settings = CoachSettings(goal: .lose, goalWeight: 73, targetDate: day(35), startDay: day(-35), startWeight: 77)
        func status(_ average: Double) -> WeightRange.PlanStatus {
            WeightRange.planStatus(settings: settings, proposal: proposal(average: average, pace: 0), today: today)
        }
        XCTAssertEqual(WeightRange.expectedWeight(settings: settings, today: today), 75)
        XCTAssertEqual(status(75.3), .onTrack)
        XCTAssertEqual(status(74.7), .onTrack)
        XCTAssertEqual(status(75.31), .behind)
        XCTAssertEqual(status(74.69), .ahead)
        XCTAssertEqual(status(73), .reached)
        settings.goal = .gain
        settings.startWeight = 73
        settings.goalWeight = 77
        XCTAssertEqual(status(75.31), .ahead)
        XCTAssertEqual(status(74.69), .behind)
        settings.targetDate = day(-1)
        XCTAssertEqual(status(76.99), .behind)
        settings.startDay = nil
        XCTAssertEqual(status(75), .insufficient)
    }

    func testPaceUsesRecentTrendWithRelativeAndAbsoluteTolerance() {
        var settings = CoachSettings(goal: .lose, rate: 0.2)
        func status(_ pace: Double, span: Int = 28) -> WeightRange.PlanStatus {
            let recent = proposal(average: 75, pace: pace, span: span)
            return WeightRange.planStatus(settings: settings, proposal: recent, today: today)
        }
        XCTAssertEqual(status(-0.20, span: 20), .insufficient)
        XCTAssertEqual(status(-0.15, span: 21), .onTrack)
        XCTAssertEqual(status(-0.25), .onTrack)
        XCTAssertEqual(status(-0.26), .ahead)
        XCTAssertEqual(status(0.2), .behind)
        settings.goal = .gain
        settings.rate = 0.4
        XCTAssertEqual(status(0.32), .onTrack)
        XCTAssertEqual(status(0.48), .onTrack)
        XCTAssertEqual(status(0.49), .ahead)
        XCTAssertEqual(status(0.31), .behind)
    }

    func testPaceKeepsAllFourWeeksWhenNutritionSupportsOnlyTwo() throws {
        let settings = CoachSettings(goal: .lose, rate: 0.2, goalWeight: 70)
        var weights = [String: Double]()
        for offset in -28...0 {
            weights[day(offset)] = 75.7 + Double(max(0, -14 - offset)) * 0.05
        }
        let meals = Dictionary(uniqueKeysWithValues: (-14 ..< 0).map { (day($0), 2000.0) })
        let full = Coach.result(weights: weights, calories: [:], settings: settings, today: today)
        let partial = Coach.result(weights: weights, calories: meals, settings: settings, today: today)
        XCTAssertLessThan(partial.totalDays, 21)
        XCTAssertGreaterThanOrEqual(partial.totalDays, 14)
        XCTAssertEqual(try XCTUnwrap(partial.weeklyChange), 0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(WeightRange.measuredPace(partial)),
                       try XCTUnwrap(full.weeklyChange), accuracy: 0.0001)
        var check = proposal(average: 75.7, pace: 0)
        check.coach = partial
        XCTAssertEqual(WeightRange.planStatus(settings: settings, proposal: check, today: today), .onTrack)
    }
}
