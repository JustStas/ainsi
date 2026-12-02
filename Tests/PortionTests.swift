import XCTest
@testable import Ritm

final class PortionTests: XCTestCase {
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
