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

    @MainActor func testUKSaltConvertsToSodiumAndSugarMeansTotalSugar() throws {
        let url = try XCTUnwrap(UKMenu.url("sample"))
        var rows = [
            ["Nutrition", "Per Portion", "% RI"],
            ["Energy (kcal)", "421 kcal"], ["Fat (g)", "20 g"],
            ["of which saturated (g)", "3.2 g"], ["Carbohydrate (g)", "37 g"],
            ["of which sugars (g)", "5.4"], ["Added sugars (g)", "1.2"],
            ["Protein (g)", "22 g"], ["Salt (g)", "1.34 g", "22%"]
        ]
        let item = try XCTUnwrap(UKMenu.parse(name: "Sample", rows: rows, url: url))
        XCTAssertEqual(item.saturatedFat, 3.2)
        XCTAssertEqual(item.sugars, 5.4)
        XCTAssertEqual(item.sodium, 536)
        rows[5][0] = "of which sugar (g)"
        XCTAssertEqual(UKMenu.parse(name: "Sample", rows: rows, url: url)?.sugars, 5.4)
        rows[5][1] = "<0.5"
        rows[8][1] = "0"
        let trace = try XCTUnwrap(UKMenu.parse(name: "Sample", rows: rows, url: url))
        XCTAssertNil(trace.sugars)
        XCTAssertEqual(trace.sodium, 0)
        rows.append(["Salt (g)", "2"])
        XCTAssertNil(UKMenu.parse(name: "Sample", rows: rows, url: url))
    }

    @MainActor func testDipHeadingProvidesPackSizeWithoutGuessingDensity() throws {
        let rows = [["Nutrition", "Per Portion"], ["Energy (kcal)", "60"], ["Fat (g)", "0"],
                    ["Carbohydrates (g)", "15"], ["Protein (g)", "0.4"]]
        for (heading, slug, grams, ml) in [
            ("Sweet & Smoky BBQ Dip - 40g", "sweet-and-smoky-bbq-dip-40g", 40.0 as Double?, nil as Double?),
            ("Sweet & Sour Dip - 25ml", "sweet-sour-dip-25ml", nil, 25)
        ] {
            let page = try XCTUnwrap(UKMenu.url(slug))
            let dip = try XCTUnwrap(UKMenu.parse(name: heading, rows: rows, url: page))
            XCTAssertEqual(dip.gramsPerServing, grams)
            XCTAssertEqual(dip.millilitresPerServing, ml)
            XCTAssertEqual(dip.portionWeightEstimated, false)
        }
    }
}

extension MenuTests {
    private static let britishOrder: [(name: String, heading: String, slug: String)] = [
        ("Double Cheeseburger", "Double Cheeseburger", "double-cheeseburger"),
        ("Large Paprika McShaker® Fries", "Limited Time Only Paprika McShaker® Fries - Large", "paprika-shaker-fries-large"),
        ("Chocolate Brownie", "Chocolate Brownie", "chocolate-brownie"),
        ("20 Chicken McNuggets® Sharebox®", "20 Chicken McNuggets® Sharebox®", "20-chicken-mcnuggets-sharebox"),
        ("Szechuan Sauce", "Limited Time Only Szechuan Dip", "szechuan-dip"),
        ("Hot Honey Dip", "Limited Time Only Hot Honey Dip", "hot-honey-dip"),
        ("Sweet and Smoky BBQ", "Sweet & Smoky BBQ Dip - 40g", "sweet-and-smoky-bbq-dip-40g"),
        ("Sweet & Sour Dip", "Sweet & Sour Dip - 25ml", "sweet-sour-dip-25ml")
    ]

    func testSixAndNinePiecePacksMatchOnlyTheirOwnUKTable() {
        for count in [6, 9] {
            let slug = "chicken-mcnuggets-\(count)-pieces"
            let heading = "\(count) Piece Chicken McNuggets®"
            let other = count == 6 ? 9 : 6
            for name in [heading, "\(count) Chicken McNuggets", "Chicken McNuggets (\(count) pieces)"] {
                var line = Analyzer.Line(name: name, portion: "2 × \(count) pieces, dips separate",
                                         quantity: 2, standard: true)
                XCTAssertEqual(Analyzer.ukSlug(for: line), slug)
                XCTAssertTrue(Analyzer.matchesUK(name: heading, slug: slug, line: line))
                XCTAssertFalse(Analyzer.matchesUK(name: "\(other) Piece Chicken McNuggets®", slug: slug, line: line))
                line.sourceURL = "https://www.mcdonalds.com/gb/en-gb/product/chicken-mcnuggets-\(other)-pieces.html"
                XCTAssertNil(Analyzer.ukSlug(for: line))
            }
            for name in ["Chicken McNuggets", "\(count) Spicy Chicken McNuggets", "\(count) Chicken McNuggets Meal"] {
                XCTAssertFalse(Analyzer.matchesUK(name: heading, slug: slug, line: Analyzer.Line(name: name)))
            }
        }
    }

    func testNuggetPackCountsAndDipsMustBeUnambiguous() {
        for count in [6, 9, 20] {
            let slug = count == 20 ? "20-chicken-mcnuggets-sharebox" : "chicken-mcnuggets-\(count)-pieces"
            let name = count == 20 ? "20 Chicken McNuggets® Sharebox®" : "\(count) Piece Chicken McNuggets®"
            var line = Analyzer.Line(name: name, sourceURL: "https://www.mcdonalds.com/gb/en-gb/product/\(slug).html",
                                     quantity: count)
            XCTAssertNil(Analyzer.ukSlug(for: line))
            line.quantity = 1
            for detail in ["1 box without dips", "1 × \(count) nuggets, sauces separate"] {
                line.portion = detail
                XCTAssertEqual(Analyzer.ukSlug(for: line), slug)
            }
            for detail in ["4 nuggets", "1 pack of 4", "4 pcs", "including 1 dip", "sauce included", "+ 2 dips"] {
                line.portion = detail
                XCTAssertNil(Analyzer.ukSlug(for: line), detail)
            }
        }
    }

    func testReceiptNamesResolveToExactUKProducts() {
        for row in Self.britishOrder {
            let line = Analyzer.Line(name: row.name, quantity: 1, standard: true)
            XCTAssertEqual(Analyzer.ukSlug(for: line), row.slug, row.name)
            XCTAssertTrue(Analyzer.matchesUK(name: row.heading, slug: row.slug, line: line), row.name)
        }
    }

    func testUKMatchesRejectContradictoryPortionsAndVariants() {
        for (index, detail) in [(0, "2 burgers, each with extra cheese"), (1, "1 × medium"),
                                (3, "1 × 6 nuggets"), (3, "1 box including 4 dips"),
                                (6, "1 × 25 g dip"), (7, "1 × 40ml dip")] {
            let row = Self.britishOrder[index]
            let line = Analyzer.Line(name: row.name, portion: detail, quantity: 1, standard: true)
            XCTAssertFalse(Analyzer.matchesUK(name: row.heading, slug: row.slug, line: line), detail)
        }
        let paprika = Analyzer.Line(name: "Paprika McShaker Fries", portion: "Large",
                                    sourceURL: "https://www.mcdonalds.com/gb/en-gb/product/fries-large.html")
        XCTAssertNil(Analyzer.ukSlug(for: paprika))
        let bbq = Analyzer.Line(name: "Sweet & Smoky BBQ Dip", portion: "1 × 40g dip")
        XCTAssertFalse(Analyzer.matchesUK(name: "BBQ Dip - 25ml", slug: "bbq-dip-25ml", line: bbq))
        let sharebox = Self.britishOrder[3]
        var nuggets = Analyzer.Line(name: sharebox.name, portion: "1 box of 20 nuggets, dips separate", quantity: 20)
        XCTAssertFalse(Analyzer.matchesUK(name: sharebox.heading, slug: sharebox.slug, line: nuggets))
        nuggets.quantity = 1
        XCTAssertTrue(Analyzer.matchesUK(name: sharebox.heading, slug: sharebox.slug, line: nuggets))
    }

    @MainActor func testLiveUKReceiptProducts() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_UK_RECEIPT"] == "1")
        let seasonal = ["paprika-shaker-fries-large", "hot-honey-dip", "szechuan-dip"]
        for row in Self.britishOrder {
            do {
                let item = try await UKMenu.fetch(slug: row.slug)
                print("Live UK receipt", row.slug, item)
                let line = Analyzer.Line(name: row.name, quantity: 1, standard: true)
                XCTAssertTrue(Analyzer.matchesUK(name: item.name, slug: row.slug, line: line), row.name)
                if row.slug == "20-chicken-mcnuggets-sharebox" {
                    XCTAssertTrue((600...1200).contains(item.kcal ?? 0), "Expected the entire box, excluding dips.")
                }
                if row.slug == "chocolate-brownie" {
                    XCTAssertNotNil(item.saturatedFat)
                    XCTAssertNotNil(item.sugars)
                    XCTAssertNotNil(item.sodium)
                }
            } catch {
                print("Unavailable UK table", row.slug, error.localizedDescription)
                if !seasonal.contains(row.slug) { XCTFail("\(row.slug) — \(error.localizedDescription)") }
            }
        }
    }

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
