import XCTest
import UIKit
@testable import Ritm

final class SearchTests: XCTestCase {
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
    @MainActor func testLiveBigMac() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE"] == "1")
        let f = try await UKMenu.fetch(slug: "big-mac")
        XCTAssertTrue((400...650).contains(f.kcal ?? 0))
        XCTAssertNotNil(f.fiber)
        XCTAssertTrue(f.name.contains("Big Mac"))
        print("Live UK menu", f)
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
        XCTAssertTrue(result.summary.contains("Web search completed."))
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
            XCTAssertTrue(result.summary.contains("Web search completed."))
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
                XCTAssertTrue(["menu", "estimate", "official", "verified"].contains(item.sourceType))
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
    func testRestaurantWithoutSearchKeepsClearlyLabelledEstimate() async throws {
        let json = #"{"name":"Pizza","market":"GB","sourceType":"estimate","kcal":550}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "Roma", country: "GB", stream: ResponseStream())
        XCTAssertEqual(item.kcal, 550)
        XCTAssertEqual(item.sourceType, "estimate")
        XCTAssertNil(item.sourceURL)
        XCTAssertFalse(item.note.isEmpty)
    }
    func testPartialMenuKeepsPublishedCaloriesAndLabelsEstimatedMacros() async throws {
        let json = #"{"name":"Smokey Robinson","restaurant":"Patty&Bun","market":"GB","sourceType":"official","sourceURL":"https://pattyandbun.co.uk/menu/","kcal":850,"protein":40,"fat":50,"carbs":60,"fiber":3,"estimatedFields":["protein","fat","carbs","fiber"],"note":"Ккал из меню; БЖУ оценены по составу и предполагаемой массе."}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_item.done","item":{"type":"web_search_call","status":"completed","action":{"sources":[{"url":"https://pattyandbun.co.uk/menu/"}]}}}"#)
        let item = await Analyzer.review(line, restaurant: "Patty&Bun", country: "GB", stream: stream)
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
    func testNativeTableWinsOverEstimateAndOnlyExplicitGapsAreFilled() throws {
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
    func testMatchingNonUKChainMenuCanMixPublishedAndEstimatedValues() async throws {
        let json = #"{"name":"Big Mac","restaurant":"McDonald's","market":"US","quantity":1,"standard":true,"sourceType":"menu","sourceURL":"https://www.mcdonalds.com/us/en-us/product/big-mac.html","kcal":590,"protein":25,"fiber":3,"estimatedFields":["fiber"]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_item.done","item":{"type":"web_search_call","status":"completed","action":{"sources":[{"url":"https://www.mcdonalds.com/us/en-us/product/big-mac.html"}]}}}"#)
        let item = await Analyzer.review(line, restaurant: "McDonald's", country: "US", stream: stream)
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
        XCTAssertNil(wrongMarket.protein)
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

    func testDescriptionWithoutPhotosCannotClaimVisibleLabel() async throws {
        let json = #"{"name":"Soup","market":"GB","sourceType":"label","kcal":190,"protein":8,"note":"Фото подтверждает калорийность."}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream(), hasImages: false)
        XCTAssertEqual(item.sourceType, "estimate")
        XCTAssertEqual(item.kcal, 190)
        XCTAssertEqual(item.protein, 8)
        XCTAssertEqual(item.estimatedFields, ["kcal", "protein"])
        XCTAssertFalse(item.note.isEmpty)
        XCTAssertFalse(item.note.contains("Фото подтверждает"))
        XCTAssertNil(item.sourceURL)
    }

    func testDescriptionCannotUseLabelToBypassChainMarketCheck() async throws {
        let json = #"{"name":"Big Mac","market":"GB","quantity":1,"standard":true,"sourceType":"label","kcal":550}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "McDonald's", country: "US", stream: ResponseStream(), hasImages: false)
        XCTAssertEqual(item.sourceType, "unknown")
        XCTAssertNil(item.kcal)
    }
    func testCustomizedUKChainKeepsOnlyExplicitEstimates() async throws {
        let json = #"{"name":"Big Mac without sauce","market":"GB","quantity":1,"standard":false,"sourceType":"menu","kcal":400,"protein":25,"estimatedFields":["kcal","protein"]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "McDonald's", country: "GB", stream: ResponseStream())
        XCTAssertEqual(item.kcal, 400)
        XCTAssertEqual(item.protein, 25)
        XCTAssertEqual(item.sourceType, "estimate")
        XCTAssertEqual(item.estimatedFields, ["kcal", "protein"])
        XCTAssertNil(item.sourceURL)
    }
    func testWrongRestaurantSiteCannotPassAsOfficial() async throws {
        let json = #"{"name":"Pizza","restaurant":"Roma","market":"GB","sourceURL":"https://another.example/pizza","sourceType":"official","kcal":550}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_item.done","item":{"type":"web_search_call","status":"completed","action":{"sources":[{"url":"https://another.example/pizza"}]}}}"#)
        let item = await Analyzer.review(line, restaurant: "Roma", country: "GB", stream: stream, website: "https://roma.example")
        XCTAssertNil(item.kcal)
        XCTAssertEqual(item.sourceType, "unknown")
    }
    func testInventedNutritionCannotPassAsOfficial() async throws {
        let json = #"{"name":"Pizza","market":"GB","sourceURL":"https://example.org/pizza","sourceType":"official","kcal":550}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self,from:Data(json.utf8))
        let item = await Analyzer.review(line, restaurant:"Roma",country:"GB",stream:ResponseStream())
        XCTAssertEqual(item.sourceType, "unknown")
        XCTAssertNil(item.kcal)
    }
    func testWrongCountryCannotUseUKMenu() async throws {
        let json = #"{"name":"Big Mac","quantity":1,"standard":true,"market":"US","sourceType":"estimate","kcal":550}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self,from:Data(json.utf8))
        let item = await Analyzer.review(line, restaurant:"McDonald's",country:"GB",stream:ResponseStream())
        XCTAssertNil(item.kcal)
    }
    func testScalePreservesAttributionButEditingMacrosChangesIt() throws {
        var food = Food()
        food.name = "Big Mac"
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
            if key != "plates" { XCTAssertTrue(result.summary.contains("Web search completed."), key) }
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
                for part in ["cheeseburger", "brownie", "nugget"] {
                    XCTAssertTrue(result.items.contains { $0.name.lowercased().contains(part) && $0.sourceType == "verified" }, part)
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

    func testUnrelatedDomainInSearchCannotSupplyPublishedNumbers() async throws {
        let url = "https://calories.example/foo"
        let food = try await reviewed(#"{"name":"Wrap","restaurant":"Local Grill","market":"GB","sourceType":"menu","sourceURL":"https://calories.example/foo","kcal":500,"protein":20,"estimatedFields":["protein"]}"#, url: url)
        XCTAssertNil(food.kcal)
        XCTAssertNil(food.sourceURL)
        XCTAssertEqual(food.protein, 20)
        XCTAssertTrue(food.isEstimated("protein"))
    }

    func testCitedMerchantMenuCanGuideEstimatesForMatchingVenueOnly() async throws {
        let url = "https://deliveroo.co.uk/menu/london/stratford/ginger-and-mint-east-village"
        let json = #"{"name":"Wrap","restaurant":"Ginger & Mint","market":"GB","sourceType":"menu","sourceURL":"\#(url)","kcal":520,"estimatedFields":["kcal"]}"#
        let food = try await reviewed(json, url: url, site: "https://gingerandmint.co.uk")
        XCTAssertEqual(food.sourceURL, url)
        XCTAssertEqual(food.sourceType, "merchant")
        XCTAssertTrue(food.isEstimated("kcal"))
        let wrong = try await reviewed(json.replacingOccurrences(of: "Ginger & Mint", with: "Other Cafe"), url: url)
        XCTAssertNil(wrong.sourceURL)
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
    func testParallelReviewPreservesOrderAndCancellation() async throws {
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
    func testMerchantAliasRequiresWholeNameAndAcceptsCityCapitalisation() async throws {
        let path = "https://deliveroo.co.uk/menu/London/stratford/ginger-and-mint-branch"
        let json = #"{"name":"Meal","market":"GB","quantity":1,"restaurant":"Ginger and Mint","sourceURL":"\#(path.lowercased())","sourceType":"menu","kcal":540,"estimatedFields":["kcal"],"extras":{"basis":"serving","saltG":4}}"#
        let matched = try await reviewed(json, url: path)
        XCTAssertEqual(matched.sourceType, "merchant")
        XCTAssertNil(matched.sodium)
        let bad = "https://deliveroo.co.uk/menu/london/stratford/pretzel-factory"
        let wrong = try await reviewed(#"{"name":"Meal","market":"GB","restaurant":"Pret","sourceURL":"\#(bad)","sourceType":"official","kcal":540}"#, url: bad)
        XCTAssertNil(wrong.kcal)
    }

    func testOtherMarketWebsiteCannotConfirmDomesticMeal() async throws {
        let path = "https://mygrill.com.au/menu"
        let wrong = try await reviewed(#"{"name":"Meal","market":"GB","restaurant":"My Grill","sourceURL":"\#(path)","sourceType":"official","kcal":540}"#, url: path)
        XCTAssertNil(wrong.kcal)
        XCTAssertNil(wrong.sourceURL)
    }
}

extension SearchTests {
    func testGingerMenuRedirectIsIngredientEvidenceOnly() async throws {
        let original = "https://www.gingerandminteast.com/s/ginger.pdf"
        let redirected = "https://static1.squarespace.com/static/685952834847ff536339bf52/t/690b698581730e20aaf025ae/1762355589330/ginger.pdf"
        let json = #"{"name":"Cool and Spicy","restaurant":"Ginger & Mint","market":"GB","sourceType":"menu","sourceURL":"\#(original)","kcal":145,"estimatedFields":["kcal"],"quantity":1}"#
        let match = try await reviewed(json, url: redirected)
        XCTAssertEqual(match.sourceURL, original)
        XCTAssertTrue(match.isEstimated("kcal"))
        let unsupported = try await reviewed(json.replacingOccurrences(of: "[\"kcal\"]", with: "[]"), url: redirected)
        XCTAssertNil(unsupported.kcal)
        let withoutEvent = try await reviewed(json)
        XCTAssertEqual(withoutEvent.sourceURL, "https://www.gingerandminteast.com/menu")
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
