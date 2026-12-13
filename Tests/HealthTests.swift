import Foundation
import XCTest
@testable import Ainsi

@MainActor final class HealthTests: XCTestCase {
    private let day = "2026-12-01"
    private let otherDay = "2026-12-02"
    private var syncDate: Date { Day.date(otherDay).addingTimeInterval(3_600) }

    func testLegacyDiaryRetainsRecordsBeforeHealthIsEnabled() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let fixture = """
        {
          "meals": {
            "2026-12-01": [{
              "id": "B5974483-63E2-4139-8AF2-199A439E9CE2", "name": "Rice", "portion": "One bowl",
              "kcal": 240, "sourceType": "manual", "note": "", "multiplier": 0.5, "restaurant": ""
            }],
            "2026-12-02": [{
              "id": "5303CF25-5973-471E-81BE-D448106D4738", "name": "Soup", "portion": "One bowl",
              "kcal": 300, "sourceType": "manual", "note": "", "multiplier": 1, "restaurant": ""
            }]
          },
          "completed": ["2026-11-30", "2026-12-01"],
          "weights": {"2026-12-01": 72.4},
          "settings": {"goal": "maintain", "rate": 0.2}
        }
        """
        try Data(fixture.utf8).write(to: url)

        let diary = Diary(url: url)
        XCTAssertNil(diary.error)
        XCTAssertEqual(diary.foods(day).first?.name, "Rice")
        XCTAssertEqual(diary.dailyCalories[day], 120)
        XCTAssertEqual(diary.dailyCalories[otherDay], 300)
        XCTAssertNil(diary.dailyCalories["2026-11-30"])
        XCTAssertEqual(diary.localWeights[day], 72.4)
        XCTAssertFalse(diary.healthSettings.enabled)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)
    }

    func testSingleSourceTotalsIgnoreDuplicateAndInvalidSamples() async {
        withDiary { diary, _ in
            enable(diary)
            let energy = sample(.energy, 240)
            let validSamples = [energy, sample(.energy, 100), sample(.protein, 12)]
            let snapshot = validSamples + [energy, sample(.weight, 0), sample(.carbs, -1), sample(.fiber, .infinity)]
            diary.applyHealthSnapshot(snapshot, at: syncDate)

            XCTAssertEqual(diary.healthSamples.count, 3)
            XCTAssertEqual(diary.healthSources.map(\.id), ["tracker.a"])
            let food = diary.healthFood(day)
            XCTAssertEqual(food?.kcal, 340)
            XCTAssertEqual(food?.protein, 12)
            XCTAssertNil(food?.fat)
            XCTAssertNil(food?.carbs)
            XCTAssertNil(food?.fiber)
            XCTAssertEqual(food?.sourceType, "apple_health")
            XCTAssertEqual(food?.note, "Tracker A")
            XCTAssertEqual(food?.restaurant, "Tracker A")
            XCTAssertTrue(diary.foods(day).isEmpty)
            XCTAssertTrue(diary.healthPendingWrites.isEmpty)
            XCTAssertEqual(diary.logStatus(day), .recorded)
            XCTAssertEqual(diary.dailyCalories[day], 340)
            diary.applyHealthSnapshot(Array(snapshot.reversed()), at: syncDate)
            XCTAssertEqual(diary.effectiveFoods(day), [food].compactMap { $0 })
            XCTAssertEqual(diary.logStatus(day), .recorded)
        }
    }

    func testMultipleNutritionSourcesRequireSelectionAndDoNotMix() async {
        withDiary { diary, _ in
            enable(diary)
            let trackerA = sample(.energy, 240)
            let trackerB = sample(.energy, 100, source: "B")
            diary.applyHealthSnapshot([trackerA, trackerB, sample(.protein, 12)], at: syncDate)

            XCTAssertEqual(diary.healthSources.map(\.id), ["tracker.a", "tracker.b"])
            XCTAssertNil(diary.healthFood(day))
            XCTAssertTrue(diary.needsHealthNutritionSource)
            XCTAssertNil(diary.widgetSnapshot(for: Day.date(day)).kcal)
            XCTAssertNil(diary.nutrition(on: Day.date(day)).overviewAmount(\.kcal, isToday: true).value)
            XCTAssertEqual(diary.widgetSnapshot(for: Day.date(otherDay)).kcal, 0)
            XCTAssertEqual(diary.foodSaveWarning(for: [Food(kcal: 100)], day: day)?.before, .unknown)
            var settings = diary.healthSettings
            settings.nutritionSourceID = "tracker.b"
            diary.setHealthSettings(settings)
            XCTAssertFalse(diary.needsHealthNutritionSource)
            XCTAssertEqual(diary.widgetSnapshot(for: Day.date(day)).kcal, 100)
            XCTAssertEqual(diary.healthFood(day)?.kcal, 100)
            XCTAssertNil(diary.healthFood(day)?.protein)
            XCTAssertEqual(diary.dailyCalories[day], 100)

            settings.nutritionSourceID = "tracker.a"
            diary.setHealthSettings(settings)
            XCTAssertEqual(diary.healthFood(day)?.kcal, 240)
            XCTAssertEqual(diary.healthFood(day)?.protein, 12)
            XCTAssertEqual(diary.dailyCalories[day], 240)

            diary.applyHealthSnapshot([trackerB], at: syncDate)
            XCTAssertEqual(diary.healthFood(day)?.kcal, 100)
            XCTAssertEqual(diary.healthSettings.nutritionSourceID, "tracker.a")

            diary.applyHealthSnapshot([], at: syncDate)
            XCTAssertNil(diary.healthFood(day))
            XCTAssertEqual(diary.logStatus(day), .unresolved)

            diary.applyHealthSnapshot([trackerB, sample(.energy, 300, source: "C")], at: syncDate)
            XCTAssertNil(diary.healthFood(day))
            diary.applyHealthSnapshot([trackerA, trackerB], at: syncDate)
            XCTAssertEqual(diary.healthFood(day)?.kcal, 240)
        }
    }

    func testSharingRoundTripDoesNotGrantExtraPermissions() async {
        var draft = HealthSettings(enabled: true)
        draft.readWeight = false
        draft.writeWeight = false
        draft.writeNutrition = false
        var sharing = HealthSharingDraft()
        var expected = draft
        sharing.setSharing(true, in: &draft)
        XCTAssertTrue(draft.syncAinsi)
        draft.nutritionSourceID = "tracker.b"
        expected.nutritionSourceID = draft.nutritionSourceID
        sharing.setSharing(false, in: &draft)
        XCTAssertFalse(draft.syncAinsi)
        XCTAssertEqual(draft.readWeight, expected.readWeight)
        XCTAssertEqual(draft.readNutrition, expected.readNutrition)
        XCTAssertEqual(draft.writeWeight, expected.writeWeight)
        XCTAssertEqual(draft.writeNutrition, expected.writeNutrition)
        XCTAssertEqual(draft.nutritionSourceID, expected.nutritionSourceID)
        sharing.setSharing(true, in: &draft)
        draft.shareDayLabels = false
        sharing.setOption(\.writeNutrition, to: false, in: &draft)
        XCTAssertFalse(draft.syncAinsi)
        XCTAssertFalse(draft.readWeight)
        XCTAssertFalse(draft.writeNutrition)
        sharing.setSharing(true, in: &draft)
        XCTAssertFalse(draft.shareDayLabels)
    }

    func testSavePreviewMatchesFinalTotalForImportFastAndWaterConversion() async {
        withDiary { diary, _ in
            enable(diary)
            diary.applyHealthSnapshot([sample(.energy, 1800)], at: syncDate)
            let apple = Food(name: "Apple", kcal: 160, multiplier: 0.5)
            let water = Food(id: apple.id, name: "Water", kcal: 0, quality: ["waterMl": 250])
            XCTAssertNil(diary.foodSaveWarning(for: [water], day: day))
            let warning = diary.foodSaveWarning(for: [apple], day: day)
            XCTAssertEqual(warning?.before, .complete(1800))
            XCTAssertEqual(warning?.after, .complete(80))
            XCTAssertEqual(warning?.replacesHealth, true)
            XCTAssertEqual(diary.dailyCalories[day], 1800)
            diary.save([apple], day: day)
            XCTAssertEqual(diary.dailyCalories[day], warning?.after.value)
            XCTAssertNil(diary.foodSaveWarning(for: [apple], day: day))
            diary.setLogStatus(.fasting, day: day, overridingFood: true)
            XCTAssertNil(diary.foodSaveWarning(for: [apple], day: day))
            XCTAssertNil(diary.foodSaveWarning(for: [water], day: day))
            let next = diary.foodSaveWarning(for: [Food(kcal: 25)], day: day)
            XCTAssertEqual(next?.endsFast, true)
            XCTAssertEqual(next?.before, .complete(0))
            XCTAssertEqual(next?.after, .complete(105))
            diary.setLogStatus(nil, day: day)
            let after = diary.nutritionAfterSaving([water], day: day)
            XCTAssertEqual(after.amount(\.kcal), .complete(1800))
            diary.save([water], day: day)
            XCTAssertEqual(diary.dailyCalories[day], 1800)
            XCTAssertFalse(diary.healthPendingWrites.contains { $0.value != nil })
        }
    }

    func testWaterDoesNotHideHealthOrGenerateANutritionWrite() async {
        withDiary { diary, _ in
            enable(diary)
            diary.applyHealthSnapshot([sample(.energy, 1800)], at: syncDate)
            let water = Food(name: "Water", kcal: 0, quality: ["waterMl": 250, "fluidsMl": 250])
            diary.save([water], day: day)
            XCTAssertEqual(diary.hydration(day: day).water, 250)
            XCTAssertEqual(diary.dailyCalories[day], 1800)
            XCTAssertEqual(diary.effectiveFoods(day).first?.sourceType, "apple_health")
            XCTAssertTrue(diary.healthPendingWrites.isEmpty)
        }
    }

    func testLocalMealOverridesImportedNutritionWhenImportChanges() async {
        withDiary { diary, _ in
            enable(diary)
            let food = Food(name: "Rice", kcal: 200)
            diary.applyHealthSnapshot([sample(.energy, 400), sample(.protein, 12)], at: syncDate)
            diary.save([food], day: day)
            diary.applyHealthSnapshot([sample(.energy, 900), sample(.protein, 40)], at: syncDate)

            XCTAssertEqual(diary.foods(day), [food])
            XCTAssertEqual(diary.effectiveFoods(day), [food])
            XCTAssertNil(diary.healthFood(day))
            XCTAssertEqual(diary.dailyCalories[day], 200)

            diary.delete(food, day: day)
            XCTAssertEqual(diary.effectiveFoods(day).first?.kcal, 900)
            XCTAssertEqual(diary.dailyCalories[day], 900)
        }
    }

    func testHealthDayBoundariesFollowTimeZoneChanges() async {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        NSTimeZone.default = TimeZone(secondsFromGMT: 0)!
        withDiary { diary, _ in
            enable(diary)
            diary.applyHealthSnapshot([sample(.energy, 240, hour: 23), sample(.weight, 75, hour: 23)], at: syncDate)
            XCTAssertEqual(diary.effectiveFoods(day).first?.kcal, 240)
            XCTAssertEqual(diary.weights[day], 75)

            NSTimeZone.default = TimeZone(secondsFromGMT: 7200)!
            XCTAssertEqual(diary.logStatus(day), .unresolved)
            XCTAssertEqual(diary.logStatus(otherDay), .recorded)
            XCTAssertEqual(diary.dailyCalories, [otherDay: 240])
            XCTAssertEqual(diary.weights, [otherDay: 75])
            XCTAssertEqual(diary.healthWeightSource(otherDay), "Tracker A")
        }
    }

    func testLatestHealthWeightFillsOnlyDaysWithoutManualWeights() async {
        withDiary { diary, _ in
            enable(diary)
            let morning = sample(.weight, 76, hour: 8)
            let evening = sample(.weight, 77, hour: 19, source: "B")
            diary.applyHealthSnapshot([evening, morning], at: syncDate)

            XCTAssertEqual(diary.weights[day], 77)
            XCTAssertTrue(diary.isHealthWeight(day))
            XCTAssertEqual(diary.healthWeightSource(day), "Tracker B")
            XCTAssertTrue(diary.healthSources.isEmpty)
            XCTAssertTrue(diary.healthPendingWrites.isEmpty)

            diary.setWeight(75, day: day)
            XCTAssertEqual(diary.weights[day], 75)
            XCTAssertEqual(diary.localWeights[day], 75)
            XCTAssertFalse(diary.isHealthWeight(day))
            XCTAssertNil(diary.healthWeightSource(day))

            diary.setWeight(nil, day: day)
            XCTAssertEqual(diary.weights[day], 77)
            XCTAssertTrue(diary.localWeights.isEmpty)
            XCTAssertEqual(diary.healthPendingWrites.count, 1)
            XCTAssertNil(diary.healthPendingWrites.first?.value)
        }
    }

    func testIncompleteStatusSurvivesImportChangesAndRemoval() async {
        withDiary { diary, _ in
            enable(diary)
            let macro = sample(.protein, 12)
            let otherEnergy = sample(.energy, 140, day: otherDay, hour: 0)
            diary.applyHealthSnapshot([sample(.energy, 300), macro, otherEnergy], at: syncDate)
            diary.toggleIncomplete(day)

            diary.applyHealthSnapshot([sample(.energy, 300), otherEnergy], at: syncDate)
            XCTAssertEqual(diary.logStatus(day), .incomplete)
            XCTAssertNil(diary.healthFood(day)?.protein)
            XCTAssertNil(diary.dailyCalories[day])

            diary.applyHealthSnapshot([otherEnergy], at: syncDate)
            XCTAssertTrue(diary.effectiveFoods(day).isEmpty)
            XCTAssertEqual(diary.logStatus(day), .unresolved)
            diary.applyHealthSnapshot([sample(.energy, 450), otherEnergy], at: syncDate)
            XCTAssertEqual(diary.logStatus(day), .incomplete)
            XCTAssertNil(diary.dailyCalories[day])
            XCTAssertEqual(diary.dailyCalories[otherDay], 140)
        }
    }

    func testUnknownImportedEnergyCannotContributeToCoaching() async {
        withDiary { diary, _ in
            enable(diary)
            diary.applyHealthSnapshot([sample(.protein, 12)], at: syncDate)

            XCTAssertEqual(diary.effectiveFoods(day).first?.protein, 12)
            XCTAssertNil(diary.effectiveFoods(day).first?.kcal)
            XCTAssertEqual(diary.logStatus(day), .recorded)
            XCTAssertNil(diary.dailyCalories[day])
        }
    }

    func testRevealingExistingImportsClearsAnEmptyDayDecision() async {
        withDiary { diary, _ in
            enable(diary)
            diary.applyHealthSnapshot([sample(.energy, 300), sample(.weight, 75)], at: syncDate)
            var settings = diary.healthSettings
            settings.readNutrition = false
            settings.readWeight = false
            diary.setHealthSettings(settings)

            XCTAssertTrue(diary.effectiveFoods(day).isEmpty)
            XCTAssertTrue(diary.weights.isEmpty)
            XCTAssertEqual(diary.logStatus(day), .unresolved)
            diary.setLogStatus(.notLogged, day: day)

            settings.readNutrition = true
            settings.readWeight = true
            diary.setHealthSettings(settings)
            XCTAssertEqual(diary.effectiveFoods(day).first?.kcal, 300)
            XCTAssertEqual(diary.weights[day], 75)
            XCTAssertEqual(diary.logStatus(day), .recorded)
            XCTAssertEqual(diary.dailyCalories[day], 300)

            settings.readNutrition = false
            diary.setHealthSettings(settings)
            XCTAssertEqual(diary.logStatus(day), .unresolved)
        }
    }

    func testConfirmedFastKeepsImportedFoodAndSurvivesHealthRefresh() async {
        withDiary { diary, url in
            enable(diary)
            let snapshot = [sample(.energy, 3338), sample(.protein, 128)]
            diary.applyHealthSnapshot(snapshot, at: syncDate)
            let entries = diary.effectiveFoods(day)
            diary.setLogStatus(.fasting, day: day, overridingFood: true)
            let restored = Diary(url: url)
            restored.applyHealthSnapshot(snapshot + [sample(.weight, 77)], at: syncDate.addingTimeInterval(1))
            XCTAssertEqual(restored.logStatus(day), .fasting)
            XCTAssertEqual(restored.dailyCalories[day], 0)
            XCTAssertEqual(restored.effectiveFoods(day), entries)
            restored.setLogStatus(nil, day: day)
            XCTAssertEqual(restored.logStatus(day), .recorded)
            XCTAssertEqual(restored.dailyCalories[day], 3338)
            XCTAssertTrue(restored.healthPendingWrites.isEmpty)
        }
    }

    func testFastingCreatesNoHealthWritesAndNewImportsClearIt() async {
        withDiary { diary, url in
            enable(diary)
            diary.setWeight(75, day: day)
            let pending = diary.healthPendingWrites
            let revision = diary.localRevision
            diary.setLogStatus(.fasting, day: day)

            let restored = Diary(url: url)
            XCTAssertEqual(restored.healthPendingWrites, pending)
            XCTAssertEqual(diary.localRevision, revision)
            XCTAssertTrue(restored.healthSamples.isEmpty)
            XCTAssertTrue(restored.effectiveFoods(day).isEmpty)
            XCTAssertEqual(restored.dailyCalories[day], 0)

            restored.applyHealthSnapshot([sample(.protein, 12)], at: syncDate)
            XCTAssertEqual(restored.logStatus(day), .recorded)
            XCTAssertNil(restored.dailyCalories[day])
            restored.applyHealthSnapshot([], at: syncDate)
            XCTAssertEqual(restored.logStatus(day), .unresolved)
            XCTAssertNil(restored.dailyCalories[day])
            XCTAssertEqual(restored.healthPendingWrites, pending)
        }
    }

    func testEnablingExportBackfillsKnownValuesForTheActualPortion() async {
        withDiary { diary, _ in
            let food = Food(name: "Rice", kcal: 240, protein: 6, fat: 0, carbs: -2, multiplier: 0.5)
            diary.save([food], day: day)
            diary.setWeight(74.5, day: day)
            XCTAssertTrue(diary.healthPendingWrites.isEmpty)
            enable(diary)

            let writes = Dictionary(uniqueKeysWithValues: diary.healthPendingWrites.map { ($0.metric, $0) })
            XCTAssertEqual(Set(writes.keys), [.energy, .protein, .fat, .weight])
            XCTAssertEqual(writes[.energy]?.value, 120)
            XCTAssertEqual(writes[.protein]?.value, 3)
            XCTAssertEqual(writes[.fat]?.value, 0)
            XCTAssertEqual(writes[.weight]?.value, 74.5)
            XCTAssertEqual(writes[.energy].map { Day.key($0.date) }, day)
        }
    }

    func testUnknownEditsAndDeletionPersistTombstonesWithStableIDs() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        enable(diary)
        var food = Food(name: "Rice", kcal: 240, protein: 6)
        diary.save([food], day: day)
        let original = Dictionary(uniqueKeysWithValues: diary.healthPendingWrites.map { ($0.metric, $0) })
        for write in original.values { diary.acknowledgeHealthWrite(write) }

        food.protein = nil
        diary.save([food], day: day)
        let removedProtein = try XCTUnwrap(diary.healthPendingWrites.first)
        XCTAssertEqual(removedProtein.metric, .protein)
        XCTAssertNil(removedProtein.value)
        XCTAssertEqual(removedProtein.id, original[.protein]?.id)

        diary.delete(food, day: day)
        let restored = Diary(url: url)
        let pending = Dictionary(uniqueKeysWithValues: restored.healthPendingWrites.map { ($0.metric, $0) })
        XCTAssertEqual(pending[.protein], removedProtein)
        let removedEnergy = try XCTUnwrap(pending[.energy])
        XCTAssertEqual(removedEnergy.id, original[.energy]?.id)
        XCTAssertNil(removedEnergy.value)
        XCTAssertTrue(restored.foods(day).isEmpty)
    }

    func testRelaunchAndConcurrentEditPreserveNewestPendingWrite() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        enable(diary)
        diary.setWeight(75, day: day)
        let original = try XCTUnwrap(diary.healthPendingWrites.first)
        let restored = Diary(url: url)
        XCTAssertEqual(restored.healthPendingWrites, [original])

        restored.setWeight(76, day: day)
        let changed = try XCTUnwrap(restored.healthPendingWrites.first)
        XCTAssertEqual(changed.id, original.id)
        XCTAssertGreaterThan(changed.version, original.version)
        restored.acknowledgeHealthWrite(original)
        XCTAssertEqual(restored.healthPendingWrites, [changed])
        restored.acknowledgeHealthWrite(changed)
        XCTAssertTrue(restored.healthPendingWrites.isEmpty)

        let relaunched = Diary(url: url)
        relaunched.setWeight(79, day: day)
        let latest = try XCTUnwrap(relaunched.healthPendingWrites.first)
        XCTAssertEqual(latest.id, original.id)
        XCTAssertGreaterThan(latest.version, changed.version)
        XCTAssertEqual(latest.value, 79)
    }

    func testDisabledWritesKeepPendingWorkAndBackfillNewRecordsWhenReenabled() async {
        withDiary { diary, _ in
            enable(diary)
            var food = Food(name: "Rice", kcal: 240)
            diary.save([food], day: day)
            let queued = diary.healthPendingWrites
            var settings = diary.healthSettings
            settings.enabled = false
            diary.setHealthSettings(settings)
            XCTAssertEqual(diary.healthPendingWrites, queued)

            food.kcal = 300
            diary.save([food], day: day)
            diary.setWeight(76.5, day: day)
            XCTAssertEqual(diary.healthPendingWrites.map(\.value), [300])

            diary.delete(food, day: day)
            let tombstone = diary.healthPendingWrites.first
            XCTAssertEqual(tombstone?.id, queued.first?.id)
            XCTAssertNil(tombstone?.value)

            settings.enabled = true
            diary.setHealthSettings(settings)
            XCTAssertEqual(diary.healthPendingWrites.count, 2)
            XCTAssertTrue(diary.healthPendingWrites.contains { $0 == tombstone })
            XCTAssertEqual(diary.healthPendingWrites.first { $0.metric == .weight }?.value, 76.5)
        }
    }

    func testSuccessfulSyncTimeSurvivesRelaunchSeparatelyFromSnapshot() async {
        withDiary { diary, url in
            enable(diary)
            diary.applyHealthSnapshot([sample(.weight, 75)], at: syncDate)
            XCTAssertNil(diary.healthLastSync)
            diary.markHealthSync(at: syncDate)

            let restored = Diary(url: url)
            XCTAssertEqual(restored.healthLastSync, syncDate)
            XCTAssertEqual(restored.weights[day], 75)
        }
    }

    func testReadOnlyHealthCanObservePersistedLocalEditsWithoutAnExport() async {
        withDiary { diary, _ in
            var settings = diary.healthSettings
            settings.enabled = true
            settings.writeWeight = false
            settings.writeNutrition = false
            diary.setHealthSettings(settings)
            let priorRevision = diary.localRevision
            let food = Food(name: "Rice", kcal: 240)

            diary.save([food], day: day)
            let mealRevision = diary.localRevision
            XCTAssertNotEqual(priorRevision, mealRevision)
            diary.setWeight(76, day: day)
            let weightRevision = diary.localRevision
            XCTAssertNotEqual(mealRevision, weightRevision)
            diary.delete(food, day: day)
            XCTAssertNotEqual(weightRevision, diary.localRevision)
            XCTAssertTrue(diary.healthPendingWrites.isEmpty)
        }
    }

    func testSyncAndUnchangedLocalRecordsDoNotRequestAnotherRefresh() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        enable(diary)
        diary.setWeight(76, day: day)
        let revision = diary.localRevision
        let pending = try XCTUnwrap(diary.healthPendingWrites.first)

        diary.applyHealthSnapshot([sample(.energy, 240)], at: syncDate)
        XCTAssertEqual(diary.healthFood(day)?.kcal, 240)
        XCTAssertEqual(diary.localRevision, revision)
        diary.acknowledgeHealthWrite(pending)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)
        XCTAssertEqual(diary.localRevision, revision)
        diary.markHealthSync(at: syncDate)
        diary.setWeight(76, day: day)
        XCTAssertEqual(diary.localRevision, revision)
    }

    func testFailedLocalSaveDoesNotRequestARefresh() async {
        withDiary { diary, _ in
            let revision = diary.localRevision
            diary.save([Food(name: "Rice", kcal: .nan)], day: day)

            XCTAssertNotNil(diary.error)
            XCTAssertTrue(diary.foods(day).isEmpty)
            XCTAssertEqual(diary.localRevision, revision)
        }
    }

    func testDiaryWithHealthDataStaysExcludedFromBackupAcrossReplacements() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        enable(diary)
        diary.applyHealthSnapshot([sample(.weight, 75)], at: syncDate)
        XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        let restored = Diary(url: url)
        restored.setWeight(76, day: day)
        let refreshedURL = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent)
        XCTAssertEqual(try refreshedURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(restored.weights[day], 76)
    }

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    private func withDiary(_ run: (Diary, URL) -> Void) {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        run(Diary(url: url), url)
    }

    private func enable(_ diary: Diary) {
        var settings = diary.healthSettings
        settings.enabled = true
        diary.setHealthSettings(settings)
    }

    private func sample(_ metric: HealthMetric, _ value: Double, day: String? = nil,
                        hour: Int = 12, source: String = "A") -> HealthSample {
        HealthSample(id: UUID(), metric: metric, value: value,
                     date: Day.date(day ?? self.day).addingTimeInterval(Double(hour) * 3_600),
                     sourceID: "tracker.\(source.lowercased())", sourceName: "Tracker \(source)")
    }
}

extension HealthTests {
    func testTwoAinsiDiariesMergeWithoutEchoAndRespectDeletion() async throws {
        let a = temporaryURL(), b = temporaryURL()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let first = Diary(url: a), second = Diary(url: b)
        var settings = HealthSettings(enabled: true)
        settings.syncAinsi = true
        first.setHealthSettings(settings)
        second.setHealthSettings(settings)
        let food = Food(name: "Rice", kcal: 600, protein: 14, sodium: 200, note: "private", multiplier: 0.5,
                        quality: ["freeSugarsG": 2], plantFoods: ["rice"])
        first.save([food], day: day)
        first.setWeight(70, day: day)
        let incoming = first.healthPendingWrites.compactMap { write -> HealthSample? in
            guard let amount = write.value else { return nil }
            return HealthSample(id: UUID(), metric: write.metric, value: amount, date: write.date,
                                sourceID: "Ainsi", sourceName: "Ainsi", syncID: write.id, syncVersion: write.version, meal: write.meal)
        }
        XCTAssertTrue(first.applyAinsiSnapshot(incoming, at: syncDate))
        XCTAssertEqual(first.effectiveFoods(day).count, 1)
        XCTAssertTrue(second.applyAinsiSnapshot(incoming + incoming, at: syncDate))
        XCTAssertEqual(second.weights[day], 70)
        let remote = try XCTUnwrap(second.effectiveFoods(day).first)
        XCTAssertEqual(remote.name, "Rice")
        XCTAssertEqual(remote.kcal, 300)
        XCTAssertEqual(remote.protein, 7)
        XCTAssertEqual(remote.quality?["freeSugarsG"], 1)
        XCTAssertEqual(remote.sodium, 100)
        XCTAssertFalse(remote.note.contains("private"))
        XCTAssertEqual(second.dailyCalories[day], 300)
        XCTAssertTrue(second.healthPendingWrites.isEmpty)
        second.save([Food(name: "Beans", kcal: 100)], day: day)
        XCTAssertEqual(second.dailyCalories[day], 400)
        XCTAssertEqual(Diary(url: b).effectiveFoods(day).count, 2)
        XCTAssertTrue(second.applyAinsiSnapshot([], at: syncDate.addingTimeInterval(10)))
        XCTAssertEqual(second.dailyCalories[day], 100)
        XCTAssertNil(second.weights[day])
        XCTAssertTrue(second.applyAinsiSnapshot(incoming, at: syncDate))
        XCTAssertEqual(second.dailyCalories[day], 100)
    }

    func testMoreRecentWeightWinsAcrossDevicesWithoutErasingLocalHistory() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        var settings = HealthSettings(enabled: true)
        settings.syncAinsi = true
        diary.setHealthSettings(settings)
        diary.setWeight(71, day: day)
        let write = try XCTUnwrap(diary.healthPendingWrites.first)
        diary.acknowledgeHealthWrite(write)
        let newer = HealthSample(id: UUID(), metric: .weight, value: 72, date: write.date, sourceID: "Ainsi",
                                 sourceName: "Ainsi", syncID: write.id, syncVersion: write.version + 100)
        diary.applyAinsiSnapshot([newer], at: syncDate)
        XCTAssertEqual(diary.weights[day], 72)
        XCTAssertEqual(diary.localWeights[day], 71)
        diary.setWeight(73, day: day)
        XCTAssertEqual(diary.weights[day], 73)
        XCTAssertGreaterThan(try XCTUnwrap(diary.healthPendingWrites.first?.version), write.version + 100)
    }

    func testMetadataBackfillIsOptIn() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        enable(diary)
        diary.save([Food(name: "Apple", kcal: 60)], day: day)
        let old = try XCTUnwrap(diary.healthPendingWrites.first)
        XCTAssertNil(old.meal)
        diary.acknowledgeHealthWrite(old)
        var settings = diary.healthSettings
        settings.syncAinsi = true
        diary.setHealthSettings(settings)
        XCTAssertEqual(diary.healthPendingWrites.first?.meal?.name, "Apple")
        XCTAssertGreaterThan(diary.healthPendingWrites.first?.version ?? 0, old.version)
        XCTAssertFalse(try JSONDecoder().decode(HealthSettings.self, from: Data(#"{"enabled":true,"readWeight":true,"readNutrition":true,"writeWeight":true,"writeNutrition":true}"#.utf8)).syncAinsi)
    }
}

extension HealthTests {
    private func devices() -> HealthSettings {
        var settings = HealthSettings(enabled: true)
        settings.syncAinsi = true
        return settings
    }

    private func samples(from diary: Diary) -> [HealthSample] {
        diary.healthPendingWrites.compactMap { write in
            guard let amount = write.value else { return nil }
            return HealthSample(id: UUID(), metric: write.metric, value: amount, date: write.date,
                                sourceID: "Ainsi", sourceName: "Ainsi", syncID: write.id, syncVersion: write.version, meal: write.meal)
        }
    }

    func testStatusChangesAndClearsSurviveStaleHealthSnapshots() async throws {
        let a = temporaryURL(), b = temporaryURL()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let first = Diary(url: a), second = Diary(url: b)
        first.setHealthSettings(devices())
        second.setHealthSettings(devices())
        first.save([Food(name: "Rice", kcal: 600, protein: 14, multiplier: 0.5)], day: day)
        first.setLogStatus(.incomplete, day: day)
        let partial = samples(from: first)
        first.healthPendingWrites.forEach { first.acknowledgeHealthWrite($0) }
        second.applyAinsiSnapshot(partial, at: syncDate)
        XCTAssertNil(second.dailyCalories[day])
        XCTAssertEqual(Diary(url: b).logStatus(day), .incomplete)
        second.setLogStatus(nil, day: day)
        let cleared = samples(from: second)
        XCTAssertEqual(cleared.count, 1)
        first.applyAinsiSnapshot(cleared, at: syncDate)
        XCTAssertEqual(first.dailyCalories[day], 300)
        first.applyAinsiSnapshot(partial, at: syncDate.addingTimeInterval(1))
        XCTAssertEqual(first.dailyCalories[day], 300)
        XCTAssertEqual(first.foods(day).count, 1)
        first.setLogStatus(.fasting, day: day, overridingFood: true)
        second.healthPendingWrites.forEach { second.acknowledgeHealthWrite($0) }
        second.applyAinsiSnapshot(samples(from: first) + partial, at: syncDate.addingTimeInterval(2))
        XCTAssertEqual(second.dailyCalories[day], 0)
        XCTAssertEqual(second.foods(day).first?.protein, 7)
        XCTAssertEqual(second.foods(day).count, 1)
    }

    func testLateProteinCannotMixPortionsWhileUnchangedFieldsRemainVisible() async throws {
        let a = temporaryURL(), b = temporaryURL()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let first = Diary(url: a), second = Diary(url: b)
        first.setHealthSettings(devices())
        second.setHealthSettings(devices())
        var food = Food(name: "Rice", kcal: 500, protein: 30, fat: 0)
        first.save([food], day: day)
        let original = samples(from: first)
        first.healthPendingWrites.forEach { first.acknowledgeHealthWrite($0) }
        food.multiplier = 0.5
        first.save([food], day: day)
        let updates = samples(from: first)
        let energy = try XCTUnwrap(updates.first { $0.metric == .energy })
        second.applyAinsiSnapshot(original + [energy], at: syncDate)
        XCTAssertEqual(second.foods(day).first?.kcal, 250)
        XCTAssertNil(second.foods(day).first?.protein)
        XCTAssertEqual(second.foods(day).first?.fat, 0)
        second.applyAinsiSnapshot(updates + original, at: syncDate.addingTimeInterval(1))
        XCTAssertEqual(second.foods(day).first?.protein, 15)
        XCTAssertEqual(second.foods(day).count, 1)
    }

    func testSavingUnchangedWeightDoesNotRepublishStaleLocalVersion() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        diary.setHealthSettings(devices())
        diary.setWeight(71, day: day)
        let write = try XCTUnwrap(diary.healthPendingWrites.first)
        diary.acknowledgeHealthWrite(write)
        let newer = HealthSample(id: UUID(), metric: .weight, value: 72, date: write.date, sourceID: "Ainsi",
                                 sourceName: "Ainsi", syncID: write.id, syncVersion: write.version + 100)
        diary.applyAinsiSnapshot([newer], at: syncDate)
        diary.setWeight(71, day: day)
        XCTAssertEqual(diary.weights[day], 72)
        diary.setWeight(diary.weights[day], day: day)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)
        XCTAssertEqual(diary.localWeights[day], 71)
    }
}

extension HealthTests {
    func testUndoBeforeAndAfterAcknowledgementRestoresSamePortionAndOrder() async throws {
        for acknowledge in [false, true] {
            let url = temporaryURL()
            defer { try? FileManager.default.removeItem(at: url) }
            let diary = Diary(url: url)
            diary.setHealthSettings(devices())
            let a = Food(name: "Toast", kcal: 160, protein: 9, multiplier: 0.5, quality: ["freeSugarsG": 1])
            let b = Food(name: "Tea", kcal: 20)
            diary.save([a, b], day: day)
            diary.setLogStatus(.incomplete, day: day)
            diary.healthPendingWrites.forEach { diary.acknowledgeHealthWrite($0) }
            diary.delete(a, day: day)
            let deleted = diary.healthPendingWrites
            XCTAssertEqual(deleted.count, 2)
            XCTAssertEqual(diary.deletedEntry, a)
            if acknowledge { deleted.forEach { diary.acknowledgeHealthWrite($0) } }
            diary.undoDeletion()
            deleted.forEach { diary.acknowledgeHealthWrite($0) }
            diary.undoDeletion()
            XCTAssertNil(diary.deletedEntry)
            XCTAssertEqual(diary.foods(day), [a, b])
            XCTAssertEqual(diary.logStatus(day), .incomplete)
            XCTAssertEqual(Set(diary.healthPendingWrites.map(\.id)), Set(deleted.map(\.id)))
            XCTAssertEqual(diary.healthPendingWrites.first(where: { $0.metric == .energy })?.value, 80)
            XCTAssertEqual(Diary(url: url).foods(day), [a, b])
        }
    }

    func testRetryReadRecoversProtectedDiaryWithoutOverwritingUnreadableRecords() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = Diary(url: url)
        saved.setWeight(75, day: day)
        let original = try Data(contentsOf: url)
        try Data("damaged".utf8).write(to: url)
        let diary = Diary(url: url)
        XCTAssertTrue(diary.readFailed)
        diary.retryRead()
        XCTAssertTrue(diary.readFailed)
        diary.setWeight(77, day: day)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "damaged")
        try original.write(to: url)
        diary.retryRead()
        XCTAssertFalse(diary.readFailed)
        XCTAssertNil(diary.error)
        XCTAssertEqual(diary.weights[day], 75)
    }
}

extension HealthTests {
    func testExistingAinsiDeviceConsentDoesNotPublishLabelsUntilOptedIn() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let legacy = #"{"enabled":true,"readWeight":true,"readNutrition":true,"writeWeight":true,"writeNutrition":true,"ritmDevices":true}"#
        var settings = try JSONDecoder().decode(HealthSettings.self, from: Data(legacy.utf8))
        XCTAssertTrue(settings.syncAinsi)
        XCTAssertFalse(settings.shareDayLabels)
        let diary = Diary(url: url)
        diary.setHealthSettings(settings)
        diary.save([Food(name: "Rice", kcal: 250)], day: day)
        diary.setLogStatus(.incomplete, day: day)
        XCTAssertNil(diary.healthPendingWrites.first?.meal?.decision)
        settings.shareDayLabels = true
        diary.setHealthSettings(settings)
        XCTAssertEqual(diary.healthPendingWrites.first?.meal?.decision?.status, .incomplete)
        settings.shareDayLabels = false
        diary.setHealthSettings(settings)
        XCTAssertNil(diary.healthPendingWrites.first?.meal?.decision)
    }

    func testLargeDiaryAcknowledgementBatchesPersistOnlyConfirmedWrites() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        diary.setHealthSettings(devices())
        let meals = (0..<200).map { Food(name: "Meal \($0)", kcal: 300, protein: 15, fat: 10, carbs: 20, fiber: 5) }
        diary.save(meals, day: day)
        let queue = diary.healthPendingWrites
        XCTAssertEqual(queue.count, 1_000)
        let clock = ContinuousClock()
        let serial = clock.measure {
            for entry in queue.prefix(8) { XCTAssertTrue(diary.acknowledgeHealthWrite(entry)) }
        }
        let grouped = clock.measure {
            XCTAssertTrue(diary.acknowledgeHealthWrites(Array(queue.dropFirst(8).prefix(64))))
        }
        print("Health acknowledgement benchmark, synthetic 200 meals. 8 single saves \(serial), 64 writes in one save \(grouped)")
        let reopened = Diary(url: url)
        XCTAssertEqual(reopened.healthPendingWrites, Array(queue.dropFirst(72)))
        XCTAssertTrue(reopened.acknowledgeHealthWrites(queue))
        XCTAssertTrue(Diary(url: url).healthPendingWrites.isEmpty)
    }
}

extension HealthTests {
    func testTiedDayDecisionVersionsConvergeInEitherOrder() async throws {
        let a = temporaryURL(), b = temporaryURL()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let first = Diary(url: a), second = Diary(url: b)
        first.setHealthSettings(devices())
        second.setHealthSettings(devices())
        func labelled(_ suffix: Int, _ status: String) throws -> HealthSample {
            let raw = #"{"status":"\#(status)","revision":100,"id":"00000000-0000-0000-0000-00000000000\#(suffix)"}"#
            let item = Food(name: "Rice", kcal: 250)
            var meal = HealthMeal(item, day: day)
            meal.decision = try JSONDecoder().decode(HealthDayDecision.self, from: Data(raw.utf8))
            return HealthSample(id: UUID(), metric: .energy, value: 250, date: Day.date(day),
                                sourceID: "Ainsi", sourceName: "Ainsi", syncID: "food.\(item.id.uuidString).energy",
                                syncVersion: 1, meal: meal)
        }
        let partial = try labelled(1, "incomplete"), fast = try labelled(2, "fasting")
        first.applyAinsiSnapshot([partial, fast], at: syncDate)
        second.applyAinsiSnapshot([fast, partial], at: syncDate)
        XCTAssertEqual(first.logStatus(day), .fasting)
        XCTAssertEqual(second.logStatus(day), .fasting)
        XCTAssertTrue(first.healthPendingWrites.isEmpty)
        XCTAssertTrue(second.healthPendingWrites.isEmpty)
    }
}

extension HealthTests {
    func testOfflineWeightDeletionOnlyCoversPreviouslyAuthoredVersions() async throws {
        var state = HealthState()
        state.settings.enabled = true
        state.recordWeight(75, day: day)
        let original = try XCTUnwrap(state.pending.values.first)
        state.acknowledge(original)
        state.recordWeight(76, day: otherDay)
        state.recordWeight(nil, day: day)
        let deletion = try XCTUnwrap(state.pending[original.id])
        XCTAssertNil(deletion.value)
        XCTAssertEqual(deletion.deletionCeiling, original.version)
        XCTAssertLessThan(deletion.deletionCeiling, original.version + 1)
        let restored = try JSONDecoder().decode(HealthWrite.self, from: JSONEncoder().encode(deletion))
        XCTAssertEqual(restored.deletionCeiling, original.version)
    }

    func testRemoteAcknowledgementDoesNotInventASnapshot() async throws {
        var state = HealthState()
        state.settings.enabled = true
        state.settings.syncAinsi = true
        let food = Food(name: "Rice", kcal: 250)
        let sample = HealthSample(id: UUID(), metric: .energy, value: 250, date: Day.date(day),
                                  sourceID: "local.ration.Ritm", sourceName: "Ainsi",
                                  syncID: "food.\(food.id.uuidString).energy", syncVersion: 10,
                                  meal: HealthMeal(food, day: day))
        state.replaceDeviceSamples([sample], at: .now)
        state.recordRemoteDecision(HealthDayDecision(status: .incomplete, after: nil), day: day)
        let write = try XCTUnwrap(state.pending.values.first)
        state.acknowledge(write)
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertEqual(state.deviceSamples, [sample])
    }

    func testOversizeMetadataPreservesPortionVersionsAndDayDecision() async throws {
        var food = Food(name: "Vegetable soup", kcal: 150)
        food.plantFoods = [String(repeating: "🍅", count: 1800)]
        var meal = HealthMeal(food, day: day)
        meal.decision = HealthDayDecision(status: .incomplete, after: nil)
        meal.fieldVersions = ["protein": 7, "fat": 8]
        func roundTrip(_ meal: HealthMeal) throws -> HealthMeal {
            let json = try XCTUnwrap(meal.encodedMetadata())
            XCTAssertLessThanOrEqual(json.utf8.count, 4096)
            return try JSONDecoder().decode(HealthMeal.self, from: Data(json.utf8))
        }
        let compact = try roundTrip(meal)
        XCTAssertEqual(compact.day, day)
        XCTAssertEqual(compact.name, food.name)
        XCTAssertEqual(compact.decision, meal.decision)
        XCTAssertEqual(compact.fieldVersions, meal.fieldVersions)
        XCTAssertEqual(try roundTrip(compact), compact)
        food.quality = [String(repeating: "q", count: 9000): 1]
        var huge = HealthMeal(food, day: day)
        huge.decision = meal.decision
        huge.fieldVersions = meal.fieldVersions
        let minimal = try roundTrip(huge)
        XCTAssertEqual(minimal.day, day)
        XCTAssertEqual(minimal.decision, meal.decision)
        XCTAssertEqual(minimal.fieldVersions, meal.fieldVersions)
    }
}

extension HealthTests {
    func testBackgroundAcknowledgementPreservesOverlappingEdits() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        diary.setHealthSettings(devices())
        var meal = Food(name: "Lunch", kcal: 300, protein: 15)
        diary.save([meal], day: day)
        let queued = diary.healthPendingWrites
        let edit = Task { @MainActor in
            meal.kcal = 450
            diary.save([meal], day: day)
        }
        let saved = await diary.persistHealthBatch(queued)
        await edit.value
        XCTAssertTrue(saved)
        let restored = Diary(url: url)
        XCTAssertEqual(restored.foods(day).first?.kcal, 450)
        XCTAssertEqual(restored.healthPendingWrites.map(\.value), [450])
    }

    func testFullHealthQueueDrainsDurably() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        diary.setHealthSettings(devices())
        diary.save((0..<1000).map { Food(name: "Meal \($0)", kcal: 300, protein: 15, fat: 10, carbs: 20, fiber: 5) }, day: day)
        let queue = diary.healthPendingWrites
        XCTAssertEqual(queue.count, 5000)
        let clock = ContinuousClock()
        var longest = Duration.zero
        let start = clock.now
        var ticks = 0
        var longestGap = Duration.zero
        let heartbeat = Task { @MainActor in
            var previous = clock.now
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(8)) } catch { break }
                let now = clock.now
                longestGap = max(longestGap, previous.duration(to: now))
                ticks += 1
                previous = now
            }
        }
        for index in stride(from: 0, to: queue.count, by: Diary.healthBatchSize) {
            let batch = Array(queue[index..<min(index + Diary.healthBatchSize, queue.count)])
            let began = clock.now
            let success = await diary.persistHealthBatch(batch)
            XCTAssertTrue(success)
            longest = max(longest, began.duration(to: clock.now))
        }
        let total = start.duration(to: clock.now)
        heartbeat.cancel()
        await heartbeat.value
        XCTAssertGreaterThan(ticks, 0)
        print("Full Health queue, total \(total), longest async batch \(longest), main actor ticks \(ticks), longest interval \(longestGap)")
        XCTAssertTrue(Diary(url: url).healthPendingWrites.isEmpty)
    }
}

extension HealthTests {
    func testNutritionRollsIntoDailyTotalsWithNoChangesAtNinetyDays() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        defer { try? FileManager.default.removeItem(at: diary.healthIndexURL.deletingLastPathComponent()) }
        enable(diary)
        let stamp = Day.date(day).addingTimeInterval(16 * 3600)
        let date = Day.calendar.date(byAdding: .day, value: 89, to: stamp)!
        let all = Set(HealthMetric.allCases)
        let samples = [sample(.energy, 100), sample(.energy, 140), sample(.fat, 0), sample(.weight, 77)]
        let initial = HealthChanges(added: samples, deleted: [], anchors: [.energy: Data([1])], reset: all)
        let recent = try HealthImport.merge(previous: [], history: HealthHistory(), changes: initial,
                                            metrics: all, ownSource: "app", now: date, indexURL: diary.healthIndexURL)
        XCTAssertEqual(recent.samples.count, 4)
        XCTAssertTrue(recent.history.archive.isEmpty)
        let tomorrow = Day.calendar.date(byAdding: .day, value: 1, to: date)!
        let noChanges = HealthChanges(added: [], deleted: [], anchors: initial.anchors, reset: [])
        let rolled = try HealthImport.merge(previous: recent.samples, history: recent.history, changes: noChanges,
                                            metrics: all, ownSource: "app", now: tomorrow, indexURL: diary.healthIndexURL)
        XCTAssertEqual(rolled.samples.map(\.metric), [.weight])
        XCTAssertEqual(rolled.history.archive["tracker.a"]?.days.count, 1)
        try XCTUnwrap(rolled.index).save(to: diary.healthIndexURL)
        XCTAssertTrue(try diary.healthIndexURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        XCTAssertTrue(diary.applyHealthSnapshot(rolled.samples, at: tomorrow, history: rolled.history))
        let reopened = Diary(url: url)
        XCTAssertEqual(reopened.dailyCalories[day], 240)
        XCTAssertEqual(reopened.healthFood(day)?.fat, 0)
        XCTAssertNil(reopened.healthFood(day)?.carbs)
        XCTAssertEqual(reopened.healthImportedDays, 1)
        XCTAssertEqual(reopened.weights[day], 77)
    }

    func testOnlyAffectedHistoryRestartsAfterClockOrTimeZoneChange() async throws {
        let metrics = Set(HealthMetric.allCases)
        let anchors: [HealthMetric: Data] = [.weight: Data([1]), .energy: Data([2]), .fat: Data([3])]
        let later = sample(.weight, 75, day: otherDay)
        let changes = HealthChanges(added: [later], deleted: [], anchors: anchors, reset: metrics)
        let imported = try HealthImport.merge(previous: [], history: HealthHistory(), changes: changes,
                                              metrics: metrics, ownSource: "app", now: syncDate, indexURL: temporaryURL())
        XCTAssertTrue(imported.samples.isEmpty)
        XCTAssertEqual(imported.history.cursors(for: metrics, now: syncDate), anchors)
        XCTAssertEqual(imported.history.cursors(for: metrics, now: later.date), anchors.filter { $0.key != .weight })
        var travelled = imported.history
        travelled.timeZone = "another zone"
        XCTAssertEqual(travelled.cursors(for: metrics, now: syncDate), [.weight: Data([1])])
    }
}
