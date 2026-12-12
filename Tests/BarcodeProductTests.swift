import XCTest
@testable import Ainsi

@MainActor final class BarcodeTorchTests: XCTestCase {
    func testOnlyReleaseLightEnabledByThisScanner() {
        var requests = [Bool]()
        let torch = BarcodeTorch { requests.append($0) }
        torch.turnOff()
        XCTAssertTrue(requests.isEmpty)
        torch.toggle()
        XCTAssertTrue(torch.isOn)
        torch.turnOff()
        torch.turnOff()
        XCTAssertFalse(torch.isOn)
        XCTAssertEqual(requests, [true, false])
    }

    func testConfigurationFailureKeepsLastKnownStateAndAllowsRetry() {
        var blocked = true
        let torch = BarcodeTorch { _ in
            if blocked { throw CocoaError(.userCancelled) }
        }
        torch.toggle()
        XCTAssertFalse(torch.isOn)
        XCTAssertTrue(torch.failed)
        blocked = false
        torch.toggle()
        XCTAssertTrue(torch.isOn)
        XCTAssertFalse(torch.failed)
        blocked = true
        torch.turnOff()
        XCTAssertTrue(torch.isOn)
        XCTAssertTrue(torch.failed)
        blocked = false
        torch.turnOff()
        XCTAssertFalse(torch.isOn)
        XCTAssertFalse(torch.failed)
    }
}

final class BarcodeProductTests: XCTestCase {
    private let code = "5010029000016"

    private func parse(_ nutrients: String, fields: String = "") throws -> Food? {
        let json = #"{"status":1,"code":"\#(code)","product":{"product_name":"Cereal","brands":"Oak Farm",\#(fields)"nutriments":{\#(nutrients)}}}"#
        return try BarcodeProduct.parse(Data(json.utf8), code: code)
    }

    func testIngredientsForModel() throws {
        let food = try XCTUnwrap(parse(#""energy-kcal_100g":340"#, fields: #""ingredients_text":"Hafer","ingredients_text_en":"Oats, salt","#))
        XCTAssertEqual(food.productIngredients, "Oats, salt")
    }

    func testServingUsesOneBasisAndConvertsBackTo100g() throws {
        let food = try XCTUnwrap(parse(#""energy-kcal_100g":354,"proteins_100g":"11","carbohydrates_100g":68,"fat_100g":2,"salt_100g":0.28,"sugars_100g":0,"saturated-fat_100g":0.6,"energy-kcal_serving":135"#,
                                       fields: #""serving_quantity":38,"serving_quantity_unit":"g","serving_size":"2 biscuits (38 g)","#))
        XCTAssertTrue(food.name.contains("Cereal"))
        XCTAssertTrue(food.name.contains("Oak Farm"))
        XCTAssertEqual(food.sourceType, "openfoodfacts")
        XCTAssertEqual(food.sourceURL, "https://world.openfoodfacts.org/product/" + code)
        XCTAssertEqual(food.gramsPerServing, 38)
        XCTAssertNil(food.millilitresPerServing)
        XCTAssertEqual(try XCTUnwrap(food.kcal), 134.52, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(food.protein), 4.18, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(food.sodium), 42.56, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(food.saturatedFat), 0.228, accuracy: 0.001)
        XCTAssertEqual(food.sugars, 0)
        XCTAssertNil(food.fiber)
        var draft = FoodDraft(food)
        XCTAssertTrue(draft.selectUnit(.grams))
        XCTAssertEqual(draft.quantity, "38")
        draft.quantity = "100"
        XCTAssertEqual(try XCTUnwrap(draft.food?.multiplier) * 134.52, 354, accuracy: 0.001)
    }

    func testDrinkUsesVolumeAndNormalizedSodiumInGramsEvenIfLabelUsesMg() throws {
        let food = try XCTUnwrap(parse(#""energy-kcal_100g":44,"sodium_100g":0.004,"sodium_unit":"mg","salt_100g":0.01"#,
                                       fields: #""nutrition_data_per":"100g","serving_size":"1 can (330 ml)","product_quantity_unit":"ml","#))
        XCTAssertEqual(food.millilitresPerServing, 330)
        XCTAssertNil(food.gramsPerServing)
        XCTAssertEqual(try XCTUnwrap(food.kcal), 145.2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(food.sodium), 13.2, accuracy: 0.001)
    }

    func testMicronutrientsUseNormalizedGramsAndScaleToOneDrink() throws {
        let food = try XCTUnwrap(parse(#""energy-kcal_100g":45,"calcium_100g":0.12,"calcium_unit":"mg","potassium_100g":0.15,"magnesium_100g":0.012,"iron_100g":"0.0003","vitamin-d_100g":0.000001,"vitamin-d_unit":"µg","vitamin-b12_100g":4e-7,"caffeine_100g":0"#,
                                       fields: #""serving_size":"250 ml","#))
        let quality = try XCTUnwrap(food.publishedQuality)
        for (key, expected) in ["calciumMg": 300.0, "potassiumMg": 375, "magnesiumMg": 30,
                                "ironMg": 0.75, "vitaminDUg": 2.5, "vitaminB12Ug": 1, "caffeineMg": 0] {
            XCTAssertEqual(try XCTUnwrap(quality[key]), expected, accuracy: 0.000001, key)
        }
        XCTAssertNil(food.quality)
    }

    func testMicronutrientsSkipUnknownValuesAndNeverMixBases() throws {
        let food = try XCTUnwrap(parse(#""energy-kcal_serving":12,"caffeine_serving":0.08,"iron_100g":0.01,"calcium_serving":false,"magnesium_serving":-1,"vitamin-b12_serving":"NaN","potassium_serving":0.002,"potassium_modifier":"<""#,
                                       fields: #""nutrition_data_per":"serving","serving_size":"250 ml","#))
        XCTAssertEqual(food.publishedQuality, ["caffeineMg": 80])
        XCTAssertNil(try parse(#""energy-kcal_100g":10,"iron_value":8,"iron_unit":"mg""#)?.publishedQuality)
    }

    func testNoServingDoesNotAssumeTheWholePackageWasConsumed() throws {
        let food = try XCTUnwrap(parse(#""energy-kcal_100g":0,"fat_100g":0,"fiber_100g":0"#,
                                       fields: #""nutrition_data_per":"100ml","quantity":"2 l","#))
        XCTAssertEqual(food.millilitresPerServing, 100)
        XCTAssertEqual(food.portionUnit, .millilitres)
        XCTAssertEqual(food.kcal, 0)
        XCTAssertEqual(food.fiber, 0)
        XCTAssertNil(food.protein)
        XCTAssertNil(food.sodium)
    }

    func testServingOnlyRequiresExplicitBasisAndDoesNotInventMass() throws {
        let food = try XCTUnwrap(parse(#""energy-kcal_serving":132,"proteins_serving":8,"fat_100g":7"#,
                                       fields: #""nutrition_data_per":"serving","serving_size":"1 bar","#))
        XCTAssertEqual(food.kcal, 132)
        XCTAssertEqual(food.protein, 8)
        XCTAssertNil(food.fat)
        XCTAssertNil(food.gramsPerServing)
        XCTAssertNil(food.millilitresPerServing)
        XCTAssertNil(try parse(#""energy-kcal_serving":132"#))
    }

    func testInvalidMeasurementsDoNotCorruptTheFood() throws {
        let food = try XCTUnwrap(parse(#""energy-kj_100g":418.4,"proteins_100g":-1,"fiber_100g":true,"sugars_100g":"NaN","sodium_100g":10000,"fat_100g":38,"saturated-fat_100g":52"#,
                                       fields: #""serving_quantity":10000000,"serving_quantity_unit":"g","#))
        XCTAssertEqual(food.gramsPerServing, 100)
        XCTAssertEqual(try XCTUnwrap(food.kcal), 100, accuracy: 0.001)
        XCTAssertNil(food.protein)
        XCTAssertNil(food.sugars)
        XCTAssertNil(food.saturatedFat)
        XCTAssertNil(food.sodium)
        XCTAssertNil(food.fiber)
        XCTAssertNotNil(FoodDraft(food).food)
    }

    func testNotFoundMismatchedOrMissingCodeAndMissingEnergyHaveNoProduct() throws {
        XCTAssertNil(try BarcodeProduct.parse(Data(#"{"status":0}"#.utf8), code: code))
        for identity in [#""code":"12345678","#, #""code":"5010029000016","#] {
            let json = #"{"status":1,\#(identity)"product":{"code":"12345678","product_name":"Bar","nutriments":{"energy-kcal_100g":200}}}"#
            XCTAssertNil(try BarcodeProduct.parse(Data(json.utf8), code: code))
        }
        XCTAssertNil(try BarcodeProduct.parse(Data(#"{"status":1,"product":{"product_name":"Bar","nutriments":{"energy-kcal_100g":200}}}"#.utf8), code: code))
        XCTAssertNil(try parse(#""proteins_100g":23"#))
        XCTAssertNil(try parse(#""energy-kcal_100g":99999"#))
        XCTAssertThrowsError(try BarcodeProduct.parse(Data("bad response".utf8), code: code))
    }

    func testMacrosOnlyProductCanProceedToEnrichment() throws {
        let food = try XCTUnwrap(parse(#""proteins_100g":10,"fat_100g":22,"carbohydrates_100g":58"#,
                                       fields: #""serving_size":"50 g","#))
        XCTAssertEqual(food.kcal, 235)
        XCTAssertTrue(food.isEstimated("kcal"))
        XCTAssertFalse(food.isEstimated("protein"))
        XCTAssertTrue(FoodDraft(food).needsQualityEstimate)
        XCTAssertNil(try parse(#""proteins_100g":10,"fat_100g":22,"carbohydrates_serving":58"#))
    }

    func testLiveBarcode() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_BARCODE"] == "1", "Requires Open Food Facts access.")
        for id in [code, "5000159461122", "5000112548167"] {
            let found = try await BarcodeProduct.fetch(id)
            let item = try XCTUnwrap(found, id)
            XCTAssertNotNil(FoodDraft(item).food)
            XCTAssertEqual(item.sourceType, "openfoodfacts")
            XCTAssertNotNil(item.kcal)
            XCTAssertNotNil(item.protein)
            XCTAssertEqual(item.millilitresPerServing != nil, id == "5000112548167")
            print("Barcode test", id, item.name, item.portion, item.kcal ?? -1)
        }
    }
}

#if targetEnvironment(simulator)
import UIKit

extension BarcodeProductTests {
    @MainActor func testLivePrintedLabel() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_LABEL"] == "1", "Uses ChatGPT plan allowance.")
        let label = UIGraphicsImageRenderer(size: CGSize(width: 580, height: 500)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 580, height: 500))
            let rows = ["Oat crackers", "Typical nutrition per 100 g", "Energy    1700 kJ / 406 kcal",
                        "Fat        14 g", "Carbohydrate       57 g", "Fibre       6 g", "Protein       10 g", "Salt       1.2 g"]
            for (index, row) in rows.enumerated() {
                (row as NSString).draw(at: CGPoint(x: 24, y: 16 + 56 * index),
                                       withAttributes: [.font: UIFont.systemFont(ofSize: 30), .foregroundColor: UIColor.black])
            }
        }
        let result = try await Analyzer.readProductLabel(images: [CapturePhoto(image: label).jpeg], note: "", country: "GB")
        let item = try XCTUnwrap(result.items.first)
        XCTAssertEqual(item.sourceType, "label")
        XCTAssertEqual(item.gramsPerServing, 100)
        XCTAssertEqual(item.kcal, 406)
        XCTAssertEqual(item.protein, 10)
        XCTAssertEqual(item.sodium, 480)
    }
}
#endif
