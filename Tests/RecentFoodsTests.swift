import XCTest
@testable import Ainsi

final class RecentFoodsTests: XCTestCase {
    func testRecentFoodsPreserveNamedUnitsWhenRepeatingAPortion() {
        let item = Food(name: "Chocolate chip", kcal: 360, multiplier: 0.4, servingCount: 5, gramsPerServing: 15,
                        countUnit: FoodCountUnit(singular: "cookie", plural: "cookies"))
        var other = RecentFoods.repeatFood(item)
        other.countUnit = FoodCountUnit(singular: "bar", plural: "bars")
        let history = [item, other].map { LoggedFood(day: "2026-12-17", food: $0) }
        let portions = RecentFoods.entries(in: history).map(\.food)
        let drafts = RecentFoods.repeatDrafts(portions)
        XCTAssertEqual(drafts.compactMap { $0.food?.compactPortion }, ["2 cookies · 30 g", "2 bars · 30 g"])
    }

    func testRecentSelectionSurvivesFavouriteSnapshotAndSearch() throws {
        let food = Food(name: "Café toast", kcal: 220, restaurant: "Breakfast room")
        let snapshot = RecentFoods.repeatFood(food)
        let history = [LoggedFood(day: "2026-12-01", food: food)]
        let original = try XCTUnwrap(RecentFoods.entries(in: history).first)
        let starred = RecentFoods.entries(in: history, favourites: [snapshot])
        XCTAssertEqual(starred.first?.id, original.id)
        XCTAssertEqual(RecentFoods.matches(starred, query: "breakfast cafe").map(\.id), [original.id])
        XCTAssertTrue(RecentFoods.matches(starred, query: "dinner").isEmpty)
        XCTAssertEqual(RecentFoods.matches(starred, query: "").first?.food, snapshot)
    }

    @MainActor
    func testRepeatingBreakfastCreatesIndependentSelectedDrafts() throws {
        let breakfast = ["Tea", "Toast", "Milk"].map { Food(name: $0, kcal: 100) }
        var drafts = RecentFoods.repeatDrafts(breakfast)
        XCTAssertEqual(drafts.map(\.name), breakfast.map(\.name))
        XCTAssertTrue(Set(drafts.map(\.id)).isDisjoint(with: breakfast.map(\.id)))
        XCTAssertEqual(drafts.selectedDrafts.count, 3)
        drafts[0].quantity = "0.5"
        drafts[1].isExcluded = true
        XCTAssertEqual(drafts.selectedDrafts.count, 2)
        XCTAssertEqual(drafts[0].food?.multiplier, 0.5)
        XCTAssertEqual(breakfast[0].multiplier, 1)
    }

    @MainActor
    func testFavouriteSurvivesEditingAndDeletingOriginalWithoutChangingHealthRecords() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        var settings = diary.healthSettings
        settings.enabled = true
        settings.writeNutrition = true
        diary.setHealthSettings(settings)

        let day = "2026-12-02"
        let original = Food(name: "Soup", kcal: 400, sourceType: "menu", estimatedFields: ["kcal"],
                            multiplier: 0.5, restaurant: "Café Example", gramsPerServing: 350, portionUnit: .grams)
        diary.save([original], day: day)
        let writes = diary.healthPendingWrites
        let revision = diary.localRevision
        diary.toggleFavourite(original)
        XCTAssertEqual(diary.healthPendingWrites, writes)
        XCTAssertEqual(diary.localRevision, revision)
        XCTAssertEqual(diary.foods(day), [original])
        let snapshot = try XCTUnwrap(diary.favourites.first)
        XCTAssertNotEqual(snapshot.id, original.id)
        var expected = original
        expected.id = snapshot.id
        XCTAssertEqual(snapshot, expected)

        var edited = original
        edited.multiplier = 1
        diary.save([edited], day: day)
        XCTAssertFalse(diary.isFavourite(edited))
        diary.delete(edited, day: day)

        let restored = Diary(url: url)
        XCTAssertEqual(restored.favourites, [snapshot])
        let matches = RecentFoods.entries(in: restored.loggedFoods, favourites: restored.favourites, query: "cafe soup")
        XCTAssertEqual(matches.map(\.food), [snapshot])
        XCTAssertNil(matches.first?.day)
        let repeated = RecentFoods.repeatFood(snapshot)
        XCTAssertNotEqual(repeated.id, snapshot.id)
        XCTAssertNotEqual(repeated.id, original.id)
        XCTAssertTrue(restored.isFavourite(repeated))
        let beforeRemoval = restored.healthPendingWrites
        restored.toggleFavourite(repeated)
        XCTAssertEqual(restored.healthPendingWrites, beforeRemoval)
        XCTAssertTrue(Diary(url: url).favourites.isEmpty)
    }

    func testFavouriteComesFirstOnceWithLatestLogDateAndOtherPortionsStayAvailable() {
        let snapshot = Food(name: "Café toast", kcal: 220)
        let same = Food(name: "CAFE   toast", kcal: 220)
        let half = Food(name: "Café toast", kcal: 220, multiplier: 0.5)
        let history = [LoggedFood(day: "2026-11-30", food: snapshot),
                       LoggedFood(day: "2026-12-01", food: same),
                       LoggedFood(day: "2026-12-02", food: half)]
        let matches = RecentFoods.entries(in: history, favourites: [snapshot, same], query: "toast")
        XCTAssertEqual(matches.map(\.food), [snapshot, half])
        XCTAssertEqual(matches.first?.day, "2026-12-01")
        XCTAssertTrue(RecentFoods.entries(in: history, favourites: [snapshot], query: "coffee").isEmpty)
    }

    func testRepeatingCreatesIndependentIdentityAndPreservesPortionAndProvenance() throws {
        let original = Food(name: "Soup", portion: "Two bowls", kcal: 640, protein: 24,
                            fat: 20, carbs: 76, fiber: 9,
                            sourceURL: "https://example.com/menu", sourceType: "menu",
                            estimatedFields: ["protein", "fiber"], note: "Menu with estimated fibre",
                            multiplier: 0.375, restaurant: "Café Example", servingCount: 2,
                            gramsPerServing: 320, millilitresPerServing: 280,
                            portionWeightEstimated: true, portionUnit: .grams)

        let repeated = RecentFoods.repeatFood(original)
        let anotherRepeat = RecentFoods.repeatFood(original)
        XCTAssertNotEqual(repeated.id, original.id)
        XCTAssertNotEqual(anotherRepeat.id, repeated.id)
        var identityAdjusted = repeated
        identityAdjusted.id = original.id
        XCTAssertEqual(identityAdjusted, original)

        var draft = FoodDraft(repeated)
        XCTAssertEqual(draft.quantity, "240")
        XCTAssertEqual(draft.unit, .grams)
        XCTAssertEqual(try XCTUnwrap(draft.food), repeated)
        draft.quantity = "160"
        let edited = try XCTUnwrap(draft.food)
        XCTAssertEqual(edited.id, repeated.id)
        XCTAssertEqual(edited.multiplier, 0.25)
        XCTAssertEqual(edited.sourceType, "menu")
        XCTAssertEqual(edited.estimatedFields, ["protein", "fiber"])
        XCTAssertEqual(edited.sourceURL, "https://example.com/menu")
        XCTAssertEqual(edited.portionWeightEstimated, true)
        XCTAssertEqual(original.multiplier, 0.375)
        XCTAssertEqual(original.portionUnit, .grams)
        XCTAssertEqual(original.kcal, 640)
    }

    func testEquivalentFoodsKeepMostRecentRecordAndSearchIgnoresCaseAndAccents() {
        let older = Food(name: "  Tomato   soup ", portion: "Bowl", kcal: 320, restaurant: "CAFÉ EXAMPLE")
        let newer = Food(name: "Tomato soup", portion: "Bowl", kcal: 320, restaurant: "Café Example")
        let toast = Food(name: "Toast", kcal: 180, restaurant: "Breakfast Room")
        let history = [LoggedFood(day: "2026-11-30", food: older),
                       LoggedFood(day: "2026-12-01", food: toast),
                       LoggedFood(day: "2026-12-02", food: newer)]

        XCTAssertEqual(RecentFoods.entries(in: history).map(\.food.id), [newer.id, toast.id])
        XCTAssertEqual(RecentFoods.entries(in: history, query: "  CAFE  Soup ").map(\.food.id), [newer.id])
        XCTAssertEqual(RecentFoods.entries(in: history, query: "breakfast").map(\.food.id), [toast.id])
        XCTAssertTrue(RecentFoods.entries(in: history, query: "Cafe toast").isEmpty)
    }

    func testDifferentNutritionPortionAndSourceVariantsRemainAvailable() {
        let original = Food(name: "Soup", portion: "Bowl", kcal: 320, protein: 12,
                            sourceType: "menu", estimatedFields: ["protein"],
                            multiplier: 0.5, restaurant: "Example", gramsPerServing: 300,
                            portionWeightEstimated: true, portionUnit: .grams)
        var nutrition = original
        nutrition.id = UUID()
        nutrition.kcal = 350
        var quantity = original
        quantity.id = UUID()
        quantity.multiplier = 1
        var serving = original
        serving.id = UUID()
        serving.gramsPerServing = 350
        var source = original
        source.id = UUID()
        source.sourceType = "verified"
        var certainty = original
        certainty.id = UUID()
        certainty.estimatedFields = []
        let foods = [original, nutrition, quantity, serving, source, certainty]

        let result = RecentFoods.entries(in: foods.map { LoggedFood(day: "2026-12-02", food: $0) })
        XCTAssertEqual(result.map(\.food.id), foods.map(\.id))
    }

    func testHealthDailyAggregatesAreExcludedButRealFoodsWithUnknownNutrientsRemain() {
        let aggregate = Food(name: "Apple Health", kcal: 1600, sourceType: "apple_health")
        let food = Food(name: "Apple", kcal: 90)
        let unknown = Food(name: "Restaurant meal", sourceType: "unknown")
        let history = [LoggedFood(day: "2026-12-02", food: aggregate),
                       LoggedFood(day: "2026-12-02", food: food),
                       LoggedFood(day: "2026-12-01", food: unknown)]

        XCTAssertEqual(RecentFoods.entries(in: history).map(\.food.id), [food.id, unknown.id])
        XCTAssertTrue(RecentFoods.entries(in: history, query: "health").isEmpty)
        XCTAssertTrue(RecentFoods.entries(in: []).isEmpty)
    }
}

extension RecentFoodsTests {
    func testRejectedQualityAndDifferentRecipesStaySeparateInEitherOrder() {
        let known = Food(name: "Soup", kcal: 300, quality: [:])
        var unknown = RecentFoods.repeatFood(known)
        unknown.rejectedQuality = ["sodiumMg"]
        var recipe = RecentFoods.repeatFood(known)
        recipe.ingredients = [FoodIngredient(name: "Peas", kcal: 30, protein: 2, fat: 0, carbs: 5)]
        for (favourite, recent) in [(known, unknown), (unknown, known)] {
            let history = [recent, recipe].map { LoggedFood(day: "2026-12-01", food: $0) }
            let entries = RecentFoods.entries(in: history, favourites: [favourite])
            XCTAssertEqual(entries.map(\.food), [favourite, recent, recipe])
        }
    }
}
