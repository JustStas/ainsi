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

    func testLegacyMenuFoodDecodesWithoutEstimatedFields() throws {
        let data = Data(#"{"id":"2FC16FB8-6B92-4FD1-8A18-F7722C4E8100","name":"Burger","portion":"1 serving","kcal":600,"protein":25,"sourceType":"menu","note":"","multiplier":1,"restaurant":"Example"}"#.utf8)
        let item = try JSONDecoder().decode(Food.self, from: data)
        XCTAssertEqual(item.kcal, 600)
        XCTAssertEqual(item.protein, 25)
        XCTAssertNil(try encodedFields(item))
        XCTAssertTrue(item.isEstimated("kcal"))
        XCTAssertFalse(item.isEstimated("fiber"))
        XCTAssertFalse(item.hasMixedMenuNutrition)
    }

    func testEstimatedFieldsSurviveScalingAndRelaunch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let key = "2026-05-12"
        var draft = FoodDraft(try mixedMenuFood())
        draft.percent = "50"
        let scaled = try XCTUnwrap(draft.food)
        Diary(url: url).save([scaled], day: key)
        let foods = Diary(url: url).foods(key)
        let saved = try XCTUnwrap(foods.first)
        XCTAssertEqual(saved.sourceType, "menu")
        XCTAssertEqual(try encodedFields(saved), ["protein", "fiber"])
        XCTAssertTrue(saved.hasMixedMenuNutrition)
        XCTAssertTrue(saved.isEstimated("protein"))
        XCTAssertFalse(saved.isEstimated("kcal"))
        XCTAssertEqual(foods.total(\.kcal).value, 300)
        XCTAssertEqual(foods.total(\.protein).value, 12.5)
        XCTAssertEqual(saved.fiber, 3.123456789)
    }

    func testManualNutritionEditClearsOnlyTheEditedEstimate() throws {
        let original = try mixedMenuFood()
        XCTAssertEqual(try encodedFields(original), ["protein", "fiber"])
        var draft = FoodDraft(original)
        draft.protein = "30"
        let edited = try XCTUnwrap(draft.food)
        XCTAssertEqual(edited.sourceType, "manual")
        XCTAssertEqual(edited.protein, 30)
        XCTAssertEqual(try encodedFields(edited), ["fiber"])
        XCTAssertFalse(edited.isEstimated("protein"))
        XCTAssertTrue(edited.isEstimated("fiber"))
    }

    func testRenamingPreservesEstimatesThroughRelaunchAndLaterEdits() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let key = "2026-05-12"
        var draft = FoodDraft(try mixedMenuFood())
        draft.name = "Smoky burger"
        draft.portion = "Whole burger"
        Diary(url: url).save([try XCTUnwrap(draft.food)], day: key)

        let saved = try XCTUnwrap(Diary(url: url).foods(key).first)
        XCTAssertEqual(saved.name, "Smoky burger")
        XCTAssertEqual(saved.portion, "Whole burger")
        XCTAssertEqual(saved.sourceType, "manual")
        XCTAssertTrue(saved.isEstimated("protein"))
        XCTAssertTrue(saved.isEstimated("fiber"))

        var reopened = FoodDraft(saved)
        reopened.fiber = "4"
        let edited = try XCTUnwrap(reopened.food)
        XCTAssertTrue(edited.isEstimated("protein"))
        XCTAssertFalse(edited.isEstimated("fiber"))
    }

    func testEstimatedFieldsOnlyApplyToPresentValuesWithAnalysisAttribution() throws {
        var item = try mixedMenuFood()
        item.sourceType = "verified"
        item.estimatedFields = ["fiber", "carbs"]
        XCTAssertTrue(item.isEstimated("fiber"))
        XCTAssertFalse(item.isEstimated("kcal"))
        XCTAssertFalse(item.isEstimated("carbs"))
        item.sourceType = "manual"
        XCTAssertTrue(item.isEstimated("fiber"))
        item.estimatedFields = nil
        XCTAssertFalse(item.hasEstimatedNutrition)
        item.sourceType = "unknown"
        item.estimatedFields = ["fiber"]
        XCTAssertFalse(item.hasEstimatedNutrition)
    }

    private func mixedMenuFood() throws -> Food {
        let data = Data(#"{"id":"2FC16FB8-6B92-4FD1-8A18-F7722C4E8100","name":"Burger","portion":"1 serving","kcal":600,"protein":25,"fiber":3.123456789,"sourceType":"menu","estimatedFields":["protein","fiber"],"note":"","multiplier":1,"restaurant":"Example"}"#.utf8)
        return try JSONDecoder().decode(Food.self, from: data)
    }

    private func encodedFields(_ item: Food) throws -> [String]? {
        let data = try JSONEncoder().encode(item)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return object["estimatedFields"] as? [String]
    }
}
