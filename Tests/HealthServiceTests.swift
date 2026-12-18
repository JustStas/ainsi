import Combine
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
        func sample(_ offset: Int, id: String? = nil, version: Int? = 1) -> HealthSample {
            let date = Day.calendar.date(byAdding: .day, value: offset, to: old)!
            return HealthSample(id: UUID(), metric: .weight, value: 71, date: date, sourceID: backend.ownSourceID,
                                sourceName: "Scale", syncID: id ?? "weight." + Day.key(date), syncVersion: version)
        }
        let other = self.sample(.weight, 73, daysAgo: 119, source: "another.app")
        backend.samples = [
            sample(0), other, sample(2, version: nil), sample(3, version: 0),
            sample(4, id: "weight.2026-02-31"), sample(5, id: "food.\(UUID().uuidString).energy"),
            sample(130),
            HealthSample(id: UUID(), metric: .energy, value: 345, date: old, sourceID: backend.ownSourceID,
                         sourceName: "Ainsi", syncID: "food.\(UUID().uuidString).energy", syncVersion: 1)
        ]
        await service.connect(diary)
        XCTAssertTrue(diary.localWeights.isEmpty)
        XCTAssertEqual(diary.weights, [Day.key(other.date): 73])
        XCTAssertEqual(backend.readRequests, [[.weight]])
        settings = diary.healthSettings
        settings.syncAinsi = true
        diary.setHealthSettings(settings)
        await service.synchronize(diary)
        XCTAssertEqual(backend.readRequests, [[.weight], [.weight], [.weight]])
        XCTAssertEqual(backend.readStarts.last, Date.distantPast)
        XCTAssertEqual(diary.weights, [Day.key(old): 71, Day.key(other.date): 73])
        XCTAssertTrue(diary.localWeights.isEmpty)
        XCTAssertTrue(diary.foods(Day.key(old)).isEmpty)
        XCTAssertEqual(diary.healthSamples, [other])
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

    func testReadErrorPreservesHistoryAndFullRefreshFiltersOwnFutureAndDisabledSamples() async {
        let (diary, url) = makeDiary()
        defer { try? FileManager.default.removeItem(at: url) }
        let backend = TestHealthBackend()
        let service = HealthService(backend: backend)
        let external = sample(.weight, 71, daysAgo: 1)
        let own = sample(.weight, 42, daysAgo: 1, source: backend.ownSourceID)
        let old = sample(.weight, 68, daysAgo: 100)
        var settings = diary.healthSettings
        settings.readNutrition = false
        diary.setHealthSettings(settings)
        let future = sample(.weight, 75, daysAgo: -1)
        let disabled = sample(.energy, 450, daysAgo: 1)
        backend.samples = [external, own, old, future, disabled]

        await service.connect(diary)
        XCTAssertEqual(diary.healthSamples, [external, old])
        XCTAssertEqual(backend.readRequests, [[.weight]])
        XCTAssertEqual(backend.authorizationRequests.first?.read, [.weight])

        backend.samples = []
        backend.readError = TestHealthError.unavailable
        await service.synchronize(diary)
        XCTAssertEqual(diary.healthSamples, [external, old])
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
    var queuedChanges: [HealthChanges] = []
    private(set) var requestedAnchors = [[HealthMetric: Data]]()
    var observedMetrics: Set<HealthMetric>?
    var changesContinuation: AsyncStream<Void>.Continuation?
    var onObserve: (() -> Void)?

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
        readStarts.append(start)
        if let readError { throw readError }
        return samples
    }

    func readAinsiSamples(for metrics: Set<HealthMetric>, through end: Date) async throws -> [HealthSample] {
        try await readSamples(for: metrics, from: .distantPast, through: end)
    }

    func readChanges(for metrics: Set<HealthMetric>, since anchors: [HealthMetric: Data]) async throws -> HealthChanges {
        requestedAnchors.append(anchors)
        let snapshot = try await readSamples(for: metrics, from: .distantPast, through: .now)
        if !queuedChanges.isEmpty { return queuedChanges.removeFirst() }
        return HealthChanges(added: snapshot, deleted: [], anchors: [:], reset: metrics)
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
        XCTAssertEqual(service.connectionStatus(for: diary), .disconnected)
        var proposed = diary.healthSettings
        proposed.readNutrition = false
        proposed.writeWeight = false
        backend.authorizationError = TestHealthError.unavailable
        await service.requestPermissions(diary, applying: proposed)
        XCTAssertEqual(diary.healthSettings, HealthSettings())
        XCTAssertEqual(service.connectionStatus(for: diary), .disconnected)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        backend.authorizationError = nil
        backend.permissions[.weight] = .denied
        await service.requestPermissions(diary, applying: proposed)
        XCTAssertTrue(diary.healthSettings.enabled)
        XCTAssertFalse(diary.healthSettings.readNutrition)
        XCTAssertFalse(service.needsWriteAccess)
        XCTAssertEqual(service.connectionStatus(for: diary), .connected)
        backend.permissions[.protein] = .denied
        await service.synchronize(diary)
        XCTAssertTrue(service.needsWriteAccess)
        XCTAssertEqual(service.connectionStatus(for: diary), .checkAccess)
        XCTAssertNil(service.error)
        backend.permissions[.protein] = .authorized
        await service.synchronize(diary)
        XCTAssertFalse(service.needsWriteAccess)
        XCTAssertEqual(service.connectionStatus(for: diary), .connected)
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
        // A read can finish before the worker has merged and saved its results.
        func notifyAndWait(_ count: Int) async {
            let saved = expectation(description: "Finished observer sync")
            let subscription = service.$isSyncing.dropFirst().first { !$0 }.sink { _ in saved.fulfill() }
            defer { subscription.cancel() }
            for _ in 0..<count { changes.yield(()) }
            await fulfillment(of: [saved], timeout: 2)
        }
        await notifyAndWait(6)
        XCTAssertEqual(diary.healthSamples, [sample])

        backend.samples = []
        await notifyAndWait(1)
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

extension HealthServiceTests {
    private func historyURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("diary.json")
    }

    private func sample(_ metric: HealthMetric, _ value: Double, daysAgo: Int = 700,
                        source: String = "tracker") -> HealthSample {
        let date = Day.calendar.date(byAdding: .day, value: -daysAgo, to: Day.calendar.startOfDay(for: .now))!
        return HealthSample(id: UUID(), metric: metric, value: value, date: date,
                            sourceID: source, sourceName: source)
    }

    private func anchors(_ version: Int) -> [HealthMetric: Data] {
        Dictionary(uniqueKeysWithValues: HealthMetric.allCases.map { ($0, Data("\($0.rawValue).\(version)".utf8)) })
    }

    func testUpgradeBackfillsLegacySnapshotWithoutReconnectingOrDoublingRecentDays() async throws {
        let url = try historyURL()
        let legacy = Diary(url: url)
        var settings = HealthSettings(enabled: true)
        settings.writeWeight = false
        settings.writeNutrition = false
        legacy.setHealthSettings(settings)
        let recent = sample(.energy, 650, daysAgo: 3)
        let stale = sample(.weight, 88, daysAgo: 12)
        let lastSync = Date.now.addingTimeInterval(-3600)
        XCTAssertTrue(legacy.applyHealthSnapshot([recent, stale], at: lastSync))
        XCTAssertTrue(legacy.markHealthSync(at: lastSync))
        let weight = sample(.weight, 72)
        let old = sample(.energy, 530)
        let day = Day.key(old.date)
        legacy.setWeight(74, day: day)
        legacy.save([Food(name: "Rice", kcal: 160)], day: day)

        let backend = TestHealthBackend()
        backend.queuedChanges = [HealthChanges(added: [recent, weight, old], deleted: [],
                                               anchors: anchors(1), reset: Set(HealthMetric.allCases))]
        backend.readError = TestHealthError.unavailable
        let failed = Diary(url: url)
        let service = HealthService(backend: backend)
        await service.startAutomatically(failed)
        XCTAssertNotNil(service.error)
        XCTAssertEqual(failed.healthSamples, [recent, stale])
        XCTAssertEqual(failed.healthLastSync, lastSync)

        backend.readError = nil
        let upgraded = Diary(url: url)
        await service.startAutomatically(upgraded)
        XCTAssertNil(service.error)
        XCTAssertEqual(backend.requestedAnchors, [[:], [:]])
        XCTAssertEqual(upgraded.healthFood(Day.key(recent.date))?.kcal, 650)
        XCTAssertNil(upgraded.weights[Day.key(stale.date)])
        XCTAssertEqual(upgraded.weights[day], 74)
        XCTAssertEqual(upgraded.dailyCalories[day], 160)
        upgraded.setWeight(nil, day: day)
        upgraded.delete(try XCTUnwrap(upgraded.foods(day).first), day: day)
        XCTAssertEqual(upgraded.weights[day], 72)
        XCTAssertEqual(upgraded.healthFood(day)?.kcal, 530)
        XCTAssertTrue(backend.authorizationRequests.isEmpty)
        XCTAssertTrue(backend.writes.isEmpty)
        XCTAssertTrue(upgraded.healthPendingWrites.isEmpty)
    }

    func testHistoryDeltasSurviveRelaunchAndDeleteOnlyMatchingSourceContributions() async throws {
        let url = try historyURL()
        let diary = Diary(url: url)
        var settings = HealthSettings(enabled: true)
        settings.nutritionSourceID = "tracker"
        diary.setHealthSettings(settings)
        let breakfast = sample(.energy, 300)
        let lunch = sample(.energy, 550)
        let other = sample(.energy, 900, source: "other")
        let protein = sample(.protein, 45)
        let weight = sample(.weight, 76)
        let day = Day.key(breakfast.date)
        let backend = TestHealthBackend()
        backend.queuedChanges = [
            HealthChanges(added: [breakfast, lunch, other, protein, weight], deleted: [],
                          anchors: anchors(1), reset: Set(HealthMetric.allCases)),
            HealthChanges(added: [sample(.energy, 120)], deleted: [lunch.id, weight.id],
                          anchors: anchors(2), reset: []),
            HealthChanges(added: [], deleted: [], anchors: anchors(2), reset: [])
        ]
        await HealthService(backend: backend).startAutomatically(diary)
        XCTAssertEqual(diary.healthFood(day)?.kcal, 850)
        XCTAssertEqual(diary.weights[day], 76)
        XCTAssertEqual(Set(diary.healthSources.map(\.id)), ["other", "tracker"])
        XCTAssertEqual(diary.healthSamples, [weight])

        let reopened = Diary(url: url)
        let service = HealthService(backend: backend)
        backend.readError = TestHealthError.unavailable
        await service.startAutomatically(reopened)
        XCTAssertNotNil(service.error)
        XCTAssertEqual(reopened.healthFood(day)?.kcal, 850)
        XCTAssertEqual(reopened.weights[day], 76)
        backend.readError = nil
        await service.synchronize(reopened)
        XCTAssertNil(service.error)
        XCTAssertEqual(reopened.healthFood(day)?.kcal, 420)
        XCTAssertEqual(reopened.healthFood(day)?.protein, 45)
        XCTAssertNil(reopened.weights[day])
        await service.synchronize(reopened)
        XCTAssertEqual(backend.requestedAnchors, [[:], anchors(1), anchors(1), anchors(2)])
        XCTAssertEqual(reopened.dailyCalories[day], 420)
        settings.nutritionSourceID = "other"
        reopened.setHealthSettings(settings)
        XCTAssertEqual(reopened.healthFood(day)?.kcal, 900)
        XCTAssertNil(reopened.healthFood(day)?.protein)
    }

    func testLateHistoricalSamplesAndDeletionNeverReintroduceAnOldContribution() async throws {
        let diary = Diary(url: try historyURL())
        diary.setHealthSettings(HealthSettings(enabled: true))
        let backend = TestHealthBackend()
        let original = sample(.energy, 200)
        let added = sample(.energy, 70)
        let protein = sample(.protein, 12)
        let day = Day.key(original.date)
        let own = sample(.energy, 100, source: backend.ownSourceID)
        backend.queuedChanges = [
            HealthChanges(added: [original, protein], deleted: [], anchors: anchors(1), reset: Set(HealthMetric.allCases)),
            HealthChanges(added: [added, original, own, sample(.energy, -5)], deleted: [],
                          anchors: anchors(2), reset: []),
            HealthChanges(added: [original, added], deleted: [original.id, protein.id],
                          anchors: anchors(3), reset: []),
            HealthChanges(added: [], deleted: [added.id], anchors: anchors(4), reset: [])
        ]
        let service = HealthService(backend: backend)
        await service.startAutomatically(diary)
        XCTAssertEqual(diary.dailyCalories[day], 200)
        await service.synchronize(diary)
        XCTAssertEqual(diary.dailyCalories[day], 270)
        XCTAssertEqual(diary.healthSources.map(\.id), ["tracker"])
        await service.synchronize(diary)
        XCTAssertEqual(diary.dailyCalories[day], 70)
        XCTAssertNil(diary.healthFood(day)?.protein)
        await service.synchronize(diary)
        XCTAssertNil(diary.healthFood(day))
        XCTAssertTrue(diary.healthSources.isEmpty)
        XCTAssertNil(service.error)
    }

    func testLostOrMismatchedIndexReplaysNutritionAndKeepsOriginalWeightAnchor() async throws {
        let diary = Diary(url: try historyURL())
        diary.setHealthSettings(HealthSettings(enabled: true))
        let backend = TestHealthBackend()
        let initial = sample(.energy, 120)
        let extra = sample(.energy, 70)
        let old = sample(.weight, 73)
        let kept = sample(.weight, 70, daysAgo: 500)
        let new = sample(.weight, 72, daysAgo: 620)
        let day = Day.key(initial.date)
        backend.queuedChanges = [
            HealthChanges(added: [initial, old, kept], deleted: [], anchors: anchors(1), reset: Set(HealthMetric.allCases)),
            HealthChanges(added: [extra, new], deleted: [old.id], anchors: anchors(2), reset: []),
            HealthChanges(added: [initial, extra, new], deleted: [old.id], anchors: anchors(2),
                          reset: Set(HealthMetric.nutrition)),
            HealthChanges(added: [], deleted: [initial.id], anchors: anchors(3), reset: []),
            HealthChanges(added: [extra], deleted: [], anchors: anchors(3), reset: Set(HealthMetric.nutrition))
        ]
        let service = HealthService(backend: backend)
        await service.startAutomatically(diary)
        let staleIndex = try Data(contentsOf: diary.healthIndexURL)
        try FileManager.default.removeItem(at: diary.healthIndexURL)
        await service.synchronize(diary)
        XCTAssertNil(service.error)
        XCTAssertEqual(diary.dailyCalories[day], 190)
        XCTAssertEqual(diary.healthSamples, [kept, new])

        // Simulate interruption between committing the index and the diary.
        try staleIndex.write(to: diary.healthIndexURL)
        await service.synchronize(diary)
        XCTAssertNil(service.error)
        XCTAssertEqual(diary.dailyCalories[day], 70)
        XCTAssertEqual(diary.healthSamples, [kept, new])
        XCTAssertEqual(backend.requestedAnchors, [
            [:], anchors(1), anchors(1).filter { $0.key == .weight },
            anchors(2), anchors(2).filter { $0.key == .weight }
        ])
    }

    func testPermissionRefreshWhileConnectedReadsPreviouslyHiddenHistory() async throws {
        let diary = Diary(url: try historyURL())
        diary.setHealthSettings(HealthSettings(enabled: true))
        let backend = TestHealthBackend()
        let weight = sample(.weight, 74)
        let all = Set(HealthMetric.allCases)
        backend.queuedChanges = [
            HealthChanges(added: [weight], deleted: [], anchors: anchors(1), reset: all),
            HealthChanges(added: [weight, sample(.energy, 580)], deleted: [], anchors: anchors(2), reset: all),
            HealthChanges(added: [], deleted: [], anchors: anchors(2), reset: [])
        ]
        let service = HealthService(backend: backend)
        await service.startAutomatically(diary)
        XCTAssertNil(diary.healthFood(Day.key(weight.date)))
        await service.requestPermissions(diary)
        XCTAssertEqual(diary.dailyCalories[Day.key(weight.date)], 580)
        await service.synchronize(diary)
        XCTAssertEqual(diary.healthSamples, [weight])
        XCTAssertEqual(backend.authorizationRequests.count, 1)
        XCTAssertEqual(backend.requestedAnchors, [[:], [:], anchors(2)])
        XCTAssertNil(service.error)
    }

    func testEnablingNutritionBackfillsOnlyNewMetricsWhileWeightKeepsItsAnchor() async throws {
        let diary = Diary(url: try historyURL())
        var settings = HealthSettings(enabled: true)
        settings.readNutrition = false
        diary.setHealthSettings(settings)
        let backend = TestHealthBackend()
        let weight = sample(.weight, 70)
        let weightAnchor: [HealthMetric: Data] = [.weight: Data([1])]
        backend.queuedChanges = [
            HealthChanges(added: [weight], deleted: [], anchors: weightAnchor, reset: [.weight]),
            HealthChanges(added: [sample(.energy, 680)], deleted: [], anchors: anchors(2),
                          reset: Set(HealthMetric.nutrition))
        ]
        let service = HealthService(backend: backend)
        await service.startAutomatically(diary)
        settings.readNutrition = true
        diary.setHealthSettings(settings)
        await service.synchronize(diary)
        XCTAssertEqual(backend.readRequests, [[.weight], Set(HealthMetric.allCases)])
        XCTAssertEqual(backend.requestedAnchors, [[:], weightAnchor])
        XCTAssertEqual(diary.weights[Day.key(weight.date)], 70)
        XCTAssertEqual(diary.dailyCalories[Day.key(weight.date)], 680)
    }
}

extension HealthServiceTests {
    func testBackfillOfOlderSourcePreservesOnlyCurrentNutritionSource() async throws {
        let url = try historyURL()
        let diary = Diary(url: url)
        diary.setHealthSettings(HealthSettings(enabled: true))
        let current = sample(.energy, 1200, daysAgo: 1)
        let older = sample(.energy, 800, daysAgo: 730, source: "previous")
        diary.applyHealthSnapshot([current], at: .now.addingTimeInterval(-600))
        let backend = TestHealthBackend()
        backend.samples = [current, older]
        await HealthService(backend: backend).startAutomatically(diary)
        let restored = Diary(url: url)
        XCTAssertEqual(restored.healthSettings.nutritionSourceID, "tracker")
        XCTAssertEqual(restored.dailyCalories, [Day.key(current.date): 1200])
        XCTAssertEqual(restored.healthSources.count, 2)
        var selected = restored.healthSettings
        selected.nutritionSourceID = "previous"
        restored.setHealthSettings(selected)
        XCTAssertEqual(restored.dailyCalories, [Day.key(older.date): 800])
    }
}

extension HealthServiceTests {
    func testBackfillReachesYearAndAllChartsWhileCoachKeepsItsWindow() async throws {
        let url = try historyURL()
        let diary = Diary(url: url)
        diary.setHealthSettings(HealthSettings(enabled: true))
        let latest = sample(.energy, 1600, daysAgo: 1)
        let year = sample(.energy, 1800, daysAgo: 365)
        let earliest = sample(.energy, 2000, daysAgo: 750)
        diary.applyHealthSnapshot([latest], at: .now.addingTimeInterval(-600))
        let backend = TestHealthBackend()
        backend.samples = [latest, year, earliest, sample(.weight, 70, daysAgo: 1),
                           sample(.weight, 72, daysAgo: 365), sample(.weight, 75, daysAgo: 750)]
        await HealthService(backend: backend).startAutomatically(diary)
        let restored = Diary(url: url)
        let today = Day.key(.now)
        let input = restored.progressInput(through: today)
        let reports = ProgressNutrition.reports(input)
        XCTAssertEqual(reports[.year]?.intake, 1700)
        XCTAssertEqual(reports[.all]?.intake, 1800)
        XCTAssertEqual(reports[.all]?.bins.first?.start, Day.key(earliest.date))
        XCTAssertEqual(restored.coachCalories(through: today), [Day.key(latest.date): 1600])
        XCTAssertEqual(WeightHistory(weights: input.weights, through: today, range: .year).trend?.change, -2)
        XCTAssertEqual(WeightHistory(weights: input.weights, through: today, range: .all).trend?.change, -5)
    }
}
