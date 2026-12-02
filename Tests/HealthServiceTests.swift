import XCTest
@testable import Ritm

@MainActor final class HealthServiceTests: XCTestCase {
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
                               sourceID: backend.ownSourceID, sourceName: "Ритм")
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
    var beforeNextWrite: (() async -> Void)?
    private(set) var authorizationRequests: [(write: Set<HealthMetric>, read: Set<HealthMetric>)] = []
    private(set) var readRequests: [Set<HealthMetric>] = []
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
