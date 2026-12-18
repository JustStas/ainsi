import XCTest
import CloudKit
@testable import Ainsi

@MainActor private final class MemoryCloud: CloudTransport {
    var user = "A"
    var data: Data?
    var saves = 0
    var fetches = 0
    var fetchError: CKError?
    var saveError: CKError?
    var onFetch: (() async -> Void)?
    var onSave: (() async throws -> Void)?
    var conflict: (() -> Void)?
    func account() async throws -> String { user }
    func fetch() async throws -> CloudSnapshot {
        fetches += 1
        if let fetchError { throw fetchError }
        if let onFetch {
            self.onFetch = nil
            await onFetch()
        }
        return CloudSnapshot(data: data)
    }
    func save(_ value: Data, replacing snapshot: CloudSnapshot) async throws {
        if let saveError { throw saveError }
        if let onSave {
            self.onSave = nil
            try await onSave()
        }
        if let conflict {
            self.conflict = nil
            conflict()
            throw CKError(.serverRecordChanged)
        }
        XCTAssertEqual(data, snapshot.data)
        saves += 1
        data = value
    }
}

@MainActor final class CloudSyncTests: XCTestCase {
    let day = "2026-12-03"

    override func setUp() {
        super.setUp()
        // The test host may already have a region from a previous UI run.
        // Start each fresh-device fixture without that extra cloud record.
        let previousRegion = UserDefaults.standard.string(forKey: "foodRegion")
        UserDefaults.standard.removeObject(forKey: "foodRegion")
        addTeardownBlock {
            UserDefaults.standard.set(previousRegion, forKey: "foodRegion")
        }
    }

    private func diary() throws -> Diary {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return Diary(url: dir.appendingPathComponent("diary.json"))
    }

    func testLastSyncRequiresConfirmedNonemptyExchangeAndSurvivesRestartAndOfflineRetry() async throws {
        let a = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        XCTAssertEqual(sync.status, .checking)
        await sync.syncNow(a)
        XCTAssertEqual(sync.status, .empty)
        XCTAssertNil(sync.lastSuccessfulSync(for: a))

        a.save([Food(name: "Milk", kcal: 56)], day: day)
        db.saveError = CKError(.networkFailure)
        await sync.syncNow(a)
        XCTAssertEqual(sync.status, .retrying)
        XCTAssertNil(sync.lastSuccessfulSync(for: a))
        XCTAssertNil(db.data)

        db.saveError = nil
        await sync.syncNow(a)
        XCTAssertEqual(sync.status, .synced)
        let success = try XCTUnwrap(sync.lastSuccessfulSync(for: a))
        XCTAssertTrue(try a.cloudSyncURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let reopened = Diary(url: a.cloudSyncURL.deletingPathExtension())
        let restarted = CloudSync(transport: db)
        XCTAssertEqual(restarted.lastSuccessfulSync(for: reopened), success)
        db.fetchError = CKError(.networkUnavailable)
        await restarted.refresh(reopened)
        XCTAssertEqual(restarted.status, .retrying)
        XCTAssertEqual(restarted.lastSuccessfulSync(for: reopened), success)
        db.fetchError = nil
        let revision = reopened.stateRevision
        await restarted.syncNow(reopened)
        XCTAssertEqual(restarted.status, .synced)
        XCTAssertEqual(reopened.stateRevision, revision)
        XCTAssertEqual(db.saves, 1)
    }

    func testLastSyncIsLocalToDiaryAndOwnerAndAccountSwitchCannotUpload() async throws {
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        a.save([Food(name: "Milk", kcal: 56)], day: day)
        await sync.syncNow(a)
        XCTAssertNotNil(sync.lastSuccessfulSync(for: a))
        XCTAssertNil(sync.lastSuccessfulSync(for: b))

        db.user = "B"
        db.data = nil
        await sync.syncNow(a)
        XCTAssertEqual(sync.status, .accountChanged)
        XCTAssertNil(sync.lastSuccessfulSync(for: a))
        XCTAssertEqual(db.fetches, 1)
        XCTAssertNil(db.data)

        b.save([Food(name: "Tea", kcal: 1)], day: day)
        db.saveError = CKError(.networkFailure)
        let second = CloudSync(transport: db)
        await second.refresh(b)
        // Even a leftover receipt from another owner cannot certify a failed first upload.
        try FileManager.default.copyItem(at: a.cloudSyncURL, to: b.cloudSyncURL)
        XCTAssertNil(second.lastSuccessfulSync(for: b))
        db.saveError = nil
        db.fetchError = CKError(.notAuthenticated)
        await second.refresh(b)
        XCTAssertEqual(second.status, .signedOut)
        XCTAssertEqual(db.saves, 1)
    }

    func testManualAndAutomaticSyncRespectCloudKitThrottle() async throws {
        let a = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        a.save([Food(name: "Tea", kcal: 1)], day: day)
        db.fetchError = CKError(.requestRateLimited, userInfo: [CKErrorRetryAfterKey: 60.0])
        await sync.syncNow(a)
        XCTAssertEqual(sync.status, .retrying)
        XCTAssertGreaterThan(sync.retryAfter, Date())
        db.fetchError = nil
        await sync.syncNow(a)
        await sync.refresh(a)
        XCTAssertEqual(db.fetches, 1)
        XCTAssertNil(db.data)
        XCTAssertNil(sync.lastSuccessfulSync(for: a))
    }

    func testManualSyncCoalescesTapsAndPreservesEditsDuringUpload() async throws {
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        a.save([Food(name: "Milk", kcal: 56)], day: day)
        db.onFetch = {
            XCTAssertTrue(sync.isSyncing)
            await sync.syncNow(a)
        }
        await sync.syncNow(a)
        XCTAssertFalse(sync.isSyncing)
        XCTAssertEqual(db.fetches, 1)
        XCTAssertEqual(db.saves, 1)
        a.save([Food(name: "Tea", kcal: 1)], day: day)
        db.onSave = { a.save([Food(name: "Rice", kcal: 123)], day: self.day) }
        await sync.syncNow(a)
        XCTAssertEqual(sync.status, .synced)
        let other = CloudSync(transport: db)
        await other.refresh(b)
        XCTAssertEqual(Set(b.foods(day).map(\.name)), ["Milk", "Tea", "Rice"])
        XCTAssertNotNil(other.lastSuccessfulSync(for: b))
    }

    func testAutomaticRefreshDuringUploadImmediatelyIncludesNewSidecar() async throws {
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        a.save([Food(name: "Milk", kcal: 56)], day: day)
        let draft = CaptureDraft(day: day, note: "Lunch")
        db.onSave = {
            try a.captureDraftStore.save(draft, photos: [])
            // Automatic requests must be coalesced into one follow-up pass.
            await sync.refresh(a)
            await sync.refresh(a)
        }
        await sync.syncNow(a)
        XCTAssertEqual(sync.status, .synced)
        XCTAssertEqual(db.fetches, 2)
        XCTAssertEqual(db.saves, 2)
        try await sync.exchange(b)
        XCTAssertEqual(try b.captureDraftStore.load(), draft)
    }

    func testSeparateWaterEntriesMergeOfflineEditsAndDeletion() async throws {
        let a = try diary(), b = try diary()
        let sync = CloudSync(transport: MemoryCloud())
        XCTAssertTrue(a.saveWater(ml: 250, day: day))
        let first = try XCTUnwrap(a.waterEntries(day: day).first)
        try await sync.exchange(a)
        XCTAssertTrue(b.saveWater(ml: 300, day: day))
        let second = try XCTUnwrap(b.waterEntries(day: day).first)
        try await sync.exchange(b)
        try await sync.exchange(a)
        XCTAssertEqual(a.hydration(day: day).fluids, 550)
        XCTAssertTrue(a.saveWater(ml: 330, day: day, id: second.id))
        XCTAssertTrue(b.deleteWater(id: first.id, day: day))
        try await sync.exchange(a)
        try await sync.exchange(b)
        try await sync.exchange(a)
        XCTAssertEqual(a.waterEntries(day: day), b.waterEntries(day: day))
        XCTAssertEqual(b.waterEntries(day: day).map(\.ml), [330])
        XCTAssertEqual(b.logStatus(day), .unresolved)
    }

    func testOfflineWaterFallsBetweenRemoteMealsAndPreservesBatchOrder() async throws {
        let a = try diary(), b = try diary()
        let sync = CloudSync(transport: MemoryCloud())
        let toast = Food(name: "Toast", kcal: 80)
        let soup = Food(name: "Soup", kcal: 220)
        let rice = Food(name: "Rice", kcal: 160)
        let apple = Food(name: "Apple", kcal: 70)
        XCTAssertTrue(a.save([toast], day: day))
        XCTAssertTrue(b.saveWater(ml: 250, day: day))
        let water = try XCTUnwrap(b.waterEntries(day: day).first)
        XCTAssertTrue(a.save([soup, rice], day: day))
        // B's local food arrives first in its merged storage order, but was logged last.
        XCTAssertTrue(b.save([apple], day: day))
        try await sync.exchange(a)
        try await sync.exchange(b)
        try await sync.exchange(a)
        let expected: [JournalEntry] = [.food(apple), .food(soup), .food(rice), .water(water), .food(toast)]
        for device in [a, b] {
            XCTAssertEqual(device.journalEntries(day: day), expected)
            XCTAssertEqual(device.journalEntries(day: day, sort: .oldest),
                           [.food(toast), .water(water), .food(soup), .food(rice), .food(apple)])
        }
    }

    func testMixedJournalEditsAndUndoKeepPositionsAndQuickRepeatComesFirst() async throws {
        let a = try diary(), b = try diary()
        let sync = CloudSync(transport: MemoryCloud())
        var toast = Food(name: "Toast", kcal: 80)
        let soup = Food(name: "Soup", kcal: 220)
        XCTAssertTrue(a.save([toast], day: day))
        XCTAssertTrue(a.saveWater(ml: 250, day: day))
        var water = try XCTUnwrap(a.waterEntries(day: day).first)
        XCTAssertTrue(a.save([soup], day: day))
        try await sync.exchange(a)
        try await sync.exchange(b)

        toast.kcal = 95
        XCTAssertTrue(b.save([toast], day: day))
        water.ml = 330
        XCTAssertTrue(b.saveWater(ml: water.ml, day: day, id: water.id))
        let updated: [JournalEntry] = [.food(soup), .water(water), .food(toast)]
        XCTAssertEqual(b.journalEntries(day: day), updated)
        b.delete(toast, day: day)
        XCTAssertEqual(b.journalEntries(day: day), [.food(soup), .water(water)])
        b.undoDeletion()
        XCTAssertEqual(b.journalEntries(day: day), updated)
        XCTAssertTrue(b.quickAdd(toast, day: day))
        let repeated = try XCTUnwrap(b.foods(day).last)
        XCTAssertNotEqual(repeated.id, toast.id)
        XCTAssertEqual(repeated.name, toast.name)
        try await sync.exchange(b)
        try await sync.exchange(a)
        XCTAssertEqual(a.journalEntries(day: day), [.food(repeated)] + updated)
    }

    func testFirstLaunchMergeOfflineEditsAndDeletion() async throws {
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        try await sync.exchange(a)
        XCTAssertEqual(db.saves, 0)
        let meal = Food(name: "Rice", kcal: 123)
        a.save([meal], day: day)
        a.toggleFavourite(meal)
        a.setWeight(78, day: day)
        a.setLogStatus(.incomplete, day: day)
        XCTAssertTrue(a.setSettings(CoachSettings(baseline: 2400), today: day))
        try await sync.exchange(a)
        try await sync.exchange(b)
        XCTAssertEqual(b.foods(day), [meal])
        XCTAssertEqual(b.settings, a.settings)
        XCTAssertEqual(b.weeklyPlan, a.weeklyPlan)
        XCTAssertEqual(b.localWeights[day], 78)
        XCTAssertEqual(b.logStatus(day), .incomplete)
        XCTAssertTrue(b.isFavourite(meal))
        XCTAssertEqual(db.saves, 1)
        b.delete(meal, day: day)
        b.toggleFavourite(meal)
        let other = Food(name: "Tea", kcal: 1)
        a.save([other], day: day)
        try await sync.exchange(b)
        try await sync.exchange(a)
        try await sync.exchange(b)
        XCTAssertEqual(a.foods(day), [other])
        XCTAssertEqual(b.foods(day), [other])
        XCTAssertTrue(a.favourites.isEmpty)
    }

    func testRejectsAccountSwitchAndBrokenArchive() async throws {
        let a = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        a.save([Food(name: "Milk", kcal: 56)], day: day)
        try await sync.exchange(a)
        db.user = "B"
        db.data = nil
        do { try await sync.exchange(a); XCTFail() } catch {}
        XCTAssertNil(db.data)
        db.user = "A"
        db.data = Data([1,2])
        do { try await sync.exchange(a); XCTFail() } catch {}
        XCTAssertEqual(db.saves, 1)
        XCTAssertEqual(a.foods(day).count, 1)
    }

    func testConflictRetriesWithBothMeals() async throws {
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        a.save([Food(name: "Rice", kcal: 123)], day: day)
        try await sync.exchange(a)
        let racingWrite = db.data
        db.data = nil
        db.conflict = { db.data = racingWrite }
        b.save([Food(name: "Tea", kcal: 1)], day: day)
        try await sync.exchange(b)
        try await sync.exchange(a)
        XCTAssertEqual(Set(a.foods(day).map(\.name)), ["Rice","Tea"])
    }
}

extension CloudSyncTests {
    func testCloudRestoresEditableMealWithoutHealthDuplicatesOrResurrection() async throws {
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        let meal = Food(name: "Bread", kcal: 81)
        a.save([meal], day: day)
        try await sync.exchange(a)
        var settings = HealthSettings(enabled: true)
        settings.syncAinsi = true
        b.setHealthSettings(settings)
        let sample = HealthSample(id: UUID(), metric: .energy, value: 81, date: Day.date(day),
                                  sourceID: "ainsi", sourceName: "Ainsi", syncID: "food.\(meal.id.uuidString).energy",
                                  syncVersion: 1, meal: HealthMeal(meal, day: day))
        XCTAssertTrue(b.applyAinsiSnapshot([sample], at: .now))
        XCTAssertEqual(b.foods(day).first?.sourceType, "apple_health")
        try await sync.exchange(b)
        XCTAssertEqual(b.foods(day), [meal])
        XCTAssertTrue(b.healthPendingWrites.isEmpty)
        a.delete(meal, day: day)
        try await sync.exchange(a)
        try await sync.exchange(b)
        XCTAssertTrue(b.applyAinsiSnapshot([sample], at: .now))
        XCTAssertTrue(b.foods(day).isEmpty)
    }

    func testDraftAndBarcodeRestoreThenClearWithNoReupload() async throws {
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        let draft = CaptureDraft(day: day, note: "Breakfast")
        try a.captureDraftStore.save(draft, photos: [])
        try a.barcodeStore.save(Food(name: "Milk", kcal: 56), code: "4006381333931")
        try await sync.exchange(a)
        try await sync.exchange(b)
        XCTAssertEqual(try b.captureDraftStore.load(), draft)
        XCTAssertEqual(b.barcodeStore.load("4006381333931")?.name, "Milk")
        XCTAssertEqual(db.saves, 1)
        try b.captureDraftStore.applyCloudEntries([:])
        try await sync.exchange(b)
        try await sync.exchange(a)
        XCTAssertNil(try a.captureDraftStore.load())
        XCTAssertEqual(db.saves, 2)
    }
}

extension CloudSyncTests {
    func testPhotosStayLocalUntilLoggedAndResultsSyncWithoutThem() async throws {
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        let photo = CapturePhoto(image: UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).image { _ in })
        var draft = CaptureDraft(day: day, photoIDs: [photo.id], analysing: true)
        try a.captureDraftStore.save(draft, photos: [photo])
        try await sync.exchange(a)
        XCTAssertNil(db.data)
        draft.foods = [FoodDraft(Food(name: "Rice", kcal: 123))]
        draft.analysing = false
        try a.captureDraftStore.save(draft, photos: [photo])
        try await sync.exchange(a)
        let bytes = try XCTUnwrap(db.data)
        XCTAssertNil(bytes.range(of: photo.jpeg.base64EncodedData()))
        XCTAssertNil(bytes.range(of: Data(photo.id.uuidString.utf8)))
        try await sync.exchange(b)
        var portable = draft
        portable.photoIDs = []
        XCTAssertEqual(try b.captureDraftStore.load(), portable)
        portable.note = "Updated"
        try b.captureDraftStore.save(portable, photos: [])
        try await sync.exchange(b)
        try await sync.exchange(a)
        let local = try XCTUnwrap(a.captureDraftStore.load())
        XCTAssertEqual(local.note, "Updated")
        XCTAssertEqual(try a.captureDraftStore.photos(for: local).first?.jpeg, photo.jpeg)
        try a.captureDraftStore.clear()
        try await sync.exchange(a)
        try await sync.exchange(b)
        XCTAssertNil(try b.captureDraftStore.load())
        XCTAssertTrue(try a.captureDraftStore.photos(for: draft).isEmpty)
    }

    func testLegacyAssetIsRewrittenEvenOnFreshDeviceWithoutImportingJPEG() async throws {
        struct Legacy: Encodable { var draft: CaptureDraft; var photos: [Data] }
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        var draft = CaptureDraft(day: day, note: "My meal")
        try a.captureDraftStore.save(draft, photos: [])
        try await sync.exchange(a)
        var root = try XCTUnwrap(PropertyListSerialization.propertyList(from: XCTUnwrap(db.data), format: nil) as? [String: Any])
        let photo = CapturePhoto(image: UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).image { _ in })
        draft.photoIDs = [photo.id]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let old = try encoder.encode(Legacy(draft: draft, photos: [photo.jpeg]))
        root["values"] = ["draft.current": ["file": ["_0": old]]]
        db.data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        try await sync.exchange(b)
        XCTAssertEqual(db.saves, 2)
        XCTAssertNil(try XCTUnwrap(db.data).range(of: photo.jpeg.base64EncodedData()))
        XCTAssertEqual(try b.captureDraftStore.load()?.note, draft.note)
        XCTAssertEqual(try b.captureDraftStore.load()?.photoIDs, [])
        XCTAssertTrue(try b.captureDraftStore.photos(for: draft).isEmpty)
        try await sync.exchange(b)
        XCTAssertEqual(db.saves, 2)
    }
}

extension CloudSyncTests {
    func testAutomaticFirstLaunchPlanCannotReplaceExistingCloudGoals() async throws {
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        XCTAssertTrue(a.setSettings(CoachSettings(baseline: 2400), today: day))
        try await sync.exchange(a)
        XCTAssertTrue(b.preparePlan(today: "2026-12-04"))
        try await sync.exchange(b)
        XCTAssertEqual(b.settings, a.settings)
        XCTAssertEqual(b.weeklyPlan, a.weeklyPlan)
        XCTAssertEqual(db.saves, 1)
        XCTAssertTrue(b.setSettings(CoachSettings(baseline: 2600), today: "2026-12-04"))
        try await sync.exchange(b)
        try await sync.exchange(a)
        XCTAssertEqual(a.settings.baseline, 2600)
    }
}

extension CloudSyncTests {
    func testOfflineOnboardingAsksBeforeMergingDifferentPlans() async throws {
        for keepCloud in [true, false] {
            let a = try diary(), b = try diary(), db = MemoryCloud()
            let sync = CloudSync(transport: db)
            XCTAssertTrue(a.setSettings(CoachSettings(baseline: 2400), today: day))
            try await sync.exchange(a)
            XCTAssertTrue(b.startInitialPlan(targets: DailyTargets(calories: 2100), today: day,
                                             configuration: CoachSettings(baseline: 2100)))
            await sync.refresh(b)
            let conflict = try XCTUnwrap(sync.planConflict)
            XCTAssertEqual(db.saves, 1)
            XCTAssertEqual(b.settings.baseline, 2100)
            sync.resolve(conflict, useCloud: keepCloud, diary: b)
            try await sync.exchange(b)
            XCTAssertNil(sync.planConflict)
            XCTAssertNil(b.cloudState.cloud?.checkInitialPlan)
            try await sync.exchange(a)
            XCTAssertEqual(b.settings.baseline, keepCloud ? 2400 : 2100)
            XCTAssertEqual(a.settings, b.settings)
        }
    }

    func testLateRemotePlanIsProtectedAcrossSaveConflict() async throws {
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let sync = CloudSync(transport: db)
        XCTAssertTrue(a.setSettings(CoachSettings(baseline: 2200), today: day))
        try await sync.exchange(a)
        let remote = try XCTUnwrap(db.data)
        db.data = nil
        db.conflict = { db.data = remote }
        XCTAssertTrue(b.startInitialPlan(targets: DailyTargets(), today: day, configuration: CoachSettings()))
        await sync.refresh(b)
        XCTAssertNotNil(sync.planConflict)
        XCTAssertEqual(db.data, remote)
        XCTAssertEqual(b.cloudState.cloud?.checkInitialPlan, true)
        XCTAssertNil(b.settings.baseline)
    }

    func testChangedRemotePlanInvalidatesOnboardingChoice() async throws {
        let a = try diary(), b = try diary(), db = MemoryCloud()
        let primary = CloudSync(transport: db), second = CloudSync(transport: db)
        XCTAssertTrue(a.setSettings(CoachSettings(baseline: 2000), today: day))
        try await primary.exchange(a)
        XCTAssertTrue(b.startInitialPlan(targets: DailyTargets(), today: day, configuration: CoachSettings()))
        await second.refresh(b)
        let first = try XCTUnwrap(second.planConflict)
        XCTAssertTrue(a.setSettings(CoachSettings(baseline: 2300), today: day))
        try await primary.exchange(a)
        second.resolve(first, useCloud: false, diary: b)
        await second.refresh(b)
        XCTAssertNotEqual(first, try XCTUnwrap(second.planConflict))
        XCTAssertEqual(db.saves, 2)
    }
}
