import XCTest
@testable import Ainsi

final class MenuTests: XCTestCase {
    @MainActor func testStreamResumesAfterGrantEndsWithoutLosingPartialText() async throws {
        let pause = AnalysisPause()
        var resumed = false
        pause.pause()
        let task = Task { @MainActor in
            try await AnalysisPause.$current.withValue(pause) {
                var stream = ResponseStream()
                try stream.consume(#"data: {"type":"response.output_text.delta","delta":"hel"}"#)
                try await AnalysisPause.checkpoint()
                resumed = true
                try stream.consume(#"data: {"type":"response.output_text.delta","delta":"lo"}"#)
                try stream.consume(#"data: {"type":"response.completed"}"#)
                return try stream.finish()
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(resumed)
        pause.resume()
        let result = try await task.value
        XCTAssertEqual(result, "hello")
    }

    @MainActor func testManualStopCancelsPausedRequest() async throws {
        let pause = AnalysisPause()
        pause.pause()
        let task = Task { @MainActor in
            try await AnalysisPause.$current.withValue(pause) {
                try await AnalysisPause.checkpoint()
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        pause.resume()
        do {
            try await task.value
            XCTFail("Stop must not continue a paused analysis")
        } catch is CancellationError {}
    }

    func testNearbySearchMatchesNameAndAddressWithoutChangingDistanceOrder() {
        let near = Venue(name: "Zoe’s Café", city: "", country: "", website: "", address: "King’s Road 8", distance: 20)
        let other = Venue(name: "Bakery", city: "", country: "", website: "", address: "High Street 10", distance: 50)
        let far = Venue(name: "Art Cafe", city: "", country: "", website: "", address: "High Street 12", distance: 90)
        let venues = [near, other, far]

        XCTAssertEqual(Venue.matches(venues, query: "CAFE").map(\.id), [near.id, far.id])
        XCTAssertEqual(Venue.matches(venues, query: "zoes").map(\.id), [near.id])
        XCTAssertEqual(Venue.matches(venues, query: "kings road").map(\.id), [near.id])
        XCTAssertEqual(Venue.matches(venues, query: "  HIGH,  café ").map(\.id), [far.id])
        XCTAssertEqual(Venue.matches(venues, query: "  - ").map(\.id), [near.id, other.id, far.id])
        XCTAssertTrue(Venue.matches(venues, query: "bakery kings").isEmpty)
    }

    private func completedSearch(_ url: String) throws -> ResponseStream {
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_item.done","item":{"type":"web_search_call","status":"completed","action":{"url":"\#(url)"}}}"#)
        return stream
    }

    func testInferredVenueCanUseCitedOfficialNutritionInDifferentMarkets() async throws {
        for (venue, country, url) in [
            ("Silver Spoon", "GB", "https://menu.silverspoon.co.uk/nutrition.pdf"),
            ("Green Garden", "US", "https://www.greengarden.com/menu/soup"),
            ("Petit Bol", "FR", "https://petitbol.fr/carte")
        ] {
            let line = Analyzer.Line(name: "Soup", restaurant: venue, market: country, sourceURL: url,
                                     sourceType: "official", quantity: 1, standard: true, estimatedFields: [],
                                     kcal: 240, protein: 12, fat: 8, carbs: 30, fiber: 4)
            let item = await Analyzer.review(line, restaurant: "", country: country, stream: try completedSearch(url))
            XCTAssertEqual(item.restaurant, venue)
            XCTAssertEqual(item.sourceURL, url)
            XCTAssertEqual(item.sourceType, "official")
            XCTAssertEqual([item.kcal, item.protein, item.fat, item.carbs, item.fiber], [240, 12, 8, 30, 4])
            XCTAssertEqual(item.estimatedFields, [])
        }
    }

    func testKnownVenueCanUseNutritionSubdomainEvenWhenBrandAndSiteDiffer() async throws {
        let url = "https://menus.kitchens.example/nutrition.pdf"
        let json = #"{"name":"Lunch bowl","market":"AU","quantity":2,"standard":true,"sourceType":"official","sourceURL":"\#(url)","kcal":842,"protein":44,"fat":40,"carbs":74,"estimatedFields":[],"extras":{"basis":"serving","saturatedFatG":3.2,"sugarsG":5.4,"saltG":1.34}}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "Harbour Cafe", country: "AU",
                                         stream: try completedSearch(url), website: "https://www.kitchens.example/harbour")
        XCTAssertEqual(item.sourceType, "official")
        XCTAssertEqual(item.kcal, 842, "Line totals already include the listed quantity")
        XCTAssertEqual(item.saturatedFat, 6.4)
        XCTAssertEqual(item.sugars, 10.8)
        XCTAssertEqual(item.sodium, 1072)
    }

    func testQuotedScreenshotNutritionSurvivesAnUnconfirmedMenuLink() async throws {
        let url = "https://unrelated.example/cafe"
        let line = Analyzer.Line(name: "Rice bowl", restaurant: "Garden Cafe", market: "GB", sourceURL: url,
                                 sourceType: "label", quantity: 1, estimatedFields: ["fiber"],
                                 kcal: 450, protein: 26, fat: 14, carbs: 55, fiber: 6)
        let item = await Analyzer.review(line, restaurant: "Garden Cafe", country: "GB",
                                         stream: try completedSearch("https://other.example/menu"), hasImages: true)
        XCTAssertEqual(item.sourceType, "label")
        XCTAssertNil(item.sourceURL)
        XCTAssertEqual([item.kcal, item.protein, item.fat, item.carbs, item.fiber], [450, 26, 14, 55, 6])
        XCTAssertEqual(item.estimatedFields, ["fiber"])
    }

    func testCustomOrderCannotUseStandardRecipeNumbers() async throws {
        let url = "https://oakgrill.example/menu"
        let line = Analyzer.Line(name: "Sandwich without cheese", restaurant: "Oak Grill", market: "GB",
                                 sourceURL: url, sourceType: "official", quantity: 1, standard: false,
                                 estimatedFields: ["protein"], kcal: 500, protein: 20)
        let item = await Analyzer.review(line, restaurant: "Oak Grill", country: "GB", stream: try completedSearch(url))
        XCTAssertNil(item.kcal)
        XCTAssertEqual(item.protein, 20)
        XCTAssertTrue(item.isEstimated("protein"))
    }

    func testCitedPageMustMatchVenueAndVariant() async throws {
        let url = "https://oakgrill.example/menu"
        let stream = try completedSearch(url)
        var line = Analyzer.Line(name: "Sandwich", restaurant: "Oak Grill", market: "GB", sourceURL: url,
                                 sourceType: "official", quantity: 1, standard: true, kcal: 500)
        let wrongVenue = await Analyzer.review(line, restaurant: "Pine Grill", country: "GB", stream: stream)
        XCTAssertNil(wrongVenue.kcal)
        line.versionConflict = true
        let otherSize = await Analyzer.review(line, restaurant: "Oak Grill", country: "GB", stream: stream)
        XCTAssertNil(otherSize.kcal)
    }

    func testInvalidSourceURLCannotSupplyPublishedNumbers() async throws {
        for url in ["http://oakgrill.example/menu",
                    "https://unrelated.example@oakgrill.example/menu", "https://oakgrill.example:443/menu"] {
            let line = Analyzer.Line(name: "Lunch", restaurant: "Oak Grill", market: "GB", sourceURL: url,
                                     sourceType: "official", quantity: 1, standard: true, kcal: 380)
            let item = await Analyzer.review(line, restaurant: "Oak Grill", country: "GB",
                                             stream: try completedSearch(url), website: "https://oakgrill.example")
            XCTAssertNil(item.kcal, url)
            XCTAssertNil(item.sourceURL, url)
        }
    }

    func testIngredientOnlyMenuRetainsEstimatedNutritionAndItsSource() async throws {
        let url = "https://oakgrill.example/dinner.pdf"
        let line = Analyzer.Line(name: "Flatbread", restaurant: "Oak Grill", market: "GB", sourceURL: url,
                                 sourceType: "menu", note: "Cheese and tomato on a thin base.", quantity: 1,
                                 standard: true, estimatedFields: ["kcal", "protein", "fat", "carbs", "fiber"],
                                 kcal: 380, protein: 15, fat: 12, carbs: 53, fiber: 3)
        let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: try completedSearch(url))
        XCTAssertEqual(item.sourceType, "menu")
        XCTAssertEqual(item.sourceURL, url)
        XCTAssertEqual(item.kcal, 380)
        XCTAssertEqual(item.estimatedFields, line.estimatedFields)
        XCTAssertTrue(item.note.contains("tomato"))
    }
}

extension MenuTests {
    func testIngredientEstimatesAreLineTotalsAndNeverAddedTwice() async throws {
        let json = """
        {"name":"Toast","quantity":2,"sourceType":"label","kcal":240,"protein":6,"fat":8,"carbs":36,
         "ingredients":[{"name":"Bread","grams":70,"kcal":180,"protein":6,"fat":2,"carbs":36,"fiber":4},
                        {"name":"Butter","grams":8,"kcal":58,"protein":0,"fat":6,"carbs":0}]}
        """
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var food = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertEqual(food.ingredients?.map(\.name), ["Bread", "Butter"])
        XCTAssertEqual(food.ingredients?.first?.grams, 70)
        XCTAssertEqual(food.ingredients?.first?.fiber, 4)
        XCTAssertEqual(food.ingredients?.last?.kcal, 58)
        XCTAssertFalse(food.isEstimated("kcal"))
        food.multiplier = 0.5
        XCTAssertEqual([food].total(\.kcal).value, 120)
        XCTAssertEqual(try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(food)), food)
    }

    func testMalformedIngredientsCannotBreakAnalysisOrSavedDiary() async throws {
        let json = """
        {"name":"Soup","sourceType":"estimate","kcal":150,"ingredients":[null,"bad",
         {"name":" ","kcal":0,"protein":0,"fat":0,"carbs":0},
         {"name":"Oil","kcal":-1,"protein":0,"fat":4,"carbs":0},
         {"name":"Salt","kcal":0,"protein":0,"fat":0},
         {"name":"Beans","kcal":150,"protein":10,"fat":2,"carbs":23}]}
        """
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let food = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertEqual(food.ingredients?.map(\.name), ["Beans"])
        XCTAssertEqual(food.kcal, 150)
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(food)) as? [String: Any])
        for invalid in [nil, "unavailable", []] as [Any?] {
            saved["ingredients"] = invalid
            let restored = try JSONDecoder().decode(Food.self, from: JSONSerialization.data(withJSONObject: saved))
            XCTAssertNil(restored.ingredients)
            XCTAssertEqual(restored.kcal, 150)
        }
    }

    func testCorrectionKeepsOriginalInputsAndSelectedFoodSeparate() throws {
        let food = Food(name: "Soup", kcal: 200, multiplier: 0.5, servingCount: 2)
        let correction = FoodCorrection(current: food, comment: "No oil", previousComments: ["Add beans"], summary: "Lunch")
        let input = try Analyzer.requestInput(images: [Data([1])], note: "Soup and bread", restaurant: "Roma",
                                              country: "GB", city: "London", website: "", correction: correction)
        XCTAssertEqual(input.content.map { $0["type"] }, ["input_text", "input_image"])
        let data = Data(try XCTUnwrap(input.content.first?["text"]).utf8)
        let context = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(context["note"] as? String, "Soup and bread")
        let update = try XCTUnwrap(context["correction"] as? [String: Any])
        XCTAssertEqual(update["previousComments"] as? [String], ["Add beans"])
        XCTAssertEqual(update["comment"] as? String, "No oil")
        XCTAssertEqual(update["summary"] as? String, "Lunch")
        let current = try XCTUnwrap(update["current"] as? [String: Any])
        XCTAssertEqual(current["name"] as? String, "Soup")
        XCTAssertEqual(current["multiplier"] as? Double, 0.5)
        XCTAssertEqual(current["kcal"] as? Double, 200)
    }

    func testCorrectionRequiresOneUsableReplacement() async throws {
        let soup = Analyzer.Line(name: "Soup", sourceType: "estimate", quantity: 1, kcal: 120, protein: 5, fat: 4, carbs: 16)
        for lines in [[], [soup, soup], [Analyzer.Line(name: "Unknown")], [Analyzer.Line(name: " ", sourceType: "estimate", kcal: 10)]] {
            do {
                _ = try await Analyzer.reviewItems(lines, restaurant: "", country: "GB", stream: ResponseStream(),
                                                   website: "", hasImages: false, isCorrection: true)
                XCTFail("An ambiguous or empty correction must keep the current result intact")
            } catch { }
        }
        let result = try await Analyzer.reviewItems([soup], restaurant: "", country: "GB", stream: ResponseStream(),
                                                    website: "", hasImages: false, isCorrection: true)
        XCTAssertEqual(result.first?.kcal, 120)
    }
}

extension MenuTests {
    func testCustomRecipeCorrectionDoesNotReapplyStandardMenuNutrition() async throws {
        let json = """
        {"name":"Grilled sandwich","quantity":1,"market":"GB","standard":true,"sourceType":"official",
         "recipeChanged":true,"kcal":380,"protein":21,"fat":17,"carbs":35,
         "ingredients":[{"name":"Bun","kcal":145,"protein":5,"fat":2,"carbs":27}],
         "extras":{"basis":"serving","sugarsG":8}}
        """
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let result = try await Analyzer.reviewItems([line], restaurant: "Oak Grill", country: "GB", stream: ResponseStream(),
                                                    website: "", hasImages: true, isCorrection: true)
        let food = try XCTUnwrap(result.first)
        XCTAssertEqual(food.sourceType, "estimate")
        XCTAssertEqual(food.kcal, 380)
        XCTAssertTrue(food.isEstimated("protein"))
        XCTAssertEqual(food.ingredients?.first?.name, "Bun")
        XCTAssertNil(food.sugars)
    }
}

extension MenuTests {
    func testQualitySchemaRequiresSparseEstimatesForEveryFood() throws {
        typealias Object = [String: Any]
        let schema = try XCTUnwrap(MealSchema.format()["schema"] as? Object)
        let root = try XCTUnwrap(schema["properties"] as? Object)
        let rows = try XCTUnwrap(root["items"] as? Object)
        let row = try XCTUnwrap(rows["items"] as? Object)
        XCTAssertTrue((row["required"] as? [String])?.contains("quality") == true)
        let fields = try XCTUnwrap(row["properties"] as? Object)
        XCTAssertNotNil(fields["plantFoods"])
        XCTAssertEqual((fields["quantityChanged"] as? Object)?["type"] as? String, "boolean")
        let quality = try XCTUnwrap(fields["quality"] as? Object)
        XCTAssertEqual(quality["type"] as? String, "array")
        let entry = try XCTUnwrap(quality["items"] as? Object)
        XCTAssertEqual(entry["additionalProperties"] as? Bool, false)
        XCTAssertEqual(entry["required"] as? [String], ["amount", "key"])
        let properties = try XCTUnwrap(entry["properties"] as? [String: Object])
        XCTAssertEqual(properties["key"]?["enum"] as? [String], MealSchema.QualityKey.allCases.map(\.rawValue))
        XCTAssertEqual(properties["amount"]?["type"] as? String, "number")
    }

    func testQualityTotalsPreserveZerosAndMissingValuesAcrossCorrections() async throws {
        let json = """
        {"name":"Two bowls","sourceType":"estimate","quantity":2,"kcal":740,"fat":18,"carbs":100,
         "plantFoods":[" Chickpea ", "chickpea", "Red   Pepper", ""],
         "quality":{"legumesG":150,"fruitVegG":80,"saturatedFatG":3.8,"sodiumMg":650,
                    "freeSugarsG":0,"vitaminDUg":null,"vitaminB12Ug":0.9,"ironMg":3.2}}
        """
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var food = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertNil(food.saturatedFat)
        XCTAssertNil(food.sodium)
        XCTAssertEqual(food.plantFoods, ["chickpea", "red pepper"])
        XCTAssertEqual(food.quality?["legumesG"], 150)
        XCTAssertEqual(food.quality?["freeSugarsG"], 0)
        XCTAssertEqual(food.quality?["vitaminB12Ug"], 0.9)
        XCTAssertNil(food.quality?["vitaminDUg"])
        food.multiplier = 0.5
        let correction = FoodCorrection(current: food, comment: "No beans", previousComments: [], summary: "")
        let input = try Analyzer.requestInput(images: [], note: "", restaurant: "", country: "GB",
                                              city: "", website: "", correction: correction)
        let data = Data(try XCTUnwrap(input.content.first?["text"]).utf8)
        let context = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let revision = try XCTUnwrap(context["correction"] as? [String: Any])
        let current = try XCTUnwrap(revision["current"] as? [String: Any])
        XCTAssertEqual(current["quality"] as? [String: Double], food.quality)
    }

    func testBadQualityFieldsDoNotInvalidateMainNutrition() async throws {
        let json = """
        {"name":"Sandwich","sourceType":"label","quantity":1,"kcal":380,"fat":17,"carbs":35,
         "extras":{"basis":"serving","sugarsG":8,"saltG":1.5},
         "quality":{"freeSugarsG":10,"saturatedFatG":20,"calciumMg":"unknown","potassiumMg":-1,
                    "fishG":0,"oilyFishG":50,"caffeineMg":1e8,"ultraProcessedKcal":800,"mystery":10}}
        """
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let food = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertEqual(food.quality, ["fishG": 0])
        XCTAssertEqual(food.sodium, 600)
        XCTAssertEqual(food.kcal, 380)
    }
}

extension MenuTests {
    func testBarcodeEnrichmentUsesOnlyProductDataAndOriginalBasis() throws {
        var food = Food(name: "Milk", kcal: 120, note: "PRIVATE_NOTE", multiplier: 0.25,
                        servingCount: 2, millilitresPerServing: 100)
        food.sourceURL = "https://example.org/PRIVATE_URL"
        food.productIngredients = "Milk, calcium"
        let input = try Analyzer.qualityInput(food)
        let body = input.payload(model: "test")
        XCTAssertNil(body["tools"])
        XCTAssertEqual(input.content.count, 1)
        let text = try XCTUnwrap(input.content.first?["text"])
        XCTAssertFalse(text.contains("PRIVATE"))
        XCTAssertFalse(text.contains("multiplier"))
        XCTAssertFalse(text.contains(food.id.uuidString))
        let entry = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(entry["ingredients"] as? String, "Milk, calcium")
        XCTAssertEqual(entry["servingMillilitres"] as? Double, 200)
        XCTAssertEqual(entry["kcal"] as? Double, 120)
    }

    func testBarcodeMergePreservesPublishedNutritionAndSelectedAmount() throws {
        var food = Food(name: "Peanut bar", kcal: 250, protein: 9, fat: 11, carbs: 27, sugars: 5,
                        sodium: 220, sourceType: "openfoodfacts", multiplier: 0.25,
                        servingCount: 2, gramsPerServing: 25)
        food.publishedQuality = ["ironMg": 0]
        food.quality = ["nutsG": 20]
        food.plantFoods = ["peanut"]
        let json = """
        {"name":"Peanut bar","quantity":1,"servingGrams":50,"kcal":250,"protein":2,"fiber":3,
         "quality":{"sodiumMg":600,"nutsG":40,"ironMg":3,"freeSugarsG":7,"magnesiumMg":60},
         "plantFoods":["peanut","oat"]}
        """
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let result = try Analyzer.mergeQuality([line], into: food)
        var expected = food
        expected.fiber = 3
        expected.estimatedFields = ["fiber"]
        expected.quality?["magnesiumMg"] = 60
        expected.rejectedQuality = ["freeSugarsG"] // 7 g free sugars exceeds the published 5 g total.
        XCTAssertNil(QualityReport.sum(.freeSugar, [result]).points)
        XCTAssertEqual(result, expected)
    }

    func testBarcodeMergeRejectsAmbiguousFoodAndChangedMeasurement() throws {
        let food = Food(name: "Milk", kcal: 72, servingCount: 1, millilitresPerServing: 120)
        let line = Analyzer.Line(name: "Milk", quantity: 1, kcal: 72, protein: 4, servingMillilitres: 120)
        XCTAssertThrowsError(try Analyzer.mergeQuality([line, line], into: food))
        XCTAssertThrowsError(try Analyzer.mergeQuality([], into: food))
        var changed = line
        changed.quantity = 2
        XCTAssertThrowsError(try Analyzer.mergeQuality([changed], into: food))
        changed = line
        changed.servingMillilitres = 100
        XCTAssertThrowsError(try Analyzer.mergeQuality([changed], into: food))
        changed = line
        changed.name = "Oat drink"
        XCTAssertThrowsError(try Analyzer.mergeQuality([changed], into: food))
    }
}

extension MenuTests {
    func testPackagedFoodUsesModelTotalsWithoutAddingIngredients() async throws {
        let row = FoodIngredient(name: "Chocolate", grams: 14, kcal: 76, protein: 1, fat: 5, carbs: 7)
        let url = "https://manufacturer.ru/product"
        for market in ["RU", "GB"] {
            let line = Analyzer.Line(name: "Wrapped chocolate", restaurant: "", market: market, sourceURL: url,
                                     sourceType: "menu", quantity: 1, standard: false, estimatedFields: ["fiber"],
                                     kcal: 76.44, protein: 0.9, fat: 5.1, carbs: 6.8, fiber: 0.5,
                                     servingGrams: 14, ingredients: [row])
            for stream in [ResponseStream(), try completedSearch(url)] {
                let food = await Analyzer.review(line, restaurant: "", country: "GB", stream: stream)
                XCTAssertEqual(food.kcal, 76.44)
                XCTAssertEqual(food.protein, 0.9)
                XCTAssertEqual(food.sourceURL, stream.searched ? url : nil)
                XCTAssertTrue(["kcal", "protein", "fat", "carbs", "fiber"].allSatisfy { food.isEstimated($0) })
                XCTAssertNotNil(FoodDraft(food).food)
            }
        }
    }

    func testPrintedValuesRemainPrimaryRegardlessOfCountry() async {
        let row = FoodIngredient(name: "Oat bar", grams: 30, kcal: 135, protein: 3, fat: 5, carbs: 20)
        let line = Analyzer.Line(name: "Oat bar", market: "FR", sourceType: "label", quantity: 1,
                                 estimatedFields: [], kcal: 130, servingGrams: 30, ingredients: [row])
        let food = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertEqual(food.kcal, 130)
        XCTAssertFalse(food.isEstimated("kcal"))
        XCTAssertNil(food.protein)
    }

    func testAlternateCountryDomainIsUsefulEvenWithLocalWebsiteSelected() async throws {
        let url = "https://oakgrill.fr/menu"
        let line = Analyzer.Line(name: "Sandwich", restaurant: "Oak Grill", market: "FR", sourceURL: url,
                                 sourceType: "official", quantity: 1, standard: true, kcal: 550)
        let food = await Analyzer.review(line, restaurant: "Oak Grill", country: "GB",
                                         stream: try completedSearch(url), website: "https://oakgrill.co.uk")
        XCTAssertEqual(food.kcal, 550)
        XCTAssertTrue(food.isEstimated("kcal"))
        XCTAssertEqual(food.sourceURL, url)
    }
}

extension MenuTests {
    func testExplicitNutrientFillPreservesPrintedValuesAndPortion() async throws {
        let original = Food(name: "Flatbread", kcal: 673, protein: 60, sourceType: "label", estimatedFields: [],
                            multiplier: 0.5, servingCount: 1)
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(#"{"name":"Flatbread","quantity":1,"kcal":673,"protein":22,"fat":21,"carbs":61,"fiber":4,"quality":[{"key":"sodiumMg","amount":460}]}"#.utf8))
        let result = [try Analyzer.mergeQuality([line], into: original)]
        XCTAssertEqual(result.first?.id, original.id)
        XCTAssertEqual(result.first?.kcal, 673)
        XCTAssertEqual(result.first?.protein, 60)
        XCTAssertEqual(result.first?.fat, 21)
        XCTAssertEqual(result.first?.quality?["sodiumMg"], 460)
        XCTAssertEqual(result.first?.estimatedFields, ["fat", "carbs", "fiber"])
        XCTAssertEqual(result.total(\.kcal).value, 336.5)
        var wrong = line
        wrong.name = "Other dish"
        XCTAssertThrowsError(try Analyzer.mergeQuality([wrong], into: original))
    }
}

extension MenuTests {
    func testOrderPromptPrioritisesFirstPartySourcesForEveryDish() throws {
        let input = try Analyzer.requestInput(images: [Data([1])], note: "Soup and cake",
                                              restaurant: "Corner Café", country: "GB", city: "", website: "")
        let prompt = try XCTUnwrap(input.payload(model: "test")["instructions"] as? String)
        XCTAssertTrue(prompt.contains("prefer the restaurant's own menu over delivery listings"))
        XCTAssertTrue(prompt.contains("check it for every item in the order"))
        XCTAssertTrue(prompt.contains("Use sourceType merchant only"))
    }

    func testReceiptModifiersStayWithEachUnitWhileDipsRemainSelectable() {
        XCTAssertTrue(Analyzer.instructions.contains("Apply each attached modifier to every unit on its parent line"))
        XCTAssertTrue(Analyzer.instructions.contains("standalone dip pot so it can be excluded"))
        XCTAssertFalse(Analyzer.instructions.contains("Keep extra toppings separate"))
    }

    func testExplicitPortionChangeSurvivesStructuredDecoding() throws {
        let json = #"{"name":"Rice","quantity":1,"quantityChanged":true,"servingGrams":180,"kcal":235}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let draft = FoodDraft(Food(name: "Rice", kcal: 130, servingCount: 1, gramsPerServing: 100, portionUnit: .grams))
        let request = try XCTUnwrap(draft.correction("It was 180 grams", summary: ""))
        let result = Food(name: line.name, kcal: line.kcal, servingCount: 1, gramsPerServing: line.servingGrams)
        let updated = try XCTUnwrap(draft.corrected(with: result, request: request, quantityChanged: line.quantityChanged == true))
        XCTAssertEqual(updated.quantity, "180")
        XCTAssertEqual(updated.food?.gramsPerServing, 180)
    }
}

extension MenuTests {
    func testCitedBakeryProductPagesKeepPublishedNutritionForFullAndHalfServings() async throws {
        for (name, path, kcal, protein, fat, carbs, fibre, fraction) in [
            ("Chicken Caesar Club", "smoked-chicken-caesar-club-whole", 1046.0, 42.0, 66.0, 62.0, 5.4, 0.5),
            ("Ham, Cheddar & Caramelised Onion Quiche", "ham-comte-cheese-leek-quiche", 666, 21, 44, 32, 3.2, 1.0)
        ] {
            let url = "https://gails.com/products/" + path
            let line = Analyzer.Line(name: name, restaurant: "GAIL's Bakery", market: "GB", sourceURL: url,
                                     sourceType: "official", quantity: 1, standard: true, estimatedFields: [],
                                     kcal: kcal, protein: protein, fat: fat, carbs: carbs, fiber: fibre)
            let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: try completedSearch(url))
            XCTAssertEqual(item.sourceType, "official", item.note)
            XCTAssertEqual(item.sourceURL, url)
            XCTAssertEqual([item.kcal, item.protein, item.fat, item.carbs, item.fiber], [kcal, protein, fat, carbs, fibre])
            var draft = FoodDraft(item)
            draft.quantity = String(fraction)
            let saved = try XCTUnwrap(draft.food)
            XCTAssertEqual(try XCTUnwrap(saved.kcal) * saved.multiplier, kcal * fraction)
        }
    }

    func testAgentCanUseAnExternallyHostedMenuForEachDish() async throws {
        let pdf = "https://static.group.example/files/nutrition.pdf#page=4"
        let page = "https://catalog.example/shops/12/toast"
        var stream = try completedSearch(String(pdf.prefix { $0 != "#" }))
        try stream.consume(#"data: {"type":"response.output_item.done","item":{"type":"web_search_call","status":"completed","action":{"type":"open_page","url":"\#(page)"}}}"#)
        let lines = [
            Analyzer.Line(name: "Tea", restaurant: "AB", market: "GB", sourceURL: pdf,
                          sourceType: "official", quantity: 1, standard: true, kcal: 10),
            Analyzer.Line(name: "Toast", restaurant: "AB", market: "GB", sourceURL: page,
                          sourceType: "menu", quantity: 1, standard: true, estimatedFields: ["protein"], kcal: 250, protein: 6)
        ]
        let items = try await Analyzer.reviewItems(lines, restaurant: "AB", country: "GB", stream: stream,
                                                   website: "https://ab.example", hasImages: false)
        XCTAssertEqual(items.map(\.sourceURL), [pdf, page])
        XCTAssertEqual(items.map(\.kcal), [10, 250])
        XCTAssertFalse(items[1].isEstimated("kcal"))
        XCTAssertTrue(items[1].isEstimated("protein"))
    }
}

final class MealPreviewTests: XCTestCase {
    private func send(_ chunk: String, to stream: inout ResponseStream) throws {
        let data = try JSONEncoder().encode(["type": "response.output_text.delta", "delta": chunk])
        try stream.consume("data: " + String(decoding: data, as: UTF8.self))
    }

    func testRecoverCompleteMealWhenCompletionEventWasLost() throws {
        var stream = ResponseStream()
        let meal = #"{"items":[{"name":"Tea","kcal":0}],"summary":"No milk"}"#
        try send(meal, to: &stream)
        XCTAssertEqual(stream.recoveredText(), meal)
        XCTAssertThrowsError(try stream.finish())
        try stream.consume(#"data: {"type":"response.completed"}"#)
        XCTAssertNil(stream.recoveredText())
    }

    func testRecoverOnlyClosedItemsAcrossEscapesAndNestedObjects() throws {
        var stream = ResponseStream()
        try send(#"{"foodCount":3,"foodNames":["Soup","Tea","Toast"],"items":[{"name":"Soup \"#, to: &stream)
        try send(#""} ] 🍵\"","kcal":121,"quality":[{"key":"sodiumMg","amount":54}]},{"name":"Tea","kcal":0},"#, to: &stream)
        try send(#"{"name":"Toast","ingredients":[{"name":"Butter","kcal":84}],"kcal":2"#, to: &stream)
        let text = try XCTUnwrap(stream.recoveredText())
        let meal = try JSONDecoder().decode(Analyzer.Result.self, from: Data(text.utf8))
        XCTAssertEqual(meal.items.map(\.name), [#"Soup "} ] 🍵""#, "Tea"])
        XCTAssertEqual(meal.items.map(\.kcal), [121, 0])
        XCTAssertNil(meal.items.first?.protein)
        XCTAssertNil(meal.summary)
    }

    func testCannotRecoverNestedIngredientPreviewOrRefusal() throws {
        for fragment in [
            #"{"foodCount":1,"foodNames":["Tea"],"items":["#,
            #"{"items":[{"name":"Toast","ingredients":[{"name":"Bread","kcal":90}]"#,
            #"{"unrelated":{"items":[{"name":"Tea","kcal":5}]}"#,
            #"{"items":[{"name":"Tea","kcal":"invalid"},"#,
            #"{"items":[]}"#
        ] {
            var stream = ResponseStream()
            try send(fragment, to: &stream)
            XCTAssertNil(stream.recoveredText(), fragment)
        }
        var refused = ResponseStream()
        try send(#"{"items":[{"name":"Tea","kcal":5}]}"#, to: &refused)
        XCTAssertThrowsError(try refused.consume(#"data: {"type":"response.refusal.done"}"#))
        XCTAssertNil(refused.recoveredText())
    }

    func testPreviewPrecedesNutritionAndDoesNotChangeQualityRequests() throws {
        typealias Object = [String: Any]
        let root = try XCTUnwrap(MealSchema.format()["schema"] as? Object)
        XCTAssertEqual(root["required"] as? [String], ["foodCount", "foodNames", "items", "summary"])
        let quality = try XCTUnwrap(MealSchema.format(qualityOnly: true)["schema"] as? Object)
        XCTAssertEqual(quality["required"] as? [String], ["items"])
    }

    func testPreviewFillsSlotsAndRevisesOnlyTopLevelFoods() throws {
        var stream = ResponseStream()
        try send(#"{"foodCount":2"#, to: &stream)
        XCTAssertEqual(stream.previewNames, [])
        try send(#", "foodNames": ["#, to: &stream)
        XCTAssertEqual(stream.previewNames, ["", ""])
        for char in #""Soup \"du jour\"","Caf\u00e9 🍵"# {
            try send(String(char), to: &stream)
        }
        XCTAssertEqual(stream.previewNames, [#"Soup "du jour""#, ""])
        try send(#""],"items":[{"ingredients":[{"name":"Salt"}],"kcal":200,"#, to: &stream)
        XCTAssertEqual(stream.previewNames, [#"Soup "du jour""#, "Café 🍵"])
        XCTAssertEqual(stream.stage, "Calculating nutrition…")
        try send(#""name":"Bean soup","note":"{\"name\":\"Fake\"}"}]"#, to: &stream)
        XCTAssertEqual(stream.previewNames, ["Bean soup"])
        XCTAssertThrowsError(try stream.finish()) { XCTAssertTrue($0 is InterruptedResponse) }
    }

    func testBadPreviewCannotOverrideActualItemsOrCompletedResponse() throws {
        var stream = ResponseStream()
        try send(#"{"foodCount":99999999,"foodNames":[],"items":["#, to: &stream)
        XCTAssertEqual(stream.previewNames, [])
        try send(#"{"name":"Tea"},{"name":"Toast"}]}"#, to: &stream)
        XCTAssertEqual(stream.previewNames, ["Tea", "Toast"])
        try stream.consume(#"data: {"type":"response.completed","response":{"output":[{"type":"message","content":[{"type":"output_text","text":"{\"items\":[{\"name\":\"Coffee\"}]}"}]}]}}"#)
        XCTAssertEqual(stream.previewNames, ["Coffee"])
        XCTAssertEqual(try stream.finish(), #"{"items":[{"name":"Coffee"}]}"#)
    }

    func testSearchStagesDoNotGrantCitationTrust() throws {
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.web_search_call.searching"}"#)
        XCTAssertEqual(stream.stage, "Searching for nutrition sources…")
        XCTAssertFalse(stream.searched)
        try stream.consume(#"data: {"type":"response.web_search_call.completed"}"#)
        XCTAssertEqual(stream.stage, "Reading nutrition sources…")
        XCTAssertFalse(stream.searched)
        XCTAssertTrue(stream.sources.isEmpty)
    }

    func testReplayedEventsDoNotDuplicateTextAfterResuming() throws {
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.created","response":{"id":"resp_test"},"sequence_number":0}"#)
        XCTAssertEqual(stream.responseID, "resp_test")
        XCTAssertEqual(stream.sequenceNumber, 0)
        let first = #"data: {"type":"response.output_text.delta","sequence_number":1,"delta":"{\"items\":["}"#
        try stream.consume(first)
        try stream.consume(first)
        try stream.consume(#"data: {"type":"response.output_text.delta","sequence_number":2,"delta":"]}"}"#)
        try stream.consume(first)
        XCTAssertEqual(stream.sequenceNumber, 2)
        try stream.consume(#"data: {"type":"response.completed","sequence_number":3}"#)
        XCTAssertEqual(try stream.finish(), #"{"items":[]}"#)
    }
}
