import XCTest
@testable import Ainsi

final class WeightHistoryTests: XCTestCase {
    func testTrendComparesMovingAveragesAtExactCalendarBoundaries() throws {
        let weights = ["2026-03-22": 85.0, "2026-03-29": 83, "2026-03-30": 81,
                       "2026-04-04": 81, "2026-04-06": 79, "2026-04-07": 77, "2020-01-01": 500]
        let week = WeightHistory(weights: weights, through: "2026-04-06", range: .week)
        XCTAssertEqual(week.days.count, 8)
        XCTAssertEqual(week.days.first?.day, "2026-03-30")
        XCTAssertEqual(week.days.first?.average, 82)
        XCTAssertEqual(week.days.last?.average, 80)
        XCTAssertEqual(week.trend?.weekly, -2)
        XCTAssertEqual(week.trend?.change, week.weeklyDifference)
        let all = WeightHistory(weights: weights, through: "2026-04-06", range: .all)
        XCTAssertEqual(all.days.first?.day, "2026-03-22")
        XCTAssertEqual(all.trend?.change, -5)
        XCTAssertEqual(try XCTUnwrap(all.trend?.weekly), -5.0 * 7 / 15, accuracy: 0.00001)
        XCTAssertNil(WeightHistory(weights: weights, through: "2026-04-06", range: .quarter).trend)
        XCTAssertNil(WeightHistory(weights: weights, through: "2026-04-15", range: .all).trend)
        XCTAssertNil(WeightHistory(weights: ["2026-04-06": 80], through: "2026-04-06", range: .all).trend)
    }

    func testEnergyScrubbingMapsBarsByBinAndClampsBothEdges() {
        for (x, expected) in [(-3.0, 0), (9.9, 0), (10, 1), (27.1, 2), (279, 27), (301, 27)] {
            XCTAssertEqual(ForecastDrag.plotDay(x, width: 280, horizon: 27, bins: true), expected)
        }
    }

    func testAllTimeUsesCalendarOffsetsEvenAcrossLongEmptySpans() {
        let measurements = ["1985-12-12": 75.0, "2026-12-05": 80, "2026-12-12": 81]
        let all = WeightHistory(weights: measurements, through: "2026-12-12", range: .all)
        XCTAssertLessThan(all.days.count, 25)
        XCTAssertGreaterThan(all.elapsedDays, 14_000)
        XCTAssertEqual(all.reading(at: 0)?.weight, 75)
        XCTAssertEqual(all.reading(at: all.elapsedDays - 31)?.day, "2026-11-11")
        XCTAssertNil(all.reading(at: all.elapsedDays - 31)?.average)
        XCTAssertEqual(all.weeklyDifference, 1)
        XCTAssertEqual(all.trend?.change, 6)
        XCTAssertNil(all.reading(at: all.elapsedDays + 1))
    }

    func testPeriodSelectionKeepsTodayAndComparesOnlyMeasuredWeights() {
        let weights = ["2025-12-12": 85.0, "2025-12-13": 84, "2026-09-14": 82,
                       "2026-11-14": 81, "2026-12-04": 80, "2026-12-06": 79, "2026-12-12": 78]
        let periods: [(WeightHistory.Range, String, Double)] = [
            (.week, "2026-12-05", -1), (.month, "2026-11-14", -3),
            (.quarter, "2026-09-13", -4), (.year, "2025-12-12", -7)
        ]
        for (range, start, delta) in periods {
            let history = WeightHistory(weights: weights, through: "2026-12-12", range: range)
            XCTAssertEqual(history.days.first?.day, start)
            XCTAssertEqual(history.latest?.day, "2026-12-12")
            XCTAssertEqual(history.days.last?.average, 78.5)
            XCTAssertEqual(history.measuredChange?.from, weights.keys.filter { $0 >= start }.min())
            XCTAssertEqual(history.measuredChange?.kg, delta)
        }
    }

    func testSparseHistoryDoesNotUseAnAverageOrInvalidReadingForTheChange() {
        var measurements = ["2026-12-04": 70.0, "2026-12-07": 80, "2026-12-12": 900]
        let single = WeightHistory(weights: measurements, through: "2026-12-12", range: .week)
        XCTAssertNil(single.measuredChange)
        XCTAssertEqual(single.latest?.day, "2026-12-07")
        XCTAssertEqual(single.days.first?.average, 70)
        measurements["2026-12-10"] = 81.5
        let sparse = WeightHistory(weights: measurements, through: "2026-12-12", range: .week)
        XCTAssertEqual(sparse.measuredChange?.from, "2026-12-07")
        XCTAssertEqual(sparse.measuredChange?.kg, 1.5)
        XCTAssertEqual(sparse.latest?.day, "2026-12-10")
    }

    func testWeeklyReviewUsesSevenFinishedDaysAndKeepsFastingDistinctFromMissing() {
        let week = NutritionWeek(ending: Day.date("2026-04-02"), today: Day.date("2026-04-03")) { date in
            switch Day.key(date) {
            case "2026-03-27": DayNutrition(date: date, foods: [Food(kcal: 300, multiplier: 0.5)])
            case "2026-03-28": DayNutrition(date: date, foods: [Food(kcal: 400)], status: .incomplete)
            case "2026-03-29": DayNutrition(date: date, foods: [], status: .fasting)
            case "2026-03-30": DayNutrition(date: date, foods: [Food(kcal: 300), Food(name: "Unknown")])
            case "2026-04-02": DayNutrition(date: date, foods: [Food(kcal: 200)])
            default: DayNutrition(date: date, foods: [])
            }
        }
        XCTAssertEqual(week.days.map(\.id), [
            "2026-03-27", "2026-03-28", "2026-03-29", "2026-03-30", "2026-03-31", "2026-04-01", "2026-04-02"
        ])
        XCTAssertEqual(week.reviewCalories, [150, nil, 0, nil, nil, nil, 200])
    }

    func testLongerChartKeepsTheSameRecentAverageAndWeekComparison() {
        let measurements = ["2026-10-02": 82.0, "2026-11-22": 80.0, "2026-11-30": 79.5]
        let short = WeightHistory(weights: measurements, through: "2026-12-02")
        let long = WeightHistory(weights: measurements, through: "2026-12-02", range: .quarter)
        XCTAssertEqual(long.days.count, 91)
        XCTAssertEqual(long.days.last?.average, short.days.last?.average)
        XCTAssertEqual(short.weeklyDifference, -0.5)
        XCTAssertEqual(long.weeklyDifference, -0.5)
        XCTAssertNil(WeightHistory(weights: ["2026-12-02": 80], through: "2026-12-02").weeklyDifference)
        XCTAssertNil(WeightHistory(weights: ["2026-11-22": 80], through: "2026-12-02").weeklyDifference)
    }
    func testAverageFollowsChangesInTheMeasurements() {
        let history = WeightHistory(weights: [
            "2026-03-23": 80, "2026-03-24": 90, "2026-03-25": 76, "2026-03-26": 98
        ], through: "2026-03-26")

        XCTAssertEqual(history.days.suffix(4).map(\.weight), [80, 90, 76, 98])
        XCTAssertEqual(history.days.suffix(4).map(\.average), [80, 85, 82, 86])
    }

    func testAverageUsesSevenCalendarDaysAndIgnoresUnmeasuredDays() {
        let history = WeightHistory(weights: [
            "2026-01-01": 100, "2026-01-03": 80, "2026-01-07": 84, "2026-01-08": 88
        ], through: "2026-01-08")

        XCTAssertEqual(history.days.suffix(3).map(\.weight), [nil, 84, 88])
        XCTAssertEqual(history.days.suffix(3).map(\.average), [90, 88, 84])
        XCTAssertEqual(history.days.suffix(8).map(\.measurementCount), [1, 1, 2, 2, 2, 2, 3, 3])
    }

    func testOnlySegmentsTouchingUnmeasuredDaysAreDashed() {
        let history = WeightHistory(weights: [
            "2026-03-09": 80, "2026-03-10": 81, "2026-03-12": 84, "2026-03-13": 82
        ], through: "2026-03-13")

        XCTAssertEqual(history.segments.map(\.start.day), [
            "2026-03-09", "2026-03-10", "2026-03-11", "2026-03-12"
        ])
        XCTAssertEqual(history.segments.map(\.end.day), [
            "2026-03-10", "2026-03-11", "2026-03-12", "2026-03-13"
        ])
        XCTAssertEqual(history.segments.map(\.isDashed), [false, true, true, false])
        XCTAssertEqual(Set(history.segments.map(\.id)).count, history.segments.count)
    }

    func testExpiredAverageLeavesAGapBeforeMeasurementsResume() {
        let history = WeightHistory(weights: ["2026-01-01": 78, "2026-01-10": 86], through: "2026-01-12")

        XCTAssertEqual(history.days.suffix(6).map(\.average), [78, nil, nil, 86, 86, 86])
        XCTAssertEqual(history.segments.map(\.start.day), [
            "2026-01-01", "2026-01-02", "2026-01-03", "2026-01-04",
            "2026-01-05", "2026-01-06", "2026-01-10", "2026-01-11"
        ])
        XCTAssertEqual(history.segments.map(\.end.day), [
            "2026-01-02", "2026-01-03", "2026-01-04", "2026-01-05",
            "2026-01-06", "2026-01-07", "2026-01-11", "2026-01-12"
        ])
    }

    func testFutureAndInvalidMeasurementsAreExcluded() {
        let history = WeightHistory(weights: [
            "2026-01-05": 34.99, "2026-01-06": 350.01, "2026-01-07": .nan, "2026-01-08": .infinity,
            "2026-01-10": 35, "2026-01-11": 350, "2026-01-12": 200
        ], through: "2026-01-11")

        XCTAssertEqual(history.days.last?.day, "2026-01-11")
        XCTAssertEqual(history.days.suffix(7).map(\.weight), [nil, nil, nil, nil, nil, 35, 350])
        XCTAssertEqual(history.days.last?.average, 192.5)
    }

    func testFirstVisibleAverageUsesEarlierMeasurementsWithinTheWindow() {
        let history = WeightHistory(weights: [
            "2026-02-24": 140, "2026-02-25": 90, "2026-03-03": 78
        ], through: "2026-03-31")

        XCTAssertEqual(history.days.count, 29)
        XCTAssertEqual(history.days.first?.day, "2026-03-03")
        XCTAssertEqual(history.days.prefix(2).map(\.average), [84, 78])
    }

    func testCalendarDatesStayConsecutiveAcrossSpringClockChangeAndMonthEnd() {
        let history = WeightHistory(weights: [
            "2026-03-27": 70, "2026-03-29": 84, "2026-04-02": 80
        ], through: "2026-04-02")

        XCTAssertEqual(history.days.suffix(7).map(\.day), [
            "2026-03-27", "2026-03-28", "2026-03-29", "2026-03-30",
            "2026-03-31", "2026-04-01", "2026-04-02"
        ])
        XCTAssertEqual(history.days.last?.average, 78)
    }
}

final class WeightEquationTests: XCTestCase {
    func testLossAndGainSolveForWeeksOrPaceWithoutRounding() {
        XCTAssertEqual(WeightEquation.weeks(start: 77, goal: 72, pace: 0.2, direction: .lose), 25)
        XCTAssertEqual(WeightEquation.pace(start: 77, goal: 72, weeks: 25, direction: .lose), 0.2)
        XCTAssertEqual(WeightEquation.weeks(start: 72, goal: 77, pace: 0.3, direction: .gain), 5.0 / 0.3)
        XCTAssertEqual(WeightEquation.pace(start: 72, goal: 77, weeks: 17, direction: .gain), 5.0 / 17)
    }

    func testWeekBoundsIncludeBothPaceLimitsEvenWithDecimalWeights() {
        XCTAssertEqual(WeightEquation.weekBounds(start: 77, goal: 72, direction: .lose), 12.5...50)
        XCTAssertEqual(WeightEquation.pace(start: 77, goal: 77.2, weeks: 0.5, direction: .gain), 0.4)
        XCTAssertEqual(WeightEquation.pace(start: 77.1, goal: 77, weeks: 1, direction: .lose), 0.1)
    }

    func testInvalidWeightsOrDirectionsHaveNoSolution() {
        let cases: [(Double?, Double?, CoachGoal)] = [
            (nil, 72, .lose), (77, nil, .gain), (.nan, 72, .lose), (77, .infinity, .gain),
            (351, 72, .lose), (77, 34, .lose), (77, 77, .gain), (77, 72, .maintain),
            (77, 72, .gain), (72, 77, .lose)
        ]
        for (start, goal, direction) in cases {
            XCTAssertNil(WeightEquation.weeks(start: start, goal: goal, pace: 0.2, direction: direction))
            XCTAssertNil(WeightEquation.pace(start: start, goal: goal, weeks: 25, direction: direction))
            XCTAssertNil(WeightEquation.weekBounds(start: start, goal: goal, direction: direction))
        }
    }

    func testRejectsInvalidPaceAndUnattainableDurations() {
        for pace in [0, 0.09, 0.401, .nan, .infinity] {
            XCTAssertNil(WeightEquation.weeks(start: 77, goal: 72, pace: pace, direction: .lose))
        }
        for weeks in [-1, 0, 12.49, 50.01, .nan, .infinity] {
            XCTAssertNil(WeightEquation.pace(start: 77, goal: 72, weeks: weeks, direction: .lose))
        }
    }
}

final class ForecastSeriesTests: XCTestCase {
    private func series(goal: Double = 72, maintenance: Double = 2228.4, calories: Int = 2100,
                        pace: Double = 0.2, direction: CoachGoal = .lose, planned: Bool = true) throws -> ForecastSeries? {
        let forecast = try XCTUnwrap(WeightForecast(weight: 77, maintenance: maintenance, calories: calories,
                                                    goal: goal, direction: direction))
        let plan = GoalTimeline(weight: 77, goal: goal, direction: direction, pace: pace)
        return ForecastSeries(forecast: forecast, plan: plan, maintenance: maintenance, calories: calories,
                              pace: pace, direction: direction, planned: planned)
    }

    func testFixedSeriesKeepsSelectedIntakeAndExistingCurve() throws {
        let fixed = try XCTUnwrap(series(calories: 2010, planned: false))
        let forecast = try XCTUnwrap(WeightForecast(weight: 77, maintenance: 2228.4, calories: 2010,
                                                    goal: 72, direction: .lose))
        XCTAssertEqual(fixed.horizon, 290)
        for day in [0, 7, 84, 290] {
            XCTAssertEqual(fixed.kg(at: day), forecast.kg(at: day))
            XCTAssertEqual(fixed.kcal(at: day), 2010)
        }
        XCTAssertEqual(fixed.kg(at: .max), fixed.kg(at: 290))
        XCTAssertEqual(fixed.kg(at: .min), 77)
    }

    func testPlannedLossUsesWeeklyReviewsAndStopsAtGoal() throws {
        let plan = try XCTUnwrap(series())
        XCTAssertEqual(plan.horizon, 175)
        XCTAssertEqual(plan.kg(at: 70), 75)
        XCTAssertEqual(plan.kg(at: 175), 72)
        XCTAssertEqual(plan.kg(at: .max), 72)
        XCTAssertEqual(plan.kcal(at: .min), 2010)
        XCTAssertEqual(plan.kcal(at: 6), 2010)
        XCTAssertEqual(plan.kcal(at: 7), 2000)
        XCTAssertEqual(plan.kcal(at: 175), 1900)
        XCTAssertEqual(plan.kcal(at: .max), 1900)
    }

    func testPlannedGainStopsPartwayThroughLastWeek() throws {
        let plan = try XCTUnwrap(series(goal: 77.25, maintenance: 2232, direction: .gain))
        XCTAssertEqual(plan.horizon, 9)
        XCTAssertEqual(plan.kg(at: 7), 77.2, accuracy: 1e-10)
        XCTAssertEqual(plan.kg(at: 9), 77.25)
        XCTAssertEqual(plan.kcal(at: 6), 2450)
        XCTAssertEqual(plan.kcal(at: 7), 2460)
        XCTAssertEqual(plan.kcal(at: 9), 2460)
    }

    func testPlannedSeriesRejectsMissingPlanOrUnsafeLaterReviews() throws {
        XCTAssertNil(try series(direction: .maintain))
        XCTAssertNil(try series(pace: 0.4))
        XCTAssertNil(try series(maintenance: 2250, pace: 0.3))
        XCTAssertNil(try series(maintenance: 1800, calories: 1800))
        XCTAssertNil(try series(goal: 82, maintenance: 4700, calories: 4700, direction: .gain))
        XCTAssertNotNil(try series(pace: 0.4, planned: false))
    }
}

final class WeightForecastTests: XCTestCase {
    func testWeeklyPlanIsNotPromisedForCaloriesMovingAwayFromTheGoal() throws {
        let scenarios = try XCTUnwrap(ForecastScenarios(weight: 80, maintenance: 2500, calories: 2700,
                                                        goal: 75, direction: .lose, pace: 0.2))
        XCTAssertNil(scenarios.weekly)
        XCTAssertEqual(scenarios.forecast.outcome, .away)
        XCTAssertNotNil(scenarios.unavailablePlanMessage)
    }

    func testSavedWeeklyPlanAndFixedIntakeShowTheirOwnDates() throws {
        let scenarios = try XCTUnwrap(ForecastScenarios(weight: 80, maintenance: 2500, calories: 2280,
                                                        goal: 75, direction: .lose, pace: 0.2))
        XCTAssertEqual(scenarios.weekly?.horizon, 175)
        XCTAssertEqual(scenarios.forecast.outcome, .crossing(287))
        XCTAssertNil(scenarios.unavailablePlanMessage)
    }

    func testComparisonDoesNotChangeTheWeeklyGoalDate() throws {
        let scenarios = try XCTUnwrap(ForecastScenarios(weight: 77, maintenance: 2228.4, calories: 2010,
                                                        goal: 72, direction: .lose, pace: 0.2))
        XCTAssertEqual(scenarios.weekly?.horizon, 175)
        XCTAssertEqual(scenarios.forecast.outcome, .crossing(290))
        XCTAssertEqual(scenarios.display(showComparison: false).horizon, 175)
        XCTAssertEqual(scenarios.display(showComparison: true).horizon, 290)
        let limited = try XCTUnwrap(ForecastScenarios(weight: 77, maintenance: 2000, calories: 1700,
                                                     goal: 72, direction: .lose, pace: 0.4))
        XCTAssertTrue(limited.planLimited)
        XCTAssertNil(limited.weekly)
        XCTAssertEqual(limited.display(showComparison: false).horizon, limited.forecast.horizon)
    }

    private func forecast(_ calories: Int, goal: Double? = 75, direction: CoachGoal = .lose) throws -> WeightForecast {
        try XCTUnwrap(WeightForecast(weight: 80, maintenance: 3000, calories: calories, goal: goal, direction: direction))
    }

    func testPlanPaceAndFixedIntakeAreDifferentTimelines() throws {
        let plan = try XCTUnwrap(GoalTimeline(weight: 77, goal: 72, direction: .lose, pace: 0.2))
        XCTAssertEqual(plan.days, 175)
        XCTAssertEqual(Day.key(Day.calendar.date(byAdding: .day, value: plan.days, to: Day.date("2026-12-03"))!), "2027-05-27")
        let fixed = try XCTUnwrap(WeightForecast(weight: 77, maintenance: 2228.4, calories: 2010, goal: 72, direction: .lose))
        XCTAssertEqual(fixed.outcome, .crossing(290))
        XCTAssertEqual(GoalTimeline(weight: 72, goal: 77, direction: .gain, pace: 0.2)?.days, 175)
        XCTAssertEqual(GoalTimeline(weight: 77.2, goal: 77, direction: .lose, pace: 0.2)?.days, 7)
        XCTAssertEqual(GoalTimeline(weight: 77, goal: 76.75, direction: .lose, pace: 0.2)?.days, 9)
        XCTAssertNil(GoalTimeline(weight: 77, goal: 77, direction: .lose, pace: 0.2))
        XCTAssertNil(GoalTimeline(weight: 77, goal: 72, direction: .gain, pace: 0.2))
        XCTAssertNil(GoalTimeline(weight: 77, goal: 72, direction: .maintain, pace: 0.2))
        XCTAssertNil(GoalTimeline(weight: nil, goal: 72, direction: .lose, pace: 0.2))
        XCTAssertNil(GoalTimeline(weight: 77, goal: 72, direction: .lose, pace: 0))
    }

    func testLossSlowsAndDateUsesFirstWholeDayAcrossGoal() throws {
        let loss = try forecast(2560)
        XCTAssertEqual(loss.kg(at: 0), 80)
        XCTAssertEqual(loss.kg(at: 84), 76.3243, accuracy: 0.0001)
        XCTAssertEqual(loss.outcome, .crossing(119))
        XCTAssertGreaterThan(loss.kg(at: 118), 75)
        XCTAssertLessThanOrEqual(loss.kg(at: 119), 75)
        XCTAssertGreaterThanOrEqual(loss.horizon, 119)
    }

    func testSurplusMirrorsLossAndNearbyGoalKeepsContext() throws {
        let gain = try forecast(3440, goal: 85, direction: .gain)
        XCTAssertEqual(gain.outcome, .crossing(119))
        XCTAssertEqual(gain.kg(at: 84), 83.6757, accuracy: 0.0001)
        let nearby = try forecast(3440, goal: 80.1, direction: .gain)
        XCTAssertEqual(nearby.outcome, .crossing(3))
        XCTAssertEqual(nearby.horizon, 84)
    }

    func testNoFalseDatesForFlatWrongDirectionOrCompletedGoals() throws {
        XCTAssertEqual(try forecast(3000).outcome, .steady)
        XCTAssertEqual(try forecast(3200).outcome, .away)
        XCTAssertEqual(try forecast(2700, goal: 81).outcome, .reached)
        XCTAssertEqual(try forecast(3100, goal: 80, direction: .gain).outcome, .reached)
        XCTAssertEqual(try forecast(2700, goal: nil).outcome, .open)
        XCTAssertNil(try forecast(3000, direction: .maintain).goal)
        XCTAssertEqual(try forecast(3000, direction: .maintain).kg(at: 84), 80)
    }

    func testPlateauDiffersFromAReachableGoalBeyondTwoYears() throws {
        XCTAssertEqual(try forecast(2890).outcome, .plateau)
        XCTAssertEqual(try forecast(2900).outcome, .plateau)
        let slow = try forecast(2870)
        XCTAssertEqual(slow.outcome, .later)
        XCTAssertEqual(slow.horizon, 730)
    }

    func testMaximumCaloriesKeepAOneWeekScenarioEvenWhenTheGoalIsNearby() throws {
        let gain = try XCTUnwrap(WeightForecast(weight: 77, maintenance: 2250, calories: 5000,
                                               goal: 78, direction: .gain))
        XCTAssertEqual(gain.horizon, 7)
        XCTAssertEqual(gain.kg(at: 0), 77)
        XCTAssertGreaterThan(gain.kg(at: 7), 78)
        XCTAssertEqual(gain.outcome, .shortTerm)
        let maintenance = try XCTUnwrap(WeightForecast(weight: 77, maintenance: 2250, calories: 5000,
                                                      goal: nil, direction: .maintain))
        XCTAssertEqual(maintenance.outcome, .shortTerm)
    }

    func testLargeDeficitShowsAShortScenarioAndNormalRateKeepsItsForecast() throws {
        let loss = try forecast(1500, goal: 79.5)
        XCTAssertEqual(loss.outcome, .shortTerm)
        XCTAssertEqual(loss.horizon, 7)
        XCTAssertLessThan(loss.kg(at: 7), 79.5)
        XCTAssertEqual(try forecast(1960, goal: nil).horizon, 84)
        XCTAssertEqual(try forecast(1959, goal: nil).horizon, 7)
    }

    func testMissingInvalidOrImplausibleInputsDoNotProduceProjections() {
        for weight in [nil, .nan, 351, 35] as [Double?] {
            XCTAssertNil(WeightForecast(weight: weight, maintenance: 3000, calories: 2700, goal: 70, direction: .lose))
        }
        for maintenance in [nil, .infinity, 100, 5001] as [Double?] {
            XCTAssertNil(WeightForecast(weight: 80, maintenance: maintenance, calories: 2000, goal: 70, direction: .lose))
        }
        for calories in [nil, 1499, 5001] as [Int?] {
            XCTAssertNil(WeightForecast(weight: 80, maintenance: 3000, calories: calories, goal: 70, direction: .lose))
        }
        XCTAssertNil(WeightForecast(weight: 77, maintenance: 2250, calories: 5000, goal: .nan, direction: .gain))
        XCTAssertNil(WeightForecast(weight: 80, maintenance: 3000, calories: 2700, goal: .nan, direction: .lose))
    }
}

final class ForecastDragTests: XCTestCase {
    func testReversingNearOriginKeepsTrackingDespiteVerticalDrift() {
        var drag = ForecastDrag()
        func move(_ dx: CGFloat, _ dy: CGFloat) -> Int? {
            drag.update(translation: CGSize(width: dx, height: dy), x: 56 + dx, width: 112, horizon: 100)
            return drag.day
        }
        XCTAssertEqual(move(30, 3), 80)
        XCTAssertEqual(move(3, 12), 53)
        XCTAssertEqual(move(0, 10), 50)
        XCTAssertEqual(move(-40, 11), 10)
        XCTAssertEqual(move(-80, 9), 0)
        XCTAssertEqual(move(90, 8), 100)
    }

    func testVerticalScrollCannotTurnIntoScrubUntilNextTouch() {
        var drag = ForecastDrag()
        drag.update(translation: CGSize(width: 2, height: 12), x: 58, width: 112, horizon: 100)
        drag.update(translation: CGSize(width: 40, height: 20), x: 96, width: 112, horizon: 100)
        XCTAssertNil(drag.day)
        drag = ForecastDrag()
        drag.update(translation: CGSize(width: 40, height: 20), x: 96, width: 112, horizon: 100)
        XCTAssertEqual(drag.day, 90)
    }
}

final class IntakePaceTests: XCTestCase {
    func testCalorieChangeSolvesRateAndDurationInBothDirections() throws {
        let loss = try XCTUnwrap(IntakePace(maintenance: 2500, calories: 2280))
        XCTAssertEqual(loss.direction, .lose)
        XCTAssertEqual(loss.planRate(for: .lose), 0.2)
        XCTAssertEqual(loss.weeks(start: 77, goal: 72), 25)
        XCTAssertNil(loss.planRate(for: .gain))
        XCTAssertNil(loss.weeks(start: 72, goal: 77))
        let gain = try XCTUnwrap(IntakePace(maintenance: 2500, calories: 2775))
        XCTAssertEqual(gain.direction, .gain)
        XCTAssertEqual(gain.planRate(for: .gain), 0.25)
        XCTAssertEqual(gain.weeks(start: 72, goal: 77), 20)
        XCTAssertNil(gain.weeks(start: 77, goal: 72))
    }

    func testFractionalMaintenanceAndRounding() throws {
        let steady = try XCTUnwrap(IntakePace(maintenance: 2228.4, calories: 2228))
        XCTAssertEqual(steady.direction, .maintain)
        XCTAssertEqual(steady.rate, 0)
        XCTAssertNil(steady.weeks(start: 77, goal: 72))
        XCTAssertNil(steady.planRate(for: .maintain))
        let change = try XCTUnwrap(IntakePace(maintenance: 2228.4, calories: 2010))
        XCTAssertEqual(change.rate, 218.4 * 7 / 7700, accuracy: 1e-12)
        XCTAssertEqual(IntakePace.calories(maintenance: 2228.4, rate: change.rate, direction: .lose), 2010)
        XCTAssertEqual(IntakePace.calories(maintenance: 2500, rate: 0.25, direction: .gain), 2780)
        XCTAssertEqual(IntakePace.calories(maintenance: 2228.4, rate: 0, direction: .maintain), 2230)
    }

    func testManualPaceCanBeDisplayedWithoutBecomingAPlan() throws {
        let slow = try XCTUnwrap(IntakePace(maintenance: 2500, calories: 2445))
        XCTAssertEqual(slow.weeks(start: 77, goal: 72), 100)
        XCTAssertNil(slow.planRate(for: .lose))
        let fast = try XCTUnwrap(IntakePace(maintenance: 2500, calories: 3050))
        XCTAssertEqual(fast.weeks(start: 50, goal: 55), 10)
        XCTAssertNil(fast.weeks(start: 49, goal: 55))
        XCTAssertNil(fast.planRate(for: .gain))
        let capped = try XCTUnwrap(IntakePace(maintenance: 2000, calories: 1670))
        XCTAssertNil(capped.planRate(for: .lose))
        XCTAssertEqual(IntakePace.calories(maintenance: 2000, rate: 0.3, direction: .lose), 1700)
    }

    func testInvalidEnergyWeightAndRateInputs() throws {
        for maintenance in [1499, 5001, Double.infinity, Double.nan] {
            XCTAssertNil(IntakePace(maintenance: maintenance, calories: 2000))
            XCTAssertNil(IntakePace.calories(maintenance: maintenance, rate: 0.2, direction: .lose))
        }
        XCTAssertNil(IntakePace(maintenance: 2500, calories: 5001))
        XCTAssertNil(IntakePace(maintenance: 2500, calories: 1499))
        let change = try XCTUnwrap(IntakePace(maintenance: 2500, calories: 2280))
        XCTAssertNil(change.weeks(start: nil, goal: 72))
        XCTAssertNil(change.weeks(start: 77, goal: 77))
        XCTAssertNil(change.weeks(start: 77, goal: .nan))
        XCTAssertNil(change.weeks(start: .infinity, goal: 72))
        XCTAssertNil(IntakePace.calories(maintenance: 1500, rate: 0.1, direction: .lose))
        XCTAssertNil(IntakePace.calories(maintenance: 2500, rate: .nan, direction: .gain))
        XCTAssertNil(IntakePace.calories(maintenance: 2500, rate: 0.5, direction: .gain))
    }
}
