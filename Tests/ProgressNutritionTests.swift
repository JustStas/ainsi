import XCTest
@testable import Ainsi

final class ProgressNutritionTests: XCTestCase {
    private let today = "2026-04-03"

    private func key(_ day: Int) -> String {
        Day.key(Day.calendar.date(byAdding: .day, value: day, to: Day.date(today))!)
    }

    private func reports(_ rows: [String: DayNutrition], weights: [String: Double] = [:],
                         snapshots: [TargetSnapshot] = []) -> [WeightHistory.Range: ProgressNutrition] {
        ProgressNutrition.reports(.init(today: today, weights: weights, snapshots: snapshots,
                                        days: Set(rows.keys)) { date in
            rows[Day.key(date)] ?? DayNutrition(date: date, foods: [])
        })
    }

    func testCompleteDaysOnlyWithIndependentMacroCoverage() throws {
        func row(_ offset: Int, _ foods: [Food], _ status: DayLogStatus? = nil) -> DayNutrition {
            DayNutrition(date: Day.date(key(offset)), foods: foods, status: status)
        }
        let rows = [
            key(-7): row(-7, [Food(kcal: 301, protein: 30, fat: 20, multiplier: 0.5)]),
            key(-6): row(-6, [Food(kcal: 400)], .incomplete),
            key(-5): row(-5, [], .fasting),
            key(-4): row(-4, [Food(kcal: 90), Food(name: "Unknown")]),
            key(-3): row(-3, [Food(kcal: 200, protein: 15, carbs: 30), Food(kcal: 50, carbs: 10)]),
            key(-2): row(-2, [Food(kcal: 21_000)]),
            key(0): row(0, [Food(kcal: 9_000)]),
            key(1): row(1, [Food(kcal: 9_000)])
        ]
        let week = try XCTUnwrap(reports(rows)[.week])
        XCTAssertEqual(week.days, 7)
        XCTAssertEqual(week.logged, 3)
        XCTAssertEqual(week.bins.map(\.intake), [150.5, nil, 0, nil, 250, nil, nil])
        XCTAssertEqual(week.intake, 133.5)
        XCTAssertEqual(week.proteinDays, 2)
        XCTAssertEqual(week.protein, 7.5)
        XCTAssertEqual(week.fatDays, 2)
        XCTAssertEqual(week.fat, 5)
        XCTAssertEqual(week.carbsDays, 2)
        XCTAssertEqual(week.carbs, 20)
        XCTAssertNil(week.burn)
        XCTAssertNil(week.balance)
        XCTAssertNil(week.pairedIntake)
    }

    func testDatedTargetsAreWeightedByDaysAndNeverAppliedBackwards() throws {
        let snapshots = [
            TargetSnapshot(effectiveDay: key(-6), targets: DailyTargets(calories: 2_000)),
            TargetSnapshot(effectiveDay: key(-2), targets: DailyTargets(calories: 2_500)),
            TargetSnapshot(effectiveDay: key(-1), targets: DailyTargets()),
            TargetSnapshot(effectiveDay: key(0), targets: DailyTargets(calories: 3_000))
        ]
        let periods = reports([:], snapshots: snapshots)
        let week = try XCTUnwrap(periods[.week])
        XCTAssertEqual(week.bins.map(\.target), [nil, 2_000, 2_000, 2_000, 2_000, 2_500, nil])
        XCTAssertEqual(week.target, 2_100)
        XCTAssertNil(week.intake)
        XCTAssertNil(week.burn)
        XCTAssertEqual(periods[.all]?.days, 0)
        XCTAssertEqual(periods[.all]?.bins.count, 0)
    }

    func testLongPeriodsKeepCalendarBoundsAndDailyRatherThanBinMeans() throws {
        var rows = [String: DayNutrition]()
        for offset in [-821, -365, -90, -2, -1] {
            rows[key(offset)] = DayNutrition(date: Day.date(key(offset)), foods: [Food(kcal: offset == -90 ? 1_000 : 2_000)])
        }
        let periods = reports(rows)
        for range in WeightHistory.Range.allCases {
            let report = try XCTUnwrap(periods[range])
            let days = range == .all ? 821 : range.rawValue
            XCTAssertEqual(report.days, days)
            XCTAssertEqual(report.bins.first?.start, key(-days))
            XCTAssertEqual(report.bins.last?.end, key(-1))
            XCTAssertLessThanOrEqual(report.bins.count, 28)
            XCTAssertEqual(report.bins.map(\.logged).reduce(0, +), report.logged)
            for (a, b) in zip(report.bins, report.bins.dropFirst()) {
                XCTAssertEqual(Day.calendar.date(byAdding: .day, value: 1, to: Day.date(a.end)), Day.date(b.start))
            }
        }
        XCTAssertEqual(periods[.quarter]?.intake, 5_000.0 / 3.0)
        XCTAssertEqual(periods[.year]?.intake, 1_750)
        XCTAssertEqual(periods[.all]?.intake, 1_800)
    }

    func testTodaysWeighInCannotBackfillYesterdaysBurn() throws {
        var weights = [String: Double](), rows = [String: DayNutrition]()
        for offset in -14...0 {
            let day = key(offset)
            weights[day] = 80
            rows[day] = DayNutrition(date: Day.date(day), foods: [Food(kcal: 2_000)])
        }
        let week = try XCTUnwrap(reports(rows, weights: weights)[.week])
        XCTAssertEqual(week.logged, 7)
        XCTAssertEqual(week.paired, 0)
        XCTAssertNil(week.burn)
        XCTAssertNil(week.balance)

        let first = key(-15)
        weights[first] = 80
        rows[first] = DayNutrition(date: Day.date(first), foods: [Food(kcal: 2_000)])
        let revised = try XCTUnwrap(reports(rows, weights: weights)[.week])
        XCTAssertEqual(revised.paired, 1)
        XCTAssertEqual(revised.bins.compactMap(\.burn), [2_000])
        XCTAssertEqual(revised.balance, 0)
    }

    func testExpenditureMatchesCoachAsOfEachDayWithGapsAndSmoothing() throws {
        var weights = [String: Double](), meals = [String: Double](), rows = [String: DayNutrition]()
        for offset in -80...0 {
            let day = key(offset)
            if !(-17 ... -9).contains(offset) && !offset.isMultiple(of: 4) {
                weights[day] = 80 - Double(offset) * 0.02
            }
            guard offset != -19 else { continue }
            let kcal = Double(2_300 + offset * 4)
            meals[day] = kcal
            rows[day] = DayNutrition(date: Day.date(day), foods: [Food(kcal: kcal)])
        }
        let periods = reports(rows, weights: weights)
        let month = try XCTUnwrap(periods[.month])
        var paired = [Double](), estimates = [Double]()
        for bin in month.bins {
            let result = Coach.result(weights: weights, calories: meals, settings: CoachSettings(), today: bin.end)
            XCTAssertEqual(bin.burn, result.supportedExpenditure, bin.end)
            if let burn = result.supportedExpenditure, let intake = meals[bin.end] {
                paired.append(intake)
                estimates.append(burn)
            }
        }
        XCTAssertGreaterThan(month.paired, 0)
        XCTAssertLessThan(month.paired, month.logged)
        XCTAssertEqual(month.paired, paired.count)
        XCTAssertEqual(month.pairedIntake, paired.reduce(0, +) / Double(paired.count))
        XCTAssertEqual(month.burn, estimates.reduce(0, +) / Double(estimates.count))
        XCTAssertEqual(try XCTUnwrap(month.balance), try XCTUnwrap(month.pairedIntake) - XCTUnwrap(month.burn))
        XCTAssertNotEqual(month.pairedIntake, month.intake)
        let quarter = try XCTUnwrap(periods[.quarter])
        let bin = try XCTUnwrap(quarter.bins.first { $0.paired > 0 && $0.logged > $0.paired })
        XCTAssertEqual(try XCTUnwrap(bin.balance), try XCTUnwrap(bin.pairedIntake) - XCTUnwrap(bin.burn))
        XCTAssertNotEqual(bin.pairedIntake, bin.intake)
    }

    @MainActor func testProgressUsesSavedWeeklyForecastWithoutInventingAPlanDate() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        func report() -> ProgressReport {
            ProgressReport(input: diary.progressInput(through: today), proposal: diary.weeklyProposal(today: today),
                           settings: diary.settings)
        }
        let goal = CoachSettings(goal: .lose, rate: 0.2, baseline: 2_500, goalWeight: 75)
        diary.setWeight(80, day: today)
        XCTAssertTrue(diary.setSettings(goal, today: today))
        let normal = report()
        XCTAssertEqual(normal.forecast?.horizon, 175)
        XCTAssertEqual(normal.goal.goalDay, key(175))
        XCTAssertEqual(normal.forecast?.kg(at: 175), 75)
        var fast = goal
        fast.rate = 0.4
        XCTAssertTrue(diary.setSettings(fast, today: today))
        let limited = report()
        XCTAssertNil(limited.forecast)
        XCTAssertNotNil(limited.goal.unavailablePlanMessage)
        diary.setWeight(74, day: today)
        XCTAssertTrue(report().goal.reached)
        XCTAssertNil(report().forecast)
    }

    @MainActor func testDiarySnapshotKeepsHealthFallbackAndIgnoresLaterLocalChanges() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        diary.setHealthSettings(HealthSettings(enabled: true))
        let day = key(-1)
        let sample = HealthSample(id: UUID(), metric: .energy, value: 800,
                                  date: Day.date(day), sourceID: "test", sourceName: "Test")
        diary.applyHealthSnapshot([sample], at: Day.date(today))
        let first = diary.progressInput(through: today)
        XCTAssertTrue(diary.save([Food(kcal: 200)], day: day))
        diary.setLogStatus(.fasting, day: key(-2))
        let second = diary.progressInput(through: today)
        XCTAssertEqual(ProgressNutrition.reports(first)[.week]?.intake, 800)
        XCTAssertEqual(ProgressNutrition.reports(second)[.week]?.intake, 100)
    }
}
