import XCTest
@testable import Ainsi

final class BarcodeStoreTests: XCTestCase {
    func testCheckDigitAndEquivalentUPC() {
        XCTAssertEqual(BarcodeCode.validated(" 4006 3813 3393 1 "), "4006381333931")
        XCTAssertEqual(BarcodeCode.validated("036000291452"), BarcodeCode.validated("0036000291452"))
        XCTAssertEqual(BarcodeCode.validated("96385074"), "96385074")
        for bad in ["00000000", "4006381333932", "4006381333931/", "abc", "", "１２３４５６７８"] {
            XCTAssertNil(BarcodeCode.validated(bad))
        }
    }

    func testProductQRRetainsOnlyTheCanonicalGTIN() {
        XCTAssertEqual(BarcodeCode.validated("https://id.gs1.org/01/04006381333931/10/BATCH?serial=private#foo"), "4006381333931")
        XCTAssertEqual(BarcodeCode.validated("https://example.org/items/01/00036000291452"), "036000291452")
        XCTAssertEqual(BarcodeCode.validated("https://example.org/01/00000096385074"), "96385074")
        XCTAssertEqual(BarcodeCode.validated("https://example.org/01/4006381333931"), "4006381333931")
        XCTAssertEqual(BarcodeCode.validated("https://example.org/01/04006381333931/21/01"), "4006381333931")
        XCTAssertEqual(BarcodeCode.validated("14006381333938"), "14006381333938")
        XCTAssertEqual(BarcodeCode.validated("https://example.org/01/14006381333938"), "14006381333938")
    }

    func testIgnoresNonProductQRAndMalformedDigitalLinks() {
        for bad in ["https://example.org/products/4006381333931", "https://example.org/?item=/01/04006381333931",
                    "file:///01/04006381333931", "https://example.org/01/04006381333932",
                    "https://example.org/01/00000000000000", "https://example.org/01/04006381333931foo",
                    "https://example.org/01//04006381333931", "https://example.org/01/04006-381333931",
                    "https://example.org/01/04006381333931/01/14006381333938", "14006381333939"] {
            XCTAssertNil(BarcodeCode.validated(bad), bad)
        }
    }

    func testOfflineCacheRestoresOriginalAmountAndFreshIdentityPerDiary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("diary.json")
        let cache = BarcodeStore(diaryURL: url)
        let code = "4006381333931"
        var item = Food(name: "Oats", kcal: 360, multiplier: 0.5, servingCount: 1, gramsPerServing: 100)
        try cache.save(item, code: code)
        let restored = try XCTUnwrap(BarcodeStore(diaryURL: url).load(code))
        XCTAssertEqual(cache.load("https://example.org/01/04006381333931")?.kcal, 360)
        XCTAssertEqual(restored.multiplier, 1)
        XCTAssertEqual(restored.kcal, 360)
        XCTAssertNotEqual(restored.id, item.id)
        XCTAssertNotEqual(restored.id, cache.load(code)?.id)
        XCTAssertNil(BarcodeStore(diaryURL: root.appendingPathComponent("other")).load(code))
        item.kcal = 355
        try cache.save(item, code: code)
        XCTAssertEqual(cache.load(code)?.kcal, 355)
        XCTAssertThrowsError(try cache.save(item, code: "../bad"))
    }

    func testLookupBudgetRollsOver() {
        var budget = BarcodeBudget()
        let now = Date()
        for _ in 0..<15 { XCTAssertTrue(budget.take(at: now)) }
        XCTAssertFalse(budget.take(at: now.addingTimeInterval(59)))
        XCTAssertTrue(budget.take(at: now.addingTimeInterval(61)))
    }
}

extension BarcodeStoreTests {
    func testCloudProductsUseStableGTINsValidateBeforeApplyingAndRemoveStaleProducts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = BarcodeStore(diaryURL: root.appendingPathComponent("a"))
        let target = BarcodeStore(diaryURL: root.appendingPathComponent("b"))
        XCTAssertTrue(try source.cloudEntries().isEmpty)
        let code = "4006381333931"
        let saved = expectation(forNotification: .init("AinsiSidecarChanged"), object: nil)
        try source.save(Food(name: "Oats", kcal: 355), code: code)
        wait(for: [saved], timeout: 0.1)
        let entries = try source.cloudEntries()
        XCTAssertEqual(Array(entries.keys), [code])
        try target.applyCloudEntries(entries)
        XCTAssertEqual(target.load(code)?.kcal, 355)
        XCTAssertThrowsError(try target.applyCloudEntries(["../bad": try XCTUnwrap(entries[code])]))
        XCTAssertThrowsError(try target.applyCloudEntries([code: Data([0])]))
        XCTAssertEqual(try target.cloudEntries(), entries)
        try target.applyCloudEntries([:])
        XCTAssertNil(target.load(code))
    }
}
