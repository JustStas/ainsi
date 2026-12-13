import Foundation

/// One complete read of the enabled types. An absent anchor means "start at the
/// beginning", including after upgrading from a diary with a 90-day snapshot.
struct HealthChanges {
    let added: [HealthSample]
    let deleted: Set<UUID>
    let anchors: [HealthMetric: Data]
    let reset: Set<HealthMetric>
}

struct HealthHistory: Codable, Equatable {
    struct Source: Codable, Equatable {
        var name: String
        var days: [String: Total] = [:]
    }

    struct Total: Codable, Equatable {
        let id: UUID
        var amounts: [HealthMetric: Double] = [:]
    }

    var anchors: [HealthMetric: Data] = [:]
    var archive: [String: Source] = [:]
    var indexID: UUID?
    var timeZone = Day.calendar.timeZone.identifier
    var future: [HealthMetric: Date] = [:]

    func cursors(for metrics: Set<HealthMetric>, now: Date) -> [HealthMetric: Data] {
        anchors.filter { metric, _ in
            metrics.contains(metric) && (future[metric].map { $0 > now } ?? true) &&
            (metric == .weight || timeZone == Day.calendar.timeZone.identifier)
        }
    }
}

/// HealthKit reports deletions by UUID only. Keep a rebuildable reverse index
/// outside the diary so editing a meal never re-encodes years of contributions.
/// No HealthKit sample metadata or timestamps are needed to undo a contribution.
struct HealthArchiveIndex: Codable {
    struct Contribution: Codable {
        let source: String
        let day: String
        let metric: HealthMetric
        let amount: Double
    }

    var id = UUID()
    var members: [UUID: Contribution] = [:]

    static func load(from url: URL, matching id: UUID) throws -> Self {
        let index = try PropertyListDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard index.id == id else { throw CocoaError(.fileReadCorruptFile) }
        return index
    }

    func save(to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Diary.excludeFromBackup(folder)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(self).write(to: url, options: [.atomic, .completeFileProtection])
        try Diary.excludeFromBackup(url)
    }
}

struct HealthImport {
    let samples: [HealthSample]
    let history: HealthHistory
    let index: HealthArchiveIndex?

    enum ImportError: Error { case missingIndex }

    // Merge on a worker. A failed or cancelled batch never advances a cursor.
    static func merge(previous: [HealthSample], history prior: HealthHistory, changes: HealthChanges,
                      metrics: Set<HealthMetric>, ownSource: String, now: Date, indexURL: URL) throws -> HealthImport {
        let calendar = Day.calendar
        let start = calendar.date(byAdding: .day, value: -89, to: calendar.startOfDay(for: now))!
        let reset = changes.reset.union(Set(HealthMetric.allCases).subtracting(metrics))
        var history = prior
        history.anchors = changes.anchors.filter { metrics.contains($0.key) }
        history.future = prior.future.filter { !reset.contains($0.key) }
        history.timeZone = calendar.timeZone.identifier
        var recent = previous.filter {
            !reset.contains($0.metric) && !changes.deleted.contains($0.id) && $0.date <= now
        }
        for item in changes.added where metrics.contains(item.metric) && item.sourceID != ownSource {
            guard !changes.deleted.contains(item.id), item.metric.accepts(item.value),
                  item.date.timeIntervalSinceReferenceDate.isFinite else { continue }
            if item.date > now {
                history.future[item.metric] = min(history.future[item.metric] ?? item.date, item.date)
                continue
            }
            recent.append(item)
        }
        let normalized = HealthSample.normalized(recent)
        let aged = normalized.filter { $0.metric != .weight && $0.date < start }
        let samples = normalized.filter { $0.metric == .weight || $0.date >= start }
        let clearArchive = reset.isSuperset(of: HealthMetric.nutrition)
        if clearArchive {
            history.archive = [:]
            history.indexID = nil
        }
        let resetNutrition = !reset.isDisjoint(with: HealthMetric.nutrition)
        if aged.isEmpty && (history.indexID == nil || (!resetNutrition && changes.deleted.isEmpty)) {
            return HealthImport(samples: samples, history: history, index: nil)
        }
        try Task.checkCancellation()
        var index = HealthArchiveIndex()
        if let id = history.indexID {
            do { index = try HealthArchiveIndex.load(from: indexURL, matching: id) }
            catch { throw ImportError.missingIndex }
        }
        let oldCount = index.members.count
        if resetNutrition {
            index.members = index.members.filter { !reset.contains($0.value.metric) }
        }
        for id in changes.deleted { index.members[id] = nil }
        if aged.isEmpty && oldCount == index.members.count {
            return HealthImport(samples: samples, history: history, index: nil)
        }
        var names = history.archive.mapValues(\.name)
        for item in aged {
            names[item.sourceID] = item.sourceName
            index.members[item.id] = .init(source: item.sourceID, day: Day.key(item.date),
                                           metric: item.metric, amount: item.value)
        }
        // Re-sum instead of subtracting rounded totals. Removing the last sample
        // for one nutrient must make it unknown, not zero.
        var archive = [String: HealthHistory.Source]()
        for (id, part) in index.members {
            let source = part.source
            let key = part.day
            archive[source, default: .init(name: names[source] ?? source)]
                .days[key, default: .init(id: history.archive[source]?.days[key]?.id ?? id)]
                .amounts[part.metric, default: 0] += part.amount
        }
        index.id = UUID()
        history.archive = archive
        history.indexID = index.members.isEmpty ? nil : index.id
        return HealthImport(samples: samples, history: history, index: index.members.isEmpty ? nil : index)
    }
}
