import Combine
import Foundation
import HealthKit

enum HealthWritePermission {
    case authorized, denied, notDetermined

    var label: String {
        switch self {
        case .authorized: "Разрешена"
        case .denied: "Запрещена"
        case .notDetermined: "Не запрошена"
        }
    }
}

@MainActor protocol HealthBackend {
    var available: Bool { get }
    var ownSourceID: String { get }
    func requestAuthorization(toShare: Set<HealthMetric>, read: Set<HealthMetric>) async throws
    func writePermission(for metric: HealthMetric) -> HealthWritePermission
    func readSamples(for metrics: Set<HealthMetric>, from start: Date, through end: Date) async throws -> [HealthSample]
    func write(_ write: HealthWrite) async throws
}

@MainActor final class HealthService: ObservableObject {
    @Published private(set) var isSyncing = false
    @Published private(set) var error: String?
    @Published private(set) var writeStatus: [HealthMetric: String] = [:]

    private let backend: any HealthBackend
    private var requestingPermissions = false
    private var needsSync = false

    var available: Bool { backend.available }

    init(backend: (any HealthBackend)? = nil) {
        self.backend = backend ?? AppleHealthBackend()
    }

    func connect(_ diary: Diary) async {
        await requestPermissions(diary)
    }

    func requestPermissions(_ diary: Diary) async {
        guard available, !requestingPermissions else { return }
        let settings = diary.healthSettings
        let toShare = writeMetrics(settings)
        let read = readMetrics(settings)
        guard !toShare.isEmpty || !read.isEmpty else {
            error = "Выберите, какие данные синхронизировать."
            return
        }

        requestingPermissions = true
        error = nil
        do {
            try await backend.requestAuthorization(toShare: toShare, read: read)
        } catch {
            requestingPermissions = false
            self.error = "Не удалось запросить разрешения Apple Health."
            return
        }
        requestingPermissions = false

        if !settings.enabled {
            var current = diary.healthSettings
            current.enabled = true
            diary.setHealthSettings(current)
            guard diary.healthSettings.enabled else {
                error = "Не удалось сохранить настройки Apple Health."
                return
            }
        }
        await synchronize(diary)
    }

    func synchronize(_ diary: Diary) async {
        guard available, diary.healthSettings.enabled, !requestingPermissions else { return }
        if isSyncing {
            needsSync = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            needsSync = false
            await synchronizeOnce(diary)
        } while needsSync && diary.healthSettings.enabled && !requestingPermissions
    }

    private func synchronizeOnce(_ diary: Diary) async {
        let permissions = Dictionary(uniqueKeysWithValues: HealthMetric.allCases.map {
            ($0, backend.writePermission(for: $0))
        })
        writeStatus = permissions.mapValues(\.label)

        var writeFailed = false
        var writeBlocked = false
        for write in diary.healthPendingWrites {
            let settings = diary.healthSettings
            guard settings.enabled, !requestingPermissions else { return }
            guard writeMetrics(settings).contains(write.metric) else { continue }
            guard permissions[write.metric] == .authorized else {
                writeBlocked = true
                continue
            }
            do {
                try await backend.write(write)
                if !diary.acknowledgeHealthWrite(write) { writeFailed = true }
            } catch {
                writeFailed = true
            }
        }

        let settings = diary.healthSettings
        guard settings.enabled, !requestingPermissions else { return }
        let now = Date.now
        let metrics = readMetrics(settings)
        var readFailed = false
        var cacheFailed = false
        if !metrics.isEmpty {
            let calendar = Day.calendar
            let today = calendar.startOfDay(for: now)
            let start = calendar.date(byAdding: .day, value: -89, to: today) ?? today
            do {
                let samples = try await backend.readSamples(for: metrics, from: start, through: now)
                let current = diary.healthSettings
                guard current.enabled, !requestingPermissions else { return }
                guard readMetrics(current) == metrics else {
                    needsSync = true
                    return
                }
                let ownSource = backend.ownSourceID
                let imported = samples.filter {
                    $0.sourceID != ownSource && metrics.contains($0.metric) &&
                    $0.date >= start && $0.date <= now
                }
                cacheFailed = !diary.applyHealthSnapshot(imported, at: now)
            } catch {
                readFailed = true
            }
        }

        guard diary.healthSettings.enabled, !requestingPermissions else { return }
        switch (readFailed, writeFailed, cacheFailed) {
        case (true, true, _):
            error = "Не удалось загрузить данные Apple Health и отправить часть записей."
        case (true, false, _):
            error = "Не удалось загрузить данные Apple Health. Повторите синхронизацию."
        case (_, _, true):
            error = "Не удалось сохранить данные Apple Health в дневнике."
        case (false, true, false):
            error = "Часть записей не отправлена в Apple Health. Повторите синхронизацию."
        case (false, false, false):
            error = nil
            if !writeBlocked, !metrics.isEmpty || !writeMetrics(diary.healthSettings).isEmpty,
               !diary.markHealthSync(at: now) {
                error = "Не удалось сохранить время синхронизации."
            }
        }
    }

    private func readMetrics(_ settings: HealthSettings) -> Set<HealthMetric> {
        metrics(weight: settings.readWeight, nutrition: settings.readNutrition)
    }

    private func writeMetrics(_ settings: HealthSettings) -> Set<HealthMetric> {
        metrics(weight: settings.writeWeight, nutrition: settings.writeNutrition)
    }

    private func metrics(weight: Bool, nutrition: Bool) -> Set<HealthMetric> {
        Set(HealthMetric.allCases.filter { $0 == .weight ? weight : nutrition })
    }
}

@MainActor private final class AppleHealthBackend: HealthBackend {
    private lazy var store = HKHealthStore()
    var available: Bool { HKHealthStore.isHealthDataAvailable() }
    var ownSourceID: String { HKSource.default().bundleIdentifier }

    func requestAuthorization(toShare: Set<HealthMetric>, read: Set<HealthMetric>) async throws {
        let shareTypes = Set<HKSampleType>(toShare.map(\.quantityType))
        let readTypes = Set<HKObjectType>(read.map(\.quantityType))
        try await store.requestAuthorization(toShare: shareTypes, read: readTypes)
    }

    func writePermission(for metric: HealthMetric) -> HealthWritePermission {
        switch store.authorizationStatus(for: metric.quantityType) {
        case .sharingAuthorized: .authorized
        case .sharingDenied: .denied
        case .notDetermined: .notDetermined
        @unknown default: .notDetermined
        }
    }

    func readSamples(for metrics: Set<HealthMetric>, from start: Date, through end: Date) async throws -> [HealthSample] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        var imported: [HealthSample] = []
        for metric in HealthMetric.allCases where metrics.contains(metric) {
            let query = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: metric.quantityType, predicate: predicate)],
                sortDescriptors: []
            )
            let samples = try await query.result(for: store)
            imported.append(contentsOf: samples.map { sample in
                let source = sample.sourceRevision.source
                return HealthSample(id: sample.uuid, metric: metric, value: sample.quantity.doubleValue(for: metric.unit),
                                    date: sample.startDate, sourceID: source.bundleIdentifier, sourceName: source.name)
            })
        }
        return imported
    }

    func write(_ write: HealthWrite) async throws {
        let metric = write.metric
        let type = metric.quantityType
        if let value = write.value {
            let metadata: [String: Any] = [
                HKMetadataKeySyncIdentifier: write.id,
                HKMetadataKeySyncVersion: NSNumber(value: write.version)
            ]
            let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: metric.unit, doubleValue: value),
                                          start: write.date, end: write.date, metadata: metadata)
            try await store.save(sample)
        } else {
            let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForObjects(from: HKSource.default()),
                HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [write.id])
            ])
            _ = try await store.deleteObjects(of: type, predicate: predicate)
        }
    }
}

private extension HealthMetric {
    var quantityType: HKQuantityType {
        let identifier: HKQuantityTypeIdentifier
        switch self {
        case .weight: identifier = .bodyMass
        case .energy: identifier = .dietaryEnergyConsumed
        case .protein: identifier = .dietaryProtein
        case .fat: identifier = .dietaryFatTotal
        case .carbs: identifier = .dietaryCarbohydrates
        case .fiber: identifier = .dietaryFiber
        }
        return HKQuantityType(identifier)
    }

    var unit: HKUnit {
        switch self {
        case .weight: .gramUnit(with: .kilo)
        case .energy: .kilocalorie()
        case .protein, .fat, .carbs, .fiber: .gram()
        }
    }
}
