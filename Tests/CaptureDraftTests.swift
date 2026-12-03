import UIKit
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
