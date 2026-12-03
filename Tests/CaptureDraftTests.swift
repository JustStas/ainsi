import UIKit
import Vision
import XCTest
@testable import Ritm

@MainActor
final class CaptureDraftTests: XCTestCase {
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CaptureDraftStore { CaptureDraftStore(diaryURL: url) }

    func testReviewRestoresDateProvenanceConversionsAndUnfinishedEdits() throws {
        defer { try? store.clear() }
        let original = Food(name: "Rice", kcal: 640, sourceType: "menu",
                            estimatedFields: ["kcal"], gramsPerServing: 320)
        var rice = FoodDraft(original)
        rice.quantity = "0,5"
        XCTAssertTrue(rice.selectUnit(.ounces))
        var unfinished = FoodDraft(Food())
        unfinished.quantity = "1,"
        unfinished.kcal = "."
        let draft = CaptureDraft(day: "2026-11-29", note: "Рис", restaurant: "A", city: "Bath",
                                 website: "https://example.org", country: "GB",
                                 summary: "Check portions", foods: [rice, unfinished])
        try store.save(draft, photos: [])
        let restored = try XCTUnwrap(store.load())
        XCTAssertEqual(restored, draft)
        XCTAssertEqual(restored.foods[0].consumedMultiplier, 0.5)
        XCTAssertNil(restored.foods[1].food)
        XCTAssertFalse(restored.alreadyLogged([original]))
        XCTAssertTrue(restored.alreadyLogged([original, unfinished.original]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testInterruptedAnalysisIsIsolatedAndProtected() throws {
        defer { try? store.clear() }
        let photo = CapturePhoto(image: UIGraphicsImageRenderer(size: CGSize(width: 2050, height: 12)).image { _ in })
        let draft = CaptureDraft(day: "2026-12-01", photoIDs: [photo.id], analysing: true)
        try store.save(draft, photos: [photo])
        let other = CaptureDraftStore(diaryURL: url.appendingPathExtension("other"))
        XCTAssertNil(try other.load())
        try other.clear()
        XCTAssertEqual(try store.load(), draft)
        let recovered = try XCTUnwrap(store.photos(for: draft).first)
        XCTAssertEqual(recovered.id, photo.id)
        XCTAssertEqual(recovered.jpeg, photo.jpeg)
        XCTAssertLessThanOrEqual(recovered.image.size.width, 2048)
        let files = try FileManager.default.contentsOfDirectory(at: store.directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 2)
        let values = try store.directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
        #if !targetEnvironment(simulator)
        for file in files {
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            let protection = attributes[.protectionKey]
            XCTAssertEqual((protection as? FileProtectionType)?.rawValue ?? (protection as? String),
                           FileProtectionType.complete.rawValue)
        }
        #endif
        let photoFile = try XCTUnwrap(files.first { $0.pathExtension == "jpg" })
        let oldDate = Date(timeIntervalSince1970: 1_500_000_000)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: photoFile.path)
        var edited = draft
        edited.note = "Toast"
        try store.save(edited, photos: [photo])
        let attributes = try FileManager.default.attributesOfItem(atPath: photoFile.path)
        XCTAssertEqual(attributes[.modificationDate] as? Date, oldDate)
        edited.photoIDs = []
        try store.save(edited, photos: [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).count, 1)
        try store.clear()
        XCTAssertNil(try store.load())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory.path))
    }

    func testMissingPhotoDoesNotEraseDescriptionAndBadReplacementKeepsPreviousDraft() throws {
        defer { try? store.clear() }
        let photo = CapturePhoto(image: UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { _ in })
        let draft = CaptureDraft(day: "2026-12-01", note: "Toast", photoIDs: [photo.id])
        try store.save(draft, photos: [photo])
        XCTAssertThrowsError(try store.save(draft, photos: []))
        XCTAssertEqual(try store.load(), draft)
        let files = try FileManager.default.contentsOfDirectory(at: store.directory, includingPropertiesForKeys: nil)
        try FileManager.default.removeItem(at: XCTUnwrap(files.first { $0.pathExtension == "jpg" }))
        XCTAssertEqual(try store.load()?.note, "Toast")
        XCTAssertTrue(try store.photos(for: draft).isEmpty)
    }

    func testCorruptMetadataIsReportedWithoutRemovingIt() throws {
        defer { try? store.clear() }
        try store.save(CaptureDraft(day: "2026-12-01", note: "Toast"), photos: [])
        let files = try FileManager.default.contentsOfDirectory(at: store.directory, includingPropertiesForKeys: nil)
        let file = try XCTUnwrap(files.first)
        try Data("broken".utf8).write(to: file)
        XCTAssertThrowsError(try store.load())
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
}

final class ReceiptPrivacyTests: XCTestCase {
    private func line(_ text: String, _ y: CGFloat) -> ReceiptPrivacy.Line {
        .init(text: text, box: CGRect(x: 0.15, y: y, width: 0.35, height: 0.02))
    }

    private var lines: [ReceiptPrivacy.Line] {
        [line("Order #456", 0.08), line("A restaurant", 0.15), line("Delivered 10 June 2026", 0.18),
         line("Your order (2 items)", 0.32), line("Burger", 0.38), line("Sauce", 0.67),
         line("Service fee", 0.73), line("Delivery fee", 0.76)]
    }

    func testBoundsKeepMerchantThroughLastModifierAndExcludePrivateSections() throws {
        let rect = try XCTUnwrap(ReceiptPrivacy.bounds(in: lines.reversed()))
        XCTAssertEqual(rect.minX, 0)
        XCTAssertEqual(rect.maxX, 1)
        XCTAssertGreaterThan(rect.minY, 0.10)
        XCTAssertLessThan(rect.minY, 0.15)
        XCTAssertGreaterThan(rect.maxY, 0.69)
        XCTAssertLessThan(rect.maxY, 0.73)
        var oneItem = lines
        oneItem.remove(at: 6)
        oneItem[3] = line("Your order (1 item)", 0.32)
        let deliveryOnly = try XCTUnwrap(ReceiptPrivacy.bounds(in: oneItem))
        XCTAssertGreaterThan(deliveryOnly.maxY, rect.maxY)
        XCTAssertLessThan(deliveryOnly.maxY, 0.76)
    }

    func testMissingDuplicatedAndMisplacedAnchorsLeaveImageAlone() {
        for index in [0, 1, 2, 3] {
            var input = lines
            input.remove(at: index)
            XCTAssertNil(ReceiptPrivacy.bounds(in: input))
        }
        XCTAssertNil(ReceiptPrivacy.bounds(in: Array(lines.dropLast(2))))
        XCTAssertNil(ReceiptPrivacy.bounds(in: lines + [line("Order #999", 0.45)]))
        XCTAssertNil(ReceiptPrivacy.bounds(in: lines + [line("Service fee", 0.44)]))
        var misplaced = lines
        misplaced[6] = line("Service fee", 0.30)
        XCTAssertNil(ReceiptPrivacy.bounds(in: misplaced))
        XCTAssertNil(ReceiptPrivacy.bounds(in: [line("Order again", 0.1)] + lines.dropFirst()))
    }

    func testReceiptRecognitionAllowsMergedLogoAndMerchant() {
        var input = lines
        input[1] = .init(text: "Logo Restaurant", box: CGRect(x: 0.04, y: 0.15, width: 0.3, height: 0.02))
        input[2] = .init(text: "Delivered 10 June 2026", box: CGRect(x: 0.15, y: 0.18, width: 0.33, height: 0.02))
        XCTAssertNotNil(ReceiptPrivacy.bounds(in: input))
        input[1] = .init(text: "Logo only", box: CGRect(x: 0.04, y: 0.15, width: 0.07, height: 0.02))
        XCTAssertNil(ReceiptPrivacy.bounds(in: input))
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testLocalReceiptImages() async throws {
        guard let path = ProcessInfo.processInfo.environment["RECEIPT_FIXTURES"] else {
            throw XCTSkip("Set RECEIPT_FIXTURES to the local directory containing seven sample images.")
        }
        // No account, network requests, persisted photos or OCR text in test output.
        let expected = [4: ("donald", "sour dip"), 5: ("ginger", "houmus"), 7: ("patty", "brie bites")]
        for index in 1...7 {
            let url = URL(fileURLWithPath: path).appendingPathComponent("\(index)-Photo-\(index).jpg")
            let input = CapturePhoto(image: try XCTUnwrap(UIImage(contentsOfFile: url.path)))
            let prepared = await ReceiptPrivacy.prepare(input.jpeg)
            guard let (merchant, last) = expected[index] else {
                XCTAssertTrue(input.jpeg == prepared, "Unexpected crop in sample \(index)")
                continue
            }
            let crop = try XCTUnwrap(UIImage(data: prepared)?.cgImage)
            XCTAssertLessThan(crop.height, Int(input.image.size.height))
            XCTAssertEqual(crop.width, Int(input.image.size.width))
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: crop, options: [:]).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: " ").lowercased()
            XCTAssertTrue(text.contains(merchant) && text.contains("your order") && text.contains(last),
                          "Missing merchant or item in sample \(index)")
            for label in ["order #", "service fee", "delivery fee", "apple pay", "delivery details"] {
                XCTAssertFalse(text.contains(label), "Unexpected receipt header or footer in sample \(index)")
            }
        }
    }
    #endif
}
