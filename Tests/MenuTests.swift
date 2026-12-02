import XCTest
@testable import Ritm

final class MenuTests: XCTestCase {
    @MainActor func testSlugCannotEscapeUKProducts() {
        for bad in [".", "x/y", "%20", "", "../us", "x?size=1", "a#b", "a\n"] {
            XCTAssertNil(UKMenu.url(bad))
        }
        XCTAssertEqual(UKMenu.url("big-mac")?.host, "www.mcdonalds.com")
    }

    @MainActor func testUsesOnlyPortionColumnAndExactNutrients() throws {
        var rows = [
            ["Nutritional Information", "Per Portion", "% RI"],
            ["Energy (kJ)", "1760", "20%"],
            ["Energy (kcal)", "421", "21%"],
            ["Fat (g)", "20", "30%"],
            ["of which saturated (g)", "3", "15%"],
            ["Carbohydrate (g)", "37", "15%"],
            ["Fibre (g)", "2.4", ""],
            ["Protein (g)", "22", "44%"]
        ]
        let url = try XCTUnwrap(UKMenu.url("sample"))
        let item = try XCTUnwrap(UKMenu.parse(name: "Sample", rows: rows, url: url))
        XCTAssertEqual(item.kcal, 421)
        XCTAssertEqual(item.fat, 20)
        XCTAssertEqual(item.carbs, 37)
        XCTAssertEqual(item.fiber, 2.4)
        XCTAssertEqual(item.protein, 22)
        rows[6][1] = "<0.5"
        XCTAssertNil(UKMenu.parse(name: "Sample", rows: rows, url: url)?.fiber)
        rows[0][1] = "Per 100g"
        XCTAssertNil(UKMenu.parse(name: "Sample", rows: rows, url: url))
    }
}

extension MenuTests {
    @MainActor func testLiveMediumFries() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE"] == "1")
        let food = try await UKMenu.fetch(slug: "fries-medium")
        XCTAssertTrue((250...450).contains(food.kcal ?? 0))
        XCTAssertNotNil(food.fiber)
        XCTAssertTrue(food.name.contains("Fries"))
        print("Live UK menu", food)
    }

    func testUKConflictingProductsAndSizes() throws {
        let data = Data(#"{"name":"McDonald's Fries","portion":"1 × средняя порция","market":"GB","quantity":1,"standard":true}"#.utf8)
        var line = try JSONDecoder().decode(Analyzer.Line.self, from: data)
        XCTAssertEqual(Analyzer.ukSlug(for: line), "fries-medium")
        XCTAssertTrue(Analyzer.matchesUK(name: "McDonald's Fries", slug: "fries-medium", line: line))
        XCTAssertFalse(Analyzer.matchesUK(name: "Loaded Fries", slug: "fries-medium", line: line))
        line.sourceURL = "https://www.mcdonalds.com/gb/en-gb/product/fries-large.html"
        XCTAssertNil(Analyzer.ukSlug(for: line))
        line.portion = nil
        XCTAssertNil(Analyzer.ukSlug(for: line))
        line.name = "Big Mac"
        line.sourceURL = "https://www.mcdonalds.com/us/en-us/product/big-mac.html"
        XCTAssertNil(Analyzer.ukSlug(for: line))
        line.sourceURL = nil
        XCTAssertTrue(Analyzer.matchesUK(name: "Big Mac®", slug: "big-mac", line: line))
        XCTAssertFalse(Analyzer.matchesUK(name: "Double Big Mac®", slug: "big-mac", line: line))
    }

    func testCustomOrderCannotFallThroughToUnverifiedAIValues() async throws {
        let url = "https://www.mcdonalds.com/gb/en-gb/product/big-mac.html"
        let data = Data(#"{"name":"Big Mac","quantity":1,"standard":false,"market":"GB","sourceType":"official","kcal":500}"#.utf8)
        var line = try JSONDecoder().decode(Analyzer.Line.self, from: data)
        line.sourceURL = url
        var stream = ResponseStream()
        try stream.consume("data: {\"type\":\"response.completed\",\"response\":{\"output\":[{\"type\":\"web_search_call\",\"status\":\"completed\",\"action\":{\"url\":\"\(url)\"}}]}}")
        let item = await Analyzer.review(line, restaurant: "McDonald’s", country: "GB", stream: stream)
        XCTAssertEqual(item.sourceType, "unknown")
        XCTAssertNil(item.kcal)
    }
}
