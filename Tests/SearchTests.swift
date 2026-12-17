import XCTest
import UIKit
@testable import Ainsi

final class SearchTests: XCTestCase {
    func testFoodAnalysisModelSelectionPrefersAvailableTerra() throws {
        let catalog = Data(#"{"models":[{"slug":"gpt-6.2-sol","visibility":"list","input_modalities":["text","image"]},{"slug":"hidden","visibility":"hidden","input_modalities":["image"]},{"slug":"gpt-6.1-terra","visibility":"list","input_modalities":["text","image"]},{"slug":"text-only","visibility":"list","input_modalities":["text"]}]}"#.utf8)
        let input = try Analyzer.requestInput(images: [Data([1])], note: "", restaurant: "", country: "GB", city: "", website: "")
        XCTAssertEqual(try Analyzer.availableModels(in: catalog), ["gpt-6.2-sol", "gpt-6.1-terra"])
        XCTAssertEqual(try input.modelSlug(from: catalog), "gpt-6.1-terra")
        XCTAssertEqual(try input.modelSlug(from: catalog, preferred: "gpt-6.2-sol"), "gpt-6.2-sol")
        XCTAssertThrowsError(try input.modelSlug(from: catalog, preferred: "text-only"))
        XCTAssertEqual(Analyzer.automaticModel(in: ["gpt-6-luna", "gpt-6.2-sol"]), "gpt-6.2-sol")
    }

    func testFoodAnalysisSettingsPreserveNoteAndControlRequest() throws {
        let preferences = FoodAnalysisPreferences(effort: "none", instructions: "My usual coffee uses oat milk.", search: "always")
        let input = try Analyzer.requestInput(images: [], note: "Today it has whole milk.", restaurant: "", country: "GB", city: "", website: "",
                                              additionalInstructions: preferences.instructions)
        let context = try JSONDecoder().decode([String: String].self, from: Data(try XCTUnwrap(input.content.first?["text"]).utf8))
        XCTAssertEqual(context["additionalInstructions"], preferences.instructions)
        XCTAssertEqual(context["note"], "Today it has whole milk.")
        let body = input.payload(model: "gpt-6.1-terra", preferences: preferences)
        XCTAssertEqual(body["tool_choice"] as? String, "required")
        XCTAssertEqual(body["reasoning"] as? [String: String], ["effort": "none"])
        XCTAssertTrue((body["instructions"] as? String)?.contains("Prioritise the current") == true)
        XCTAssertNil(input.payload(model: "gpt-6.2-sol", preferences: preferences)["reasoning"])
    }

    func testWebSearchOffOmitsToolsEvenForVenueRequests() throws {
        let input = try Analyzer.requestInput(images: [], note: "Latte", restaurant: "Example Café",
                                              country: "GB", city: "", website: "https://example.org")
        let model = "gpt-6.1-terra"
        XCTAssertEqual(input.payload(model: model)["tool_choice"] as? String, "required")
        let payload = input.payload(model: model, preferences: .init(search: "off"))
        for key in ["tools", "include", "tool_choice"] { XCTAssertNil(payload[key], key) }
        let instructions = try XCTUnwrap(payload["instructions"] as? String)
        XCTAssertFalse(instructions.contains("web_search"))
        XCTAssertTrue(instructions.contains("sourceType estimate"))
        XCTAssertEqual(payload["stream"] as? Bool, true)
    }

    func testDescriptionOnlyPayloadCanUseTextModel() throws {
        let input = try Analyzer.requestInput(images: [], note: "  120 г риса\n", restaurant: "", country: "GB", city: "", website: "")
        let catalog = Data(#"{"models":[{"slug":"text-sol","visibility":"list","input_modalities":["text"]},{"slug":"vision","visibility":"list","input_modalities":["text","image"]}]}"#.utf8)
        XCTAssertFalse(input.requiresImageSupport)
        XCTAssertEqual(try input.modelSlug(from: catalog), "text-sol")
        let payload = input.payload(model: "text-sol")
        let messages = try XCTUnwrap(payload["input"] as? [[String: Any]])
        let content = try XCTUnwrap(messages.first?["content"] as? [[String: String]])
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(content.map { $0["type"] }, ["input_text"])
        let context = try JSONDecoder().decode([String: String].self, from: Data(try XCTUnwrap(content.first?["text"]).utf8))
        XCTAssertEqual(context["note"], "120 г риса")
        XCTAssertTrue(try XCTUnwrap(payload["instructions"] as? String).contains("in English"))
        XCTAssertEqual(context["country"], "GB")
    }

    func testTwoPhotosShareDescriptionAndRequireVision() throws {
        let input = try Analyzer.requestInput(images: [Data([1, 2, 3]), Data([4, 5, 6])], note: "One meal",
                                              restaurant: "Example", country: "GB", city: "London", website: "https://example.org")
        let catalog = Data(#"{"models":[{"slug":"text-sol","visibility":"list","input_modalities":["text"]},{"slug":"vision","visibility":"list","input_modalities":["text","image"]}]}"#.utf8)
        XCTAssertTrue(input.requiresImageSupport)
        XCTAssertEqual(try input.modelSlug(from: catalog), "vision")
        let payload = input.payload(model: "vision")
        let messages = try XCTUnwrap(payload["input"] as? [[String: Any]])
        let content = try XCTUnwrap(messages.first?["content"] as? [[String: String]])
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(content.map { $0["type"] }, ["input_text", "input_image", "input_image"])
        XCTAssertEqual(content.compactMap { $0["image_url"] }, ["data:image/jpeg;base64,AQID", "data:image/jpeg;base64,BAUG"])
        let context = try JSONDecoder().decode([String: String].self, from: Data(try XCTUnwrap(content.first?["text"]).utf8))
        XCTAssertEqual(context, ["note": "One meal", "restaurant": "Example", "country": "GB", "city": "London", "website": "https://example.org"])
        XCTAssertEqual(payload["tools"] as? [[String: AnyHashable]], [["type": "web_search", "external_web_access": true]])
        XCTAssertEqual(payload["include"] as? [String], ["web_search_call.action.sources"])
        XCTAssertEqual(payload["store"] as? Bool, false)
    }

    func testInputLimitsAllowPhotoOnlyAndRejectEmptyOrTooManyImages() throws {
        XCTAssertThrowsError(try Analyzer.requestInput(images: [], note: " \n\t ", restaurant: "", country: "GB", city: "", website: ""))
        let photo = Data([1])
        let one = try Analyzer.requestInput(images: [photo], note: "", restaurant: "", country: "GB", city: "", website: "")
        XCTAssertEqual(one.content.count, 2)
        let five = try Analyzer.requestInput(images: Array(repeating: photo, count: 5), note: "", restaurant: "", country: "GB", city: "", website: "")
        XCTAssertEqual(five.content.count, 6)
        XCTAssertThrowsError(try Analyzer.requestInput(images: Array(repeating: photo, count: 6), note: "Meal", restaurant: "", country: "GB", city: "", website: ""))
    }

    func testTwoServingsKeepOriginalTotalsAndPerServingMeasurements() async throws {
        let json = #"{"name":"Soup","quantity":2,"servingGrams":180,"servingMillilitres":200,"sourceType":"label","kcal":320,"protein":16}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        XCTAssertEqual(encoded["servingCount"] as? Double, 2)
        XCTAssertEqual(encoded["gramsPerServing"] as? Double, 180)
        XCTAssertEqual(encoded["millilitresPerServing"] as? Double, 200)
        XCTAssertEqual(encoded["portionWeightEstimated"] as? Bool, true)
        XCTAssertEqual(item.kcal, 320)
        XCTAssertEqual(item.multiplier, 1)
        var draft = FoodDraft(item)
        draft.percent = "50"
        let saved = try XCTUnwrap(draft.food)
        XCTAssertEqual([saved].total(\.kcal).value, 160)
        XCTAssertEqual([saved].total(\.protein).value, 8)
        XCTAssertEqual(saved.sourceType, "label")
    }

    func testPortionMetadataSurvivesReviewRejectionAndRejectsInvalidMeasurements() async throws {
        let json = #"{"name":"Soup","quantity":0,"servingGrams":0,"servingMillilitres":250,"servingWeightEstimated":false,"sourceType":"official","kcal":200}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        XCTAssertEqual(encoded["servingCount"] as? Double, 1)
        XCTAssertNil(encoded["gramsPerServing"])
        XCTAssertEqual(encoded["millilitresPerServing"] as? Double, 250)
        XCTAssertEqual(encoded["portionWeightEstimated"] as? Bool, false)
        XCTAssertNil(item.kcal)
        XCTAssertEqual(item.sourceType, "unknown")
    }

    func testLegacyAnalysisDoesNotInferMeasurements() async throws {
        let json = #"{"name":"Soup","portion":"250 г","sourceType":"estimate","kcal":200,"servingMillilitres":100001}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        XCTAssertNil(encoded["gramsPerServing"])
        XCTAssertNil(encoded["millilitresPerServing"])
        XCTAssertNil(encoded["portionWeightEstimated"])
        XCTAssertEqual(item.kcal, 200)
    }

    func testIncompleteStreamCannotCreateMeals() throws {
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_text.delta","delta":"hello"}"#)
        XCTAssertThrowsError(try stream.finish())
        try stream.consume(#"data: {"type":"response.completed","response":{"output":[{"type":"web_search_call","status":"completed","action":{"sources":[{"url":"https://example.org/menu"}]}}]}}"#)
        XCTAssertEqual(try stream.finish(), "hello")
        XCTAssertTrue(stream.sources.contains("https://example.org/menu"))
    }
    func testKnownVenueRequiresAWebSearchForTextAndPhotoInputs() throws {
        for images in [[Data](), [Data([1])]] {
            let request = try Analyzer.requestInput(images: images, note: "Soup", restaurant: "Harbour Cafe",
                                                    country: "AU", city: "Sydney", website: "")
            XCTAssertEqual(request.payload(model: "test")["tool_choice"] as? String, "required")
        }
    }
}

extension SearchTests {
    @MainActor func testLiveTextOnlyInput() async throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_INPUTS"] == "1",
                          "Requires ChatGPT sign-in and consumes plan usage.")
        let result = try await Analyzer.analyze(images: [], note: "120 г варёного белого риса",
                                                restaurant: "", country: "GB", city: "", website: "")
        XCTAssertEqual(result.items.count, 1)
        let rice = try XCTUnwrap(result.items.first)
        XCTAssertTrue(rice.name.localizedCaseInsensitiveContains("rice"))
        XCTAssertGreaterThan(rice.kcal ?? 0, 0)
        XCTAssertNotNil(FoodDraft(rice).food)
        XCTAssertEqual((rice.servingCount ?? 1) * (rice.gramsPerServing ?? 0), 120, accuracy: 0.01)
        #else
        throw XCTSkip("Live input analysis is simulator-only.")
        #endif
    }

    @MainActor func testLiveCombinedRestaurantScreenshots() async throws {
        #if targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["LIVE_INPUTS"] == "1",
                          "Requires ChatGPT sign-in and local screenshot fixtures; consumes plan usage.")
        guard let folder = environment["RESTAURANT_FIXTURES"] else {
            throw XCTSkip("Set RESTAURANT_FIXTURES to the menu and receipt screenshot folder.")
        }
        let photos = try ["1-Photo-1.jpg", "2-Photo-2.jpg"].map { try fixtureJPEG(folder: folder, name: $0) }
        let result = try await Analyzer.analyze(images: photos, note: "The menu screenshot describes the burger in the same order.",
                                                restaurant: "", country: "GB", city: "", website: "")
        XCTAssertEqual(result.items.count, 6)
        XCTAssertTrue(result.searched)
        let burgers = result.items.filter { $0.name.localizedCaseInsensitiveContains("Smokey Robinson") }
        XCTAssertEqual(burgers.count, 1)
        let burger = try XCTUnwrap(burgers.first)
        XCTAssertEqual(burger.servingCount, 1)
        XCTAssertEqual(burger.sourceType, "menu")
        XCTAssertTrue(burger.sourceURL?.contains("pattyandbun.co.uk") == true)
        XCTAssertTrue(result.items.allSatisfy { FoodDraft($0).food != nil })
        #else
        throw XCTSkip("Local screenshot fixtures are simulator-only.")
        #endif
    }

    #if targetEnvironment(simulator)
    private func fixtureJPEG(folder: String, name: String) throws -> Data {
        let original = try XCTUnwrap(UIImage(contentsOfFile: folder + "/" + name))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rect = CGRect(origin: .zero, size: original.size)
        return UIGraphicsImageRenderer(size: rect.size, format: format).jpegData(withCompressionQuality: 0.86) {
            UIColor.white.setFill()
            $0.fill(rect)
            original.draw(in: rect)
        }
    }
    #endif

    @MainActor func testLiveRestaurantScreenshots() async throws {
        #if targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["LIVE_RESTAURANT"] == "1",
                          "Requires ChatGPT sign-in and local screenshot fixtures; consumes plan usage.")
        let folder = try XCTUnwrap(environment["RESTAURANT_FIXTURES"])
        for (filename, count) in [("1-Photo-1.jpg", 1), ("2-Photo-2.jpg", 6)] {
            let jpeg = try fixtureJPEG(folder: folder, name: filename)
            let result = try await Analyzer.analyze(image: jpeg, note: "", restaurant: "", country: "GB", city: "", website: "")
            XCTAssertEqual(result.items.count, count, filename)
            XCTAssertTrue(result.searched)
            XCTAssertTrue(result.items.contains { $0.name.localizedCaseInsensitiveContains("Smokey Robinson") })
            if let burger = result.items.first(where: { $0.name.localizedCaseInsensitiveContains("Smokey Robinson") }) {
                XCTAssertEqual(burger.sourceType, "menu")
                XCTAssertTrue(burger.sourceURL?.contains("pattyandbun.co.uk") == true)
                // The current first-party menu gives ingredients, not nutrient numbers.
                XCTAssertEqual(Set(burger.estimatedFields ?? []), Set(["kcal", "protein", "fat", "carbs", "fiber"]))
                XCTAssertTrue(burger.note.localizedCaseInsensitiveContains("bacon"))
            }
            for item in result.items {
                print("Restaurant fixture:", filename, item.name, item.sourceType,
                      item.kcal as Any, item.protein as Any, item.fat as Any, item.carbs as Any, item.fiber as Any, item.note)
                XCTAssertNotNil(item.kcal, item.name)
                XCTAssertNotNil(item.protein, item.name)
                XCTAssertNotNil(item.fat, item.name)
                XCTAssertNotNil(item.carbs, item.name)
                XCTAssertNotNil(item.fiber, item.name)
                XCTAssertGreaterThan(item.kcal ?? 0, 0, item.name)
                XCTAssertTrue(["menu", "estimate", "official", "merchant", "label"].contains(item.sourceType))
                if item.sourceType == "menu" || item.sourceType == "estimate" {
                    XCTAssertFalse(item.estimatedFields?.isEmpty ?? true, item.name)
                    XCTAssertFalse(item.note.isEmpty, item.name)
                }
                XCTAssertNotNil(FoodDraft(item).food, item.name)
            }
        }
        #else
        throw XCTSkip("Local screenshot fixtures are simulator-only.")
        #endif
    }

    func testCanonicalFinalMessageOverridesCommentary() throws {
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_text.delta","delta":"Searching…"}"#)
        try stream.consume(#"data: {"type":"response.completed","response":{"output":[{"type":"message","content":[{"type":"output_text","text":"{final}"}]}]}}"#)
        XCTAssertEqual(try stream.finish(), "{final}")
    }
    func testRestaurantWithoutSearchKeepsEstimateMetadataWithoutInventingANote() async throws {
        let json = #"{"name":"Pizza","market":"GB","sourceType":"estimate","kcal":550}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "Roma", country: "GB", stream: ResponseStream())
        XCTAssertEqual(item.kcal, 550)
        XCTAssertEqual(item.sourceType, "estimate")
        XCTAssertNil(item.sourceURL)
        XCTAssertEqual(item.estimatedFields, ["kcal"])
        XCTAssertTrue(item.note.isEmpty)
    }
    func testPartialMenuKeepsPublishedCaloriesAndLabelsEstimatedMacros() async throws {
        let json = #"{"name":"Grilled sandwich","restaurant":"Oak & Pine","market":"GB","standard":true,"quantity":1,"sourceType":"official","sourceURL":"https://oakandpine.co.uk/menu/","kcal":850,"protein":40,"fat":50,"carbs":60,"fiber":3,"estimatedFields":["protein","fat","carbs","fiber"],"note":"Ккал из меню; БЖУ оценены по составу и предполагаемой массе."}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_item.done","item":{"type":"web_search_call","status":"completed","action":{"sources":[{"url":"https://oakandpine.co.uk/menu/"}]}}}"#)
        let item = await Analyzer.review(line, restaurant: "Oak & Pine", country: "GB", stream: stream)
        XCTAssertEqual(item.kcal, 850)
        XCTAssertEqual(item.protein, 40)
        XCTAssertEqual(item.sourceType, "menu")
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String:Any])
        XCTAssertEqual(encoded["estimatedFields"] as? [String], ["protein", "fat", "carbs", "fiber"])
        XCTAssertNotNil(FoodDraft(item).food)
    }
    func testPublishedPartialNutritionRemainsUnknownWhenNoEstimateWasMade() async throws {
        let json = #"{"name":"Burger","market":"GB","sourceType":"official","sourceURL":"https://example.org/menu","kcal":850}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_item.done","item":{"type":"web_search_call","status":"completed","action":{"sources":[{"url":"https://example.org/menu"}]}}}"#)
        let item = await Analyzer.review(line, restaurant: "Burger restaurant", country: "GB", stream: stream, website: "https://example.org")
        XCTAssertEqual(item.kcal, 850)
        XCTAssertNil(item.protein)
        XCTAssertEqual(item.sourceType, "official")
    }
    func testExistingValuesWinOverEstimatesAndOnlyExplicitGapsAreFilled() throws {
        var table = Food()
        table.kcal = 509
        table.protein = 26
        table.sourceType = "verified"
        let json = #"{"name":"Burger","kcal":600,"protein":30,"fat":28,"carbs":45,"fiber":3,"estimatedFields":["kcal","protein","fat","fiber"]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = Analyzer.fillingMissingEstimates(in: table, from: line)
        XCTAssertEqual(item.kcal, 509)
        XCTAssertEqual(item.protein, 26)
        XCTAssertEqual(item.fat, 28)
        XCTAssertEqual(item.fiber, 3)
        XCTAssertNil(item.carbs)
        XCTAssertEqual(item.estimatedFields, ["fat", "fiber"])
        XCTAssertEqual(item.sourceType, "verified")
    }
    func testMatchingMenuCanMixPublishedAndEstimatedValues() async throws {
        let json = #"{"name":"Grilled sandwich","restaurant":"Oak Grill","market":"US","quantity":1,"standard":true,"sourceType":"menu","sourceURL":"https://oakgrill.example/us/sandwich","kcal":590,"protein":25,"fiber":3,"estimatedFields":["fiber"]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_item.done","item":{"type":"web_search_call","status":"completed","action":{"sources":[{"url":"https://oakgrill.example/us/sandwich"}]}}}"#)
        let item = await Analyzer.review(line, restaurant: "Oak Grill", country: "US", stream: stream)
        XCTAssertEqual(item.kcal, 590)
        XCTAssertEqual(item.fiber, 3)
        XCTAssertEqual(item.estimatedFields, ["fiber"])
        XCTAssertEqual(item.sourceType, "menu")
    }
    func testUncitedMenuKeepsOnlyExplicitEstimates() async throws {
        let json = #"{"name":"Burger","market":"GB","sourceType":"menu","sourceURL":"https://example.org/menu","kcal":850,"protein":40,"fiber":3,"estimatedFields":["protein","fiber"]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "Example", country: "GB", stream: ResponseStream(), website: "https://example.org")
        XCTAssertNil(item.kcal)
        XCTAssertEqual(item.protein, 40)
        XCTAssertEqual(item.fiber, 3)
        XCTAssertEqual(item.sourceType, "estimate")
        XCTAssertEqual(item.estimatedFields, ["protein", "fiber"])
        XCTAssertNil(item.sourceURL)
        let wrongMarket = await Analyzer.review(line, restaurant: "Example", country: "US", stream: ResponseStream())
        XCTAssertEqual(wrongMarket.protein, 40)
        XCTAssertNil(wrongMarket.kcal)
    }
    func testMenuCitationAllowsPageFragmentAndTrailingSlash() async throws {
        let json = #"{"name":"Burger","market":"GB","sourceType":"menu","sourceURL":"https://example.org/menu/#burgers","kcal":850,"estimatedFields":["kcal"]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_item.done","item":{"type":"web_search_call","status":"completed","action":{"sources":[{"url":"https://example.org/menu"}]}}}"#)
        let item = await Analyzer.review(line, restaurant: "Example", country: "GB", stream: stream)
        XCTAssertEqual(item.kcal, 850)
        XCTAssertEqual(item.sourceType, "menu")
        XCTAssertEqual(item.sourceURL, "https://example.org/menu/#burgers")
    }
    func testVisibleLabelPreservesPrintedCaloriesAndMarksEstimatedGaps() async throws {
        let json = #"{"name":"Soup","market":"GB","sourceType":"label","kcal":190,"protein":8,"fat":6,"estimatedFields":["protein","fat"]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream(), hasImages: true)
        XCTAssertEqual(item.kcal, 190)
        XCTAssertEqual(item.protein, 8)
        XCTAssertEqual(item.sourceType, "label")
        XCTAssertEqual(item.estimatedFields, ["protein", "fat"])
        XCTAssertFalse(item.isEstimated("kcal"))
        XCTAssertTrue(item.isEstimated("protein"))
        XCTAssertNil(item.sourceURL)
    }

    func testUnsearchedMenuKeepsOnlyUsefulFoodNotes() async throws {
        let json = #"{"name":"Soup","sourceType":"estimate","kcal":190,"note":"Assumes a 300 ml bowl."}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "Corner Cafe", country: "GB", stream: ResponseStream())
        XCTAssertEqual(item.note, "Assumes a 300 ml bowl.")
    }

    func testDescriptionWithoutPhotosCannotClaimVisibleLabel() async throws {
        let json = #"{"name":"Soup","market":"GB","sourceType":"label","kcal":190,"protein":8,"note":"Фото подтверждает калорийность."}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream(), hasImages: false)
        XCTAssertEqual(item.sourceType, "estimate")
        XCTAssertEqual(item.kcal, 190)
        XCTAssertEqual(item.protein, 8)
        XCTAssertEqual(item.estimatedFields, ["kcal", "protein"])
        XCTAssertTrue(item.note.isEmpty)
        XCTAssertNil(item.sourceURL)
    }

    func testTextOnlyRestaurantCannotPresentNutritionAsPrintedOnAPhoto() async throws {
        let line = Analyzer.Line(name: "Sandwich", market: "GB", sourceType: "label", quantity: 1,
                                 standard: true, kcal: 550)
        let item = await Analyzer.review(line, restaurant: "Oak Grill", country: "GB", stream: ResponseStream(), hasImages: false)
        XCTAssertEqual(item.sourceType, "estimate")
        XCTAssertTrue(item.isEstimated("kcal"))
        XCTAssertNil(item.sourceURL)
    }
    func testCustomisedMealKeepsOnlyExplicitEstimates() async throws {
        let json = #"{"name":"Grilled sandwich without sauce","market":"GB","quantity":1,"standard":false,"sourceType":"menu","kcal":400,"protein":25,"estimatedFields":["kcal","protein"]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "Oak Grill", country: "GB", stream: ResponseStream())
        XCTAssertEqual(item.kcal, 400)
        XCTAssertEqual(item.protein, 25)
        XCTAssertEqual(item.sourceType, "estimate")
        XCTAssertEqual(item.estimatedFields, ["kcal", "protein"])
        XCTAssertNil(item.sourceURL)
    }
    func testSelectedVenueMayPublishOnAnotherWebsite() async throws {
        let json = #"{"name":"Pizza","restaurant":"Roma","market":"GB","sourceURL":"https://another.example/pizza","sourceType":"official","kcal":550}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_item.done","item":{"type":"web_search_call","status":"completed","action":{"sources":[{"url":"https://another.example/pizza"}]}}}"#)
        let item = await Analyzer.review(line, restaurant: "Roma", country: "GB", stream: stream, website: "https://roma.example")
        XCTAssertEqual(item.kcal, 550)
        XCTAssertEqual(item.sourceURL, "https://another.example/pizza")
        XCTAssertEqual(item.sourceType, "official")
    }
    func testInventedNutritionCannotPassAsOfficial() async throws {
        let json = #"{"name":"Pizza","market":"GB","sourceURL":"https://example.org/pizza","sourceType":"official","kcal":550}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self,from:Data(json.utf8))
        let item = await Analyzer.review(line, restaurant:"Roma",country:"GB",stream:ResponseStream())
        XCTAssertEqual(item.sourceType, "unknown")
        XCTAssertNil(item.kcal)
    }
    func testOfficialMenuFromAnotherMarketProvidesAnEstimate() async throws {
        let url = "https://oakgrill.example/us/sandwich"
        let json = #"{"name":"Sandwich","restaurant":"Oak Grill","quantity":1,"standard":true,"market":"US","sourceType":"official","sourceURL":"\#(url)","kcal":550}"#
        let item = try await reviewed(json, url: url)
        XCTAssertEqual(item.kcal, 550)
        XCTAssertTrue(item.isEstimated("kcal"))
        XCTAssertEqual(item.sourceURL, url)
    }
    func testScalePreservesAttributionButEditingMacrosChangesIt() throws {
        var food = Food()
        food.name = "Grilled sandwich"
        food.kcal = 450
        food.sourceType = "verified"
        var draft = FoodDraft(food)
        draft.percent = "50"
        XCTAssertEqual(draft.food?.sourceType,"verified")
        draft.protein = "21,2"
        XCTAssertEqual(draft.food?.sourceType,"manual")
        XCTAssertEqual(draft.food?.protein,21.2)
    }
}

#if targetEnvironment(simulator)
// Local-only, opt-in corpus. The receipt crops are specific to these fixtures.
// Never commit the inputs or use this crop as general-purpose receipt redaction.
extension SearchTests {
    @MainActor func testLiveFoodAudit() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["FOOD_AUDIT_FIXTURES"], let cases = env["FOOD_AUDIT_CASES"] else {
            throw XCTSkip("Requires local images and uses ChatGPT plan allowance.")
        }
        let groups = ["patty": [1, 7], "plates": [2, 3], "mc": [4], "wrap": [5], "pizza": [6]]
        let crops: [Int: (Int, CGRect)] = [
            4: (870, CGRect(x: 10, y: 156, width: 685, height: 932)),
            5: (870, CGRect(x: 10, y: 156, width: 685, height: 678)),
            7: (900, CGRect(x: 10, y: 225, width: 872, height: 540))
        ]
        for key in cases.components(separatedBy: ",") {
            let indices = try XCTUnwrap(groups[key])
            let images = try indices.map { n -> Data in
                let file = URL(fileURLWithPath: folder).appendingPathComponent("\(n)-Photo-\(n).jpg")
                var img = try XCTUnwrap(UIImage(contentsOfFile: file.path))
                if let (width, rect) = crops[n] {
                    let pixels = try XCTUnwrap(img.cgImage)
                    guard pixels.width == width, pixels.height == 1280, img.imageOrientation == .up else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    img = UIImage(cgImage: try XCTUnwrap(pixels.cropping(to: rect)))
                }
                return CapturePhoto(image: img).jpeg
            }
            let result = try await Analyzer.analyze(images: images, note: "", restaurant: "", country: "GB", city: "", website: "")
            print("AUDIT_SUMMARY", key, result.summary)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            print("AUDIT_ITEMS", key, String(decoding: try encoder.encode(result.items), as: UTF8.self))
            XCTAssertFalse(result.items.isEmpty, key)
            for food in result.items {
                XCTAssertNotNil(FoodDraft(food).food, food.name)
                XCTAssertGreaterThan(food.kcal ?? 0, 0, food.name)
            }
            if key != "plates" { XCTAssertTrue(result.searched, key) }
            switch key {
            case "patty":
                XCTAssertEqual(result.items.count, 6)
                XCTAssertEqual(result.items.filter { $0.name.lowercased().contains("smokey") }.count, 1)
            case "pizza":
                XCTAssertEqual(result.items.count, 1)
                XCTAssertEqual(result.items.first?.kcal, 673)
                XCTAssertEqual(result.items.first?.protein, 60)
                XCTAssertEqual(result.items.first?.isEstimated("carbs"), true)
                XCTAssertNil(result.items.first?.sugars)
            case "plates":
                XCTAssertEqual(result.items.count, 2)
                XCTAssertTrue(result.items.allSatisfy { $0.isEstimated("kcal") && $0.restaurant.isEmpty })
            case "wrap":
                XCTAssertEqual(result.items.map { $0.servingCount ?? 1 }.reduce(0, +), 3)
                XCTAssertTrue(result.items.allSatisfy { $0.isEstimated("kcal") })
                XCTAssertTrue(result.items.contains { $0.name.lowercased().contains("spicy") })
                XCTAssertTrue(result.items.contains { !($0.sourceURL ?? "").isEmpty })
            case "mc":
                XCTAssertEqual(result.items.filter { $0.name.lowercased().contains("cheeseburger") }.reduce(0.0) { $0 + ($1.servingCount ?? 1) }, 2)
                XCTAssertEqual(result.items.filter { $0.name.lowercased().contains("nugget") }.count, 1)
                XCTAssertGreaterThanOrEqual(result.items.count, 8, "Four independently adjustable dips")
                XCTAssertTrue(result.items.contains { ["menu", "official"].contains($0.sourceType) && $0.sourceURL != nil })
                for item in result.items where item.sourceType == "estimate" {
                    XCTAssertTrue(item.isEstimated("kcal"), item.name)
                }
                for part in ["szechuan", "honey", "bbq", "sour"] {
                    XCTAssertEqual(result.items.filter { $0.name.lowercased().contains(part) }.count, 1, part)
                }
            default: break
            }
        }
    }
}
#endif

extension SearchTests {
    private func reviewed(_ json: String, url: String? = nil, site: String = "") async throws -> Food {
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var stream = ResponseStream()
        if let url {
            try stream.consume(#"data: {"type":"response.output_item.done","item":{"type":"web_search_call","status":"completed","action":{"url":"\#(url)"}}}"#)
        }
        return await Analyzer.review(line, restaurant: "", country: "GB", stream: stream, website: site)
    }

    func testPhotoAnchorsKeepCitedAlternativeForComparisonButNoExtrasFromConflictingRecipe() async throws {
        let url = "https://proteinpizza.co.uk/nutrition"
        let food = try await reviewed(#"{"name":"Skinny Pepperoni","quantity":1,"market":"GB","restaurant":"Protein Pizza Co.","sourceURL":"https://proteinpizza.co.uk/nutrition","sourceType":"label","kcal":673,"protein":60,"fat":18,"carbs":66,"estimatedFields":["fat","carbs"],"versionConflict":true,"extras":{"basis":"serving","sugarsG":4.3}}"#, url: url)
        XCTAssertEqual(food.kcal, 673)
        XCTAssertEqual(food.protein, 60)
        XCTAssertEqual(food.sourceURL, url)
        XCTAssertNil(food.sugars)
        XCTAssertTrue(food.isEstimated("fat"))
    }

    func testThirdPartyEstimateRetainsReferenceWithoutBecomingOfficial() async throws {
        let url = "https://calories.example/foo"
        let food = try await reviewed(#"{"name":"Wrap","restaurant":"Local Grill","market":"GB","sourceType":"estimate","sourceURL":"https://calories.example/foo","kcal":500,"protein":20,"estimatedFields":["protein"]}"#, url: url)
        XCTAssertEqual(food.kcal, 500)
        XCTAssertTrue(food.isEstimated("kcal"))
        XCTAssertEqual(food.sourceURL, url)
        XCTAssertEqual(food.protein, 20)
        XCTAssertTrue(food.isEstimated("protein"))
    }

    func testAgentIdentifiesDeliveryMenuWithoutDomainRules() async throws {
        let url = "https://delivery.example/store/456"
        let json = #"{"name":"Wrap","restaurant":"Rose & Sage","market":"GB","sourceType":"merchant","sourceURL":"\#(url)","kcal":520,"estimatedFields":["kcal"]}"#
        let food = try await reviewed(json, url: url, site: "https://roseandsage.example")
        XCTAssertEqual(food.sourceURL, url)
        XCTAssertEqual(food.sourceType, "merchant")
        XCTAssertTrue(food.isEstimated("kcal"))
    }

    func testExplicitExtrasPer100GramsUseOnlyKnownMassAndPreserveZero() async throws {
        let json = #"{"name":"Snacks","quantity":2,"servingGrams":75,"servingWeightEstimated":false,"sourceType":"label","kcal":300,"carbs":24,"fat":12,"extras":{"basis":"100g","sugarsG":0,"saturatedFatG":4,"saltG":0.2}}"#
        let item = try await reviewed(json)
        XCTAssertEqual(item.sugars, 0)
        XCTAssertEqual(item.saturatedFat, 6)
        XCTAssertEqual(item.sodium ?? -1, 120, accuracy: 0.00001)
        for changed in [json.replacingOccurrences(of: "false", with: "true"),
                        json.replacingOccurrences(of: "label", with: "estimate"),
                        json.replacingOccurrences(of: "100g", with: "100ml")] {
            let rejected = try await reviewed(changed)
            XCTAssertNil(rejected.sugars)
            XCTAssertNil(rejected.sodium)
        }
    }

    func testInvalidExtrasDoNotInvalidateMealOrMixSodiumAndSalt() async throws {
        let item = try await reviewed(#"{"name":"Soup","quantity":1,"sourceType":"label","kcal":180,"carbs":15,"fat":8,"extras":{"basis":"serving","sugarsG":"<0.5","saturatedFatG":9,"sodiumMg":400,"saltG":2}}"#)
        XCTAssertEqual(item.kcal, 180)
        XCTAssertNil(item.sugars)
        XCTAssertNil(item.saturatedFat)
        XCTAssertNil(item.sodium)
    }

    func testRepeatIdentityDistinguishesOptionalNutrients() {
        var food = Food()
        food.name = "Soup"
        food.kcal = 180
        var salted = food
        salted.sodium = 300
        XCTAssertNotEqual(RecentFoods.Identity(food), RecentFoods.Identity(salted))
    }
}

extension SearchTests {
    func testReviewPreservesOrderAndCancellation() async throws {
        let raw = #"[{"name":"First","sourceType":"estimate","kcal":21},{"name":"Second","sourceType":"label","kcal":10},{"name":"Third","sourceType":"estimate","kcal":200}]"#
        let lines = try JSONDecoder().decode([Analyzer.Line].self, from: Data(raw.utf8))
        let items = try await Analyzer.reviewItems(lines, restaurant: "", country: "GB", stream: ResponseStream(),
                                                    website: "", hasImages: true)
        XCTAssertEqual(items.map(\.name), ["First", "Second", "Third"])
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await Analyzer.reviewItems(lines, restaurant: "", country: "GB", stream: ResponseStream(),
                                                   website: "", hasImages: true)
        }
        do { _ = try await job.value; XCTFail("Cancelled results must not reach review") }
        catch is CancellationError {}
    }
}

extension SearchTests {
    func testMerchantCannotSupplyVerifiedExtras() async throws {
        let path = "https://deliveroo.co.uk/menu/London/stratford/rose-and-sage-branch"
        let json = #"{"name":"Meal","market":"GB","quantity":1,"restaurant":"Rose and Sage","sourceURL":"\#(path)","sourceType":"merchant","kcal":540,"estimatedFields":["kcal"],"extras":{"basis":"serving","saltG":4}}"#
        let matched = try await reviewed(json, url: path)
        XCTAssertEqual(matched.sourceType, "merchant")
        XCTAssertNil(matched.sodium)
    }

    func testHostingCountryDoesNotOverrideMenuMarket() async throws {
        let path = "https://mygrill.com.au/menu"
        let food = try await reviewed(#"{"name":"Meal","market":"GB","restaurant":"My Grill","sourceURL":"\#(path)","sourceType":"official","kcal":540}"#, url: path)
        XCTAssertEqual(food.kcal, 540)
        XCTAssertFalse(food.isEstimated("kcal"))
        XCTAssertEqual(food.sourceURL, path)
    }
}

extension SearchTests {
    func testUnrelatedHostedPDFCannotVouchForANutritionPage() async throws {
        let original = "https://selene.example/menu/nutrition.pdf"
        let unrelated = "https://files.example/public/nutrition.pdf"
        let json = #"{"name":"Mango juice","restaurant":"Selene","market":"GB","sourceType":"menu","sourceURL":"\#(original)","kcal":145,"estimatedFields":["kcal"],"quantity":1}"#
        let match = try await reviewed(json, url: unrelated)
        XCTAssertNil(match.sourceURL)
        XCTAssertTrue(match.isEstimated("kcal"))
        let unsupported = try await reviewed(json.replacingOccurrences(of: "[\"kcal\"]", with: "[]"), url: unrelated)
        XCTAssertNil(unsupported.kcal)
        let withoutEvent = try await reviewed(json)
        XCTAssertNil(withoutEvent.sourceURL)
        XCTAssertEqual(withoutEvent.sourceType, "estimate")
        XCTAssertTrue(withoutEvent.isEstimated("kcal"))
    }
}

extension SearchTests {
    @MainActor func testLiveIngredientCorrection() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_CORRECTION"] == "1",
                          "Requires ChatGPT sign-in and uses two requests.")
        let note = "One homemade wrap made from one 120 g flour tortilla, 100 g ham and 60 g cheese. No sauce or oil. Return as a single dish."
        let first = try await Analyzer.analyze(images: [], note: note, restaurant: "", country: "GB", city: "", website: "")
        XCTAssertEqual(first.items.count, 1)
        let original = try XCTUnwrap(first.items.first)
        XCTAssertGreaterThanOrEqual(original.ingredients?.count ?? 0, 3)
        let request = try XCTUnwrap(FoodDraft(original).correction("Actually it was a high-protein tortilla with 30 g protein per tortilla. Everything else stayed the same.", summary: first.summary))
        let answer = try await Analyzer.analyze(images: [], note: note, restaurant: "", country: "GB", city: "", website: "", correction: request)
        XCTAssertEqual(answer.items.count, 1)
        let updated = try XCTUnwrap(answer.items.first)
        let tortilla = try XCTUnwrap(updated.ingredients?.first { $0.name.localizedCaseInsensitiveContains("tortilla") || $0.name.localizedCaseInsensitiveContains("wrap") })
        XCTAssertEqual(tortilla.protein, 30, accuracy: 1)
        XCTAssertGreaterThan(updated.protein ?? 0, original.protein ?? 0)
        print("Live correction: \(original.ingredients?.count ?? 0) → \(updated.ingredients?.count ?? 0) ingredients, protein \(original.protein ?? 0) → \(updated.protein ?? 0) g")
    }
}

extension SearchTests {
    func testSingleStreamRequestsEarlyNamesBeforeDetails() throws {
        let input = try Analyzer.requestInput(images: [Data([1])], note: "", restaurant: "", country: "GB", city: "", website: "")
        let payload = input.payload(model: "test")
        XCTAssertEqual(payload["stream"] as? Bool, true)
        XCTAssertNil(payload["background"])
        let data = try JSONSerialization.data(withJSONObject: payload, options: .sortedKeys)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains(#""properties":{"foodCount":{"type":"integer"},"foodNames""#))
    }

    func testGenericBoxQuantityIsIndependentOfPieceCount() async throws {
        let line = Analyzer.Line(name: "Dumplings", sourceType: "label", quantity: 2, kcal: 960, piecesPerServing: 8)
        let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        var draft = FoodDraft(item)
        XCTAssertTrue(draft.selectUnit(.piece))
        XCTAssertEqual(draft.quantity, "16")
        draft.quantity = "4"
        XCTAssertEqual(draft.food?.multiplier, 0.25)
    }

    @MainActor func testLiveOfficialMenu() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let venue = env["MENU_VENUE"], let dish = env["MENU_DISH"], let url = env["MENU_SITE"] else {
            throw XCTSkip("Requires ChatGPT sign-in and a venue with published nutrition.")
        }
        let meal = try await Analyzer.analyze(images: [], note: dish, restaurant: venue,
                                              country: "GB", city: "London", website: url)
        XCTAssertTrue(meal.searched)
        let food = try XCTUnwrap(meal.items.first)
        XCTAssertNotNil(food.sourceURL)
        XCTAssertTrue(["official", "menu"].contains(food.sourceType))
        XCTAssertGreaterThan(food.kcal ?? 0, 0)
        XCTAssertFalse(food.isEstimated("kcal"))
        XCTAssertNotNil(food.protein)
        XCTAssertNotNil(food.fat)
        XCTAssertNotNil(food.carbs)
        print("Menu test:", food.name, food.sourceType, food.sourceURL ?? "", food.kcal ?? 0, food.protein ?? 0, food.fat ?? 0, food.carbs ?? 0, food.estimatedFields ?? [], food.note)
    }
}

final class MealSchemaTests: XCTestCase {
    func testStrictSchemaCoversMealsRevisionsAndNestedFields() throws {
        let input = try Analyzer.requestInput(images: [], note: "Soup", restaurant: "", country: "GB", city: "", website: "")
        let body = input.payload(model: "test")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(body))
        XCTAssertNotEqual(body["tool_choice"] as? String, "required")
        typealias Object = [String: Any]
        let text = try XCTUnwrap(body["text"] as? Object)
        let format = try XCTUnwrap(text["format"] as? Object)
        XCTAssertEqual(format["type"] as? String, "json_schema")
        XCTAssertEqual(format["strict"] as? Bool, true)
        func fields(_ value: Any?) throws -> Object {
            let obj = try XCTUnwrap(value as? Object)
            let props = try XCTUnwrap(obj["properties"] as? Object)
            XCTAssertEqual(obj["additionalProperties"] as? Bool, false)
            XCTAssertEqual(Set(try XCTUnwrap(obj["required"] as? [String])), Set(props.keys))
            return props
        }
        let root = try fields(format["schema"])
        let line = try fields((root["items"] as? Object)?["items"])
        XCTAssertNotNil(line["recipeChanged"])
        XCTAssertNotNil(line["piecesPerServing"])
        XCTAssertEqual((line["quantity"] as? Object)?["type"] as? String, "number")
        XCTAssertEqual(Set(try fields(line["countUnit"]).keys), ["singular", "plural"])
        let ingredient = try fields((line["ingredients"] as? Object)?["items"])
        XCTAssertNotNil(ingredient["protein"])
        let extras = try fields(line["extras"])
        XCTAssertNotNil(extras["sodiumMg"])
    }
}

#if targetEnvironment(simulator)
extension SearchTests {
    @MainActor func testLiveWrappedFoods() async throws {
        guard let path = ProcessInfo.processInfo.environment["WRAPPED_FOOD_PHOTO"] else {
            throw XCTSkip("Requires local photo and signed-in simulator. Uses ChatGPT plan.")
        }
        let image = try XCTUnwrap(UIImage(contentsOfFile: path))
        let result = try await Analyzer.analyze(images: [CapturePhoto(image: image).jpeg], note: "",
                                                restaurant: "", country: "GB", city: "", website: "")
        XCTAssertEqual(result.items.count, 3)
        for food in result.items {
            XCTAssertNotNil(FoodDraft(food).food)
            XCTAssertGreaterThan(food.kcal ?? 0, 0)
            XCTAssertNotNil(food.protein)
            XCTAssertNotNil(food.fat)
            XCTAssertNotNil(food.carbs)
        }
    }
}
#endif

#if targetEnvironment(simulator)
extension SearchTests {
    @MainActor func testLiveMacrosOnlyLabel() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_MACRO_LABEL"] == "1", "Uses ChatGPT plan.")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 480)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 720, height: 480))
            let label = """
            CHOCOLATE OAT BAR
            Net weight 50 g · 1 bar
            Ingredients: oats, milk chocolate,
            sugar, salted butter, sea salt
            Nutrition per bar
            Protein 5 g
            Fat 11 g
            Carbohydrate 29 g
            """
            (label as NSString).draw(in: CGRect(x: 30, y: 28, width: 660, height: 440),
                                     withAttributes: [.font: UIFont.systemFont(ofSize: 34), .foregroundColor: UIColor.black])
        }
        let result = try await Analyzer.readProductLabel(images: [CapturePhoto(image: image).jpeg], note: "One bar", country: "GB")
        XCTAssertEqual(result.items.count, 1)
        let food = try XCTUnwrap(result.items.first)
        XCTAssertEqual(food.sourceType, "label")
        XCTAssertEqual(food.protein, 5)
        XCTAssertEqual(food.fat, 11)
        XCTAssertEqual(food.carbs, 29)
        XCTAssertFalse(food.isEstimated("protein"))
        XCTAssertGreaterThan(food.kcal ?? 0, 0)
        XCTAssertGreaterThan(food.fiber ?? 0, 0)
        for key in ["sodiumMg", "saturatedFatG", "freeSugarsG", "magnesiumMg"] {
            XCTAssertGreaterThan(food.quality?[key] ?? 0, 0, key)
        }
        XCTAssertEqual(QualityReport.sum(.fish, [food]).value, 0)
        XCTAssertNotNil(QualityReport(days: [DayNutrition(date: .now, foods: [food], status: .recorded)]).score)
    }
}
#endif

extension SearchTests {
    func testMealAndProductRequestsDescribeDrinksOnly() throws {
        let photo = try Analyzer.requestInput(images: [Data([1])], note: "", restaurant: "", country: "GB", city: "", website: "")
        let product = try Analyzer.qualityInput(Food(name: "Soup", kcal: 120, millilitresPerServing: 300))
        for input in [photo, product] {
            let body = input.payload(model: "gpt-6.1-terra")
            let instructions = try XCTUnwrap(body["instructions"] as? String)
            let format = try XCTUnwrap((body["text"] as? [String: Any])?["format"])
            let schema = String(decoding: try JSONSerialization.data(withJSONObject: format), as: UTF8.self)
            for key in ["waterMl", "fluidsMl"] {
                XCTAssertTrue(schema.contains("\"\(key)\""))
                XCTAssertTrue(instructions.contains(key))
            }
            for example in ["soup", "broth", "sauces", "moisture", "tea", "plain water"] {
                XCTAssertTrue(instructions.contains(example), example)
            }
        }
        XCTAssertFalse(Analyzer.instructions.contains("Do not log drinks,"))
    }

    func testBeverageAnalysisCountsTheWholeLineAndIgnoresFoodVolume() async throws {
        func review(_ json: String) async throws -> Food {
            let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
            return await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        }
        let soup = try await review(#"{"name":"Soup","sourceType":"estimate","kcal":190,"servingMillilitres":350,"quality":[{"key":"sodiumMg","amount":100}]}"#)
        XCTAssertNil(soup.quality?["waterMl"])
        XCTAssertNil(soup.quality?["fluidsMl"])
        let tea = try await review(#"{"name":"Tea","sourceType":"estimate","kcal":0,"quantity":2,"servingMillilitres":200,"quality":[{"key":"fluidsMl","amount":400}]}"#)
        XCTAssertNil(tea.quality?["waterMl"])
        XCTAssertEqual(tea.quality?["fluidsMl"], 400)
        let water = try await review(#"{"name":"Water","sourceType":"estimate","kcal":0,"quality":[{"key":"waterMl","amount":250},{"key":"fluidsMl","amount":100}]}"#)
        XCTAssertEqual(water.quality?["waterMl"], 250)
        XCTAssertEqual(water.quality?["fluidsMl"], 250)
    }

    @MainActor func testLiveHydrationExcludesSoup() async throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_HYDRATION"] == "1",
                          "Requires ChatGPT sign-in and consumes plan usage.")
        let result = try await Analyzer.analyze(images: [], note: "Я съел 350 мл томатного супа и выпил 200 мл чая без сахара и 250 мл простой газированной воды. Каждую позицию запиши отдельно.",
                                                restaurant: "", country: "GB", city: "", website: "")
        XCTAssertEqual(result.items.count, 3)
        for (name, water, fluids) in [("soup", 0.0, 0.0), ("tea", 0.0, 200.0), ("water", 250.0, 250.0)] {
            let item = try XCTUnwrap(result.items.first { $0.name.localizedCaseInsensitiveContains(name) }, name)
            XCTAssertEqual(item.quality?["waterMl"] ?? 0, water, name)
            XCTAssertEqual(item.quality?["fluidsMl"] ?? 0, fluids, name)
        }
        #else
        throw XCTSkip("Live input analysis is simulator-only.")
        #endif
    }

    func testQualityContextDistinguishesMissingFibreFromExplicitZero() throws {
        var food = Food(name: "Soup", kcal: 300, quality: [:], publishedQuality: ["freeSugarsG": 0])
        func context(_ food: Food) throws -> [String: Any] {
            let input = try Analyzer.qualityInput(food)
            let text = try XCTUnwrap(input.content.first?["text"])
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }
        let missing = try context(food)
        XCTAssertTrue(missing["fiber"] is NSNull)
        XCTAssertEqual((missing["publishedQuality"] as? [String: Double])?["freeSugarsG"], 0)
        food.fiber = 0
        XCTAssertEqual(try context(food)["fiber"] as? Double, 0)
    }
}

extension SearchTests {
    func testConnectionLostDuringNutritionPreservesOnlyCompleteFoods() async throws {
        let (lines, sender) = AsyncThrowingStream<String, Error>.makeStream()
        for delta in [#"{"foodCount":2,"foodNames":["Soup","Pasta"],"items":[{"name":"Soup","kcal":300,"#, #""protein":20,"carbs":28,"fat":12,"quantity":1},{"name":"Pasta","kcal":4"#] {
            let event = try JSONEncoder().encode(["type": "response.output_text.delta", "delta": delta])
            sender.yield("data: " + String(decoding: event, as: UTF8.self))
        }
        sender.finish(throwing: URLError(.networkConnectionLost))
        let (result, stream) = try await Analyzer.readMealStream(lines, allowRecovery: true)
        XCTAssertFalse(stream.done)
        XCTAssertEqual(result.items.map(\.name), ["Soup"])
        XCTAssertEqual(result.items.first?.kcal, 300)
        XCTAssertEqual(result.summary, Analyzer.interruptedMealNotice)
    }

    func testNoPartialFoodWhenCancelledOrRecoveryDisabled() async throws {
        for (code, allowed) in [(URLError.cancelled, true), (.timedOut, false), (.serverCertificateUntrusted, true)] {
            let (lines, sender) = AsyncThrowingStream<String, Error>.makeStream()
            let delta = #"{"items":[{"name":"Tea","kcal":2,"protein":0,"carbs":0,"fat":0}],"summary":""}"#
            let event = try JSONEncoder().encode(["type": "response.output_text.delta", "delta": delta])
            sender.yield("data: " + String(decoding: event, as: UTF8.self))
            sender.finish(throwing: URLError(code))
            do {
                _ = try await Analyzer.readMealStream(lines, allowRecovery: allowed)
                XCTFail("Unexpected recovery")
            } catch let error as URLError { XCTAssertEqual(error.code, code) }
        }
    }

    func testNutritionProgressAdvancesWhileDishNamesStayTheSame() {
        var preview = MealPreview()
        preview.append(#"{"foodCount":2,"foodNames":["A","B"],"items":[{"carbs":17,"#)
        let initial = preview.nutritionProgress
        preview.append(#""fat":10,"ingredients":[{"name":"Salt","grams":1}],"#)
        XCTAssertGreaterThan(preview.nutritionProgress, initial)
        XCTAssertLessThan(preview.nutritionProgress, 50)
        XCTAssertEqual(preview.names, ["A", "B"])
    }
}

final class FoodIconTests: XCTestCase {
    func testOnlyMealItemsRequestAnIconAndAllChoicesHaveArtwork() throws {
        typealias Object = [String: Any]
        func fields(qualityOnly: Bool) throws -> Object {
            let schema = try XCTUnwrap(MealSchema.format(qualityOnly: qualityOnly)["schema"] as? Object)
            let root = try XCTUnwrap(schema["properties"] as? Object)
            let list = try XCTUnwrap(root["items"] as? Object)
            let line = try XCTUnwrap(list["items"] as? Object)
            XCTAssertEqual((line["required"] as? [String])?.contains("icon"), !qualityOnly)
            return try XCTUnwrap(line["properties"] as? Object)
        }
        let food = try fields(qualityOnly: false)
        let icon = try XCTUnwrap(food["icon"] as? Object)
        let names = try XCTUnwrap(icon["enum"] as? [String])
        XCTAssertEqual(names, FoodIcon.keys + ["other"])
        XCTAssertEqual(names.count, 649)
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(FoodIcon.keys, FoodIcon.keys.sorted())
        XCTAssertLessThan(names.joined().count, 15_000)
        let ingredients = try XCTUnwrap(food["ingredients"] as? Object)
        let ingredient = try XCTUnwrap(ingredients["items"] as? Object)
        XCTAssertNil((ingredient["properties"] as? Object)?["icon"])
        XCTAssertNil(try fields(qualityOnly: true)["icon"])
        var artwork = Set<String>()
        for choice in FoodIcon.keys {
            XCTAssertEqual(FoodIcon.validated(choice), choice)
            let key = try XCTUnwrap(FoodIcon.key(for: Food(name: "", icon: choice)), choice)
            artwork.insert(key)
            XCTAssertNotNil(UIImage(named: "food-" + key), choice)
        }
        XCTAssertEqual(artwork.count, 642)
        XCTAssertNotNil(Bundle.main.url(forResource: "FoodIconPack-LICENSE", withExtension: "txt"))
    }

    func testModelChoiceTakesPriorityOverWordsInTheProductName() async throws {
        let cases: [(String, String?)] = [("wrapped_candy", "wrapped_candy"), ("cake_slice", "cake_slice"), ("other", nil)]
        for (choice, expected) in cases {
            let line = Analyzer.Line(name: "Птичье молоко", sourceType: "estimate", kcal: 69, icon: choice)
            let food = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
            let saved = try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(food))
            XCTAssertEqual(saved.icon, choice)
            XCTAssertEqual(FoodIcon.key(for: RecentFoods.repeatFood(saved)), expected, choice)
        }
        XCTAssertEqual(FoodIcon.key(for: Food(name: "Молоко")), "milk")
    }

    func testGenericChoicesReuseArtworkWithoutChangingTheOriginalKeys() {
        let shared = ["cookie": "chocolate_chips", "wrap": "burrito", "salad": "caesar_salad",
                      "soup": "minestrone", "cheese": "swiss_cheese", "pie": "apple_pie"]
        for (choice, key) in shared {
            XCTAssertEqual(FoodIcon.key(for: Food(name: "House special", icon: choice)), key)
            XCTAssertEqual(FoodIcon.key(for: Food(name: "House special", icon: key)), key)
        }
    }

    func testRecognizedIconPersistsAndRenamingRemovesAStaleChoice() async throws {
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(
            #"{"name":"House special","icon":"shakshuka","kcal":310,"sourceType":"estimate"}"#.utf8))
        let food = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertEqual(food.icon, "shakshuka")
        let restored = try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(food))
        XCTAssertEqual(FoodIcon.key(for: restored), "shakshuka")
        var draft = FoodDraft(RecentFoods.repeatFood(restored))
        draft.percent = "50"
        XCTAssertEqual(draft.food?.icon, "shakshuka")
        draft.name = "Banana"
        let edited = try XCTUnwrap(draft.food)
        XCTAssertNil(edited.icon)
        XCTAssertEqual(FoodIcon.key(for: edited), "banana")
    }

    func testOfflineNamesAndMissingUnknownOrUntrustedIcons() throws {
        let old = Food(name: "Chicken Caesar Salad with extra greens", kcal: 410)
        let restored = try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(old))
        XCTAssertNil(restored.icon)
        XCTAssertEqual(FoodIcon.key(for: restored), "caesar_salad")
        XCTAssertEqual(FoodIcon.key(for: Food(name: "Greek yoghurt 0%", sourceType: "barcode")), "greek_yogurt")
        XCTAssertEqual(FoodIcon.key(for: Food(name: "Греческий йогурт с клубникой")), "greek_yogurt")
        XCTAssertEqual(FoodIcon.key(for: Food(name: "Флэт уайт на овсяном молоке")), "flat_white")
        XCTAssertEqual(FoodIcon.key(for: Food(name: "Café latte")), "latte")
        XCTAssertEqual(FoodIcon.key(for: Food(name: "Banana", icon: "apple")), "apple")
        XCTAssertNil(FoodIcon.key(for: Food(name: "Stakeholder", icon: "../GitHubLogo")))
        XCTAssertNil(FoodIcon.validated("../GitHubLogo"))
    }

    func testContributionUsesFullDailyTargetsWithoutClampingOrRounding() {
        var food = Food(name: "Chicken poke", protein: 30, fat: 18, carbs: 42)
        let first = MacroTargets(protein: 120, fat: 80, carbs: 250)
        let second = MacroTargets(protein: 150, fat: 75, carbs: 250)
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: first), .protein)
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: second), .fat)
        food.multiplier = 0.001
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: second), .coffee)
        food.multiplier = 0.5
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: second), .fat)
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: .init(protein: 20, fat: 10, carbs: 20)), .carbs)
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: .init(protein: 150, fat: 90, carbs: 210)), .protein)
        food.carbs = 42.01
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: .init(protein: 150, fat: 90, carbs: 210)), .carbs)
    }

    func testCoffeeTintWhenTheConsumedMacrosAllDisplayAsZero() {
        let targets = MacroTargets(protein: 120, fat: 65, carbs: 210)
        var drink = Food(name: "Coffee", kcal: 5, protein: 0.3, fat: 0.1, carbs: 0.3)
        XCTAssertEqual(FoodIcon.Role.contribution(of: drink, to: targets), .coffee)
        drink.multiplier = 2
        XCTAssertEqual(FoodIcon.Role.contribution(of: drink, to: targets), .protein)

        var food = Food(name: "Small serving", protein: 0, fat: 0.99, carbs: 0)
        food.multiplier = 0.5
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: targets), .coffee)
        food.fat = 1
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: targets), .fat)
        food.fat = 0
        food.carbs = 1
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: targets), .carbs)
    }

    func testWaterAndNoPositiveComparableGoalsHaveDedicatedColors() {
        let food = Food(name: "Avocado", protein: 1, fat: 12, carbs: 7)
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: nil), .coffee)
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: .init(protein: 0, fat: -1, carbs: .nan)), .coffee)
        XCTAssertEqual(FoodIcon.Role.contribution(of: food, to: .init(protein: 0, carbs: 200)), .carbs)
        let coffee = Food(name: "Americano", kcal: 0, protein: 0, quality: ["fluidsMl": 250])
        XCTAssertEqual(FoodIcon.Role.contribution(of: coffee, to: .init(protein: 100)), .coffee)
        let water = Food(name: "Spring", kcal: 0, quality: ["waterMl": 250, "fluidsMl": 250])
        XCTAssertEqual(FoodIcon.Role.contribution(of: water, to: nil), .water)
        XCTAssertEqual(FoodIcon.key(for: water), "water")
    }
}

extension SearchTests {
    func testCountedHalfUsesWholePieceWeightAndAlreadyScaledLineTotals() async throws {
        let json = #"""
        {"name":"Chicken sandwich","portion":"½ sandwich","countUnit":{"singular":"sandwich","plural":"sandwiches"},
         "quantity":0.5,"servingGrams":180,"servingWeightEstimated":false,"sourceType":"label","kcal":210,
         "protein":14,"fat":8,"carbs":20.5,"fiber":2,"extras":{"basis":"serving","sugarsG":6},
         "quality":[{"key":"sodiumMg","amount":250}]}
        """#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertEqual(item.compactPortion, "½ sandwich · 90 g")
        XCTAssertEqual(item.sugars, 3)
        XCTAssertEqual(item.nutrients[.sodiumMg]?.value, 250)
        XCTAssertEqual(item.kcal, 210)
        XCTAssertEqual(item.multiplier, 1)
        var draft = FoodDraft(item)
        draft.compactCount = "1"
        let whole = try XCTUnwrap(draft.food)
        XCTAssertEqual(whole.compactPortion, "1 sandwich · 180 g")
        XCTAssertEqual([whole].total(\.kcal).value, 420)
        XCTAssertEqual([whole].total(\.sugars).value, 6)

        let url = "https://example.org/menu"
        let menu = #"""
        {"name":"Sandwich","restaurant":"Example","sourceURL":"\#(url)","market":"GB","standard":true,
         "quantity":0.5,"countUnit":{"singular":"sandwich","plural":"sandwiches"},"estimatedFields":[],
         "servingGrams":180,"servingWeightEstimated":false,"sourceType":"official","kcal":210,
         "carbs":20.5,"extras":{"basis":"100g","sugarsG":6}}
        """#
        let official = try await reviewed(menu, url: url)
        XCTAssertEqual(official.sourceType, "official")
        XCTAssertEqual(official.compactPortion, "½ sandwich · 90 g")
        XCTAssertEqual(official.sugars ?? -1, 5.4, accuracy: 0.0001)
    }

    func testRemainingHalfOfBakedWholeUsesVisibleTotalsAndScalesToWhole() async throws {
        let json = #"""
        {"name":"Apple and berry crumble","portion":"½ crumble","countUnit":{"singular":"crumble","plural":"crumbles"},
         "sourceType":"estimate","quantity":0.5,"piecesPerServing":null,"servingGrams":320,"servingWeightEstimated":true,
         "kcal":339,"protein":4,"fat":15,"carbs":47,"fiber":4,
         "ingredients":[{"name":"Fruit filling","grams":100,"kcal":65,"protein":0.5,"fat":0.2,"carbs":15,"fiber":2},
                        {"name":"Crumble topping","grams":60,"kcal":274,"protein":3.5,"fat":14.8,"carbs":32,"fiber":2}]}
        """#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertEqual(item.compactPortion, "½ crumble · ≈160 g")
        XCTAssertEqual(item.multiplier, 1)
        XCTAssertEqual(item.kcal, 339)
        XCTAssertEqual(item.ingredients?.compactMap(\.grams).reduce(0, +), 160)
        var draft = FoodDraft(item)
        XCTAssertEqual(draft.compactCount, "0.5")
        XCTAssertEqual(draft.compactWeight, "160")
        let presets = draft.compactPresets
        XCTAssertEqual(presets.smaller.label, "½ crumble")
        XCTAssertEqual(presets.smaller.multiplier, draft.consumedMultiplier)
        XCTAssertEqual(presets.larger.label, "1 crumble")
        draft.selectCompactFraction(presets.larger.multiplier)
        let whole = try XCTUnwrap(draft.food)
        XCTAssertEqual(whole.compactPortion, "1 crumble · ≈320 g")
        XCTAssertEqual([whole].total(\.kcal).value, 678)
        XCTAssertEqual([whole].total(\.fiber).value, 8)
        draft.selectCompactFraction(presets.smaller.multiplier)
        XCTAssertEqual(draft.food?.compactPortion, "½ crumble · ≈160 g")
        XCTAssertEqual(draft.portionNutritionText(for: .kcal, editing: false), "339")
    }

    func testMissingCountUnitRequiresAnExplicitMatchingHalf() async {
        var line = Analyzer.Line(name: "Apple crumble", portion: "½ crumble", sourceType: "estimate",
                                 quantity: 0.5, kcal: 339, servingGrams: 320)
        for portion in ["½ crumble", "half a crumble", "1/2 crumble"] {
            line.portion = portion
            let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
            XCTAssertEqual(item.compactPortion, "½ crumble · ≈160 g")
            XCTAssertEqual(item.kcal, 339)
        }
        for portion in ["1 crumble", "½ serving", "½ dish", "½ crumble with custard"] {
            line.portion = portion
            let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
            XCTAssertNil(item.countUnit)
            XCTAssertNil(item.kcal)
        }
    }

    func testCountLabelsRejectMeasurementsAndFractionsRequireACountableItem() async {
        let bad = FoodCountUnit(singular: "1 serving", plural: "servings")
        var line = Analyzer.Line(name: "Rice", sourceType: "estimate", quantity: 1, kcal: 180,
                                 servingGrams: 130, countUnit: bad)
        let rice = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertNil(rice.countUnit)
        XCTAssertEqual(rice.compactPortion, "≈130 g")
        line.quantity = 0.5
        let invalid = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertNil(invalid.kcal)
        XCTAssertEqual(invalid.servingCount, 1)
    }
}
