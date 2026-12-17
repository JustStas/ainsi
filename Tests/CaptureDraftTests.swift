import SwiftUI
import UIKit
import Vision
import XCTest
@testable import Ainsi

@MainActor
final class CaptureDraftTests: XCTestCase {
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CaptureDraftStore { CaptureDraftStore(diaryURL: url) }

    func testParkingOldDraftPreservesPhotosAndProtectsCurrentDraft() throws {
        defer { try? store.clear() }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }
        let photo = CapturePhoto(image: image)
        let old = CaptureDraft(day: "2026-12-01", note: "Breakfast", photoIDs: [photo.id])
        try store.save(old, photos: [photo])
        let saved = try store.park()
        defer { try? saved.clear() }
        XCTAssertNil(try store.load())
        XCTAssertEqual(try store.parked().map(\.directory.lastPathComponent), [saved.directory.lastPathComponent])
        XCTAssertEqual(try saved.photos(for: old).first?.jpeg, photo.jpeg)
        let fresh = CaptureDraft(day: "2026-12-02", note: "Lunch")
        try store.save(fresh, photos: [])
        XCTAssertThrowsError(try store.restore(saved))
        XCTAssertEqual(try store.load(), fresh)
        try store.clear()
        try store.restore(saved)
        XCTAssertEqual(try store.load(), old)
        XCTAssertEqual(try store.photos(for: old).first?.jpeg, photo.jpeg)
        XCTAssertTrue(try store.parked().isEmpty)
    }

    func testDamagedDraftCanBeKeptWhileStartingNewMeal() throws {
        defer { try? store.clear() }
        try store.save(CaptureDraft(day: "2026-12-01", note: "Toast"), photos: [])
        try Data("broken".utf8).write(to: store.directory.appendingPathComponent("draft.json"))
        let saved = try store.park()
        defer { try? saved.clear() }
        try store.save(CaptureDraft(day: "2026-12-02", note: "Other"), photos: [])
        XCTAssertEqual(try store.load()?.note, "Other")
        XCTAssertThrowsError(try saved.load())
        XCTAssertEqual(try store.parked().count, 1)
    }

    func testMealSummariesListIndependentDraftsWithoutReadingOrRemovingPhotos() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = CaptureDraftStore(diaryURL: root.appendingPathComponent("diary"))
        let reviewed = legacy.newMeal()
        let photoOnly = legacy.newMeal()
        let unpublished = legacy.newMeal()
        let unreadable = legacy.newMeal()
        let label = try legacy.label(for: "4006381333931")
        XCTAssertNotEqual(reviewed, photoOnly)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reviewed.directory.path))
        XCTAssertTrue(legacy.ownsMealDirectory(legacy.directory))
        XCTAssertTrue(legacy.ownsMealDirectory(reviewed.directory))
        XCTAssertFalse(legacy.ownsMealDirectory(label.directory))
        XCTAssertFalse(legacy.ownsMealDirectory(reviewed.directory.appendingPathComponent("nested")))

        let day = "2026-12-01"
        let meal = Food(name: "Toast", kcal: 200)
        var excluded = FoodDraft(Food(name: "Juice", kcal: 100))
        excluded.isExcluded = true
        let photo = CapturePhoto(image: UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in })
        try reviewed.save(CaptureDraft(day: day, note: "Breakfast", foods: [excluded, FoodDraft(meal)]), photos: [])
        try photoOnly.save(CaptureDraft(day: day, photoIDs: [photo.id]), photos: [photo])
        try legacy.save(CaptureDraft(day: "2026-12-02", note: "  Dinner  "), photos: [])
        try label.save(CaptureDraft(day: day, note: "Label"), photos: [])
        try unreadable.save(CaptureDraft(day: day, note: "Damaged"), photos: [])
        try Data("broken".utf8).write(to: unreadable.directory.appendingPathComponent("draft.json"))
        try FileManager.default.createDirectory(at: unpublished.directory, withIntermediateDirectories: true)
        let unreadablePhoto = photoOnly.directory.appendingPathComponent(photo.id.uuidString + ".jpg")
        try Data("not a JPEG".utf8).write(to: unreadablePhoto)

        for (offset, draftStore) in [reviewed, photoOnly, legacy].enumerated() {
            let date = Date(timeIntervalSince1970: Double(offset + 1) * 60)
            try FileManager.default.setAttributes([.modificationDate: date],
                                                  ofItemAtPath: draftStore.directory.appendingPathComponent("draft.json").path)
        }

        let summaries = try legacy.mealSummaries()
        XCTAssertEqual(summaries.map(\.id), [legacy.directory, photoOnly.directory, reviewed.directory])
        XCTAssertEqual(summaries.map(\.title), ["Dinner", "Photo draft", "Toast"])
        XCTAssertEqual(summaries.map(\.day), ["2026-12-02", day, day])
        XCTAssertFalse(summaries[1].alreadyLogged([meal]))
        XCTAssertFalse(summaries[2].alreadyLogged([excluded.original]))
        XCTAssertTrue(summaries[2].alreadyLogged([meal]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unpublished.directory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unreadable.directory.path))
        XCTAssertEqual(try String(contentsOf: unreadablePhoto, encoding: .utf8), "not a JPEG")
    }

    func testPeerEditingSavedMealKeepsPhotosUnderTheSameIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = CaptureDraftStore(diaryURL: root.appendingPathComponent("local"))
        let remote = CaptureDraftStore(diaryURL: root.appendingPathComponent("remote"))
        let meal = local.newMeal()
        let photo = CapturePhoto(image: UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in })
        try meal.save(CaptureDraft(day: "2026-12-01", note: "Toast", photoIDs: [photo.id]), photos: [photo])

        let originalEntries = try local.cloudEntries()
        XCTAssertEqual(originalEntries.count, 1)
        XCTAssertTrue(try XCTUnwrap(originalEntries.keys.first).hasPrefix("saved."))
        try remote.applyCloudEntries(originalEntries)
        let remoteMeal = try XCTUnwrap(remote.mealSummaries().first?.store)
        try remoteMeal.save(CaptureDraft(day: "2026-12-02", note: "Toast and tea"), photos: [])
        try local.applyCloudEntries(remote.cloudEntries())

        let summaries = try local.mealSummaries()
        XCTAssertEqual(summaries.map(\.id), [meal.directory])
        XCTAssertEqual(summaries.first?.title, "Toast and tea")
        XCTAssertEqual(summaries.first?.day, "2026-12-02")
        let restored = try XCTUnwrap(meal.load())
        XCTAssertEqual(try meal.photos(for: restored).first?.jpeg, photo.jpeg)
        XCTAssertEqual(try local.cloudEntries(), try remote.cloudEntries())
    }

    func testMealRemovalAndUndoThroughTwoPathsToTheSameDiaryFolder() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let real = root.appendingPathComponent("Documents", isDirectory: true)
        let alias = root.appendingPathComponent("Alias", isDirectory: true)
        try files.createDirectory(at: real, withIntermediateDirectories: true)
        try files.createSymbolicLink(at: alias, withDestinationURL: real)
        let store = CaptureDraftStore(diaryURL: alias.appendingPathComponent("diary"))
        let meal = CaptureDraftStore(diaryURL: real.appendingPathComponent("diary")).newMeal()
        try meal.save(CaptureDraft(day: "2026-12-17", note: "Breakfast"), photos: [])

        XCTAssertFalse(store.ownsMealDirectory(root.appendingPathComponent(meal.directory.lastPathComponent)))
        let removal = try XCTUnwrap(store.stageMealRemoval(meal))
        XCTAssertFalse(try meal.hasDraftManifest())
        try store.undoMealRemoval(removal)
        XCTAssertEqual(try meal.load()?.note, "Breakfast")
    }

    func testStaleDraftDeletionRefreshesTodayWithoutReplacingUndo() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let diary = Diary(url: root.appendingPathComponent("diary"))
        let store = diary.captureDraftStore
        let first = store.newMeal(), stale = store.newMeal()
        try first.save(CaptureDraft(day: "2026-12-17", note: "Keep Undo"), photos: [])
        try stale.save(CaptureDraft(day: "2026-12-17", note: "Discarded"), photos: [])
        diary.deleteDraft(first)
        let undo = try XCTUnwrap(diary.deletionNotice?.id)
        try stale.clear()
        let removed = expectation(forNotification: .ainsiMealDraftRemoved, object: nil) { note in
            note.object as? URL == stale.directory
        }
        diary.deleteDraft(stale)
        wait(for: [removed], timeout: 1)
        XCTAssertNil(diary.error)
        XCTAssertEqual(diary.deletionNotice?.id, undo)
        XCTAssertTrue(try store.mealSummaries().isEmpty)
        diary.undoDeletion()
        XCTAssertEqual(try store.mealSummaries().map(\.id), [first.directory])
    }

    func testExplicitDiscardNotifiesEvenIfAlreadyGoneButReadingAnEmptyFolderDoesNot() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let meal = CaptureDraftStore(diaryURL: root.appendingPathComponent("diary")).newMeal()
        let removed = expectation(forNotification: .ainsiMealDraftRemoved, object: nil) { note in
            note.object as? URL == meal.directory
        }
        removed.assertForOverFulfill = true
        XCTAssertNil(try meal.load())
        try meal.discardMeal()
        wait(for: [removed], timeout: 1)
    }

    func testUndoRestoresTheSameMealManifestAndLocalPhoto() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CaptureDraftStore(diaryURL: root.appendingPathComponent("diary"))
        let meal = store.newMeal()
        let photo = CapturePhoto(image: UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in })
        let draft = CaptureDraft(day: "2026-12-01", note: "Breakfast", photoIDs: [photo.id])
        let manifest = meal.directory.appendingPathComponent("draft.json")
        XCTAssertFalse(try meal.hasDraftManifest())
        try meal.save(draft, photos: [photo])
        let originalManifest = try Data(contentsOf: manifest)
        let cloud = try store.cloudEntries()

        let removal = try XCTUnwrap(store.stageMealRemoval(meal))
        XCTAssertFalse(try meal.hasDraftManifest())
        XCTAssertTrue(try store.mealSummaries().isEmpty)
        XCTAssertTrue(try store.cloudEntries().isEmpty)

        try store.clearInterruptedMealRemovals(except: removal)
        try store.undoMealRemoval(removal)
        XCTAssertTrue(try meal.hasDraftManifest())
        XCTAssertEqual(try Data(contentsOf: manifest), originalManifest)
        XCTAssertEqual(try store.mealSummaries().map(\.id), [meal.directory])
        XCTAssertEqual(try meal.photos(for: draft).first?.jpeg, photo.jpeg)
        XCTAssertEqual(try store.cloudEntries(), cloud)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [meal.directory.lastPathComponent])
    }

    func testUndoCannotOverwriteAnotherDraftAndFailedUndoCanBeFinished() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CaptureDraftStore(diaryURL: root.appendingPathComponent("diary"))
        // The old, unnumbered active sidecar is also eligible for removal.
        let initial = CaptureDraft(day: "2026-12-01", note: "Breakfast")
        try store.save(initial, photos: [])
        let removal = try XCTUnwrap(store.stageMealRemoval(store))
        let incoming = CaptureDraft(day: "2026-12-02", note: "Lunch")
        try store.save(incoming, photos: [])
        XCTAssertThrowsError(try store.undoMealRemoval(removal))
        XCTAssertEqual(try store.load(), incoming)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 2)

        try store.finishMealRemoval(removal)
        try store.finishMealRemoval(removal)
        XCTAssertEqual(try store.load(), incoming)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [store.directory.lastPathComponent])
    }

    func testClearingInterruptedRemovalsAffectsOnlyThisDiarysStagedMeals() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CaptureDraftStore(diaryURL: root.appendingPathComponent("diary"))
        let otherStore = CaptureDraftStore(diaryURL: root.appendingPathComponent("other"))
        let meal = store.newMeal()
        let otherMeal = otherStore.newMeal()
        let draft = CaptureDraft(day: "2026-12-01", note: "Breakfast")
        try meal.save(draft, photos: [])
        try otherMeal.save(draft, photos: [])
        XCTAssertThrowsError(try store.stageMealRemoval(otherMeal))
        let interrupted = try XCTUnwrap(store.stageMealRemoval(meal))
        let otherRemoval = try XCTUnwrap(otherStore.stageMealRemoval(otherMeal))
        try store.clearInterruptedMealRemovals()
        XCTAssertThrowsError(try store.undoMealRemoval(interrupted))
        try otherStore.undoMealRemoval(otherRemoval)
        XCTAssertEqual(try otherMeal.load(), draft)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [otherMeal.directory.lastPathComponent])
    }

    func testSessionDatesProtectEnteredContentAndFollowUnpinnedDay() {
        var session = CaptureSession()
        XCTAssertEqual(session.destination(for: "2026-12-01"), "2026-12-01")
        XCTAssertEqual(session.destination(for: "2026-12-02"), "2026-12-02")
        session.select("2026-12-01")
        session.record(CaptureDraft(day: "2026-12-01"))
        XCTAssertEqual(session.destination(for: "2026-12-02"), "2026-12-01")
        session = CaptureSession()
        session.record(CaptureDraft(day: "2026-12-01", note: "Dinner"))
        XCTAssertEqual(session.destination(for: "2026-12-02"), "2026-12-01")
        session.record(CaptureDraft(day: "2026-12-01"))
        XCTAssertEqual(session.destination(for: "2026-12-02"), "2026-12-02")
    }

    func testCountryChosenBeforeTypingBelongsToThisMeal() {
        var session = CaptureSession()
        session.draftCountry = "FR"
        let empty = session.snapshot(for: "2026-12-01", country: "FR", analysing: false)
        session.record(empty)
        XCTAssertEqual(session.draftCountry, "FR")
        XCTAssertFalse(session.pinned)
        session.note = "Bagel"
        session.record(session.snapshot(for: "2026-12-01", country: session.draftCountry ?? "GB", analysing: false))
        XCTAssertEqual(session.draftCountry, "FR")
        session.record(empty)
        XCTAssertNil(session.draftCountry)
    }

    func testCountryStaysWithDraftUntilItIsEmpty() {
        var session = CaptureSession()
        XCTAssertNil(session.draftCountry)
        session.record(CaptureDraft(day: "2026-12-01", note: "Dinner", country: "GB"))
        XCTAssertEqual(session.draftCountry, "GB")
        session.record(CaptureDraft(day: "2026-12-01"))
        XCTAssertNil(session.draftCountry)
    }

    func testBarcodeLabelDraftIsIsolatedAndRejectsUntrustedCode() throws {
        let label = try store.label(for: "4006381333931")
        defer { try? label.clear() }
        XCTAssertThrowsError(try store.label(for: "../test"))
        try label.save(CaptureDraft(day: "2026-12-01", note: "Label"), photos: [])
        XCTAssertEqual(try label.load()?.note, "Label")
        XCTAssertNil(try store.load())
        XCTAssertTrue(try store.parked().isEmpty)
    }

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

extension CaptureDraftTests {
    func testEditorBindingSurvivesReorderRemovalAndPostSaveReset() {
        let first = FoodDraft(Food(name: "Noodles", kcal: 800))
        let second = FoodDraft(Food(name: "Soup", kcal: 100))
        var session = CaptureSession()
        session.drafts = [first, second]
        let drafts = Binding(get: { session.drafts }, set: { session.drafts = $0 })
        let field = drafts.editor(for: first).quantity
        session.drafts.swapAt(0, 1)
        field.wrappedValue = "0,4"
        XCTAssertEqual(session.drafts[1].quantity, "0,4")
        session.drafts.removeLast()
        field.wrappedValue = "2"
        XCTAssertEqual(session.drafts, [second])
        session = CaptureSession()
        XCTAssertEqual(field.wrappedValue, first.quantity)
        field.wrappedValue = "0"
        XCTAssertTrue(session.drafts.isEmpty)
    }
}

extension CaptureDraftTests {
    func testCloudDraftsRestoreActiveParkedAndLabelTextButKeepPhotosLocal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = CaptureDraftStore(diaryURL: root.appendingPathComponent("a"))
        let target = CaptureDraftStore(diaryURL: root.appendingPathComponent("b"))
        XCTAssertTrue(try source.cloudEntries().isEmpty)
        let photo = CapturePhoto(image: UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { _ in })
        let draft = CaptureDraft(day: "2026-12-01", note: "Breakfast", photoIDs: [photo.id])
        try source.save(draft, photos: [photo])
        try source.park()
        try source.save(draft, photos: [photo])
        try source.label(for: "4006381333931").save(draft, photos: [photo])
        let entries = try source.cloudEntries()
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(try source.cloudEntries(), entries)
        let unexpected = expectation(forNotification: .init("AinsiSidecarChanged"), object: nil)
        unexpected.isInverted = true
        try target.applyCloudEntries(entries)
        var portable = draft
        portable.photoIDs = []
        for bytes in entries.values {
            XCTAssertNil(bytes.range(of: photo.jpeg.base64EncodedData()))
            XCTAssertNil(bytes.range(of: Data(photo.id.uuidString.utf8)))
        }
        XCTAssertEqual(try source.photos(for: draft).first?.jpeg, photo.jpeg)
        XCTAssertEqual(try target.load(), portable)
        XCTAssertTrue(try target.photos(for: draft).isEmpty)
        XCTAssertEqual(try target.label(for: "4006381333931").load(), portable)
        XCTAssertEqual(try target.parked().first?.load(), portable)
        XCTAssertEqual(try target.cloudEntries(), entries)
        XCTAssertThrowsError(try target.applyCloudEntries(["../bad": try XCTUnwrap(entries.values.first)]))
        XCTAssertThrowsError(try target.applyCloudEntries(["current": Data([0])]))
        XCTAssertEqual(try target.cloudEntries(), entries)
        try target.applyCloudEntries([:])
        XCTAssertTrue(try target.cloudEntries().isEmpty)
        wait(for: [unexpected], timeout: 0.05)
    }
}

extension CaptureDraftTests {
    func testPhotoOnlyDraftSurvivesIncomingUnrelatedMeal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = CaptureDraftStore(diaryURL: root.appendingPathComponent("local"))
        let remote = CaptureDraftStore(diaryURL: root.appendingPathComponent("remote"))
        let photo = CapturePhoto(image: UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { _ in })
        let draft = CaptureDraft(day: "2026-12-01", photoIDs: [photo.id])
        try local.save(draft, photos: [photo])
        XCTAssertTrue(try local.cloudEntries().isEmpty)
        try remote.save(CaptureDraft(day: draft.day, note: "Tea"), photos: [])
        try local.applyCloudEntries(remote.cloudEntries())
        XCTAssertEqual(try local.load()?.note, "Tea")
        XCTAssertTrue(try local.photos(for: draft).isEmpty)
        let saved = try XCTUnwrap(local.parked().first)
        XCTAssertEqual(try saved.photos(for: draft).first?.jpeg, photo.jpeg)
        XCTAssertEqual(try local.cloudEntries(), try remote.cloudEntries())
    }
}

extension CaptureDraftTests {
    func testOnlyAnUnchangedPlainTextDraftCanBeConsumedAfterManualEntry() throws {
        defer { try? store.clear() }
        let tea = CaptureDraft(day: "2026-12-01", note: "  Tea  ")
        XCTAssertEqual(tea.manualName, "Tea")
        try store.save(tea, photos: [])
        XCTAssertEqual(try store.load(), tea)
        for other in [
            CaptureDraft(day: tea.day, note: "Tea", restaurant: "Cafe"),
            CaptureDraft(day: tea.day, note: "Tea", photoIDs: [UUID()]),
            CaptureDraft(day: tea.day, note: "Tea", foods: [FoodDraft(Food(name: "Tea"))]),
            CaptureDraft(day: tea.day, note: "Tea", analysing: true),
            CaptureDraft(day: tea.day, note: "Tea\nToast"),
            CaptureDraft(day: tea.day, note: "Tea, toast"),
            CaptureDraft(day: tea.day, note: "  ")
        ] {
            XCTAssertNil(other.manualName)
        }
        let edited = CaptureDraft(day: tea.day, note: "Black tea")
        try store.save(edited, photos: [])
        XCTAssertFalse(try store.consumeManualDraft(matching: tea, saved: [Food(name: "Tea", kcal: 0)]))
        XCTAssertEqual(try store.load(), edited)
        XCTAssertFalse(try store.consumeManualDraft(matching: edited, saved: [Food(name: "Coffee", kcal: 0)]))
        XCTAssertEqual(try store.load(), edited)
        XCTAssertTrue(try store.consumeManualDraft(matching: edited, saved: [Food(name: "Black Tea", kcal: 0)]))
        XCTAssertFalse(try store.hasDraftManifest())
    }

    func testManualEntryDoesNotConsumeRestaurantOrPhotoDrafts() throws {
        defer { try? store.clear() }
        let photo = CapturePhoto(image: UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in })
        let original = CaptureDraft(day: "2026-12-01", note: "Tea", photoIDs: [photo.id])
        try store.save(original, photos: [photo])
        XCTAssertFalse(try store.consumeManualDraft(matching: original, saved: [Food(name: "Tea", kcal: 0)]))
        XCTAssertEqual(try store.photos(for: original).first?.jpeg, photo.jpeg)
        let restaurant = CaptureDraft(day: original.day, note: "Tea", restaurant: "Cafe")
        try store.save(restaurant, photos: [])
        XCTAssertFalse(try store.consumeManualDraft(matching: restaurant, saved: [Food(name: "Tea", kcal: 0)]))
        XCTAssertEqual(try store.load(), restaurant)
    }
}
