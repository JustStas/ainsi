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
    var syncID: String?
    var syncVersion: Int?
    var meal: HealthMeal?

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

    func resolvedNutritionSource(in sources: [HealthSource]) -> String? {
        // Keep the user's preference for when multiple apps are available again.
        if sources.count == 1 { return sources.first?.id }
        return sources.first { $0.id == nutritionSourceID }?.id
    }

    // Keep the original Codable key for existing Health sync consent.
    private var ritmDevices: Bool?
    // Older consent explicitly kept day labels on-device.
    private var labelsOptIn: Bool?
    var shareDayLabels: Bool {
        get { syncAinsi && labelsOptIn == true }
        set { labelsOptIn = newValue && syncAinsi ? true : nil }
    }
    var syncAinsi: Bool {
        get { ritmDevices == true }
        set {
            if !newValue || !syncAinsi { labelsOptIn = newValue ? true : nil }
            ritmDevices = newValue ? true : nil
        }
    }

    init(enabled: Bool = false) { self.enabled = enabled }
}

// A nil status is a versioned clear, not an absence of information. Equal
// millisecond revisions from two phones converge using the event identifier.
struct HealthDayDecision: Codable, Equatable {
    let status: DayLogStatus?
    let revision: Int
    let id: UUID

    init(status: DayLogStatus?, after prior: Self?) {
        self.status = status
        revision = max(Int(Date.now.timeIntervalSince1970 * 1000), (prior?.revision ?? 0) + 1)
        id = UUID()
    }

    var isValid: Bool {
        revision > 0 && revision < Int.max / 2 &&
            (status == nil || status == .incomplete || status == .notLogged || status == .fasting)
    }

    func isNewer(than prior: Self?) -> Bool {
        guard let prior else { return true }
        if revision != prior.revision { return revision > prior.revision }
        return id.uuidString > prior.id.uuidString
    }
}

struct HealthWrite: Codable, Equatable, Identifiable {
    let id: String
    let metric: HealthMetric
    let value: Double?
    let date: Date
    let version: Int
    var meal: HealthMeal?
    // Only used for a status edit on a meal authored by another Ainsi phone.
    var remoteBaseVersion: Int?
    // Weight IDs are shared by date. An offline deletion must stop at the
    // version this device actually authored, even if its clock is ahead.
    var deletedWeightVersion: Int?
    var deletionCeiling: Int { deletedWeightVersion ?? (version > 0 ? version - 1 : 0) }
}

// A description of the actual energy sample. No photos, notes, links, location,
// Health imports or account details. All amounts refer to the portion eaten.
struct HealthMeal: Codable, Equatable {
    let name, portion, day: String
    let sugars, sodium, saturatedFat: Double?
    let quality, publishedQuality: [String: Double]?
    var plantFoods, estimatedFields: [String]?
    var rejectedQuality: [String]?
    var decision: HealthDayDecision?
    // Per-field versions allow unchanged fields to survive edits and prevent
    // partial Health delivery from mixing macros belonging to different portions.
    var fieldVersions: [String: Int]?

    static let metadataLimit = 4096

    func encodedMetadata() -> String? {
        func encode(_ meal: Self) -> String? {
            guard let data = try? JSONEncoder().encode(meal), data.count <= Self.metadataLimit else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
        if let complete = encode(self) { return complete }
        var compact = self
        compact.plantFoods = nil
        if let reduced = encode(compact) { return reduced }
        // Never drop the revision map just because optional details are too large.
        let shortName = String(name.unicodeScalars.prefix(96))
        var minimal = Self(Food(name: shortName, portion: String(portion.unicodeScalars.prefix(64))), day: day)
        minimal.decision = decision
        let keys = Set(HealthMetric.nutrition.map(\.rawValue))
        minimal.fieldVersions = fieldVersions?.filter { keys.contains($0.key) }
        return encode(minimal)
    }

    init(_ food: Food, day: String) {
        name = String(food.name.prefix(150))
        portion = String(food.portionDisplay.prefix(80))
        self.day = day
        let amount = food.multiplier
        sugars = food.sugars.map { $0 * amount }
        sodium = food.sodium.map { $0 * amount }
        saturatedFat = food.saturatedFat.map { $0 * amount }
        quality = food.quality?.mapValues { $0 * amount }
        publishedQuality = food.publishedQuality?.mapValues { $0 * amount }
        plantFoods = food.plantFoods.map { Array($0.prefix(20)) }
        estimatedFields = food.estimatedFields
        rejectedQuality = food.rejectedQuality
    }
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
    var history: HealthHistory?
    var lastSync: Date?
    private(set) var pending = [String: HealthWrite]()
    private var desired = [String: HealthWrite]()
    func hasExported(_ id: String) -> Bool { desired[id] != nil || pending[id] != nil }
    private var latestVersion = 0
    var deviceSamples: [HealthSample]?
    var deviceSnapshotDate: Date?

    private var offlineSnapshot: Bool?
    var displaysData: Bool { settings.enabled || offlineSnapshot == true }

    mutating func reconnect() { offlineSnapshot = nil }

    var deviceMeals: [String: [Food]] {
        guard displaysData, settings.syncAinsi, settings.readNutrition else { return [:] }
        var byID = [UUID: [HealthMetric: HealthSample]]()
        for sample in deviceSamples ?? [] where sample.metric != .weight {
            guard let key = sample.syncID else { continue }
            let parts = key.split(separator: ".")
            guard parts.count == 3, parts[0] == "food", let id = UUID(uuidString: String(parts[1])),
                  parts[2] == sample.metric.rawValue else { continue }
            if (sample.syncVersion ?? 0) > (byID[id]?[sample.metric]?.syncVersion ?? 0) {
                byID[id, default: [:]][sample.metric] = sample
            }
        }
        var meals = [String: [Food]]()
        for id in byID.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let group = byID[id], let energy = group[.energy] else { continue }
            let meal = energy.meal
            let day = meal?.day ?? Day.key(energy.date)
            func amount(_ metric: HealthMetric) -> Double? {
                guard let sample = group[metric], sample.date == energy.date else { return nil }
                if let fields = meal?.fieldVersions {
                    guard let expected = fields[metric.rawValue], sample.syncVersion == expected else { return nil }
                }
                return sample.value
            }
            let food = Food(id: id, name: meal?.name ?? "Food from Ainsi", portion: meal?.portion ?? "",
                            kcal: energy.value, protein: amount(.protein), fat: amount(.fat), carbs: amount(.carbs),
                            fiber: amount(.fiber), sugars: meal?.sugars, saturatedFat: meal?.saturatedFat, sodium: meal?.sodium,
                            sourceType: "apple_health", estimatedFields: meal?.estimatedFields, note: "Ainsi · Apple Health",
                            quality: meal?.quality, rejectedQuality: meal?.rejectedQuality, publishedQuality: meal?.publishedQuality, plantFoods: meal?.plantFoods,
                            fromRitmDevice: true)
            meals[day, default: []].append(food)
        }
        return meals
    }

    mutating func replaceDeviceSamples(_ incoming: [HealthSample], at date: Date) {
        guard settings.syncAinsi, settings.enabled, deviceSnapshotDate.map({ $0 <= date }) ?? true else { return }
        let normalized = HealthSample.normalized(incoming)
        // Even locally authored meals can carry a newer day label from a peer.
        latestVersion = max(latestVersion, normalized.compactMap(\.syncVersion).filter { $0 < Int.max / 2 }.max() ?? 0)
        let valid = normalized.filter { sample in
            guard let id = sample.syncID, let version = sample.syncVersion, version > 0, version < Int.max / 2,
                  pending[id] == nil || pending[id]?.remoteBaseVersion != nil else { return false }
            if let local = desired[id], sample.metric != .weight || local.version >= version { return false }
            if sample.metric == .weight { return settings.readWeight && id.hasPrefix("weight.") }
            return settings.readNutrition && id.hasPrefix("food.")
        }
        deviceSamples = valid
        deviceSnapshotDate = date
    }

    var sources: [HealthSource] {
        var sources = [String: HealthSource]()
        for sample in samples where sample.metric != .weight && sources[sample.sourceID] == nil {
            sources[sample.sourceID] = sample.source
        }
        for (id, source) in history?.archive ?? [:] where sources[id] == nil {
            sources[id] = HealthSource(id: id, name: source.name)
        }
        return sources.values.sorted {
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.id < $1.id
        }
    }

    var nutritionByDay: [String: HealthNutrition] {
        guard displaysData, settings.readNutrition else { return [:] }
        let available = sources
        guard let sourceID = settings.resolvedNutritionSource(in: available),
              let source = available.first(where: { $0.id == sourceID }) else { return [:] }
        var days = history?.archive[sourceID]?.days ?? [:]
        for sample in samples where sample.metric != .weight && sample.sourceID == sourceID {
            days[Day.key(sample.date), default: .init(id: sample.id)].amounts[sample.metric, default: 0] += sample.value
        }
        return days.mapValues { day in
            HealthNutrition(id: day.id, source: source, totals: day.amounts.filter { $0.value.isFinite })
        }
    }

    var nutritionDates: Set<String> {
        var dates = Set(samples.lazy.filter { $0.metric != .weight }.map { Day.key($0.date) })
        for (_, source) in history?.archive ?? [:] { dates.formUnion(source.days.keys) }
        return dates
    }

    var weightsByDay: [String: HealthSample] {
        guard displaysData, settings.readWeight else { return [:] }
        var days = [String: HealthSample]()
        // Normalized Health samples are stored in newest-first order.
        for sample in samples where sample.metric == .weight {
            let day = Day.key(sample.date)
            if days[day] == nil { days[day] = sample }
        }
        if settings.syncAinsi {
            for sample in deviceSamples ?? [] where sample.metric == .weight {
                guard let key = sample.syncID else { continue }
                let day = String(key.dropFirst("weight.".count))
                if (days[day]?.syncVersion ?? 0) < (sample.syncVersion ?? 0) { days[day] = sample }
            }
        }
        return days
    }

    mutating func recordFood(_ food: Food, day: String, deleted: Bool = false, decision: HealthDayDecision? = nil) {
        let date = Day.date(day)
        let exportNutrition = !deleted && !food.isPlainWater
        var fields = [String: Int]()
        // Queue the energy sample last so it can identify the exact macro revisions.
        for metric in HealthMetric.nutrition.filter({ $0 != .energy }) + [.energy] {
            let id = "food.\(food.id.uuidString).\(metric.rawValue)"
            var value: Double?
            if exportNutrition, let amount = metric.value(in: food), metric.accepts(amount),
               food.multiplier.isFinite, food.multiplier > 0 {
                let portionValue = amount * food.multiplier
                if metric.accepts(portionValue) { value = portionValue }
            }
            var meal: HealthMeal?
            if settings.syncAinsi && metric == .energy && value != nil {
                meal = HealthMeal(food, day: day)
                meal?.fieldVersions = fields
                meal?.decision = settings.shareDayLabels ? decision : nil
            }
            record(id: id, metric: metric, value: value, date: date, meal: meal)
            if let version = desired[id]?.version { fields[metric.rawValue] = version }
        }
    }

    mutating func recordRemoteDecision(_ decision: HealthDayDecision, day: String) {
        guard settings.shareDayLabels, settings.enabled, settings.writeNutrition,
              let energy = deviceSamples?.filter({ $0.metric == .energy && $0.meal?.day == day })
                .max(by: { ($0.syncVersion ?? 0) < ($1.syncVersion ?? 0) }),
              let id = energy.syncID, let version = energy.syncVersion, var meal = energy.meal else { return }
        meal.decision = decision
        latestVersion = max(latestVersion + 1, Int(Date.now.timeIntervalSince1970 * 1000))
        pending[id] = HealthWrite(id: id, metric: .energy, value: energy.value, date: energy.date,
                                  version: latestVersion, meal: meal, remoteBaseVersion: version)
    }

    mutating func forgetRemoteChanges() {
        pending = pending.filter { $0.value.remoteBaseVersion == nil }
    }

    mutating func recordWeight(_ value: Double?, day: String) {
        let validValue = value.flatMap { HealthMetric.weight.accepts($0) ? $0 : nil }
        record(id: "weight.\(day)", metric: .weight, value: validValue, date: Day.date(day))
    }

    mutating func acknowledge(_ write: HealthWrite) {
        if pending[write.id]?.version == write.version {
            // A remote decision may have been rebased or superseded. Only a
            // successful Health read can establish the resulting mirror.
            pending.removeValue(forKey: write.id)
        }
    }

    private mutating func record(id: String, metric: HealthMetric, value: Double?, date: Date, meal: HealthMeal? = nil) {
        let previous = desired[id]
        if let value {
            let writesEnabled = settings.enabled && (metric == .weight ? settings.writeWeight : settings.writeNutrition)
            // Keep already queued or exported records current while writes are paused.
            guard previous != nil || pending[id] != nil || writesEnabled else { return }
            guard previous?.value != value || previous?.date != date || previous?.meal != meal ||
                  (metric == .weight && deviceSamples?.contains(where: { $0.syncID == id }) == true) else { return }
        } else if previous == nil {
            return
        }

        latestVersion = max(latestVersion + 1, Int(Date.now.timeIntervalSince1970 * 1000))
        deviceSamples?.removeAll { $0.syncID == id }
        let write = HealthWrite(id: id, metric: metric, value: value,
                                date: value == nil ? previous?.date ?? date : date, version: latestVersion, meal: meal,
                                deletedWeightVersion: metric == .weight && value == nil ? previous?.version : nil)
        desired[id] = value == nil ? nil : write
        pending[id] = write
    }
}
