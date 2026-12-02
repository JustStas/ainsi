import Foundation

enum HealthMetric: String, Codable, CaseIterable {
    case weight, energy, protein, fat, carbs, fiber

    static let nutrition = allCases.filter { $0 != .weight }

    func accepts(_ value: Double) -> Bool {
        value.isFinite && (self == .weight ? value > 0 : value >= 0)
    }

    func value(in food: Food) -> Double? {
        switch self {
        case .weight: return nil
        case .energy: return food.kcal
        case .protein: return food.protein
        case .fat: return food.fat
        case .carbs: return food.carbs
        case .fiber: return food.fiber
        }
    }
}

struct HealthSample: Codable, Equatable, Identifiable {
    let id: UUID
    let metric: HealthMetric
    let value: Double
    let date: Date
    let sourceID: String
    let sourceName: String

    var source: HealthSource { HealthSource(id: sourceID, name: sourceName) }

    static func normalized(_ samples: [Self]) -> [Self] {
        var seen = Set<UUID>()
        return samples.filter {
            $0.metric.accepts($0.value) && $0.date.timeIntervalSinceReferenceDate.isFinite
        }.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.id.uuidString < $1.id.uuidString
        }.filter {
            seen.insert($0.id).inserted
        }
    }
}

struct HealthSource: Identifiable, Equatable {
    let id: String
    let name: String
}

struct HealthSettings: Codable, Equatable {
    var enabled = false
    var readWeight = true
    var readNutrition = true
    var writeWeight = true
    var writeNutrition = true
    var nutritionSourceID: String?
}

struct HealthWrite: Codable, Equatable, Identifiable {
    let id: String
    let metric: HealthMetric
    let value: Double?
    let date: Date
    let version: Int
}

struct HealthNutrition: Equatable {
    let id: UUID
    let source: HealthSource
    let totals: [HealthMetric: Double]

    var food: Food {
        Food(id: id, name: "Nutrition from Apple Health", kcal: totals[.energy],
             protein: totals[.protein], fat: totals[.fat], carbs: totals[.carbs],
             fiber: totals[.fiber], sourceType: "apple_health", note: source.name,
             restaurant: source.name)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.source == rhs.source && lhs.totals == rhs.totals
    }
}

struct HealthState: Codable, Equatable {
    var settings = HealthSettings()
    var samples = [HealthSample]()
    var snapshotDate: Date?
    var lastSync: Date?
    private(set) var pending = [String: HealthWrite]()
    private var desired = [String: HealthWrite]()
    private var latestVersion = 0

    var sources: [HealthSource] {
        var sources = [String: HealthSource]()
        for sample in samples where sample.metric != .weight && sources[sample.sourceID] == nil {
            sources[sample.sourceID] = sample.source
        }
        return sources.values.sorted {
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.id < $1.id
        }
    }

    var nutritionByDay: [String: HealthNutrition] {
        guard settings.enabled, settings.readNutrition else { return [:] }
        let sourceID: String
        if let selected = settings.nutritionSourceID {
            sourceID = selected
        } else {
            let available = sources
            guard available.count == 1, let only = available.first else { return [:] }
            sourceID = only.id
        }
        let selected = samples.filter { $0.metric != .weight && $0.sourceID == sourceID }
        return Dictionary(grouping: selected, by: { Day.key($0.date) }).compactMapValues { day in
            guard let first = day.first else { return nil }
            var totals = [HealthMetric: Double]()
            for sample in day {
                totals[sample.metric, default: 0] += sample.value
            }
            return HealthNutrition(id: first.id, source: first.source, totals: totals.filter { $0.value.isFinite })
        }
    }

    var weightsByDay: [String: HealthSample] {
        guard settings.enabled, settings.readWeight else { return [:] }
        var days = [String: HealthSample]()
        // Normalized Health samples are stored in newest-first order.
        for sample in samples where sample.metric == .weight {
            let day = Day.key(sample.date)
            if days[day] == nil { days[day] = sample }
        }
        return days
    }

    mutating func recordFood(_ food: Food, day: String, deleted: Bool = false) {
        let date = Day.date(day)
        for metric in HealthMetric.nutrition {
            let id = "food.\(food.id.uuidString).\(metric.rawValue)"
            var value: Double?
            if !deleted, let amount = metric.value(in: food), metric.accepts(amount),
               food.multiplier.isFinite, food.multiplier > 0 {
                let portionValue = amount * food.multiplier
                if metric.accepts(portionValue) { value = portionValue }
            }
            record(id: id, metric: metric, value: value, date: date)
        }
    }

    mutating func recordWeight(_ value: Double?, day: String) {
        let validValue = value.flatMap { HealthMetric.weight.accepts($0) ? $0 : nil }
        record(id: "weight.\(day)", metric: .weight, value: validValue, date: Day.date(day))
    }

    mutating func acknowledge(_ write: HealthWrite) {
        if pending[write.id]?.version == write.version {
            pending.removeValue(forKey: write.id)
        }
    }

    private mutating func record(id: String, metric: HealthMetric, value: Double?, date: Date) {
        let previous = desired[id]
        if let value {
            let writesEnabled = settings.enabled && (metric == .weight ? settings.writeWeight : settings.writeNutrition)
            // Keep already queued or exported records current while writes are paused.
            guard previous != nil || pending[id] != nil || writesEnabled else { return }
            guard previous?.value != value || previous?.date != date else { return }
        } else if previous == nil {
            return
        }

        latestVersion += 1
        let write = HealthWrite(id: id, metric: metric, value: value,
                                date: value == nil ? previous?.date ?? date : date, version: latestVersion)
        desired[id] = value == nil ? nil : write
        pending[id] = write
    }
}
