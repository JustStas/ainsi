import XCTest
@testable import Ainsi

@MainActor final class HealthServiceTests: XCTestCase {
    func testAinsiMetadataOnlyTravelsWithOptedInEnergyWrites() async {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        await service.connect(diary)
        let day = Day.key(.now)
        diary.save([Food(name: "Yoghurt", kcal: 120, protein: 10)], day: day)
        await service.synchronize(diary)
        XCTAssertFalse(backend.writes.isEmpty)
        XCTAssertTrue(backend.writes.allSatisfy { $0.meal == nil })

        var settings = diary.healthSettings
        settings.syncAinsi = true
        diary.setHealthSettings(settings)
        let count = backend.writes.count
        diary.save([Food(name: "Oats", kcal: 300, protein: 15)], day: day)
        await service.synchronize(diary)
        let writes = backend.writes.dropFirst(count)
        XCTAssertTrue(writes.contains { $0.metric == .energy && $0.meal != nil })
        XCTAssertTrue(writes.filter { $0.metric != .energy }.allSatisfy { $0.meal == nil })
    }

    func testAinsiHistoryIsOptInSeparateAndLimitedToValidOwnSamples() async {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        var settings = diary.healthSettings
        settings.readNutrition = false
        diary.setHealthSettings(settings)
        let old = Day.calendar.date(byAdding: .day, value: -120, to: Date.now)!
        func sample(_ offset: Int, source: String = "local.ration.Ritm", id: String? = nil,
                    version: Int? = 1) -> HealthSample {
            let date = Day.calendar.date(byAdding: .day, value: offset, to: old)!
            return HealthSample(id: UUID(), metric: .weight, value: 71, date: date, sourceID: source,
                                sourceName: "Scale", syncID: id ?? "weight." + Day.key(date), syncVersion: version)
        }
        backend.samples = [
            sample(0), sample(1, source: "another.app"), sample(2, version: nil), sample(3, version: 0),
            sample(4, id: "weight.2026-02-31"), sample(5, id: "food.\(UUID().uuidString).energy"),
            sample(130),
            HealthSample(id: UUID(), metric: .energy, value: 345, date: old, sourceID: backend.ownSourceID,
                         sourceName: "Ainsi", syncID: "food.\(UUID().uuidString).energy", syncVersion: 1)
        ]
        await service.connect(diary)
        XCTAssertTrue(diary.localWeights.isEmpty)
        XCTAssertEqual(backend.readRequests, [[.weight]])
        settings = diary.healthSettings
        settings.syncAinsi = true
        diary.setHealthSettings(settings)
        await service.synchronize(diary)
        XCTAssertEqual(backend.readRequests, [[.weight], [.weight], [.weight]])
        XCTAssertEqual(backend.readStarts.last, Date.distantPast)
        XCTAssertEqual(diary.weights, [Day.key(old): 71])
        XCTAssertTrue(diary.localWeights.isEmpty)
        XCTAssertTrue(diary.foods(Day.key(old)).isEmpty)
        XCTAssertTrue(diary.healthSamples.isEmpty)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)
        XCTAssertNil(service.error)
    }

    func testPermissionRequestFailureKeepsSyncDisabled() async throws {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        backend.authorizationError = TestHealthError.unavailable
        let service = HealthService(backend: backend)

        await service.connect(diary)

        XCTAssertFalse(diary.healthSettings.enabled)
        XCTAssertTrue(backend.readRequests.isEmpty)
        XCTAssertNotNil(service.error)
    }

    func testDeniedMetricAndFailedWriteRemainPendingWhileOthersSync() async throws {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        backend.permissions[.fiber] = .denied
        backend.writeErrors = [.protein]
        let service = HealthService(backend: backend)
        await service.connect(diary)

        var food = Food()
        food.name = "Овсянка"
        food.kcal = 250
        food.protein = 10
        food.fiber = 5
        diary.save([food], day: Day.key(.now))
        await service.synchronize(diary)

        let failed = try XCTUnwrap(diary.healthPendingWrites.first { $0.metric == .protein })
        XCTAssertEqual(Set(diary.healthPendingWrites.map(\.metric)), [.protein, .fiber])
        XCTAssertEqual(Set(backend.writes.map(\.metric)), [.energy, .protein])
        XCTAssertNotNil(service.error)

        backend.writeErrors = []
        await service.synchronize(diary)

        XCTAssertEqual(diary.healthPendingWrites.map(\.metric), [.fiber])
        XCTAssertEqual(backend.writes.last, failed)
        XCTAssertNil(service.error)
        XCTAssertEqual(backend.authorizationRequests.count, 1)
    }

    func testReadErrorPreservesCacheAndSuccessfulSnapshotFiltersOwnAndOldSamples() async {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        let date = Date.now.addingTimeInterval(-60)
        let external = HealthSample(id: UUID(), metric: .weight, value: 71, date: date,
                                    sourceID: "external.scale", sourceName: "Scale")
        let own = HealthSample(id: UUID(), metric: .weight, value: 42, date: date,
                               sourceID: backend.ownSourceID, sourceName: "Ainsi")
        let old = HealthSample(id: UUID(), metric: .weight, value: 68,
                               date: date.addingTimeInterval(-100 * 86400),
                               sourceID: "external.scale", sourceName: "Scale")
        var settings = diary.healthSettings
        settings.readNutrition = false
        diary.setHealthSettings(settings)
        backend.samples = [external, own, old]

        await service.connect(diary)
        XCTAssertEqual(diary.healthSamples, [external])
        XCTAssertEqual(backend.readRequests, [[.weight]])
        XCTAssertEqual(backend.authorizationRequests.first?.read, [.weight])

        backend.samples = []
        backend.readError = TestHealthError.unavailable
        await service.synchronize(diary)
        XCTAssertEqual(diary.healthSamples, [external])
        XCTAssertNotNil(service.error)

        backend.readError = nil
        await service.synchronize(diary)
        XCTAssertTrue(diary.healthSamples.isEmpty)
        XCTAssertNil(service.error)
    }

    func testEditDuringWriteRetriesNewVersionWithoutDiscardingIt() async {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        await service.connect(diary)

        let day = Day.key(.now)
        diary.setWeight(70, day: day)
        backend.beforeNextWrite = {
            diary.setWeight(72, day: day)
            await service.synchronize(diary)
        }
        await service.synchronize(diary)

        XCTAssertEqual(backend.writes.map(\.value), [70, 72])
        XCTAssertEqual(backend.writes.first?.id, backend.writes.last?.id)
        if let first = backend.writes.first, let last = backend.writes.last {
            XCTAssertLessThan(first.version, last.version)
        }
        XCTAssertEqual(backend.maximumConcurrentWrites, 1)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)
    }

    func testExplicitPermissionRequestIsHonoredDuringAnActiveSync() async {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        await service.connect(diary)

        diary.setWeight(70, day: Day.key(.now))
        backend.beforeNextWrite = {
            var settings = diary.healthSettings
            settings.readNutrition = false
            diary.setHealthSettings(settings)
            await service.requestPermissions(diary)
        }
        await service.synchronize(diary)

        XCTAssertEqual(backend.authorizationRequests.count, 2)
        XCTAssertEqual(backend.authorizationRequests.last?.read, [.weight])
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)
    }

    private func makeDiary() -> (Diary, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (Diary(url: url), url)
    }
}

private enum TestHealthError: Error { case unavailable }

@MainActor private final class TestHealthBackend: HealthBackend {
    let available = true
    let ownSourceID = "local.ration.Ritm"
    var permissions: [HealthMetric: HealthWritePermission] = [:]
    var authorizationError: Error?
    var readError: Error?
    var writeErrors: Set<HealthMetric> = []
    var samples: [HealthSample] = []
    var observedMetrics: Set<HealthMetric>?
    var changesContinuation: AsyncStream<Void>.Continuation?
    var onObserve: (() -> Void)?
    var onRead: (() -> Void)?

    func changes(for metrics: Set<HealthMetric>) -> AsyncStream<Void> {
        observedMetrics = metrics
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        changesContinuation = continuation
        onObserve?()
        return stream
    }

    var beforeNextWrite: (() async -> Void)?
    private(set) var authorizationRequests: [(write: Set<HealthMetric>, read: Set<HealthMetric>)] = []
    private(set) var readRequests: [Set<HealthMetric>] = []
    private(set) var readStarts = [Date]()
    private(set) var writes: [HealthWrite] = []
    private(set) var maximumConcurrentWrites = 0
    private var concurrentWrites = 0

    func requestAuthorization(toShare: Set<HealthMetric>, read: Set<HealthMetric>) async throws {
        authorizationRequests.append((toShare, read))
        if let authorizationError { throw authorizationError }
    }

    func writePermission(for metric: HealthMetric) -> HealthWritePermission {
        permissions[metric] ?? .authorized
    }

    func readSamples(for metrics: Set<HealthMetric>, from start: Date, through end: Date) async throws -> [HealthSample] {
        readRequests.append(metrics)
        onRead?()
        readStarts.append(start)
        if let readError { throw readError }
        return samples
    }

    func write(_ write: HealthWrite) async throws {
        concurrentWrites += 1
        maximumConcurrentWrites = max(maximumConcurrentWrites, concurrentWrites)
        defer { concurrentWrites -= 1 }
        writes.append(write)
        if let action = beforeNextWrite {
            beforeNextWrite = nil
            await action()
        }
        if writeErrors.contains(write.metric) { throw TestHealthError.unavailable }
    }
}

extension HealthServiceTests {
    func testApplyStagesSettingsUntilAuthorizationSucceedsAndReportsDeniedWrites() async throws {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        var proposed = diary.healthSettings
        proposed.readNutrition = false
        proposed.writeWeight = false
        backend.authorizationError = TestHealthError.unavailable
        await service.requestPermissions(diary, applying: proposed)
        XCTAssertEqual(diary.healthSettings, HealthSettings())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        backend.authorizationError = nil
        backend.permissions[.weight] = .denied
        await service.requestPermissions(diary, applying: proposed)
        XCTAssertTrue(diary.healthSettings.enabled)
        XCTAssertFalse(diary.healthSettings.readNutrition)
        XCTAssertFalse(service.needsWriteAccess)
        backend.permissions[.protein] = .denied
        await service.synchronize(diary)
        XCTAssertTrue(service.needsWriteAccess)
        XCTAssertNil(service.error)
        backend.permissions[.protein] = .authorized
        await service.synchronize(diary)
        XCTAssertFalse(service.needsWriteAccess)
    }

    func testRemoteLabelCannotRecreateADeletedMeal() async throws {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        var settings = HealthSettings(enabled: true)
        settings.syncAinsi = true
        diary.setHealthSettings(settings)
        let food = Food(name: "Rice", kcal: 250)
        let day = Day.key(.now)
        backend.samples = [HealthSample(id: UUID(), metric: .energy, value: 250, date: Day.date(day),
                                        sourceID: backend.ownSourceID, sourceName: "Ainsi",
                                        syncID: "food.\(food.id.uuidString).energy", syncVersion: 1,
                                        meal: HealthMeal(food, day: day))]
        await service.synchronize(diary)
        diary.setLogStatus(.incomplete, day: day)
        XCTAssertEqual(diary.healthPendingWrites.count, 1)
        backend.samples = []
        await service.synchronize(diary)
        XCTAssertTrue(backend.writes.isEmpty)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)
        XCTAssertTrue(diary.foods(day).isEmpty)
    }
}

extension HealthServiceTests {
    func testOfflineDayLabelMergesWithCurrentPortionWithoutReplacingNutrition() async throws {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        var settings = HealthSettings(enabled: true)
        settings.syncAinsi = true
        diary.setHealthSettings(settings)
        var food = Food(name: "Rice", kcal: 500)
        let day = Day.key(.now)
        func sample(version: Int) -> HealthSample {
            HealthSample(id: UUID(), metric: .energy, value: food.kcal! * food.multiplier, date: Day.date(day),
                         sourceID: backend.ownSourceID, sourceName: "Ainsi",
                         syncID: "food.\(food.id.uuidString).energy", syncVersion: version, meal: HealthMeal(food, day: day))
        }
        backend.samples = [sample(version: 1)]
        await service.synchronize(diary)
        diary.setLogStatus(.incomplete, day: day)
        food.multiplier = 0.5
        backend.samples = [sample(version: 2)]
        await service.synchronize(diary)
        XCTAssertEqual(backend.writes.count, 1)
        let write = try XCTUnwrap(backend.writes.first)
        XCTAssertEqual(write.value, 250)
        XCTAssertEqual(write.meal?.portion, food.portionDisplay)
        XCTAssertEqual(write.meal?.decision?.status, .incomplete)
        XCTAssertGreaterThan(write.version, 2)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)
    }
}

extension HealthServiceTests {
    func testOlderThanBaseSnapshotDefersDayLabelUntilHealthCatchesUp() async throws {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        var settings = HealthSettings(enabled: true)
        settings.syncAinsi = true
        diary.setHealthSettings(settings)
        let food = Food(name: "Rice", kcal: 250)
        let day = Day.key(.now)
        var sample = HealthSample(id: UUID(), metric: .energy, value: 250, date: Day.date(day),
                                  sourceID: backend.ownSourceID, sourceName: "Ainsi",
                                  syncID: "food.\(food.id.uuidString).energy", syncVersion: 2,
                                  meal: HealthMeal(food, day: day))
        backend.samples = [sample]
        await service.synchronize(diary)
        diary.setLogStatus(.incomplete, day: day)
        sample.syncVersion = 1
        backend.samples = [sample]
        await service.synchronize(diary)
        XCTAssertTrue(backend.writes.isEmpty)
        XCTAssertEqual(diary.healthPendingWrites.count, 1)
        XCTAssertNotNil(service.error)
        sample.syncVersion = 2
        backend.samples = [sample]
        await service.synchronize(diary)
        XCTAssertEqual(backend.writes.count, 1)
        XCTAssertEqual(backend.writes.first?.meal?.decision?.status, .incomplete)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)
    }
}

extension HealthServiceTests {
    func testObserverCoalescesChangesImportsAndDoesNotResendPendingWrites() async throws {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        var settings = HealthSettings(enabled: true)
        settings.readNutrition = false
        diary.setHealthSettings(settings)
        diary.setWeight(70, day: Day.key(.now))
        let sample = HealthSample(id: UUID(), metric: .weight, value: 71, date: .now,
                                  sourceID: "external.scale", sourceName: "Scale")
        backend.samples = [sample]
        let started = expectation(description: "Subscribed to enabled types")
        backend.onObserve = { started.fulfill() }
        let observation = Task { await service.observeChanges(diary) }
        defer { observation.cancel() }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(backend.observedMetrics, [.weight])
        let changes = try XCTUnwrap(backend.changesContinuation)
        let imported = expectation(description: "Imported updated weight")
        backend.onRead = { imported.fulfill() }
        for _ in 0..<6 { changes.yield(()) }
        await fulfillment(of: [imported], timeout: 2)
        XCTAssertEqual(diary.healthSamples, [sample])

        backend.samples = []
        let removed = expectation(description: "Imported deletion")
        backend.onRead = { removed.fulfill() }
        changes.yield(())
        await fulfillment(of: [removed], timeout: 2)
        XCTAssertTrue(diary.healthSamples.isEmpty)
        XCTAssertEqual(backend.readRequests.count, 2)
        XCTAssertTrue(backend.authorizationRequests.isEmpty)
        XCTAssertTrue(backend.writes.isEmpty)
        XCTAssertFalse(diary.healthPendingWrites.isEmpty)
        observation.cancel()
        await observation.value
        guard case .terminated = changes.yield(()) else { return XCTFail("Observer survived cancellation") }
    }

    func testObserverSkipsDisabledAndWriteOnlySessions() async {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        backend.onObserve = { [weak backend] in backend?.changesContinuation?.finish() }
        await service.observeChanges(diary)
        XCTAssertNil(backend.observedMetrics)
        var settings = HealthSettings(enabled: true)
        settings.readWeight = false
        settings.readNutrition = false
        diary.setHealthSettings(settings)
        await service.observeChanges(diary)
        XCTAssertNil(backend.observedMetrics)
        XCTAssertTrue(backend.authorizationRequests.isEmpty)
    }
}

extension HealthServiceTests {
    func testAutomaticStartupLeavesUnconfiguredHealthUntouched() async {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)

        await service.startAutomatically(diary)

        XCTAssertTrue(backend.authorizationRequests.isEmpty)
        XCTAssertTrue(backend.readRequests.isEmpty)
        XCTAssertTrue(backend.writes.isEmpty)
        XCTAssertFalse(diary.hasHealthConfiguration)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testExplicitConnectionChecksHistoryAndAutomaticStartupKeepsOptOut() async {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        let day = "2025-01-01"
        let food = Food(name: "Oats", kcal: 250)
        backend.samples = [
            HealthSample(id: UUID(), metric: .energy, value: 250, date: Day.date(day), sourceID: backend.ownSourceID,
                         sourceName: "Ainsi", syncID: "food.\(food.id.uuidString).energy", syncVersion: 3,
                         meal: HealthMeal(food, day: day)),
            HealthSample(id: UUID(), metric: .weight, value: 77, date: Day.date(day), sourceID: backend.ownSourceID,
                         sourceName: "Ainsi", syncID: "weight." + day, syncVersion: 3)
        ]
        var settings = diary.healthSettings
        settings.syncAinsi = true
        await service.requestPermissions(diary, applying: settings)
        XCTAssertEqual(backend.authorizationRequests.count, 1)
        XCTAssertEqual(diary.foods(day).map(\.name), ["Oats"])
        XCTAssertEqual(diary.weights[day], 77)
        XCTAssertTrue(backend.writes.isEmpty)
        let initialReads = backend.readRequests.count
        let reopened = Diary(url: url)
        await service.startAutomatically(reopened)
        XCTAssertEqual(backend.authorizationRequests.count, 1)
        XCTAssertGreaterThan(backend.readRequests.count, initialReads)
        XCTAssertEqual(reopened.foods(day).count, 1)
        settings = reopened.healthSettings
        settings.enabled = false
        reopened.setHealthSettings(settings)
        let readsBeforeOptOut = backend.readRequests.count
        let disconnected = Diary(url: url)
        await service.startAutomatically(disconnected)
        XCTAssertFalse(disconnected.healthSettings.enabled)
        XCTAssertEqual(backend.authorizationRequests.count, 1)
        XCTAssertEqual(backend.readRequests.count, readsBeforeOptOut)
    }

    func testAutomaticStartupDoesNotExpandExistingHealthConsent() async {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        var restricted = HealthSettings(enabled: true)
        restricted.readNutrition = false
        restricted.writeWeight = false
        restricted.writeNutrition = false
        diary.setHealthSettings(restricted)
        let backend = TestHealthBackend()
        await HealthService(backend: backend).startAutomatically(diary)
        XCTAssertEqual(diary.healthSettings, restricted)
        XCTAssertTrue(backend.authorizationRequests.isEmpty)
        XCTAssertTrue(backend.writes.isEmpty)
    }
}
