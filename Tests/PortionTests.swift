import XCTest
@testable import Ritm

final class PiecePortionTests: XCTestCase {
    private let root = "https://www.mcdonalds.com/gb/en-gb/product/"
    private var box: Food {
        Food(name: "20 Chicken McNuggets® Sharebox®", kcal: 900, protein: 60,
             sourceURL: root + "20-chicken-mcnuggets-sharebox.html", sourceType: "verified",
             servingCount: 1, gramsPerServing: 360, portionWeightEstimated: true)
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
        XCTAssertEqual(logged.sourceType, "verified")
        XCTAssertEqual(logged.portionDisplay, "6 pieces")
        XCTAssertEqual([logged].total(\.protein).value, 18)
        draft = FoodDraft(logged)
        draft.name = "Nuggets"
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
        order[0].isExcluded = false
        XCTAssertTrue(order[0].selectUnit(.piece))
        XCTAssertEqual(order[0].quantity, "40")
        order[0].quantity = "6"
        let resumed = try JSONDecoder().decode([FoodDraft].self, from: JSONEncoder().encode(order))
        let eaten = resumed.selectedDrafts.compactMap(\.food)
        XCTAssertEqual(eaten.first?.multiplier, 0.15)
        XCTAssertEqual(eaten.total(\.kcal).value, 270)
        XCTAssertEqual(eaten.first?.portionDisplay, "6 pieces")
    }

    func testPiecesRequireMatchingTableHeadingAndProductPage() throws {
        for count in [6, 9] {
            var item = box
            item.name = "\(count) Piece Chicken McNuggets®"
            item.sourceURL = root + "chicken-mcnuggets-\(count)-pieces.html"
            var draft = FoodDraft(item)
            XCTAssertTrue(draft.selectUnit(.piece))
            XCTAssertEqual(draft.quantity, String(count))
        }
        for name in ["Chicken McNuggets", "9 Piece Chicken McNuggets", "20 g Chicken McNuggets",
                     "20 Chicken McNuggets Sharebox with dips", "PP Skinny Pepperoni (60g P)"] {
            var item = box
            item.name = name
            XCTAssertFalse(FoodDraft(item).availableUnits.contains(.piece))
        }
        for source in ["unknown", "manual", "menu", "estimate", "official"] {
            var item = box
            item.sourceType = source
            var draft = FoodDraft(item)
            draft.kcal = "910"
            XCTAssertFalse(FoodDraft(try XCTUnwrap(draft.food)).availableUnits.contains(.piece))
        }
        var item = box
        item.sourceURL = root + "chicken-mcnuggets-9-pieces.html"
        XCTAssertFalse(FoodDraft(item).availableUnits.contains(.piece))
        item.sourceURL = nil
        XCTAssertFalse(FoodDraft(item).availableUnits.contains(.piece))
    }
}

final class PortionTests: XCTestCase {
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

    func testSharedOrderStartsEmptyAndKeepsOnlyChosenQuantitiesThroughRemovalAndRelaunch() throws {
        let items = [Food(name: "Burgers", kcal: 970, servingCount: 2), Food(name: "Fries", kcal: 320),
                     Food(name: "Unidentified dip")]
        var order = FoodDraft.recognized(items)
        XCTAssertTrue(order.selectedDrafts.isEmpty)
        order[0].isExcluded = false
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
