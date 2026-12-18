import Foundation
import CloudKit
import CryptoKit
import Combine

// A version survives deletion. This prevents an offline device from bringing
// a removed meal back when it next merges its copy of the diary.
struct CloudVersion: Codable, Equatable, Comparable {
    var time: Date
    var nonce: String
    // Food rows need a stable position even as the conflict-resolution clock advances.
    var loggedAt: Date?
    static let legacy = Self(time: .distantPast, nonce: "")
    static func < (a: Self, b: Self) -> Bool { (a.time, a.nonce) < (b.time, b.nonce) }
    static func next(_ previous: Self?) -> Self {
        Self(time: max(Date(), (previous?.time ?? .distantPast).addingTimeInterval(0.00001)), nonce: UUID().uuidString)
    }
}

struct CloudIndex: Codable, Equatable {
    var owner: String?
    // Local only. A first-run plan may have been saved while iCloud was offline.
    var checkInitialPlan: Bool?
    var versions = [String: CloudVersion]()
    var fileHashes = [String: Data]()

    func owns(_ sample: HealthSample) -> Bool {
        guard let id = sample.syncID else { return false }
        if id.hasPrefix("weight.") { return versions[id] != nil }
        guard id.hasPrefix("food."), let uuid = id.split(separator: ".").dropFirst().first else { return false }
        return versions["food." + uuid] != nil
    }
}

private enum CloudValue: Codable, Equatable {
    case food(String, Food)
    case water(String, WaterEntry)
    case weight(Double)
    case favourite(Food)
    case day(DayLogStatus?, HealthDayDecision?)
    case plan(CoachSettings, WeeklyPlan?)
    case file(Data)
}

private struct CloudArchive: Codable, Equatable {
    var schema = 1
    var versions = [String: CloudVersion]()
    var values = [String: CloudValue]()
    var order = [String]()

    // Only native diary values are portable. Health queries, pending writes,
    // authorizations, device paths and login credentials stay on their device.
    init(_ state: Diary.State) {
        for (day, foods) in state.meals {
            for food in foods {
                let key = "food." + food.id.uuidString
                values[key] = .food(day, food)
                order.append(key)
            }
        }
        for (day, entries) in state.water ?? [:] {
            for entry in entries {
                let key = "water." + entry.id.uuidString
                values[key] = .water(day, entry)
                order.append(key)
            }
        }
        for food in state.favourites ?? [] {
            let key = "star." + food.id.uuidString
            values[key] = .favourite(food)
            order.append(key)
        }
        for (day, weight) in state.weights { values["weight." + day] = .weight(weight) }
        for day in Set((state.dayExceptions ?? [:]).keys).union((state.dayDecisions ?? [:]).keys) {
            values["day." + day] = .day(state.dayExceptions?[day], state.dayDecisions?[day])
        }
        if state.settings != CoachSettings() || state.weeklyPlan != nil {
            values["plan"] = .plan(state.settings, state.weeklyPlan)
        }
        versions = state.cloud?.versions ?? [:]
        for key in values.keys where versions[key] == nil { versions[key] = .legacy }
    }

    mutating func merge(_ remote: Self) throws {
        guard remote.schema == 1, remote.values.keys.allSatisfy({ remote.versions[$0] != nil }),
              Set(remote.order).count == remote.order.count else { throw CloudTransportError.invalidSnapshot }
        for (key, stamp) in remote.versions {
            if let own = versions[key], own > stamp { continue }
            if case let .day(_, local?) = values[key], case let .day(_, incoming?) = remote.values[key],
               local.isNewer(than: incoming) { continue }
            versions[key] = stamp
            // Rewrite build 49 assets even on a clean installation. A photo-only
            // draft leaves a versioned deletion, so it cannot come back on retry.
            if key.hasPrefix("draft."), case .file(let bytes) = remote.values[key] {
                values[key] = try CaptureDraftStore.removingCloudPhotos(bytes).map(CloudValue.file)
            } else {
                values[key] = remote.values[key]
            }
        }
        let known = Set(order)
        order += remote.order.filter { !known.contains($0) }
        order.removeAll { values[$0] == nil }
    }

    func apply(to state: inout Diary.State) throws {
        var meals = [String: [Food]](), favourites = [Food]()
        var water = [String: [WaterEntry]]()
        var weights = [String: Double](), labels = [String: DayLogStatus](), decisions = [String: HealthDayDecision]()
        let ordered = Set(order)
        guard ordered.count == order.count else { throw CloudTransportError.invalidSnapshot }
        var settings = CoachSettings(), plan: WeeklyPlan?
        for key in order + values.keys.filter({ !ordered.contains($0) }) {
            let day = String(key.drop(while: { $0 != "." }).dropFirst())
            switch values[key] {
            case .food(let date, let food) where key == "food." + food.id.uuidString && Day.key(Day.date(date)) == date:
                meals[date, default: []].append(food)
            case .water(let date, let entry) where key == "water." + entry.id.uuidString &&
                    WeeklyPlan.isValidDay(date) && WaterEntry.validVolume.contains(entry.ml):
                water[date, default: []].append(entry)
            case .weight(let kg) where key == "weight." + day && Day.key(Day.date(day)) == day && kg.isFinite:
                weights[day] = kg
            case .day(let status, let decision) where key == "day." + day && Day.key(Day.date(day)) == day:
                if let decision, !decision.isValid || decision.status != status { throw CloudTransportError.invalidSnapshot }
                labels[day] = status
                decisions[day] = decision
            case .favourite(let food) where key == "star." + food.id.uuidString: favourites.append(food)
            case .plan(let value, let weekly) where key == "plan": settings = value; plan = weekly
            case .file where key.hasPrefix("draft.") || key.hasPrefix("barcode.") || key == "region": break
            default: throw CloudTransportError.invalidSnapshot
            }
        }
        if var health = state.health {
            for (date, old) in state.meals {
                for food in old where health.hasExported("food." + food.id.uuidString + ".energy") {
                    if meals[date]?.contains(food) == true { continue }
                    if case let .food(newDay, updated) = values["food." + food.id.uuidString] {
                        health.recordFood(updated, day: newDay, decision: decisions[newDay])
                    } else { health.recordFood(food, day: date, deleted: true) }
                }
            }
            for (day, kg) in state.weights where weights[day] != kg && health.hasExported("weight." + day) {
                health.recordWeight(weights[day], day: day)
            }
            let index = CloudIndex(versions: versions)
            health.deviceSamples?.removeAll { index.owns($0) }
            state.health = health
        }
        state.meals = meals
        state.water = water.isEmpty ? nil : water
        state.favourites = favourites.isEmpty ? nil : favourites
        state.weights = weights
        state.dayExceptions = labels.isEmpty ? nil : labels
        state.dayDecisions = decisions.isEmpty ? nil : decisions
        state.settings = settings
        state.weeklyPlan = plan
    }
}

extension Diary.State {
    mutating func versionChanges(from prior: Self, initializingPlan: Bool) -> Bool {
        guard meals != prior.meals || water != prior.water || favourites != prior.favourites || weights != prior.weights ||
                settings != prior.settings || weeklyPlan != prior.weeklyPlan ||
                dayDecisions != prior.dayDecisions || dayExceptions != prior.dayExceptions else { return false }
        let old = CloudArchive(prior).values, new = CloudArchive(self).values
        var index = cloud ?? CloudIndex()
        // All items from one save share a timestamp, preserving their order in the meal.
        let loggedAt = Date()
        for key in Set(old.keys).union(new.keys) where old[key] != new[key] {
            // Preparing the default plan on launch is not a user edit.
            // A new install must defer to a plan already in iCloud.
            if initializingPlan && key == "plan" {
                index.versions[key] = index.versions[key] ?? .legacy
            } else {
                let previous = index.versions[key]
                var stamp = CloudVersion.next(previous)
                if key.hasPrefix("food.") {
                    // Keep the time on the deletion marker too, so Undo restores the position.
                    stamp.loggedAt = previous?.loggedAt ?? previous?.time ?? (old[key] == nil ? loggedAt : .distantPast)
                }
                index.versions[key] = stamp
            }
        }
        cloud = index
        return true
    }
}

private struct CloudFiles {
    var files = [String: Data]()
    var hashes = [String: Data]()

    init(drafts: CaptureDraftStore, products: BarcodeStore, region: String?) throws {
        for (key, data) in try drafts.cloudEntries() { files["draft." + key] = data }
        for (key, data) in try products.cloudEntries() { files["barcode." + key] = data }
        if let region { files["region"] = Data(region.utf8) }
        hashes = files.mapValues { Data(SHA256.hash(data: $0)) }
    }

    func add(to local: inout CloudArchive, index: CloudIndex) {
        for (key, bytes) in files { local.values[key] = .file(bytes) }
        for key in Set(hashes.keys).union(index.fileHashes.keys) where hashes[key] != index.fileHashes[key] {
            if key == "region" && index.owner == nil {
                local.versions[key] = .legacy
            } else {
                local.versions[key] = .next(local.versions[key])
            }
        }
    }

    @MainActor func apply(_ merged: CloudArchive, diary: Diary) throws -> [String: Data] {
        var drafts = [String: Data](), products = [String: Data]()
        var result = [String: Data]()
        for (key, value) in merged.values {
            guard case .file(let data) = value else { continue }
            result[key] = files[key] == data ? hashes[key] : Data(SHA256.hash(data: data))
            if key.hasPrefix("draft.") { drafts[String(key.dropFirst(6))] = data }
            if key.hasPrefix("barcode.") { products[String(key.dropFirst(8))] = data }
        }
        let changed = Set(result.keys).union(hashes.keys).filter { result[$0] != hashes[$0] }
        if changed.contains(where: { $0.hasPrefix("draft.") }) { try diary.captureDraftStore.applyCloudEntries(drafts) }
        if changed.contains(where: { $0.hasPrefix("barcode.") }) { try diary.barcodeStore.applyCloudEntries(products) }
        if changed.contains("region"), case .file(let data) = merged.values["region"],
           let region = String(data: data, encoding: .utf8) { UserDefaults.standard.set(region, forKey: "foodRegion") }
        return result
    }
}

@MainActor final class CloudSync: ObservableObject {
    enum Status: Equatable {
        case checking, synced, empty, signedOut, accountChanged, retrying
    }

    struct PlanConflict: Equatable {
        fileprivate let account: String
        fileprivate let localVersion: CloudVersion
        fileprivate let cloudVersion: CloudVersion
        let message: String

        fileprivate init?(account: String, local: CloudArchive, remote: CloudArchive) {
            guard let here = local.versions["plan"], let there = remote.versions["plan"],
                  here != there, local.values["plan"] != remote.values["plan"],
                  case .plan(let saved, let past) = remote.values["plan"],
                  case .plan(let settings, let current) = local.values["plan"] else { return nil }
            self.account = account
            localVersion = here
            cloudVersion = there
            func describe(_ settings: CoachSettings, _ plan: WeeklyPlan?) -> String {
                let energy = plan?.targets(on: Day.key(.now))?.calories.map { "\($0) kcal/day" } ?? "no calorie target"
                let weight = (settings.maintenanceWeight ?? settings.goalWeight).map { ", \(PortionUnit.format($0)) kg" } ?? ""
                return energy + weight
            }
            message = "This iPhone has \(describe(settings, current)). iCloud has \(describe(saved, past)). The plan you choose, including its review history, will sync across devices. Food and weigh-ins will still merge."
        }
    }

    private struct AwaitingPlanChoice: Error {}
    @Published private(set) var planConflict: PlanConflict?
    private var resolution: (conflict: PlanConflict, useCloud: Bool)?

    func resolve(_ conflict: PlanConflict, useCloud: Bool, diary: Diary) {
        guard conflict == planConflict else { return }
        resolution = (conflict, useCloud)
        planConflict = nil
        schedule(diary)
    }

    @Published private(set) var status: Status = .checking
    @Published private(set) var isSyncing = false
    @Published private(set) var retryAfter = Date.distantPast

    private let transport: CloudTransport
    private var requested = false
    private var fileRevision = 0
    private var debounce: Task<Void, Never>?
    private weak var lastDiary: Diary?
    private var lastTag: String?
    private var lastRevision: (Int, Int)?
    init(transport: CloudTransport) { self.transport = transport }

    // Local only. A successful unchanged check must not rewrite the entire diary
    // or notify its other consumers on every foreground poll.
    private struct Receipt: Codable {
        let ownerHash: Data
        let date: Date
    }
    private var latest: (url: URL, receipt: Receipt)?

    func lastSuccessfulSync(for diary: Diary) -> Date? {
        guard !diary.readFailed, status != .accountChanged, let owner = diary.cloudState.cloud?.owner else { return nil }
        let url = diary.cloudSyncURL
        if latest?.url != url {
            guard let data = try? Data(contentsOf: url),
                  let receipt = try? JSONDecoder().decode(Receipt.self, from: data) else { return nil }
            latest = (url, receipt)
        }
        guard latest?.receipt.ownerHash == Data(SHA256.hash(data: Data(owner.utf8))) else { return nil }
        return latest?.receipt.date
    }

    private func recordSuccess(for diary: Diary, account: String) {
        let receipt = Receipt(ownerHash: Data(SHA256.hash(data: Data(account.utf8))), date: Date())
        let url = diary.cloudSyncURL
        latest = (url, receipt)
        // The exchange already succeeded. A local timestamp failure should never replay a save.
        if let data = try? JSONEncoder().encode(receipt) {
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
            try? Diary.excludeFromBackup(url)
        }
    }

    func schedule(_ diary: Diary, files: Bool = false) {
        if files { fileRevision &+= 1 }
        debounce?.cancel()
        debounce = Task {
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            debounce = nil
            await refresh(diary)
        }
    }

    func syncNow(_ diary: Diary) async {
        // A second tap has no new input. Automatic requests may carry local edits.
        guard !isSyncing else { return }
        await refresh(diary)
    }

    func refresh(_ diary: Diary) async {
        #if DEBUG
        if transport is AppleCloudTransport && (UserDefaults.standard.string(forKey: "testDiary") != nil ||
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil) { return }
        #endif
        guard planConflict == nil, !diary.readFailed, Date() >= retryAfter, !Task.isCancelled else { return }
        if isSyncing { requested = true; return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            repeat {
                requested = false
                debounce?.cancel()
                debounce = nil
                status = try await exchange(diary)
            } while requested && !Task.isCancelled
        } catch is AwaitingPlanChoice {
            status = .checking
        } catch is CancellationError { return }
        catch CloudTransportError.accountChanged {
            status = .accountChanged
        } catch {
            let cloudError = error as? CKError
            if let seconds = cloudError?.retryAfterSeconds, seconds.isFinite, seconds > 0 {
                let deadline = Date().addingTimeInterval(seconds)
                retryAfter = deadline
                Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                    if self?.retryAfter == deadline { self?.retryAfter = .distantPast }
                }
            }
            status = cloudError?.code == .notAuthenticated ? .signedOut : .retrying
        }
    }

    @discardableResult
    func exchange(_ diary: Diary) async throws -> Status {
        guard !diary.readFailed else { throw CocoaError(.fileReadUnknown) }
        let account = try await transport.account()
        if let owner = diary.cloudState.cloud?.owner, owner != account { throw CloudTransportError.accountChanged }
        guard try await merge(diary, account: account) else { return .empty }
        try Task.checkCancellation()
        recordSuccess(for: diary, account: account)
        return .synced
    }

    private func merge(_ diary: Diary, account: String) async throws -> Bool {
        for attempt in 0..<3 {
            if attempt > 0 {
                try Task.checkCancellation()
                guard try await transport.account() == account else { throw CloudTransportError.accountChanged }
            }
            let snapshot = try await transport.fetch()
            let tag = snapshot.record?.recordChangeTag
            if lastDiary === diary, let tag, tag == lastTag,
               let lastRevision, lastRevision == (diary.cloudRevision, fileRevision) { return true }
            let drafts = diary.captureDraftStore, products = diary.barcodeStore
            let region = UserDefaults.standard.string(forKey: "foodRegion")
            let revision = fileRevision
            let (remote, files) = try await Task.detached(priority: .utility) {
                let remote = try snapshot.data.map { try PropertyListDecoder().decode(CloudArchive.self, from: $0) }
                return (remote, try CloudFiles(drafts: drafts, products: products, region: region))
            }.value
            try Task.checkCancellation()
            guard revision == fileRevision else { continue }
            var state = diary.cloudState
            var index = state.cloud ?? CloudIndex()
            var archive = CloudArchive(state)
            files.add(to: &archive, index: index)
            if index.checkInitialPlan == true, let remote,
               let conflict = PlanConflict(account: account, local: archive, remote: remote) {
                // Re-fetch before applying the decision. A changed plan or account
                // invalidates the choice so a stale prompt can never win a merge.
                guard let resolution, resolution.conflict == conflict else {
                    planConflict = conflict
                    throw AwaitingPlanChoice()
                }
                if resolution.useCloud {
                    archive.versions["plan"] = nil
                } else if conflict.localVersion < conflict.cloudVersion {
                    archive.versions["plan"] = .next(conflict.cloudVersion)
                }
            }
            planConflict = nil
            if let remote { try archive.merge(remote) }
            // Keep the marker across offline saves, cancellation and optimistic
            // write conflicts. Only a matching fetch or completed save settles it.
            if index.checkInitialPlan == true, let remote,
               remote.values["plan"] == archive.values["plan"] {
                index.checkInitialPlan = nil
                resolution = nil
            }
            guard !archive.versions.isEmpty else { return false }
            try archive.apply(to: &state)
            index.owner = account
            index.versions = archive.versions
            index.fileHashes = try files.apply(archive, diary: diary)
            state.cloud = index
            try diary.commitCloud(state)
            if let remote, remote.versions == archive.versions && remote.values == archive.values {
                lastDiary = diary
                lastTag = tag
                lastRevision = (diary.cloudRevision, revision)
                return true
            }
            let diaryRevision = diary.cloudRevision
            let merged = archive
            let data = try await Task.detached(priority: .utility) {
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                return try encoder.encode(merged)
            }.value
            do {
                try Task.checkCancellation()
                guard diaryRevision == diary.cloudRevision, revision == fileRevision else { continue }
                try await transport.save(data, replacing: snapshot)
                if index.checkInitialPlan == true {
                    var latest = diary.cloudState
                    if latest.cloud?.versions["plan"] == merged.versions["plan"] {
                        latest.cloud?.checkInitialPlan = nil
                        try diary.commitCloud(latest)
                        resolution = nil
                    }
                }
                // An edit can arrive before the debounce has fired. Catch it in
                // the next pass without spending the CloudKit conflict budget.
                if diaryRevision != diary.cloudRevision || revision != fileRevision { requested = true }
                return true
            } catch let error as CKError where error.code == .serverRecordChanged &&
                    (error.retryAfterSeconds ?? 0) <= 0 && attempt < 2 {
                continue
            }
        }
        throw CKError(.serverRecordChanged)
    }
}
