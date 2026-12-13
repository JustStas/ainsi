import Combine
import Foundation
import HealthKit

enum HealthWritePermission {
    case authorized, denied, notDetermined

    var label: String {
        switch self {
        case .authorized: "Allowed"
        case .denied: "Denied"
        case .notDetermined: "Not requested"
        }
    }
}

@MainActor protocol HealthBackend {
    var available: Bool { get }
    var ownSourceID: String { get }
    func requestAuthorization(toShare: Set<HealthMetric>, read: Set<HealthMetric>) async throws
    func writePermission(for metric: HealthMetric) -> HealthWritePermission
    func changes(for metrics: Set<HealthMetric>) -> AsyncStream<Void>
    func readChanges(for metrics: Set<HealthMetric>, since anchors: [HealthMetric: Data]) async throws -> HealthChanges
    func readAinsiSamples(for metrics: Set<HealthMetric>, through end: Date) async throws -> [HealthSample]
    func write(_ write: HealthWrite) async throws
}

private extension HealthSample {
    var hasAinsiIdentity: Bool {
        guard let syncID, let syncVersion, syncVersion > 0, syncVersion < Int.max,
              metric.accepts(value) else { return false }
        let parts = syncID.split(separator: ".", omittingEmptySubsequences: false)
        if metric == .weight {
            guard parts.count == 2, parts[0] == "weight", parts[1].utf8.count == 10 else { return false }
            let day = String(parts[1])
            return Day.key(Day.date(day)) == day
        }
        return parts.count == 3 && parts[0] == "food" && parts[2] == metric.rawValue &&
               UUID(uuidString: String(parts[1])) != nil
    }
}

@MainActor final class HealthService: ObservableObject {
    @Published private(set) var isSyncing = false
    @Published private(set) var needsWriteAccess = false
    @Published private(set) var error: String?
    @Published private(set) var writeStatus: [HealthMetric: String] = [:]

    private let backend: any HealthBackend
    private var requestingPermissions = false
    private var needsSync = false
    private var needsWrites = false

    var available: Bool { backend.available }

    init(backend: (any HealthBackend)? = nil) {
        self.backend = backend ?? AppleHealthBackend()
    }

    func startAutomatically(_ diary: Diary) async {
        guard !diary.readFailed else { return }
        await synchronize(diary)
    }

    func connect(_ diary: Diary) async {
        await requestPermissions(diary)
    }

    func requestPermissions(_ diary: Diary, applying proposed: HealthSettings? = nil) async {
        guard available, !requestingPermissions else { return }
        let settings = proposed ?? diary.healthSettings
        let managingAccess = diary.healthSettings.enabled && settings == diary.healthSettings
        let toShare = writeMetrics(settings)
        let read = readMetrics(settings)
        guard !toShare.isEmpty || !read.isEmpty else {
            error = "Choose the data you want to sync."
            return
        }

        requestingPermissions = true
        error = nil
        do {
            try await backend.requestAuthorization(toShare: toShare, read: read)
        } catch {
            requestingPermissions = false
            self.error = "Could not request Apple Health permissions."
            return
        }
        requestingPermissions = false

        if proposed != nil || !settings.enabled {
            var current = proposed ?? diary.healthSettings
            current.enabled = true
            diary.setHealthSettings(current)
            guard diary.healthSettings == current else {
                error = "Could not save Apple Health settings."
                return
            }
        }
        // Manage access can reveal previously hidden records. Persist the
        // replay request without clearing the visible data, even across restarts.
        if managingAccess, !diary.invalidateHealthAnchors() {
            error = "Could not save Apple Health settings."
            return
        }
        await synchronize(diary)
    }

    // SwiftUI cancels this task when the diary's Health settings change.
    func observeChanges(_ diary: Diary) async {
        let settings = diary.healthSettings
        let metrics = readMetrics(settings)
        guard available, settings.enabled, !metrics.isEmpty, !Task.isCancelled else { return }
        var pending: Task<Void, Never>?
        defer { pending?.cancel() }
        for await _ in backend.changes(for: metrics) {
            guard !Task.isCancelled, settings == diary.healthSettings else { return }
            pending?.cancel()
            pending = Task {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard !Task.isCancelled, settings == diary.healthSettings else { return }
                // Don't cancel a running refresh when the next notification arrives.
                pending = nil
                await synchronize(diary, includeWrites: false)
            }
        }
    }

    func synchronize(_ diary: Diary) async {
        await synchronize(diary, includeWrites: true)
    }

    private func synchronize(_ diary: Diary, includeWrites: Bool) async {
        guard available, diary.healthSettings.enabled, !requestingPermissions else { return }
        needsWrites = needsWrites || includeWrites
        if isSyncing {
            needsSync = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            needsSync = false
            let send = needsWrites
            needsWrites = false
            await synchronizeOnce(diary, includeWrites: send)
        } while needsSync && diary.healthSettings.enabled && !requestingPermissions
    }

    private func synchronizeOnce(_ diary: Diary, includeWrites: Bool) async {
        let permissions = Dictionary(uniqueKeysWithValues: HealthMetric.allCases.map {
            ($0, backend.writePermission(for: $0))
        })
        writeStatus = permissions.mapValues(\.label)
        needsWriteAccess = writeMetrics(diary.healthSettings).contains { permissions[$0] == .denied }

        var writeFailed = false
        var writeBlocked = false
        var acknowledged = [HealthWrite]()
        func flush() async {
            if await !diary.persistHealthBatch(acknowledged) { writeFailed = true }
            acknowledged.removeAll(keepingCapacity: true)
        }
        // HealthKit also reports our own saves. Notifications only refresh the
        // snapshots, so an echo cannot retry a failed or unacknowledged write.
        let queued = includeWrites ? diary.healthPendingWrites : []
        var remoteEnergy: [HealthSample]?
        for write in queued {
            let settings = diary.healthSettings
            guard settings.enabled, !requestingPermissions, !Task.isCancelled else { break }
            if acknowledged.count >= Diary.healthBatchSize {
                await flush()
                guard diary.healthSettings == settings, !requestingPermissions, !Task.isCancelled else { break }
            }
            guard diary.isCurrentHealthWrite(write) else { continue }
            guard writeMetrics(settings).contains(write.metric) else { continue }
            guard permissions[write.metric] == .authorized else {
                writeBlocked = true
                continue
            }
            do {
                var outbound = write
                if let base = write.remoteBaseVersion {
                    guard settings.shareDayLabels else { continue }
                    if remoteEnergy == nil {
                        remoteEnergy = try await backend.readAinsiSamples(for: [.energy], through: .now)
                    }
                    guard diary.healthSettings == settings, diary.isCurrentHealthWrite(write) else { continue }
                    // Never restore a deleted meal or send stale quantities just to change its label.
                    let latest = remoteEnergy?.filter {
                        $0.sourceID == backend.ownSourceID && $0.syncID == write.id && $0.metric == .energy
                    }.max { ($0.syncVersion ?? 0) < ($1.syncVersion ?? 0) }
                    if let version = latest?.syncVersion, version < base {
                        // A lagging mirror cannot confirm or supersede this decision.
                        writeFailed = true
                        continue
                    }
                    guard let latest, let version = latest.syncVersion, version < Int.max / 2,
                          var meal = latest.meal, meal.day == write.meal?.day,
                          let decision = write.meal?.decision, decision.isNewer(than: meal.decision) else {
                        acknowledged.append(write)
                        continue
                    }
                    // A newer portion may have arrived while this phone was offline.
                    // Only overlay the decision, preserving every live meal field.
                    meal.decision = decision
                    outbound = HealthWrite(id: write.id, metric: .energy, value: latest.value, date: latest.date,
                                           version: max(version + 1, write.version), meal: meal)
                }
                if !settings.syncAinsi || write.metric != .energy { outbound.meal = nil }
                if !settings.shareDayLabels { outbound.meal?.decision = nil }
                try await backend.write(outbound)
                acknowledged.append(write)
            } catch {
                writeFailed = true
            }
        }

        await flush()
        let settings = diary.healthSettings
        guard settings.enabled, !requestingPermissions, !Task.isCancelled else { return }
        let now = Date.now
        let metrics = readMetrics(settings)
        var readFailed = false
        var cacheFailed = false
        if !metrics.isEmpty {
            let prior = diary.healthHistory
            do {
                let imported = try await externalHistory(diary, metrics: metrics, now: now, prior: prior)
                let current = diary.healthSettings
                guard current.enabled, !requestingPermissions, !Task.isCancelled else { return }
                guard readMetrics(current) == metrics, prior.anchors == diary.healthHistory.anchors else {
                    needsSync = true
                    return
                }
                let removeIndex = diary.healthHistory.indexID != nil && imported.history.indexID == nil
                cacheFailed = !diary.applyHealthSnapshot(imported.samples, at: now, history: imported.history)
                if !cacheFailed && removeIndex { try? FileManager.default.removeItem(at: diary.healthIndexURL) }
            } catch {
                if Task.isCancelled { return }
                readFailed = true
            }
            if diary.healthSettings.enabled && diary.healthSettings.syncAinsi && !requestingPermissions {
                guard readMetrics(diary.healthSettings) == metrics else {
                    needsSync = true
                    return
                }
                do {
                    let history = try await backend.readAinsiSamples(for: metrics, through: now)
                    let current = diary.healthSettings
                    guard current.enabled, !requestingPermissions else { return }
                    guard current.syncAinsi, readMetrics(current) == metrics else {
                        needsSync = true
                        return
                    }
                    let source = backend.ownSourceID
                    let own = history.filter {
                        $0.sourceID == source && metrics.contains($0.metric) && $0.date <= now &&
                        $0.date.timeIntervalSinceReferenceDate.isFinite && $0.hasAinsiIdentity
                    }
                    if !diary.applyAinsiSnapshot(own, at: now) { cacheFailed = true }
                } catch {
                    readFailed = true
                }
            }
        }

        guard diary.healthSettings.enabled, !requestingPermissions else { return }
        // A read-only refresh cannot certify a pending export or clear its error.
        if !includeWrites, !diary.healthPendingWrites.isEmpty, !readFailed, !cacheFailed { return }
        switch (readFailed, writeFailed, cacheFailed) {
        case (true, true, _):
            error = "Could not import Apple Health data or send some entries. Try syncing again."
        case (true, false, _):
            error = "Could not import Apple Health data. Try syncing again."
        case (_, _, true):
            error = "Could not save Apple Health data to your diary."
        case (false, true, false):
            error = "Some entries could not be sent to Apple Health. Try syncing again."
        case (false, false, false):
            error = nil
            if !writeBlocked, !metrics.isEmpty || !writeMetrics(diary.healthSettings).isEmpty,
               !diary.markHealthSync(at: now) {
                error = "Could not save the time of the last sync."
            }
        }
    }

    private func externalHistory(_ diary: Diary, metrics: Set<HealthMetric>, now: Date,
                                 prior: HealthHistory) async throws -> HealthImport {
        let previous = diary.healthSamples
        let url = diary.healthIndexURL
        let source = backend.ownSourceID
        var anchors = prior.cursors(for: metrics, now: now)
        while true {
            let changes = try await backend.readChanges(for: metrics, since: anchors)
            try Task.checkCancellation()
            do {
                return try await Task.detached(priority: .utility) {
                    let result = try HealthImport.merge(previous: previous, history: prior, changes: changes,
                                                        metrics: metrics, ownSource: source, now: now, indexURL: url)
                    try result.index?.save(to: url)
                    return result
                }.value
            } catch HealthImport.ImportError.missingIndex {
                // The diary and its disposable index may have been interrupted
                // between atomic replacements. Replay nutrition, retaining weight.
                guard anchors.keys.contains(where: { $0 != .weight }) else { throw HealthImport.ImportError.missingIndex }
                anchors = anchors.filter { $0.key == .weight }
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
    private static let mealKey = "local.ration.Ritm.meal.v1"
    private lazy var store = HKHealthStore()
    var available: Bool { HKHealthStore.isHealthDataAvailable() }
    var ownSourceID: String { HKSource.default().bundleIdentifier }

    func changes(for metrics: Set<HealthMetric>) -> AsyncStream<Void> {
        let descriptors = metrics.map { HKQueryDescriptor(sampleType: $0.quantityType, predicate: nil) }
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let query = HKObserverQuery(queryDescriptors: descriptors) { _, _, completion, error in
            defer { completion() }
            if error == nil { continuation.yield(()) }
        }
        continuation.onTermination = { [store] _ in store.stop(query) }
        store.execute(query)
        return stream
    }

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

    func readChanges(for metrics: Set<HealthMetric>, since anchors: [HealthMetric: Data]) async throws -> HealthChanges {
        try await Self.readChanges(for: metrics, since: anchors, in: store)
    }

    // Keep the query identical across launches. A moving date predicate can skip
    // edits to older days. Only publish new anchors after every page succeeds.
    private nonisolated static func readChanges(for metrics: Set<HealthMetric>, since anchors: [HealthMetric: Data],
                                                in store: HKHealthStore) async throws -> HealthChanges {
        var added = [HealthSample]()
        var deleted = Set<UUID>()
        var next = [HealthMetric: Data]()
        var reset = Set<HealthMetric>()
        for metric in HealthMetric.allCases where metrics.contains(metric) {
            let unit = metric.unit
            let type = metric.quantityType
            var anchor = anchors[metric].flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
            var firstPage = true
            while true {
                try Task.checkCancellation()
                let query = HKAnchoredObjectQueryDescriptor<HKQuantitySample>(
                    predicates: [.quantitySample(type: type)], anchor: anchor, limit: 1_000
                )
                let page: HKAnchoredObjectQueryDescriptor<HKQuantitySample>.Result
                do {
                    page = try await query.result(for: store)
                } catch let error as HKError where firstPage && anchor != nil && error.code == .errorInvalidArgument {
                    // HealthKit rejected a decoded anchor. Restart just this type once.
                    anchor = nil
                    continue
                }
                try Task.checkCancellation()
                if anchor == nil { reset.insert(metric) }
                firstPage = false
                anchor = page.newAnchor
                if page.addedSamples.isEmpty && page.deletedObjects.isEmpty {
                    next[metric] = try NSKeyedArchiver.archivedData(withRootObject: page.newAnchor, requiringSecureCoding: true)
                    break
                }
                for sample in page.addedSamples {
                    let source = sample.sourceRevision.source
                    added.append(HealthSample(id: sample.uuid, metric: metric, value: sample.quantity.doubleValue(for: unit),
                                              date: sample.startDate, sourceID: source.bundleIdentifier, sourceName: source.name))
                }
                deleted.formUnion(page.deletedObjects.map(\.uuid))
            }
        }
        // A later page can remove an object seen earlier in the same import.
        if !deleted.isEmpty { added.removeAll { deleted.contains($0.id) } }
        return HealthChanges(added: added, deleted: deleted, anchors: next, reset: reset)
    }

    func readAinsiSamples(for metrics: Set<HealthMetric>, through end: Date) async throws -> [HealthSample] {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier),
            HKQuery.predicateForSamples(withStart: nil, end: end, options: .strictStartDate)
        ])
        var imported: [HealthSample] = []
        for metric in HealthMetric.allCases where metrics.contains(metric) {
            let query = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: metric.quantityType, predicate: predicate)],
                sortDescriptors: []
            )
            let samples = try await query.result(for: store)
            imported.append(contentsOf: samples.map { sample in
                let source = sample.sourceRevision.source
                var item = HealthSample(id: sample.uuid, metric: metric, value: sample.quantity.doubleValue(for: metric.unit),
                                        date: sample.startDate, sourceID: source.bundleIdentifier, sourceName: source.name)
                guard source.bundleIdentifier == ownSourceID, let metadata = sample.metadata else { return item }
                item.syncID = metadata[HKMetadataKeySyncIdentifier] as? String
                item.syncVersion = metadata[HKMetadataKeySyncVersion] as? Int
                if metric == .energy, item.hasAinsiIdentity, let json = metadata[Self.mealKey] as? String,
                   json.utf8.count <= HealthMeal.metadataLimit {
                    item.meal = try? JSONDecoder().decode(HealthMeal.self, from: Data(json.utf8))
                }
                return item
            })
        }
        return imported
    }

    func write(_ write: HealthWrite) async throws {
        let metric = write.metric
        let type = metric.quantityType
        if let value = write.value {
            var metadata: [String: Any] = [
                HKMetadataKeySyncIdentifier: write.id,
                HKMetadataKeySyncVersion: NSNumber(value: write.version)
            ]
            if metric == .energy, let json = write.meal?.encodedMetadata() {
                metadata[Self.mealKey] = json
            }
            let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: metric.unit, doubleValue: value),
                                          start: write.date, end: write.date, metadata: metadata)
            try await store.save(sample)
        } else {
            let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForObjects(from: HKSource.default()),
                HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [write.id]),
                HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncVersion, operatorType: .lessThanOrEqualTo,
                                            value: NSNumber(value: write.deletionCeiling))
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
