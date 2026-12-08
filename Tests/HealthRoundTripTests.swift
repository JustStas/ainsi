#if targetEnvironment(simulator)
import HealthKit
import XCTest
@testable import Ainsi

@MainActor final class HealthRoundTripTests: XCTestCase {
    func testRealHealthKitCreatesReplacesAndDeletesDiarySamples() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_HEALTH"] == "1",
                          "Set LIVE_HEALTH=1 to use HealthKit on a disposable simulator.")
        try XCTSkipUnless(HKHealthStore.isHealthDataAvailable(), "HealthKit is unavailable on this simulator.")

        let store = HKHealthStore()
        let foodDay = "2001-01-13"
        let earliest = store.earliestPermittedSampleDate()
        let weightDay = Day.date("1923-09-17") > earliest ? "1923-09-17" : "2001-01-14"
        try XCTSkipUnless(Day.date(foodDay) >= earliest && Day.date(weightDay) >= earliest,
                          "The simulator’s HealthKit store does not accept the historical fixture dates.")

        var food = Food()
        food.name = "Simulator HealthKit fixture"
        food.kcal = 320
        food.protein = 24
        food.fat = 12
        food.carbs = 38
        food.fiber = 8

        let foodID = "food.\(food.id.uuidString)"
        let samples = [
            Fixture(.dietaryEnergyConsumed, id: "\(foodID).energy", unit: .kilocalorie(), initial: 320, edited: 160),
            Fixture(.dietaryProtein, id: "\(foodID).protein", unit: .gram(), initial: 24, edited: 12),
            Fixture(.dietaryFatTotal, id: "\(foodID).fat", unit: .gram(), initial: 12, edited: 6),
            Fixture(.dietaryCarbohydrates, id: "\(foodID).carbs", unit: .gram(), initial: 38, edited: 19),
            Fixture(.dietaryFiber, id: "\(foodID).fiber", unit: .gram(), initial: 8, edited: nil),
            Fixture(.bodyMass, id: "weight.\(weightDay)", unit: .gramUnit(with: .kilo), initial: 71, edited: 72)
        ]
        try XCTSkipUnless(samples.allSatisfy { store.authorizationStatus(for: $0.type) == .sharingAuthorized },
                          "Grant Ainsi permission to write all six metrics in the simulator’s Health app first.")

        let diaryURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: diaryURL) }
        let diary = Diary(url: diaryURL)
        let service = HealthService()
        await service.connect(diary)
        XCTAssertTrue(diary.healthSettings.enabled)
        XCTAssertNil(service.error)

        for fixture in samples {
            let existing = try await fixture.read(in: store)
            try XCTSkipUnless(existing.isEmpty, "A sample already uses one of the reserved test identifiers.")
        }
        addTeardownBlock { () async throws in
            for fixture in samples {
                do {
                    _ = try await store.deleteObjects(of: fixture.type, predicate: fixture.ownedRecord)
                } catch {
                    XCTFail("Could not clean up a scoped simulator fixture.")
                }
            }
        }

        var settings = diary.healthSettings
        settings.syncAinsi = true
        diary.setHealthSettings(settings)
        let mirrorURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: mirrorURL) }
        let mirror = Diary(url: mirrorURL)
        mirror.setHealthSettings(settings)
        food.quality = ["freeSugarsG": 4]
        diary.save([food], day: foodDay)
        diary.setWeight(71, day: weightDay)
        await service.synchronize(diary)
        XCTAssertNil(service.error)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)

        await service.synchronize(mirror)
        let mirrored = try XCTUnwrap(mirror.effectiveFoods(foodDay).first { $0.id == food.id })
        XCTAssertEqual(mirrored.name, food.name)
        XCTAssertEqual(mirrored.quality?["freeSugarsG"], 4)
        XCTAssertEqual(mirror.weights[weightDay], 71)
        XCTAssertTrue(mirror.healthPendingWrites.isEmpty)

        // Restrict the reverse metadata update to the single synthetic meal.
        try XCTSkipUnless(mirror.foods(foodDay).map(\.id) == [food.id],
                          "The test day already contains another Ainsi meal.")
        diary.setLogStatus(.incomplete, day: foodDay)
        await service.synchronize(diary)
        await service.synchronize(mirror)
        XCTAssertEqual(mirror.logStatus(foodDay), .incomplete)
        XCTAssertNil(mirror.dailyCalories[foodDay])
        mirror.setLogStatus(nil, day: foodDay)
        await service.synchronize(mirror)
        await service.synchronize(diary)
        XCTAssertEqual(diary.logStatus(foodDay), .recorded)
        XCTAssertEqual(diary.dailyCalories[foodDay], 320)
        XCTAssertTrue(mirror.healthPendingWrites.isEmpty)

        var initialVersions: [String: Int] = [:]
        for fixture in samples {
            let records = try await fixture.read(in: store)
            XCTAssertEqual(records.count, 1)
            let record = try XCTUnwrap(records.first)
            fixture.assertQuantity(fixture.initial, in: record)
            initialVersions[fixture.id] = try XCTUnwrap(record.metadata?[HKMetadataKeySyncVersion] as? Int)
        }

        food.multiplier = 0.5
        food.fiber = nil
        diary.save([food], day: foodDay)
        diary.setWeight(72, day: weightDay)
        await service.synchronize(diary)
        XCTAssertNil(service.error)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)

        for fixture in samples {
            let records = try await fixture.read(in: store)
            guard let amount = fixture.edited else {
                XCTAssertTrue(records.isEmpty)
                continue
            }
            XCTAssertEqual(records.count, 1)
            let record = try XCTUnwrap(records.first)
            fixture.assertQuantity(amount, in: record)
            let version = try XCTUnwrap(record.metadata?[HKMetadataKeySyncVersion] as? Int)
            let initial = try XCTUnwrap(initialVersions[fixture.id])
            XCTAssertGreaterThan(version, initial)
        }

        await service.synchronize(mirror)
        XCTAssertEqual(mirror.effectiveFoods(foodDay).first { $0.id == food.id }?.quality?["freeSugarsG"], 2)
        XCTAssertEqual(mirror.weights[weightDay], 72)

        diary.delete(food, day: foodDay)
        diary.setWeight(nil, day: weightDay)
        await service.synchronize(diary)
        XCTAssertNil(service.error)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)
        await service.synchronize(mirror)
        XCTAssertFalse(mirror.effectiveFoods(foodDay).contains { $0.id == food.id })
        XCTAssertNil(mirror.weights[weightDay])
        for fixture in samples {
            let records = try await fixture.read(in: store)
            XCTAssertTrue(records.isEmpty)
        }
    }
}

private struct Fixture {
    let type: HKQuantityType
    let id: String
    let unit: HKUnit
    let initial: Double
    let edited: Double?

    init(_ identifier: HKQuantityTypeIdentifier, id: String, unit: HKUnit, initial: Double, edited: Double?) {
        type = HKQuantityType(identifier)
        self.id = id
        self.unit = unit
        self.initial = initial
        self.edited = edited
    }

    var ownedRecord: NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [id])
        ])
    }

    func read(in store: HKHealthStore) async throws -> [HKQuantitySample] {
        try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type, predicate: ownedRecord)],
            sortDescriptors: []
        ).result(for: store)
    }

    func assertQuantity(_ expected: Double, in record: HKQuantitySample, file: StaticString = #filePath, line: UInt = #line) {
        let difference = abs(record.quantity.doubleValue(for: unit) - expected)
        XCTAssertTrue(difference < 0.001, "The fixture quantity does not match.", file: file, line: line)
    }
}
#endif
