import XCTest
@testable import Ritm

final class OverviewTests: XCTestCase {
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
