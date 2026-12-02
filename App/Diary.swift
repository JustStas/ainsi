import Foundation
import Combine
import Darwin

struct Food: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var portion = ""
    var kcal, protein, fat, carbs, fiber: Double?
    var sourceURL: String?
    var sourceType = "manual"
    var estimatedFields: [String]?
    var note = ""
    var multiplier = 1.0
    var restaurant = ""
    var servingCount: Double?
    var gramsPerServing: Double?
    var millilitresPerServing: Double?
    var portionWeightEstimated: Bool?
    var portionUnit: PortionUnit?

    var portionDisplay: String {
        let unit = portionUnit ?? .serving
        let hasStructuredSize = servingCount != nil || gramsPerServing != nil || millilitresPerServing != nil
        if hasStructuredSize || (portionUnit != nil && unit != .percent),
           let baseline = unit.baselineQuantity(servingCount: servingCount, grams: gramsPerServing,
                                                millilitres: millilitresPerServing) {
            let consumed = baseline * multiplier
            if consumed.isFinite, consumed > 0 { return unit.display(consumed) }
        }
        let percent = multiplier == 1 && portionUnit != .percent ? "" : PortionUnit.percent.display(multiplier * 100)
        return [portion, percent].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static let nutrients: [(field: String, value: KeyPath<Food, Double?>)] = [
        ("kcal", \.kcal), ("protein", \.protein), ("fat", \.fat), ("carbs", \.carbs), ("fiber", \.fiber)
    ]

    func isEstimated(_ field: String) -> Bool {
        guard sourceType != "unknown", let nutrient = Self.nutrients.first(where: { $0.field == field }),
              self[keyPath: nutrient.value] != nil else { return false }
        return estimatedFields?.contains(field) ?? (sourceType == "menu" || sourceType == "estimate")
    }

    var hasEstimatedNutrition: Bool {
        Self.nutrients.contains { isEstimated($0.field) }
    }

    var hasMixedMenuNutrition: Bool {
        sourceType == "menu" && hasEstimatedNutrition &&
            Self.nutrients.contains { field, nutrient in self[keyPath: nutrient] != nil && !isEstimated(field) }
    }

    func unchangedEstimatedFields(in updated: Food) -> [String]? {
        let unchanged = Self.nutrients.compactMap { field, nutrient in
            isEstimated(field) && self[keyPath: nutrient] == updated[keyPath: nutrient] ? field : nil
        }
        return unchanged.isEmpty ? nil : unchanged
    }
}

struct Analysis {
    var items: [Food]
    var summary: String
}

extension Array where Element == Food {
    func total(_ field: KeyPath<Food, Double?>) -> (value: Double, complete: Bool) {
        (reduce(0) { $0 + ($1[keyPath: field] ?? 0) * $1.multiplier },
         allSatisfy { $0[keyPath: field] != nil })
    }
}

enum Day {
    static var calendar: Calendar { Calendar(identifier: .gregorian) }
    static func key(_ date: Date) -> String {
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }
    static func date(_ key: String) -> Date {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return .now }
        return calendar.date(from: DateComponents(year:p[0], month:p[1], day:p[2])) ?? .now
    }
}

@MainActor final class Diary: ObservableObject {
    struct State: Codable, Equatable {
        var meals = [String: [Food]]()
        var completed = Set<String>()
        var weights = [String: Double]()
        var settings = CoachSettings()
        var health: HealthState?

        var nutritionImports: [String: HealthNutrition] {
            health?.nutritionByDay ?? [:]
        }

        mutating func invalidateChangedImports(from previous: [String: HealthNutrition]) {
            let current = nutritionImports
            completed = completed.filter { day in
                meals[day]?.isEmpty == false || previous[day] == current[day]
            }
        }
    }

    private let url: URL
    private var readFailed = false
    @Published private var state = State()
    @Published var error: String?
    @Published private(set) var localRevision = 0
    var localWeights: [String: Double] { state.weights }
    var weights: [String: Double] {
        localWeights.merging(state.health?.weightsByDay.mapValues(\.value) ?? [:]) { local, _ in local }
    }
    var settings: CoachSettings { state.settings }
    var healthSettings: HealthSettings { state.health?.settings ?? HealthSettings() }
    var healthSources: [HealthSource] { state.health?.sources ?? [] }
    var healthSamples: [HealthSample] { state.health?.samples ?? [] }
    var healthPendingWrites: [HealthWrite] {
        state.health?.pending.values.sorted { $0.version < $1.version } ?? []
    }
    var healthLastSync: Date? { state.health?.lastSync }

    var dailyCalories: [String: Double] {
        let imports = state.nutritionImports
        return Dictionary(uniqueKeysWithValues: state.completed.map { day in
            let local = foods(day)
            let total = local.isEmpty ? imports[day]?.totals[.energy] ?? 0 : local.total(\.kcal).value
            return (day, total)
        })
    }

    func foods(_ day: String) -> [Food] { state.meals[day] ?? [] }
    func effectiveFoods(_ day: String) -> [Food] {
        let local = foods(day)
        if !local.isEmpty { return local }
        return healthFood(day).map { [$0] } ?? []
    }
    func healthFood(_ day: String) -> Food? {
        guard foods(day).isEmpty else { return nil }
        return state.nutritionImports[day]?.food
    }
    func healthWeightSource(_ day: String) -> String? {
        guard localWeights[day] == nil else { return nil }
        return state.health?.weightsByDay[day]?.sourceName
    }
    func isHealthWeight(_ day: String) -> Bool { healthWeightSource(day) != nil }
    func complete(_ day: String) -> Bool { state.completed.contains(day) }

    init(url: URL = URL.documentsDirectory.appendingPathComponent("diary.json")) {
        self.url = url
        do {
            let saved = try JSONDecoder().decode(State.self, from: Data(contentsOf: url))
            if saved.health != nil { try Self.excludeFromBackup(url) }
            state = saved
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile {
        } catch {
            readFailed = true
            self.error = "Дневник не открылся. Данные сохранены, изменения заблокированы."
        }
    }
    @discardableResult
    private func update(_ change: (inout State) -> Void) -> Bool {
        guard !readFailed else {
            error = "Дневник недоступен. Перезапустите приложение."
            return false
        }
        var next = state
        change(&next)
        guard next != state else { return true }
        do {
            try persist(next)
            let changedLocalRecords = next.meals != state.meals || next.weights != state.weights
            state = next
            if changedLocalRecords { localRevision += 1 }
            return true
        } catch {
            self.error = "Изменения не сохранены. Проверьте свободное место."
            return false
        }
    }

    private func persist(_ next: State) throws {
        let data = try JSONEncoder().encode(next)
        let options: Data.WritingOptions = [.atomic, .completeFileProtection]
        guard next.health != nil else {
            try data.write(to: url, options: options)
            return
        }

        // Protect the replacement before publishing it at the diary path.
        let staging = url.deletingLastPathComponent().appendingPathComponent(".diary-\(UUID())", isDirectory: true)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: staging) }
        try Self.excludeFromBackup(staging)
        let replacement = staging.appendingPathComponent(url.lastPathComponent)
        try data.write(to: replacement, options: options)
        try Self.excludeFromBackup(replacement)
        try replacement.withUnsafeFileSystemRepresentation { source in
            try url.withUnsafeFileSystemRepresentation { destination in
                guard let source, let destination else { throw POSIXError(.EINVAL) }
                if rename(source, destination) != 0 {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
    }

    private static func excludeFromBackup(_ path: URL) throws {
        var path = path
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try path.setResourceValues(values)
    }

    func save(_ items: [Food], day: String) {
        guard !items.isEmpty else { return }
        update { next in
            var entries = next.meals[day] ?? []
            for item in items {
                if let i = entries.firstIndex(where: { $0.id == item.id }) { entries[i] = item }
                else { entries.append(item) }
            }
            next.meals[day] = entries
            next.completed.remove(day)
            for item in items { next.health?.recordFood(item, day: day) }
        }
    }
    func delete(_ item: Food, day: String) {
        update { next in
            if let saved = next.meals[day]?.first(where: { $0.id == item.id }) {
                next.meals[day]?.removeAll { $0.id == item.id }
                next.health?.recordFood(saved, day: day, deleted: true)
            }
            next.completed.remove(day)
        }
    }
    func toggleComplete(_ day: String) {
        let items = effectiveFoods(day)
        guard !items.isEmpty, items.total(\.kcal).complete else { return }
        update { if !$0.completed.insert(day).inserted { $0.completed.remove(day) } }
    }
    func setWeight(_ value: Double?, day: String) {
        update {
            $0.weights[day] = value
            $0.health?.recordWeight(value, day: day)
        }
    }
    func setSettings(_ value: CoachSettings) { update { $0.settings = value } }

    func setHealthSettings(_ value: HealthSettings) {
        guard value != healthSettings else { return }
        update { next in
            let previous = next.nutritionImports
            var health = next.health ?? HealthState()
            let oldSettings = health.settings
            health.settings = value
            if value.enabled, value.writeNutrition, !oldSettings.enabled || !oldSettings.writeNutrition {
                for (day, meals) in next.meals {
                    for food in meals { health.recordFood(food, day: day) }
                }
            }
            if value.enabled, value.writeWeight, !oldSettings.enabled || !oldSettings.writeWeight {
                for (day, weight) in next.weights { health.recordWeight(weight, day: day) }
            }
            next.health = health
            next.invalidateChangedImports(from: previous)
        }
    }

    @discardableResult
    func applyHealthSnapshot(_ samples: [HealthSample], at date: Date) -> Bool {
        update { next in
            guard next.health?.settings.enabled == true,
                  next.health?.snapshotDate.map({ $0 <= date }) ?? true else { return }
            let previous = next.nutritionImports
            next.health?.samples = HealthSample.normalized(samples)
            next.health?.snapshotDate = date
            next.invalidateChangedImports(from: previous)
        }
    }

    @discardableResult
    func acknowledgeHealthWrite(_ write: HealthWrite) -> Bool {
        update { $0.health?.acknowledge(write) }
    }

    @discardableResult
    func markHealthSync(at date: Date) -> Bool {
        update {
            if $0.health?.lastSync.map({ $0 < date }) ?? true {
                $0.health?.lastSync = date
            }
        }
    }
}
