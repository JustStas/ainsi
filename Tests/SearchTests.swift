import XCTest
@testable import Ritm

final class SearchTests: XCTestCase {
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
    func testCanonicalFinalMessageOverridesCommentary() throws {
        var stream = ResponseStream()
        try stream.consume(#"data: {"type":"response.output_text.delta","delta":"Searching…"}"#)
        try stream.consume(#"data: {"type":"response.completed","response":{"output":[{"type":"message","content":[{"type":"output_text","text":"{final}"}]}]}}"#)
        XCTAssertEqual(try stream.finish(), "{final}")
    }
    func testRestaurantWithoutSearchCannotBecomeEstimate() async throws {
        let json = #"{"name":"Pizza","market":"GB","sourceType":"estimate","kcal":550}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "Roma", country: "GB", stream: ResponseStream())
        XCTAssertNil(item.kcal)
        XCTAssertEqual(item.sourceType, "unknown")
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
