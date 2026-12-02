import XCTest
@testable import Ritm

@MainActor final class DiaryTests: XCTestCase {
    func testFractionAndCompletenessSurviveRelaunch() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let a = Diary(url: url)
        var item = Food()
        item.name = "Рис"
        item.kcal = 240
        item.protein = 6
        item.multiplier = 0.5
        let key = "2026-05-12"
        a.save([item], day: key)
        XCTAssertNil(a.dailyCalories[key])
        a.toggleComplete(key)
        a.setWeight(72.4, day: key)
        let b = Diary(url: url)
        XCTAssertEqual(b.weights[key], 72.4)
        XCTAssertEqual(b.dailyCalories[key], 120)
        XCTAssertEqual(b.foods(key).total(\.protein).value, 3)
        XCTAssertFalse(b.foods(key).total(\.fiber).complete)
        item.kcal = 360
        b.save([item], day: key)
        XCTAssertEqual(b.foods(key).count, 1)
        XCTAssertNil(b.dailyCalories[key])
        b.delete(item, day: key)
        XCTAssertTrue(Diary(url: url).foods(key).isEmpty)
    }
}
