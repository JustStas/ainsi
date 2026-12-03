import Foundation
import XCTest
@testable import Ritm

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
            var settings = diary.healthSettings
            settings.nutritionSourceID = "tracker.b"
            diary.setHealthSettings(settings)
            XCTAssertEqual(diary.healthFood(day)?.kcal, 100)
            XCTAssertNil(diary.healthFood(day)?.protein)
            XCTAssertEqual(diary.dailyCalories[day], 100)

            settings.nutritionSourceID = "tracker.a"
            diary.setHealthSettings(settings)
            XCTAssertEqual(diary.healthFood(day)?.kcal, 240)
            XCTAssertEqual(diary.healthFood(day)?.protein, 12)
            XCTAssertEqual(diary.dailyCalories[day], 240)

            diary.applyHealthSnapshot([trackerB], at: syncDate)
            XCTAssertNil(diary.healthFood(day))
            XCTAssertEqual(diary.logStatus(day), .unresolved)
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
