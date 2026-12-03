import XCTest
@testable import Ritm

final class EstimateDisplayTests: XCTestCase {
    func testEstimatesRemainVisibleAfterSavingWithoutMarkingPublishedCalories() {
        var food = Food(kcal: 673, fat: 18, sourceType: "label", estimatedFields: ["fat"])
        let mixed = DayNutrition(date: .now, foods: [food])
        XCTAssertTrue(mixed.hasEstimates)
        XCTAssertEqual(mixed.energyDescription, "673 kcal")
        food.estimatedFields = ["fat", "kcal"]
        let estimated = DayNutrition(date: .now, foods: [food])
        XCTAssertEqual(estimated.energyDescription, "≈673 kcal")
        let incomplete = DayNutrition(date: .now, foods: [food], status: .incomplete)
        XCTAssertTrue(incomplete.hasEstimates)
        XCTAssertEqual(incomplete.energyDescription, "≥ 673 kcal")
    }
}

final class OverviewTests: XCTestCase {
    func testMacroGramsKeepPartialAndUnknownStatesAndFibrePrecision() {
        XCTAssertEqual(NutrientAmount.partial(72.5).formatted(unit: "g"), "≥ 73 g")
        XCTAssertEqual(NutrientAmount.complete(72.5).formatted(unit: "g", showUnit: false), "73")
        XCTAssertEqual(NutrientAmount.unknown.formatted(unit: "g"), "—")
        XCTAssertEqual(NutritionBudget.over(0.7).caption(unit: "g", fractionDigits: 0), "1 g over")
        XCTAssertEqual(NutrientAmount.complete(5.4).formatted(unit: "g", fractionDigits: 1), "5.4 g")
    }

    func testEmptyTodayStartsAtZeroWithoutRecordingAFastingDay() {
        let empty = DayNutrition(date: .now, foods: [])
        for field: KeyPath<Food, Double?> in [\.kcal, \.protein, \.fat, \.carbs, \.fiber] {
            XCTAssertEqual(empty.overviewAmount(field, isToday: true), .complete(0))
            XCTAssertEqual(empty.overviewAmount(field, isToday: false), .unknown)
            XCTAssertEqual(empty.amount(field), .unknown)
        }
        let energy = empty.overviewAmount(\.kcal, isToday: true)
        XCTAssertEqual(NutritionBudget(intake: energy, target: 2200), .remaining(2200))
        XCTAssertEqual(NutritionBudget(intake: energy, target: nil), .unknown)
        XCTAssertFalse(empty.qualifiesForAverage)
    }

    func testOverviewPreservesMissingAndIncompleteDataToday() {
        let skipped = DayNutrition(date: .now, foods: [], status: .notLogged)
        XCTAssertEqual(skipped.overviewAmount(\.kcal, isToday: true), .unknown)
        let logged = DayNutrition(date: .now, foods: [Food(kcal: 100)])
        XCTAssertEqual(logged.overviewAmount(\.protein, isToday: true), .unknown)
        let incomplete = DayNutrition(date: .now, foods: [Food(kcal: 0)], status: .incomplete)
        XCTAssertEqual(incomplete.overviewAmount(\.kcal, isToday: true), .partial(0))
    }

    func testPreviewReplacesEditedFoodOrHealthTotalAndKeepsPartialDay() {
        let food = Food(kcal: 400)
        var half = food
        half.multiplier = 0.5
        let day = DayNutrition(date: .now, foods: [food, Food(kcal: 100)])
        XCTAssertEqual(day.afterSaving([half]).amount(\.kcal), .complete(300))
        let health = DayNutrition(date: .now, foods: [Food(kcal: 2200, sourceType: "apple_health")])
        XCTAssertEqual(health.afterSaving([half]).amount(\.kcal), .complete(200))
        let incomplete = DayNutrition(date: .now, foods: [food], status: .incomplete)
        XCTAssertEqual(incomplete.afterSaving([half]).amount(\.kcal), .partial(200))
        let fast = DayNutrition(date: .now, foods: [], status: .fasting)
        XCTAssertEqual(fast.afterSaving([half]).status, .recorded)
    }
    func testBudgetDistinguishesRemainingOverAndUnknownIntake() {
        XCTAssertEqual(NutritionBudget(intake: .complete(800), target: 2200), .remaining(1400))
        XCTAssertEqual(NutritionBudget(intake: .complete(2400), target: 2200), .over(200))
        XCTAssertEqual(NutritionBudget(intake: .complete(2200), target: 2200), .remaining(0))
        XCTAssertEqual(NutritionBudget(intake: .complete(0), target: 0), .remaining(0))
        XCTAssertEqual(NutritionBudget(intake: .complete(5), target: 0), .over(5))
        XCTAssertEqual(NutritionBudget(intake: .unknown, target: 2200), .unknown)
        XCTAssertEqual(NutritionBudget(intake: .partial(800), target: 2200), .unknown)
        XCTAssertEqual(NutritionBudget(intake: .partial(2400), target: 2200), .unknown)
        XCTAssertEqual(NutritionBudget(intake: .complete(800), target: nil), .unknown)
        XCTAssertEqual(NutritionBudget(intake: .complete(.infinity), target: 2200), .unknown)
        XCTAssertEqual(NutritionBudget(intake: .complete(800), target: .nan), .unknown)
    }

    func testWeekStartsOnMondayAndIncludesSevenDatesAcrossYearBoundary() {
        let week = DiaryWeek(containing: Day.date("2026-01-01"))
        XCTAssertEqual(week.days.map(Day.key), [
            "2025-12-29", "2025-12-30", "2025-12-31", "2026-01-01",
            "2026-01-02", "2026-01-03", "2026-01-04"
        ])
    }

    func testWeekNavigationKeepsTheWeekdayAndStopsAtToday() {
        let selected = Day.date("2026-11-27")
        let today = Day.date("2026-12-02")

        XCTAssertEqual(DiaryWeek.selection(from: selected, movingBy: -1, through: today).map(Day.key), "2026-11-20")
        XCTAssertEqual(DiaryWeek.selection(from: selected, movingBy: 1, through: today).map(Day.key), "2026-12-02")
        XCTAssertNil(DiaryWeek.selection(from: today, movingBy: 1, through: today))
    }

    func testDayNavigationCrossesTheYearBoundaryAndStopsAtToday() {
        let today = Day.date("2026-01-01")
        let previous = Day.date("2025-12-31")

        XCTAssertEqual(JournalDate.selection(from: today, movingBy: -1, through: today).map(Day.key), "2025-12-31")
        XCTAssertEqual(JournalDate.selection(from: previous, movingBy: 1, through: today).map(Day.key), "2026-01-01")
        XCTAssertNil(JournalDate.selection(from: today, movingBy: 1, through: today))
    }

    func testDailyNutritionDistinguishesUnknownFromKnownZeroAndPartialTotals() {
        let day = DayNutrition(date: Day.date("2026-11-30"), foods: [
            Food(kcal: 0, protein: 10, multiplier: 0.5),
            Food(kcal: 0, fat: 0)
        ])

        XCTAssertEqual(day.amount(\.kcal), .complete(0))
        XCTAssertEqual(day.amount(\.protein), .partial(5))
        XCTAssertEqual(day.amount(\.fat), .partial(0))
        XCTAssertEqual(day.amount(\.carbs), .unknown)
        XCTAssertEqual(DayNutrition(date: day.date, foods: []).amount(\.kcal), .unknown)
    }

    func testWeeklyNutritionSkipsMissingDaysAndReportsPerNutrientCoverage() {
        let foods = [
            "2026-11-30": [Food(kcal: 250, protein: 30)],
            "2026-12-01": [Food(kcal: 100, fat: 10), Food(kcal: 50)],
            "2026-12-02": [Food(protein: 10)],
            "2026-12-06": [Food(kcal: 200)],
            "2026-11-29": [Food(kcal: 999, protein: 999)]
        ]
        let week = NutritionWeek(containing: Day.date("2026-12-02"), through: Day.date("2026-12-02")) {
            foods[$0] ?? []
        }

        XCTAssertEqual(week.recordedDays, 3)
        XCTAssertEqual(week.days.count, 7)
        XCTAssertEqual(week.amount(\.kcal).total, .partial(400))
        XCTAssertEqual(week.amount(\.kcal).average, .complete(200))
        XCTAssertEqual(week.amount(\.kcal).coveredDays, 2)
        XCTAssertEqual(week.amount(\.protein).total, .partial(40))
        XCTAssertEqual(week.amount(\.protein).average, .complete(20))
        XCTAssertEqual(week.amount(\.fat).average, .partial(10))
        XCTAssertEqual(week.amount(\.fiber).average, .unknown)
    }

    func testFastingSuppliesKnownZeroForEachNutrient() {
        let date = Day.date("2026-11-30")
        let fasting = DayNutrition(date: date, foods: [], status: .fasting)

        for field: KeyPath<Food, Double?> in [\.kcal, \.protein, \.fat, \.carbs, \.fiber] {
            XCTAssertEqual(fasting.amount(field), .complete(0))
            XCTAssertEqual(DayNutrition(date: date, foods: [], status: .notLogged).amount(field), .unknown)
        }
    }

    func testIncompleteAmountsStayVisibleButAreExcludedFromWeeklyAnalysis() {
        let foods = [
            "2026-11-30": [Food(kcal: 250, protein: 20)],
            "2026-12-01": [Food(kcal: 50, protein: 8)]
        ]
        let statuses: [String: DayLogStatus] = ["2026-12-01": .incomplete, "2026-12-02": .fasting, "2026-12-03": .notLogged]
        let week = NutritionWeek(containing: Day.date("2026-11-30"), through: Day.date("2026-12-03"),
                                 statusForDay: { statuses[$0] }) { foods[$0] ?? [] }

        XCTAssertEqual(week.days.first { $0.id == "2026-12-01" }?.amount(\.kcal), .partial(50))
        XCTAssertEqual(week.amount(\.kcal).total, .complete(250))
        XCTAssertEqual(week.amount(\.kcal).average, .complete(125))
        XCTAssertEqual(week.amount(\.protein).total, .complete(20))
        XCTAssertEqual(week.amount(\.protein).average, .complete(10))
    }

    func testOnlyUnresolvedEmptyDaysThroughTodayNeedADecision() {
        let status: [String: DayLogStatus] = ["2026-11-30": .notLogged, "2026-12-01": .fasting]
        let week = NutritionWeek(containing: Day.date("2026-11-30"), through: Day.date("2026-12-04"),
                                 statusForDay: { status[$0] }) {
            $0 == "2026-12-03" ? [Food(kcal: 150)] : []
        }

        XCTAssertEqual(week.emptyDays.map(\.id), ["2026-11-30", "2026-12-01", "2026-12-02", "2026-12-04"])
        XCTAssertEqual(week.emptyDays.prefix(2).map(\.status), [.notLogged, .fasting])
        XCTAssertEqual(week.unresolvedDays.map(\.id), ["2026-12-02", "2026-12-04"])
    }

    @MainActor func testSelectedHistoricalWeekUsesLocalNutritionBeforeHealthImports() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        diary.setHealthSettings(HealthSettings(enabled: true))
        let localDay = "2026-11-24"
        let importedDay = "2026-11-25"
        let imports = [
            HealthSample(id: UUID(), metric: .energy, value: 600, date: Day.date(localDay),
                         sourceID: "test.source", sourceName: "Source"),
            HealthSample(id: UUID(), metric: .energy, value: 300, date: Day.date(importedDay),
                         sourceID: "test.source", sourceName: "Source")
        ]
        XCTAssertTrue(diary.applyHealthSnapshot(imports, at: Day.date("2026-12-02")))
        diary.save([Food(kcal: 100)], day: localDay)
        diary.save([Food(kcal: 700)], day: "2026-12-02")

        let week = NutritionWeek(containing: Day.date(localDay), through: Day.date("2026-12-02"),
                                 foodsForDay: diary.effectiveFoods)

        XCTAssertEqual(week.recordedDays, 2)
        XCTAssertEqual(week.amount(\.kcal).total, .complete(400))
        XCTAssertEqual(week.amount(\.kcal).average, .complete(200))
        XCTAssertEqual(week.days.filter { !$0.foods.isEmpty }.map { Day.key($0.date) }, [localDay, importedDay])
    }
}
