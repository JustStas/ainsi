import XCTest
@testable import Ainsi

final class PiecePortionTests: XCTestCase {
    private var box: Food {
        Food(name: "Vegetable dumplings", kcal: 900, protein: 60, sourceType: "label",
             servingCount: 1, gramsPerServing: 360, portionWeightEstimated: true, piecesPerServing: 20)
    }

    func testSixOfTwentyConvertsWithoutDriftAndSurvivesEditingAndReopening() throws {
        var draft = FoodDraft(box)
        XCTAssertTrue(draft.selectUnit(.piece))
        XCTAssertEqual(draft.quantity, "20")
        draft.quantity = "6"
        for _ in 0..<10 {
            XCTAssertTrue(draft.selectUnit(.serving))
            XCTAssertEqual(draft.quantity, "0.3")
            XCTAssertTrue(draft.selectUnit(.grams))
            XCTAssertEqual(draft.quantity, "108")
            XCTAssertTrue(draft.selectUnit(.ounces))
            XCTAssertTrue(draft.selectUnit(.percent))
            XCTAssertEqual(draft.quantity, "30")
            XCTAssertTrue(draft.selectUnit(.piece))
            XCTAssertEqual(draft.quantity, "6")
        }
        let logged = try XCTUnwrap(draft.food)
        XCTAssertEqual(logged.sourceType, "label")
        XCTAssertEqual(logged.portionDisplay, "6 pieces")
        XCTAssertEqual([logged].total(\.protein).value, 18)
        draft = FoodDraft(logged)
        draft.name = "Dumplings"
        draft.kcal = "800"
        let edited = try XCTUnwrap(draft.food)
        XCTAssertEqual(edited.sourceType, "manual")
        let decoded = try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(edited))
        XCTAssertEqual(decoded.portionDisplay, "6 pieces")
        XCTAssertEqual([decoded].total(\.kcal).value, 240)
        draft = FoodDraft(decoded)
        XCTAssertEqual(draft.unit, .piece)
        draft.quantity = "1"
        XCTAssertEqual(draft.food?.portionDisplay, "1 piece")
    }

    func testSharingTwoBoxesDoesNotScaleOrIncludeSeparateDips() throws {
        var boxes = box
        boxes.servingCount = 2
        boxes.kcal = 1800
        boxes.protein = 120
        var order = FoodDraft.recognized([boxes, Food(name: "Dip", kcal: 45), Food(name: "Fries", kcal: 330)])
        order[1].isExcluded = true
        order[2].isExcluded = true
        XCTAssertTrue(order[0].selectUnit(.piece))
        XCTAssertEqual(order[0].quantity, "40")
        order[0].quantity = "6"
        let resumed = try JSONDecoder().decode([FoodDraft].self, from: JSONEncoder().encode(order))
        let eaten = resumed.selectedDrafts.compactMap(\.food)
        XCTAssertEqual(eaten.first?.multiplier, 0.15)
        XCTAssertEqual(eaten.total(\.kcal).value, 270)
        XCTAssertEqual(eaten.first?.portionDisplay, "6 pieces")
    }

    func testExplicitPiecesWorkForAnyVenueAndSource() {
        for source in ["label", "menu", "manual", "estimate", "official"] {
            let food = Food(name: "Tasting plate", kcal: 320, sourceType: source,
                            restaurant: "Corner Kitchen", servingCount: 2, piecesPerServing: 7)
            var draft = FoodDraft(food)
            XCTAssertTrue(draft.selectUnit(.piece))
            XCTAssertEqual(draft.quantity, "14")
        }
    }

    func testInvalidOrMissingCountsNeverTurnNutritionOrNamesIntoPieces() {
        for count: Int? in [nil, 0, -1, 1001] {
            let food = Food(name: "20 g cocoa (60g P)", kcal: 120, sourceType: "label",
                            servingCount: 1, piecesPerServing: count)
            XCTAssertFalse(FoodDraft(food).availableUnits.contains(.piece))
        }
    }

    func testOldVerifiedPackPortionsSurviveReloadAndRename() throws {
        for heading in ["7 Piece Dumplings", "7 Dumplings Box"] {
            let legacy = Food(name: heading, kcal: 420, sourceType: "verified", multiplier: 3.0 / 7,
                              servingCount: 1, portionUnit: .piece)
            let saved = try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(legacy))
            XCTAssertEqual(saved.portionDisplay, "3 pieces")
            var draft = FoodDraft(saved)
            draft.name = "Dinner"
            XCTAssertEqual(try XCTUnwrap(draft.food).portionDisplay, "3 pieces")
        }
        let mass = Food(name: "20 g cocoa", kcal: 120, sourceType: "verified", servingCount: 1)
        XCTAssertFalse(FoodDraft(mass).availableUnits.contains(.piece))
    }
}

final class PortionTests: XCTestCase {
    func testMeasuringAManualPortionPreservesTheSelectedServingsAndNutrition() throws {
        var draft = FoodDraft(Food(name: "Soup"))
        draft.quantity = "2"
        draft.setPortionNutrition("360", for: .kcal)
        let servings = try XCTUnwrap(draft.consumedMultiplier)
        draft.defineManualServing("", in: .grams, servings: servings)
        XCTAssertNil(draft.consumedMultiplier)
        draft.defineManualServing("510", in: .grams, servings: servings)
        XCTAssertEqual(draft.gramsPerServing, "255")
        XCTAssertEqual(draft.food?.portionDisplay, "510 g")
        XCTAssertEqual(draft.portionNutritionText(for: .kcal, editing: false), "360")
        XCTAssertTrue(draft.selectUnit(.serving))
        XCTAssertEqual(draft.quantity, "2")
        draft.quantity = "1"
        XCTAssertEqual(draft.portionNutritionText(for: .kcal, editing: false), "180")
    }

    func testNewManualVolumeDefinesServingWithoutRescalingNutrition() throws {
        var draft = FoodDraft(Food(name: "Flat white"))
        draft.setPortionNutrition("110", for: .kcal)
        draft.defineManualServing("", in: .millilitres)
        XCTAssertNil(draft.food)
        draft.defineManualServing("200", in: .millilitres)
        XCTAssertTrue(draft.canUseServingVolumeForDrink)
        XCTAssertNil(draft.food?.publishedQuality?["fluidsMl"])
        draft.countAsDrink = true
        draft.defineManualServing("220", in: .millilitres)
        let saved = try XCTUnwrap(draft.food)
        XCTAssertEqual(saved.kcal, 110)
        XCTAssertEqual(saved.multiplier, 1)
        XCTAssertEqual(saved.portionDisplay, "220 mL")
        XCTAssertEqual(saved.publishedQuality?["fluidsMl"], 220)
        var reopened = FoodDraft(saved)
        reopened.quantity = "110"
        XCTAssertEqual(reopened.portionNutritionText(for: .kcal, editing: false), "55")
        XCTAssertEqual(reopened.additionalNutritionText(for: .quality(.fluidsMl)), "110")

        draft.defineManualServing("100", in: .grams)
        XCTAssertFalse(draft.countAsDrink)
        XCTAssertFalse(draft.canUseServingVolumeForDrink)
        XCTAssertEqual(draft.food?.portionDisplay, "100 g")
        XCTAssertNil(draft.food?.publishedQuality?["fluidsMl"])
    }

    func testQualityEstimatePreservesLatestPortionAndPublishedValues() throws {
        let product = Food(name: "Oat drink", portion: "2 cups", kcal: 240, protein: 4, fat: 6, carbs: 36,
                           sodium: 240, sourceType: "openfoodfacts", multiplier: 0.25,
                           servingCount: 2, millilitresPerServing: 250, publishedQuality: ["calciumMg": 600])
        let snapshot = FoodDraft(product)
        XCTAssertTrue(snapshot.needsQualityEstimate)
        var draft = snapshot
        XCTAssertTrue(draft.selectUnit(.millilitres))
        draft.quantity = "100"
        draft.isExcluded = true
        var response = product
        response.quality = ["potassiumMg": 420]
        response.plantFoods = ["oat"]
        let enriched = try XCTUnwrap(draft.enriched(with: response, requestedFor: snapshot))
        XCTAssertFalse(enriched.needsQualityEstimate, "Sparse results must not trigger repeat enrichment")
        var complete = response
        complete.quality = Dictionary(uniqueKeysWithValues: MealSchema.QualityKey.allCases.map { ($0.rawValue, 0.0) })
        complete.fiber = 4
        XCTAssertFalse(FoodDraft(complete).needsQualityEstimate)
        XCTAssertEqual(enriched.isExcluded, true)
        XCTAssertEqual(enriched.quantity, "100")
        response.multiplier = 0.2
        response.portionUnit = .millilitres
        XCTAssertEqual(enriched.food, response)
        let resumed = try JSONDecoder().decode(FoodDraft.self, from: JSONEncoder().encode(enriched))
        XCTAssertEqual(resumed.food, response)
    }

    func testQualityEstimateRejectsEditedFoodAndMismatchedResults() throws {
        var draft = FoodDraft(Food(name: "Bean soup", kcal: 160))
        let snapshot = draft
        var result = try XCTUnwrap(draft.food)
        XCTAssertNil(draft.enriched(with: result, requestedFor: snapshot))
        result.quality = ["ironMg": 2]
        draft.name = "Tomato soup"
        XCTAssertNil(draft.enriched(with: result, requestedFor: snapshot))
        result.id = UUID()
        XCTAssertNil(snapshot.enriched(with: result, requestedFor: snapshot))
        XCTAssertFalse(FoodDraft(Food()).needsQualityEstimate)
        XCTAssertFalse(FoodDraft(Food(name: "Imported", kcal: 300, sourceType: "apple_health")).needsQualityEstimate)
    }

    func testMacroDisplayRoundsAfterScalingAndPreservesSourceAndEdits() throws {
        let food = Food(name: "Soup", kcal: 150, protein: 8.7, fat: 0.4, carbs: 12.5, fiber: 1.75)
        var draft = FoodDraft(food)
        XCTAssertEqual(draft.macroDisplay("protein"), "9")
        XCTAssertEqual(draft.macroDisplay("fat"), "0")
        XCTAssertEqual(draft.macroDisplay("carbs"), "13")
        XCTAssertNil(draft.macroDisplay("fiber"))
        XCTAssertEqual(draft.food, food)
        draft.quantity = "0.5"
        let multiplier = try XCTUnwrap(draft.consumedMultiplier)
        XCTAssertEqual(draft.macroDisplay("protein", multiplier: multiplier), "4")
        draft.fat = "2,8"
        XCTAssertEqual(draft.macroDisplay("fat"), "3")
        XCTAssertEqual(draft.food?.fat, 2.8)
        XCTAssertEqual(draft.food?.protein, 8.7)
        draft.carbs = ""
        XCTAssertNil(draft.macroDisplay("carbs"))
        draft.carbs = "10000.1"
        XCTAssertNil(draft.macroDisplay("carbs"))
    }

    func testPortionNutritionEditsScaleOnceAcrossQuantityChangesAndDraftRecovery() throws {
        let ingredient = FoodIngredient(name: "Oats", kcal: 200, protein: 8.7, fat: 4, carbs: 32)
        let food = Food(name: "Porridge", kcal: 200, protein: 8.7, fat: 4, carbs: 32, fiber: 1,
                        sourceType: "estimate", multiplier: 0.5, servingCount: 2, gramsPerServing: 200,
                        ingredients: [ingredient])
        var draft = FoodDraft(food)
        XCTAssertEqual(draft.portionNutritionText(for: .protein, editing: false), "4")
        XCTAssertEqual(draft.portionNutritionText(for: .protein, editing: true), "4.35")
        XCTAssertEqual(draft.food, food)

        draft.setPortionNutrition("125", for: .kcal)
        draft.setPortionNutrition("9,25", for: .protein)
        draft.setPortionNutrition("0", for: .fat)
        draft.setPortionNutrition("", for: .carbs)
        draft.setPortionNutrition("1.25", for: .fiber)

        let restored = try JSONDecoder().decode(FoodDraft.self, from: JSONEncoder().encode(draft))
        let updated = try XCTUnwrap(restored.food)
        XCTAssertEqual(updated.kcal, 250)
        XCTAssertEqual(updated.protein, 18.5)
        XCTAssertEqual(updated.fat, 0)
        XCTAssertNil(updated.carbs)
        XCTAssertEqual(updated.fiber, 2.5)
        XCTAssertEqual(updated.multiplier, 0.5)
        XCTAssertNil(updated.ingredients)
        XCTAssertEqual(updated.sourceType, "manual")
        XCTAssertEqual([updated].total(\.kcal).value, 125)
        XCTAssertEqual(restored.portionNutritionText(for: .protein, editing: true), "9,25")

        draft = restored
        XCTAssertTrue(draft.selectUnit(.grams))
        draft.quantity = "100"
        XCTAssertEqual(draft.portionNutritionText(for: .kcal, editing: true), "62.5")
        XCTAssertEqual(draft.portionNutritionText(for: .fiber, editing: true), "0.625")
        XCTAssertEqual([try XCTUnwrap(draft.food)].total(\.kcal).value, 62.5)
    }

    func testInvalidPortionNutritionKeepsTheInputAndBlocksSaving() {
        var draft = FoodDraft(Food(name: "Soup", kcal: 100, multiplier: 0.5))
        XCTAssertEqual(draft.portionNutritionText(for: .fiber, editing: false), "")
        draft.setPortionNutrition(",", for: .fiber)
        XCTAssertEqual(draft.portionNutritionText(for: .fiber, editing: true), ",")
        XCTAssertNotNil(draft.problem)
        XCTAssertNil(draft.food)

        draft.setPortionNutrition("0,", for: .fiber)
        XCTAssertEqual(draft.portionNutritionText(for: .fiber, editing: true), "0,")
        XCTAssertEqual(draft.portionNutritionText(for: .fiber, editing: false), "0")
        draft.setPortionNutrition("25001", for: .kcal)
        XCTAssertEqual(draft.problem, "Enter calories between 0 and 25,000 kcal.")
        XCTAssertNil(draft.food)

        draft.quantity = ""
        draft.setPortionNutrition("200", for: .kcal)
        draft.quantity = "0.5"
        XCTAssertEqual(draft.portionNutritionText(for: .kcal, editing: true), "25001")
        draft.setPortionNutrition("25000", for: .kcal)
        XCTAssertEqual(draft.food?.kcal, 50_000)
    }

    func testInvalidNutritionMustBeReenteredAfterChangingQuantity() {
        var draft = FoodDraft(Food(name: "Soup", kcal: 100, multiplier: 0.5))
        draft.setPortionNutrition("25001", for: .kcal)
        XCTAssertNil(draft.food)

        draft.quantity = "1"
        XCTAssertEqual(draft.portionNutritionText(for: .kcal, editing: true), "25001")
        XCTAssertEqual(draft.problem, "Re-enter calories for the selected quantity.")
        XCTAssertNil(draft.food)

        draft.setPortionNutrition("25001", for: .kcal)
        XCTAssertNil(draft.problem)
        XCTAssertEqual(draft.food?.kcal, 25_001)
        XCTAssertEqual(draft.food?.multiplier, 1)
    }

    func testRestartAfterSavingOnlyPartOfAnOrderDoesNotOfferItAgain() throws {
        let eaten = Food(name: "Wrap", kcal: 340)
        let omitted = FoodDraft(Food(name: "Juice", kcal: 160))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(omitted)) as? [String: Any])
        json["isExcluded"] = true
        let recovered = try JSONDecoder().decode(FoodDraft.self, from: JSONSerialization.data(withJSONObject: json))
        var draft = CaptureDraft(day: "2026-12-02", foods: [FoodDraft(eaten), recovered])
        XCTAssertTrue(draft.alreadyLogged([eaten]))
        XCTAssertFalse(draft.alreadyLogged([]))
        draft.foods = [recovered]
        XCTAssertFalse(draft.alreadyLogged([omitted.original]))
    }

    func testSharedOrderStartsFullySelectedAndKeepsOnlyChosenQuantitiesThroughRemovalAndRelaunch() throws {
        let items = [Food(name: "Burgers", kcal: 970, servingCount: 2), Food(name: "Fries", kcal: 320),
                     Food(name: "Unidentified dip")]
        var order = FoodDraft.recognized(items)
        XCTAssertEqual(order.selectedDrafts, order)
        order[2].isExcluded = true
        order[0].quantity = "1"
        order.remove(at: 1)
        let resumed = try JSONDecoder().decode([FoodDraft].self, from: JSONEncoder().encode(order))
        XCTAssertTrue(resumed.usesOrderReview)
        XCTAssertEqual(resumed.selectedDrafts.count, 1)
        XCTAssertTrue(resumed.selectedDrafts.compactMap(\.problem).isEmpty)
        XCTAssertEqual(resumed.selectedDrafts.compactMap(\.food).total(\.kcal).value, 485)
        order.remove(at: 0)
        XCTAssertTrue(order.usesOrderReview)
        XCTAssertTrue(order.selectedDrafts.isEmpty)
    }

    func testSmallScansAndAddedItemsAreIncludedByDefault() {
        var items = FoodDraft.recognized([Food(name: "Wrap", kcal: 300), Food(name: "Juice", kcal: 100)])
        XCTAssertFalse(items.usesOrderReview)
        XCTAssertEqual(items.selectedDrafts.count, 2)
        items.append(FoodDraft(Food()))
        XCTAssertTrue(items.usesOrderReview)
        XCTAssertEqual(items.selectedDrafts.count, 3)
        XCTAssertNotNil(items.selectedDrafts.last?.problem)
    }

    func testEditorRejectsNegativeSodiumAndSugarsEvenWithValidCalories() {
        var food = Food(name: "Soup", kcal: 240)
        food.sodium = -1
        XCTAssertNil(FoodDraft(food).food)
        food.sodium = nil
        food.sugars = -1
        XCTAssertNil(FoodDraft(food).food)
    }

    func testSaltAndSodiumEditTheSameValueAndScaleOnlyOnce() throws {
        var draft = FoodDraft(Food(name: "Wraps", kcal: 1200, servingCount: 2, gramsPerServing: 240))
        draft.salt = "3,5"
        XCTAssertEqual(draft.sodium, "1400")
        draft.sodium = "1200"
        XCTAssertEqual(draft.salt, "3")
        draft.saturatedFat = "9.5"
        draft.sugars = "0"
        draft.quantity = "1"
        XCTAssertTrue(draft.selectUnit(.grams))
        let food = try XCTUnwrap(draft.food)
        let day = DayNutrition(date: .now, foods: [food])
        XCTAssertEqual(day.amount(\.sugars), .complete(0))
        XCTAssertEqual(day.amount(\.saturatedFat), .complete(4.75))
        XCTAssertEqual(day.amount(\.sodium), .complete(600))
        XCTAssertEqual(day.amount(\.kcal), .complete(600))
        draft.salt = "1..5"
        XCTAssertNil(draft.food)
        draft.salt = ""
        XCTAssertEqual(draft.sodium, "")
        XCTAssertNil(try XCTUnwrap(draft.food).sodium)
    }

    func testExtraNutrientsReportPartialDayAndUnknownSeparatelyFromZero() throws {
        var first = Food(name: "A", kcal: 300)
        first.sugars = 0
        first.sodium = 200
        var second = Food(name: "B", kcal: 120)
        second.sugars = 0
        let day = DayNutrition(date: .now, foods: [first, second])
        XCTAssertEqual(day.amount(\.sugars), .complete(0))
        XCTAssertEqual(day.amount(\.sodium), .partial(200))
        XCTAssertEqual(day.amount(\.saturatedFat), .unknown)
        XCTAssertEqual(day.reportingCount(\.sodium), 1)
        XCTAssertEqual(day.reportingCount(\.sugars), 2)
        XCTAssertEqual(DayNutrition(date: .now, foods: [first], status: .incomplete).amount(\.sodium), .partial(200))
    }

    func testLegacyDraftRestoresAndReopenedWebsiteDataRetainsFullPrecision() throws {
        let legacy = Data(#"{"original":{"id":"2FC16FB8-6B92-4FD1-8A18-F7722C4E8100","name":"A","portion":"","kcal":200,"sourceType":"verified","note":"","multiplier":1,"restaurant":""},"name":"A","portion":"","kcal":"200","protein":"","fat":"","carbs":"","fiber":"","gramsPerServing":"","millilitresPerServing":"","unit":"serving","quantity":"0.5"}"#.utf8)
        let legacyDraft = try JSONDecoder().decode(FoodDraft.self, from: legacy)
        var food = try XCTUnwrap(legacyDraft.food)
        XCTAssertNil(food.sugars)
        XCTAssertNil(food.saturatedFat)
        XCTAssertNil(food.sodium)
        XCTAssertEqual(food.multiplier, 0.5)
        food.sodium = 1.23456789
        food.saturatedFat = 1.23456789
        food.sugars = 0
        var draft = FoodDraft(food)
        XCTAssertEqual(try XCTUnwrap(draft.food), food)
        draft.sugars = ""
        draft.salt = "1,25"
        let resumed = try JSONDecoder().decode(FoodDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(resumed.salt, "1,25")
        let saved = try XCTUnwrap(resumed.food)
        XCTAssertEqual(saved.sourceType, "manual")
        XCTAssertNil(saved.sugars)
        XCTAssertEqual(saved.sodium, 500)
        XCTAssertEqual(saved.saturatedFat, 1.23456789)
    }

    func testEnglishDisplayPreservesPreviouslySavedText() throws {
        let food = Food(name: "Суп", portion: "250 мл", kcal: 192.5, sourceType: "menu",
                        note: "Сведения из меню", servingCount: 2)
        let draft = FoodDraft(food)
        XCTAssertEqual(draft.kcal, "192.5")
        XCTAssertEqual(food.portionDisplay, "2 servings")
        XCTAssertEqual(try XCTUnwrap(draft.food), food)
        XCTAssertEqual(FoodDraft(Food()).problem, "Enter a food name.")
    }

    func testUnitSwitchesKeepHalfOfA320GramServing() throws {
        var draft = FoodDraft(Food(name: "Рис", kcal: 640, protein: 16, gramsPerServing: 320))
        draft.quantity = "0,5"

        XCTAssertTrue(draft.selectUnit(.grams))
        XCTAssertEqual(draft.quantity, "160")
        XCTAssertTrue(draft.selectUnit(.ounces))
        XCTAssertEqual(draft.quantity, "5.643834")
        XCTAssertTrue(draft.selectUnit(.hundredGrams))
        XCTAssertEqual(draft.quantity, "1.6")
        XCTAssertTrue(draft.selectUnit(.serving))
        XCTAssertEqual(draft.quantity, "0.5")

        let foods = [try XCTUnwrap(draft.food)]
        XCTAssertEqual(foods.total(\.kcal).value, 320)
        XCTAssertEqual(foods.total(\.protein).value, 8)
        XCTAssertEqual(foods[0].kcal, 640)
    }

    func testEditingGramsScalesNutritionAndPreservesMissingNutrients() throws {
        let original = Food(name: "Рис", kcal: 640, protein: 16, sourceType: "menu",
                            estimatedFields: ["protein"], gramsPerServing: 320, portionWeightEstimated: true)
        var draft = FoodDraft(original)
        XCTAssertTrue(draft.selectUnit(.grams))
        draft.quantity = "100"

        let food = try XCTUnwrap(draft.food)
        XCTAssertEqual([food].total(\.kcal).value, 200)
        XCTAssertEqual([food].total(\.protein).value, 5)
        XCTAssertFalse([food].total(\.fiber).complete)
        XCTAssertEqual(food.portionDisplay, "100 g")
        XCTAssertEqual(food.portionUnit, .grams)
        XCTAssertEqual(food.sourceType, "menu")
        XCTAssertTrue(food.isEstimated("protein"))
        XCTAssertEqual(food.portionWeightEstimated, true)
    }

    func testOneNamedServingScalesAnOriginalTwoServingOrderByHalf() throws {
        var draft = FoodDraft(Food(name: "Суп", kcal: 800, servingCount: 2,
                                  gramsPerServing: 300, millilitresPerServing: 250))
        XCTAssertEqual(draft.quantity, "2")
        draft.quantity = "1"
        XCTAssertEqual(try XCTUnwrap(draft.food).portionDisplay, "1 serving")
        XCTAssertTrue(draft.selectUnit(.grams))
        XCTAssertEqual(draft.quantity, "300")
        XCTAssertTrue(draft.selectUnit(.millilitres))
        XCTAssertEqual(draft.quantity, "250")
        XCTAssertTrue(draft.selectUnit(.hundredMillilitres))
        XCTAssertEqual(draft.quantity, "2.5")
        XCTAssertTrue(draft.selectUnit(.percent))
        XCTAssertEqual(draft.quantity, "50")
        XCTAssertEqual([try XCTUnwrap(draft.food)].total(\.kcal).value, 400)
    }

    func testMassUnitsRequireValidMassAndVolumeDoesNotImplyMass() throws {
        var draft = FoodDraft(Food(name: "Сок", kcal: 120, millilitresPerServing: 200))
        XCTAssertEqual(draft.availableUnits, [.serving, .millilitres, .hundredMillilitres, .percent])
        draft.quantity = "0,25"
        XCTAssertFalse(draft.selectUnit(.grams))
        XCTAssertEqual(draft.quantity, "0,25")
        XCTAssertEqual(draft.consumedMultiplier, 0.25)

        draft.gramsPerServing = "0"
        XCTAssertFalse(draft.selectUnit(.grams))
        XCTAssertNil(draft.food)
        draft.gramsPerServing = "300,5"
        XCTAssertTrue(draft.selectUnit(.grams))
        XCTAssertEqual(draft.quantity, "75.125")
        XCTAssertEqual(try XCTUnwrap(draft.food).gramsPerServing, 300.5)

        draft.gramsPerServing = ""
        XCTAssertNil(draft.food)
        XCTAssertFalse(draft.selectUnit(.serving))
        XCTAssertEqual(draft.unit, .grams)
        XCTAssertEqual(draft.quantity, "75.125")
    }

    func testIncorrectQuantityCannotSwitchUnitsOrSave() {
        var draft = FoodDraft(Food(name: "Каша", kcal: 200, gramsPerServing: 320))
        for invalid in ["", "-1", "0", "NaN", "1,,2"] {
            draft.quantity = invalid
            XCTAssertNil(draft.food)
            XCTAssertFalse(draft.selectUnit(.grams))
            XCTAssertEqual(draft.unit, .serving)
            XCTAssertEqual(draft.quantity, invalid)
        }
    }

    func testReenteringTheMinimumAsGramsPreservesTheValidBoundary() throws {
        var draft = FoodDraft(Food(name: "Рис", kcal: 300, gramsPerServing: 300))
        draft.percent = "0,01"
        XCTAssertTrue(draft.selectUnit(.grams))
        XCTAssertEqual(draft.quantity, "0.03")

        draft.quantity = "0,029999"
        XCTAssertNil(draft.food)
        draft.quantity = "0,03"
        XCTAssertEqual(try XCTUnwrap(draft.food).multiplier, 0.0001)
        XCTAssertTrue(draft.selectUnit(.percent))
        XCTAssertEqual(draft.quantity, "0.01")
    }

    func testReenteringDisplayedOunceLimitsPreservesTheExactPercentLimits() throws {
        let original = Food(name: "Рис", kcal: 300, gramsPerServing: 300)
        let limits = [
            (percent: "0.01", ounces: "0.001058", outside: "0.001057", multiplier: 0.0001),
            (percent: "1000", ounces: "105.821886", outside: "105.821887", multiplier: 10.0)
        ]
        for limit in limits {
            var draft = FoodDraft(original)
            draft.percent = limit.percent
            XCTAssertTrue(draft.selectUnit(.ounces))
            XCTAssertEqual(draft.quantity, limit.ounces)

            draft.quantity = limit.outside
            XCTAssertNil(draft.food)
            draft.quantity = limit.ounces
            XCTAssertEqual(try XCTUnwrap(draft.food).multiplier, limit.multiplier)
            XCTAssertTrue(draft.selectUnit(.percent))
            XCTAssertEqual(draft.quantity, limit.percent)
        }
    }

    func testRepeatedConversionsAndReloadKeepTheExactMultiplier() throws {
        let original = Food(name: "Смузи", kcal: 223, multiplier: 0.4321987654321,
                            servingCount: 3, gramsPerServing: 321.987, millilitresPerServing: 209.19)
        var draft = FoodDraft(original)
        for _ in 0..<20 {
            for unit in [PortionUnit.ounces, .hundredMillilitres, .hundredGrams, .percent, .serving] {
                XCTAssertTrue(draft.selectUnit(unit))
                XCTAssertEqual(draft.consumedMultiplier, original.multiplier)
            }
        }

        XCTAssertTrue(draft.selectUnit(.ounces))
        let saved = try XCTUnwrap(draft.food)
        let reloaded = try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(reloaded, saved)
        XCTAssertEqual(FoodDraft(reloaded).unit, .ounces)
        XCTAssertEqual(FoodDraft(reloaded).consumedMultiplier, original.multiplier)
    }

    func testOpeningAnExistingFractionKeepsItsFullPrecision() throws {
        let original = Food(name: "Смузи", kcal: 223, multiplier: 0.4321987654321)
        XCTAssertEqual(try XCTUnwrap(FoodDraft(original).food).multiplier, original.multiplier)
    }

    func testEditingMassReferenceUsesEnteredGramsAndClearsTheEstimate() throws {
        var draft = FoodDraft(Food(name: "Рис", kcal: 640, multiplier: 0.5,
                                   gramsPerServing: 320, portionWeightEstimated: true))
        XCTAssertTrue(draft.selectUnit(.grams))
        draft.gramsPerServing = "400"
        XCTAssertEqual(draft.quantity, "160")
        let edited = try XCTUnwrap(draft.food)
        XCTAssertEqual(edited.gramsPerServing, 400)
        XCTAssertEqual(edited.portionWeightEstimated, false)
        XCTAssertEqual(edited.multiplier, 0.4)
    }

    func testLegacyRecordDecodesAndPreservesItsDisplayAndPercentEditing() throws {
        let data = Data(#"{"id":"2FC16FB8-6B92-4FD1-8A18-F7722C4E8100","name":"Burger","portion":"1 serving","kcal":600,"sourceType":"menu","note":"","multiplier":0.5,"restaurant":"Example"}"#.utf8)
        let original = try JSONDecoder().decode(Food.self, from: data)
        XCTAssertNil(original.servingCount)
        XCTAssertNil(original.gramsPerServing)
        XCTAssertNil(original.millilitresPerServing)
        XCTAssertNil(original.portionWeightEstimated)
        XCTAssertNil(original.portionUnit)
        XCTAssertEqual(original.portionDisplay, "1 serving · 50%")

        var draft = FoodDraft(original)
        XCTAssertEqual(draft.availableUnits, [.serving, .percent])
        XCTAssertEqual(draft.quantity, "0.5")
        XCTAssertEqual(draft.percent, "50")
        XCTAssertEqual(draft.food, original)

        draft.percent = "0,009"
        XCTAssertNil(draft.food)
        draft.percent = "0,01"
        XCTAssertEqual(draft.consumedMultiplier, 0.0001)
        draft.percent = "1000"
        XCTAssertEqual(draft.consumedMultiplier, 10)
        draft.percent = "1000,01"
        XCTAssertNil(draft.food)
    }

    func testLegacyPortionLabelSurvivesSavingAndReloadingAsPercent() throws {
        var draft = FoodDraft(Food(name: "Burger", portion: "1 serving", kcal: 600))
        draft.percent = "50"
        let saved = try XCTUnwrap(draft.food)
        let reloaded = try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(saved))

        XCTAssertEqual(reloaded.portionUnit, .percent)
        XCTAssertEqual(reloaded.portionDisplay, "1 serving · 50%")
        let reopened = FoodDraft(reloaded)
        XCTAssertEqual(reopened.portion, "1 serving")
        XCTAssertEqual(reopened.percent, "50")
    }
}

final class MacroDisplayTests: XCTestCase {
    func testRoundOnlyForDisplay() {
        XCTAssertEqual(PortionUnit.macroGrams(nil), "")
        XCTAssertEqual(PortionUnit.macroGrams(0), "0")
        XCTAssertEqual(PortionUnit.macroGrams(0.4), "0")
        XCTAssertEqual(PortionUnit.macroGrams(60.5), "61")
        XCTAssertEqual(PortionUnit.macroGrams(73.3), "73")
        XCTAssertEqual(PortionUnit.macroGrams(123.99), "124")
        XCTAssertEqual(PortionUnit.macroGrams(0.4 + 0.4), "1")
        XCTAssertEqual(PortionUnit.format(1.6), "1.6")
        XCTAssertEqual(PortionUnit.format(60.5), "60.5")
    }
}

final class FoodCorrectionTests: XCTestCase {
    func testMissingCaloriesCanBeClarifiedButCannotBeLogged() throws {
        let draft = FoodDraft(Food(name: "Wrap", protein: 44, sourceType: "unknown"))
        XCTAssertNil(draft.food)
        let request = try XCTUnwrap(draft.correction("A tortilla with ham", summary: ""))
        XCTAssertNil(request.current.kcal)
        XCTAssertEqual(request.current.protein, 44)
        XCTAssertNotNil(draft.corrected(with: Food(name: "Ham wrap", kcal: 350), request: request))
    }

    func testCorrectOneFoodAndKeepSelectionPortionAndEarlierComments() throws {
        let wrap = Food(name: "Wrap", kcal: 730, protein: 44, sourceType: "estimate", servingCount: 1, gramsPerServing: 280)
        var drafts = FoodDraft.recognized([wrap, Food(name: "Soup", kcal: 200), Food(name: "Tea", kcal: 5)])
        let soup = drafts[1]
        drafts[0].isExcluded = true
        drafts[0].quantity = "0.5"
        drafts[0].protein = "45"
        let first = try XCTUnwrap(drafts[0].correction("  High-protein tortilla  ", summary: "Three dishes"))
        XCTAssertEqual(first.current.protein, 45)
        XCTAssertEqual(first.current.multiplier, 0.5)
        XCTAssertEqual(first.comment, "High-protein tortilla")
        let result = Food(name: "Protein wrap", kcal: 690, protein: 55, fat: 30, carbs: 50, sourceType: "estimate")
        drafts[0] = try XCTUnwrap(drafts[0].corrected(with: result, request: first))
        XCTAssertEqual(drafts[0].id, wrap.id)
        XCTAssertEqual(drafts[0].isExcluded, true)
        XCTAssertEqual(drafts[0].food?.multiplier, 0.5)
        XCTAssertEqual(drafts[0].food?.kcal, 690)
        XCTAssertEqual(drafts[1], soup)
        let resumed = try JSONDecoder().decode(FoodDraft.self, from: JSONEncoder().encode(drafts[0]))
        let second = try XCTUnwrap(resumed.correction("No mayo", summary: "Corrected"))
        XCTAssertEqual(second.previousComments, ["High-protein tortilla"])
        XCTAssertEqual(second.current.protein, 55)
        XCTAssertEqual(second.current.kcal, 690)
    }

    func testInvalidOrStaleCorrectionCannotOverwriteEdits() throws {
        var draft = FoodDraft(Food(name: "Wrap", kcal: 730, sourceType: "estimate"))
        XCTAssertNil(draft.correction("   ", summary: ""))
        let request = try XCTUnwrap(draft.correction("No mayo", summary: ""))
        XCTAssertNil(draft.corrected(with: Food(name: "Wrap"), request: request))
        draft.quantity = "2"
        XCTAssertNil(draft.corrected(with: Food(name: "Wrap", kcal: 700), request: request))
        XCTAssertEqual(draft.food?.kcal, 730)
    }
}

extension PortionTests {
    func testManualFatConflictKeepsInputUntilCorrected() throws {
        var draft = FoodDraft(Food(name: "Soup", kcal: 300))
        draft.fat = "5"
        draft.saturatedFat = "8"
        XCTAssertNotNil(draft.problem)
        XCTAssertNil(draft.food)
        XCTAssertNil(draft.correctionInput)
        XCTAssertEqual(draft.saturatedFat, "8")
        draft.saturatedFat = "3"
        var reopened = FoodDraft(try XCTUnwrap(draft.food))
        XCTAssertEqual(reopened.saturatedFat, "3")
        reopened.fat = "2"
        XCTAssertNil(reopened.food)
        reopened.fat = "3"
        XCTAssertEqual(reopened.food?.saturatedFat, 3)
    }

    func testManualQualityKeepsZeroAndUnknownDistinctAcrossEnrichment() throws {
        var draft = FoodDraft(Food(name: "Soup", kcal: 300, fat: 10, carbs: 20, fiber: 6, sugars: 4, saturatedFat: 2, sodium: 200))
        draft[quality: .freeSugarsG] = "0"
        draft[quality: .fruitVegG] = "80,5"
        draft[quality: .legumesG] = "0"
        draft[quality: .juiceMl] = "0"
        let saved = try XCTUnwrap(draft.food)
        XCTAssertNil(saved.quality)
        XCTAssertEqual(QualityReport.sum(.produce, [saved]).value, 80.5)
        XCTAssertEqual(QualityReport.sum(.freeSugar, [saved]).value, 0)
        XCTAssertNotNil(QualityReport(days: [DayNutrition(date: .now, foods: [saved])]).score)
        let json = #"{"name":"Soup","quantity":1,"kcal":300,"quality":[{"key":"freeSugarsG","amount":3},{"key":"fruitVegG","amount":10},{"key":"ironMg","amount":2}]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var reopened = FoodDraft(try Analyzer.mergeQuality([line], into: saved))
        XCTAssertEqual(reopened[quality: .fruitVegG], "80.5")
        XCTAssertEqual(reopened[quality: .freeSugarsG], "0")
        reopened[quality: .freeSugarsG] = "5"
        XCTAssertNil(reopened.food)
        reopened[quality: .freeSugarsG] = ""
        XCTAssertNil(QualityReport.sum(.freeSugar, [try XCTUnwrap(reopened.food)]).value)
    }

    func testRecipeBreakdownSurvivesPortionAndSpellingChangesOnly() throws {
        let cheese = FoodIngredient(name: "Cheese", kcal: 80, protein: 4, fat: 6, carbs: 1)
        let source = Food(name: "Toast", kcal: 200, ingredients: [cheese])
        var draft = FoodDraft(RecentFoods.repeatFood(source))
        draft.quantity = "0.5"
        draft.name = "Toastie"
        XCTAssertEqual(draft.food?.ingredients, source.ingredients)
        draft.kcal = "120"
        XCTAssertNil(draft.food?.ingredients)
        XCTAssertEqual(source.ingredients, [cheese])
    }

    func testHundredUnitEquationsDescribeMultiplierAndConvertedAmount() {
        XCTAssertEqual(PortionUnit.hundredGrams.equation("2"), "2 × 100 g = 200 g")
        XCTAssertEqual(PortionUnit.hundredMillilitres.equation("0,5"), "0,5 × 100 mL = 50 mL")
        XCTAssertNil(PortionUnit.grams.equation("2"))
    }
}

extension PortionTests {
    func testDrinkAmountsScaleOnceAndSurviveReopening() throws {
        var draft = FoodDraft(Food(name: "Tea and water", kcal: 0, servingCount: 2, quality: ["fluidsMl": 500]))
        draft.quantity = "1"
        draft[quality: .waterMl] = "200"
        let saved = try XCTUnwrap(draft.food)
        let reopened = FoodDraft(try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(saved)))
        XCTAssertEqual(reopened[quality: .waterMl], "200")
        XCTAssertEqual(reopened.food?.multiplier, 0.5)
        XCTAssertEqual(reopened.food?.nutrients[.fluidsMl]?.value, 500)
        XCTAssertTrue(reopened.food?.nutrients[.fluidsMl]?.estimated == true)
        XCTAssertEqual(reopened.food?.nutrients[.waterMl]?.value, 200)
    }

    func testWaterCannotExceedManuallyEnteredFluids() throws {
        var draft = FoodDraft(Food(name: "Sparkling water", kcal: 0))
        draft[quality: .waterMl] = "330"
        XCTAssertEqual(draft.food?.nutrients[.fluidsMl]?.value, 330)
        draft[quality: .fluidsMl] = "100"
        XCTAssertNotNil(draft.nutrientConflict)
        XCTAssertNil(draft.food)
        XCTAssertNil(draft.correctionInput)
        draft[quality: .fluidsMl] = "330"
        XCTAssertEqual(draft.food?.nutrients[.waterMl]?.value, 330)
    }

    func testDrinkCorrectionUsesRevisedVolumeWithExistingFraction() throws {
        let draft = FoodDraft(Food(name: "Tea", kcal: 0, multiplier: 0.5, quality: ["fluidsMl": 250]))
        let request = try XCTUnwrap(draft.correction("It was 400 ml of water", summary: ""))
        let result = Food(name: "Water", kcal: 0, quality: ["waterMl": 400, "fluidsMl": 400])
        let revised = try XCTUnwrap(draft.corrected(with: result, request: request, quantityChanged: true))
        XCTAssertEqual(revised.food?.multiplier, 0.5)
        XCTAssertEqual(revised.food?.nutrients[.fluidsMl]?.value, 400)
        XCTAssertEqual(revised.food?.nutrients[.waterMl]?.value, 400)
    }
}

extension PortionTests {
    func testEnteringCaloriesAndSugarAfterChoosingHalfAServing() throws {
        var draft = FoodDraft(Food(name: "Yogurt", servingCount: 1))
        draft.percent = "50"
        draft.setPortionNutrition("100", for: .kcal)
        draft.setAdditionalNutrition("10", for: .sugars)
        let saved = try XCTUnwrap(draft.food)
        XCTAssertEqual([saved].total(\.kcal).value, 100)
        XCTAssertEqual([saved].total(\.sugars).value, 10)
        let reopened = FoodDraft(saved)
        XCTAssertEqual(reopened.additionalNutritionText(for: .sugars), "10")
    }

    func testExtraNutrientFieldsDescribeTheSameQuantityAsCalories() throws {
        var draft = FoodDraft(Food(name: "Lunch", kcal: 600, fat: 30, carbs: 45, sugars: 18,
                                   saturatedFat: 12, sodium: 800, multiplier: 0.5, servingCount: 2,
                                   gramsPerServing: 200, quality: ["freeSugarsG": 8, "fruitVegG": 160]))
        XCTAssertEqual(draft.portionNutritionText(for: .kcal, editing: true), "300")
        XCTAssertEqual(draft.additionalNutritionText(for: .saturatedFat), "6")
        XCTAssertEqual(draft.additionalNutritionText(for: .sugars), "9")
        XCTAssertEqual(draft.additionalNutritionText(for: .salt), "1")
        XCTAssertEqual(draft.additionalNutritionText(for: .sodium), "400")
        XCTAssertEqual(draft.additionalNutritionText(for: .quality(.freeSugarsG)), "4")
        XCTAssertEqual(draft.food, draft.original)

        draft.setAdditionalNutrition("0,6", for: .salt)
        XCTAssertEqual(draft.additionalNutritionText(for: .sodium), "240")
        draft.setAdditionalNutrition("7", for: .sugars)
        draft.setAdditionalNutrition("3", for: .saturatedFat)
        draft.setAdditionalNutrition("2", for: .quality(.freeSugarsG))
        draft.setAdditionalNutrition("", for: .quality(.legumesG))
        draft.setAdditionalNutrition("0", for: .quality(.legumesG))
        draft.setAdditionalNutrition("40", for: .quality(.fruitVegG))
        draft.setAdditionalNutrition("125", for: .quality(.juiceMl))
        draft.setAdditionalNutrition("250", for: .quality(.fluidsMl))
        draft.setAdditionalNutrition("125", for: .quality(.waterMl))

        draft = try JSONDecoder().decode(FoodDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(draft.additionalNutritionText(for: .salt), "0,6")
        let item = try XCTUnwrap(draft.food)
        XCTAssertEqual(item.sodium, 480)
        XCTAssertEqual(item.sugars, 14)
        XCTAssertEqual(item.saturatedFat, 6)
        XCTAssertEqual(item.publishedQuality, ["freeSugarsG": 4, "fruitVegG": 80, "legumesG": 0,
                                                "juiceMl": 250, "fluidsMl": 500, "waterMl": 250])
        XCTAssertEqual([item].total(\.sodium).value, 240)
        XCTAssertTrue(draft.selectUnit(.grams))
        draft.quantity = "100"
        XCTAssertEqual(draft.additionalNutritionText(for: .sugars), "3.5")
        XCTAssertEqual(draft.additionalNutritionText(for: .salt), "0.3")
        XCTAssertEqual(draft.additionalNutritionText(for: .quality(.waterMl)), "62.5")
        draft.setAdditionalNutrition("200", for: .sodium)
        XCTAssertEqual(draft.additionalNutritionText(for: .salt), "0.5")
        XCTAssertEqual(draft.food?.sodium, 800)
        draft.percent = "50"
        XCTAssertEqual(draft.additionalNutritionText(for: .salt), "1")
        XCTAssertEqual(draft.additionalNutritionText(for: .sodium), "400")
    }

    func testAdditionalNutritionHandlesPartialEditsEstimatesAndReset() throws {
        var draft = FoodDraft(Food(name: "Toast", kcal: 150, fat: 9, multiplier: 0.3,
                                   quality: ["sodiumMg": 300, "saturatedFatG": 4, "freeSugarsG": 7]))
        XCTAssertEqual(draft.additionalNutritionText(for: .salt), "0.225")
        XCTAssertEqual(draft.additionalNutritionText(for: .saturatedFat), "1.2")
        draft.setAdditionalNutrition("1,", for: .saturatedFat)
        XCTAssertEqual(draft.additionalNutritionText(for: .saturatedFat), "1,")
        XCTAssertEqual(try XCTUnwrap(draft.food?.saturatedFat) * 0.3, 1, accuracy: 1e-12)
        draft.setAdditionalNutrition("3", for: .saturatedFat)
        XCTAssertNotNil(draft.nutrientConflict)
        draft.setAdditionalNutrition("", for: .saturatedFat)
        draft.setAdditionalNutrition("", for: .quality(.freeSugarsG))
        draft.setAdditionalNutrition(",", for: .salt)
        XCTAssertNil(draft.food)
        XCTAssertEqual(draft.additionalNutritionText(for: .salt), ",")
        draft.setAdditionalNutrition("", for: .salt)
        let saved = try XCTUnwrap(draft.food)
        XCTAssertNil(saved.nutrients[.sodiumMg])
        XCTAssertNil(saved.nutrients[.saturatedFatG])
        XCTAssertNil(saved.nutrients[.freeSugarsG])
        let reopened = FoodDraft(saved)
        XCTAssertEqual(reopened.additionalNutritionText(for: .salt), "")
        XCTAssertEqual(reopened.additionalNutritionText(for: .sodium), "")
        XCTAssertEqual(reopened.additionalNutritionText(for: .saturatedFat), "")
        XCTAssertEqual(reopened.additionalNutritionText(for: .quality(.freeSugarsG)), "")
    }

    func testManualDrinkCanBeUnlinkedAfterFillingMissingNutrients() throws {
        var draft = FoodDraft(Food(name: "Tea", kcal: 2, millilitresPerServing: 225))
        draft.countAsDrink = true
        var result = try XCTUnwrap(draft.food)
        result.quality = ["caffeineMg": 20]
        draft = try XCTUnwrap(draft.enriched(with: result, requestedFor: draft))
        XCTAssertTrue(draft.countAsDrink)
        draft.countAsDrink = false
        XCTAssertNil(try XCTUnwrap(draft.food).nutrients[.fluidsMl])
        XCTAssertTrue(draft.canUseServingVolumeForDrink)
        draft.countAsDrink = true
        XCTAssertEqual(draft.food?.publishedQuality?["fluidsMl"], 225)
    }

    func testManualServingVolumeCountsOnlyWhenExplicitlyMarkedAsDrink() throws {
        var draft = FoodDraft(Food(name: "Tea", kcal: 0, multiplier: 0.5, servingCount: 2))
        draft.millilitresPerServing = "250"
        XCTAssertTrue(draft.canUseServingVolumeForDrink)
        XCTAssertFalse(draft.countAsDrink)
        XCTAssertNil(try XCTUnwrap(draft.food).nutrients[.fluidsMl])
        draft.countAsDrink = true
        XCTAssertEqual(draft.additionalNutritionText(for: .quality(.fluidsMl)), "250")
        XCTAssertEqual(draft.food?.publishedQuality?["fluidsMl"], 500)
        XCTAssertNil(draft.food?.publishedQuality?["waterMl"])
        draft = try JSONDecoder().decode(FoodDraft.self, from: JSONEncoder().encode(draft))
        draft.millilitresPerServing = "300"
        draft.quantity = "0.5"
        XCTAssertEqual(draft.additionalNutritionText(for: .quality(.fluidsMl)), "150")
        draft.countAsDrink = false
        XCTAssertNil(try XCTUnwrap(draft.food).nutrients[.fluidsMl])
        draft.countAsDrink = true
        draft.setAdditionalNutrition("100", for: .quality(.fluidsMl))
        XCTAssertFalse(draft.countAsDrink)
        draft.millilitresPerServing = "400"
        XCTAssertEqual(draft.additionalNutritionText(for: .quality(.fluidsMl)), "100")
        XCTAssertEqual(draft.food?.publishedQuality?["fluidsMl"], 400)
    }
}

final class CompactPortionTests: XCTestCase {
    private let sandwich = FoodCountUnit(singular: "sandwich", plural: "sandwiches")
    private let cookie = FoodCountUnit(singular: "cookie", plural: "cookies")

    func testCountAndWeightEditOneSelectionAndPreserveReferenceMass() throws {
        let item = Food(name: "Chicken sandwich", kcal: 420, protein: 28, fat: 16, carbs: 41, fiber: 4,
                        servingCount: 1, gramsPerServing: 180, portionWeightEstimated: true, countUnit: sandwich)
        var draft = FoodDraft(item)
        XCTAssertEqual(item.compactPortion, "1 sandwich · ≈180 g")
        XCTAssertEqual(draft.compactPresets.smaller.label, "½ sandwich")
        XCTAssertEqual(sandwich.display(1.001), "1 sandwich")
        draft.selectCompactFraction(0.5)
        XCTAssertEqual(draft.compactCount, "0.5")
        XCTAssertEqual(draft.compactWeight, "90")
        XCTAssertEqual(draft.food?.compactPortion, "½ sandwich · ≈90 g")
        XCTAssertEqual(draft.portionNutritionText(for: .kcal, editing: false), "210")
        XCTAssertEqual(draft.portionNutritionText(for: .carbs, editing: false), "21")
        XCTAssertEqual(draft.portionNutritionText(for: .carbs, editing: false, roundMacros: false), "20.5")
        XCTAssertEqual(draft.portionNutritionText(for: .fiber, editing: false), "2")
        draft.compactWeight = ""
        XCTAssertNil(draft.food)
        XCTAssertEqual(draft.compactCount, "")
        draft.compactWeight = "45"
        XCTAssertEqual(draft.compactCount, "0.25")
        XCTAssertEqual(draft.food?.compactPortion, "¼ sandwich · ≈45 g")
        draft.compactCount = "1,"
        XCTAssertEqual(draft.compactCount, "1,")
        draft.compactCount = "1,5"
        XCTAssertEqual(draft.compactWeight, "270")
        XCTAssertEqual(draft.compactCountUnit, "sandwiches")
        let saved = try XCTUnwrap(draft.food)
        XCTAssertEqual(saved.compactPortion, "1½ sandwiches · ≈270 g")
        XCTAssertEqual(saved.gramsPerServing, 180)
        XCTAssertEqual([saved].total(\.protein).value, 42)
        draft.selectCompactFraction(1)
        XCTAssertEqual(draft.food, item)
    }

    func testLooseAndPackedItemsScaleOnlyOnceAndSurviveSharing() throws {
        let loose = Food(name: "Chocolate chip cookies", kcal: 360, servingCount: 5, gramsPerServing: 15,
                         portionWeightEstimated: true, countUnit: cookie)
        let packed = Food(name: "Chocolate chip cookies", kcal: 360, servingCount: 1, gramsPerServing: 75,
                          portionWeightEstimated: true, piecesPerServing: 5, countUnit: cookie)
        for item in [loose, packed] {
            var draft = FoodDraft(item)
            XCTAssertEqual(draft.compactCountBasis, item.piecesPerServing == nil ? .serving : .piece)
            XCTAssertEqual(item.compactPortion, "5 cookies · ≈75 g")
            XCTAssertEqual(item.portionDisplay, "5 cookies")
            XCTAssertTrue(draft.selectUnit(.grams))
            XCTAssertEqual(draft.food?.portionDisplay, "75 g")
            XCTAssertEqual(draft.compactPresets.smaller.label, "2½ cookies")
            draft.selectCompactFraction(0.5)
            XCTAssertEqual(draft.compactCount, "2.5")
            XCTAssertEqual(draft.compactWeight, "37.5")
            draft.compactCount = "1"
            XCTAssertEqual(draft.compactCountUnit, "cookie")
            let saved = try XCTUnwrap(draft.food)
            let received = try SharedFood.decode(SharedFood.data(for: saved))
            XCTAssertEqual(received.compactPortion, "1 cookie · ≈15 g")
            XCTAssertEqual(received.portionDisplay, "1 cookie")
            XCTAssertEqual([received].total(\.kcal).value, 72)
            let restored = try JSONDecoder().decode(FoodDraft.self, from: JSONEncoder().encode(draft))
            XCTAssertEqual(restored.food, saved)
        }
    }

    func testOnlyKnownLegacyCountsOrMeasurementsAreShown() {
        let old = Food(name: "Ham and cheese wrap", portion: "1 wrap", multiplier: 0.5,
                       servingCount: 1, gramsPerServing: 280, portionWeightEstimated: true)
        XCTAssertEqual(old.compactPortion, "½ wrap · ≈140 g")
        for description in ["", "1 serving", "1 large", "1 of 2", "2 slices of bread", "1 g", "5 cookies"] {
            let item = Food(name: "Rice", portion: description, servingCount: 1, gramsPerServing: 150)
            XCTAssertNil(FoodDraft(item).compactCountBasis)
            XCTAssertEqual(item.compactPortion, "150 g")
        }
        XCTAssertEqual(Food(name: "Tea", millilitresPerServing: 120).compactPortion, "120 mL")
        XCTAssertEqual(Food(name: "Soup", portion: "1 serving").compactPortion, "Full amount")
        XCTAssertEqual(Food(name: "Apple", servingCount: 1,
                            countUnit: FoodCountUnit(singular: "apple", plural: "apples")).compactPortion, "1 apple")
    }

    func testCorrectionKeepsUnchangedUnitsAndCanReplaceAPackWithLoosePieces() throws {
        let item = Food(name: "Pack", kcal: 360, servingCount: 1, gramsPerServing: 75,
                        piecesPerServing: 5, countUnit: cookie)
        let draft = FoodDraft(item)
        let update = try XCTUnwrap(draft.correction("Oat cookies", summary: ""))
        let revised = try XCTUnwrap(draft.corrected(with: Food(name: "Oat cookies", kcal: 350), request: update))
        XCTAssertEqual(revised.food?.compactPortion, "5 cookies · 75 g")
        let recount = try XCTUnwrap(draft.correction("Only two loose cookies", summary: ""))
        let pair = Food(name: "Cookies", kcal: 144, servingCount: 2, gramsPerServing: 15, countUnit: cookie)
        let corrected = try XCTUnwrap(draft.corrected(with: pair, request: recount, quantityChanged: true))
        XCTAssertEqual(corrected.food?.compactPortion, "2 cookies · 30 g")

        var withoutWeight = pair
        withoutWeight.gramsPerServing = nil
        let inferred = try XCTUnwrap(draft.corrected(with: withoutWeight, request: recount, quantityChanged: true))
        XCTAssertEqual(inferred.food?.compactPortion, "2 cookies · 30 g")
    }

    func testCorrectionCannotCountBothLooseCookiesAndABox() throws {
        let box = Food(name: "Oat cookies", kcal: 350, servingCount: 1, gramsPerServing: 75,
                       piecesPerServing: 5, countUnit: cookie)
        for grams: Double? in [15, nil] {
            var draft = FoodDraft(Food(name: "Cookies", kcal: 360, servingCount: 5, gramsPerServing: grams,
                                      countUnit: cookie))
            draft.compactCount = "2"
            let request = try XCTUnwrap(draft.correction("Oat cookies", summary: ""))
            var revised = try XCTUnwrap(draft.corrected(with: box, request: request))
            XCTAssertEqual(revised.food?.compactPortion, "2 cookies · 30 g")
            revised.selectCompactFraction(1)
            XCTAssertEqual(revised.food?.compactPortion, "5 cookies · 75 g")
            XCTAssertEqual(revised.food?.gramsPerServing, 15)
            XCTAssertNil(revised.food?.piecesPerServing)
        }
    }

    func testAddingACountToALegacyWeightKeepsTheTotal() throws {
        let draft = FoodDraft(Food(name: "Cookies", kcal: 350, gramsPerServing: 75))
        let request = try XCTUnwrap(draft.correction("Oat cookies", summary: ""))
        let counted = Food(name: "Oat cookies", kcal: 340, servingCount: 5, gramsPerServing: 15, countUnit: cookie)
        let revised = try XCTUnwrap(draft.corrected(with: counted, request: request))
        XCTAssertEqual(revised.food?.compactPortion, "5 cookies · 75 g")
        XCTAssertEqual(revised.food?.gramsPerServing, 15)
    }

    func testCanRestoreQuantityWhenServingWeightWasCleared() {
        var draft = FoodDraft(Food(name: "Rice", kcal: 180, gramsPerServing: 120))
        XCTAssertEqual(draft.compactUnit(), .grams)
        draft.compactWeight = "60"
        draft.gramsPerServing = ""
        XCTAssertNil(draft.food)
        XCTAssertEqual(draft.compactUnit(choosing: .grams), .serving)
        draft.selectCompactFraction(1)
        XCTAssertEqual(draft.food?.multiplier, 1)

        var drink = FoodDraft(Food(name: "Tea", kcal: 0, millilitresPerServing: 200))
        drink.quantity = ""
        XCTAssertEqual(drink.compactUnit(), .millilitres)
        drink.setSelectedAmount("150", in: drink.compactUnit())
        XCTAssertEqual(drink.food?.compactPortion, "150 mL")
        XCTAssertEqual(drink.food?.multiplier, 0.75)
    }

    func testLegacyCountTracksTheEditedDescription() {
        var draft = FoodDraft(Food(name: "Lunch", portion: "1 wrap", kcal: 180, gramsPerServing: 120))
        draft.portion = "1 sandwich"
        XCTAssertEqual(draft.compactCountUnit, "sandwich")
        XCTAssertEqual(draft.compactPresets.smaller.label, "½ sandwich")
        XCTAssertEqual(draft.food?.compactPortion, "1 sandwich · 120 g")
    }
}
