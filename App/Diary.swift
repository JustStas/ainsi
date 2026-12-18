import Foundation
import Combine
import Darwin

// Estimated contributions for the entire original line, before Food.multiplier.
struct FoodIngredient: Codable, Hashable {
    var name: String
    var grams: Double?
    var kcal, protein, fat, carbs: Double
    var fiber: Double?
}

// Keep a malformed optional breakdown from discarding the whole meal or diary.
// Both the analysis response and saved Food use this specialised overload.
extension KeyedDecodingContainer {
    func decodeIfPresent(_ type: [FoodIngredient].Type, forKey key: Key) throws -> [FoodIngredient]? {
        guard var rows = try? nestedUnkeyedContainer(forKey: key) else { return nil }
        var result = [FoodIngredient]()
        while !rows.isAtEnd {
            guard let decoder = try? rows.superDecoder() else { break }
            guard var row = try? FoodIngredient(from: decoder) else { continue }
            row.name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !row.name.isEmpty, (0...50_000).contains(row.kcal),
                  [row.protein, row.fat, row.carbs].allSatisfy({ (0...10_000).contains($0) }) else { continue }
            if let g = row.grams, !(g > 0 && g <= 100_000) { row.grams = nil }
            if let fiber = row.fiber, !(0...10_000).contains(fiber) { row.fiber = nil }
            result.append(row)
        }
        return result.isEmpty ? nil : result
    }
}

struct Food: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var portion = ""
    var kcal, protein, fat, carbs, fiber: Double?
    // Optional totals for the same original quantity. Sodium is in mg.
    var sugars, saturatedFat, sodium: Double?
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
    // Older diary entries stored the original heading when a pack was renamed.
    var verifiedPackName: String?
    var ingredients: [FoodIngredient]?
    var piecesPerServing: Int?
    // Original line totals. Published values take precedence over model estimates.
    var quality: [String: Double]?
    var rejectedQuality: [String]?
    var publishedQuality: [String: Double]?
    var plantFoods: [String]?
    var productIngredients: String?
    // Keep the original Codable key for saved diaries and synced entries.
    var fromRitmDevice: Bool?
    // Optional for existing diaries and local additions. Never persist a day-dependent color.
    var icon: String?
    // Names one loose item or one piece inside a pack. Totals still use servingCount.
    var countUnit: FoodCountUnit?

    // Keep the saved entry editable. Only explicit plain water is hydration-only.
    // A zero calorie drink or a portion measured in mL need not be water.
    var isPlainWater: Bool {
        guard kcal == 0, let water = nutrients[.waterMl]?.value, water.isFinite, water > 0,
              (nutrients[.fluidsMl]?.value ?? 0) <= water else { return false }
        return [protein, fat, carbs, fiber, sugars, saturatedFat].allSatisfy { ($0 ?? 0) == 0 }
    }

    var sourceLink: URL? {
        guard let sourceURL, let url = URL(string: sourceURL), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    var resolvedPiecesPerServing: Int? {
        if let piecesPerServing { return (1...1000).contains(piecesPerServing) ? piecesPerServing : nil }

        // Legacy verified packs predate explicit counts. A number on its own
        // (including a serving weight or a nutrition claim) isn't a piece count.
        guard let heading = sourceType == "verified" ? name : (sourceType == "manual" ? verifiedPackName : nil)
        else { return nil }
        let words = heading.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard words.count >= 2, let count = Int(words[0]), (1...1000).contains(count),
              ["piece", "pieces"].contains(words[1]) ||
              (words.last?.hasSuffix("box") == true && !["g", "kg", "ml", "oz", "kcal"].contains(words[1]))
        else { return nil }
        return count
    }

    var portionDisplay: String {
        if countUnit != nil, let info = compactCountInfo, portionUnit == nil || portionUnit == info.basis {
            let selected = info.baseline * multiplier
            if selected.isFinite, selected > 0 { return info.label.display(selected) }
        }
        let unit = portionUnit ?? .serving
        let hasStructuredSize = servingCount != nil || gramsPerServing != nil || millilitresPerServing != nil
        if hasStructuredSize || (portionUnit != nil && unit != .percent),
           let baseline = unit.baselineQuantity(servingCount: servingCount, grams: gramsPerServing,
                                                millilitres: millilitresPerServing, pieces: resolvedPiecesPerServing) {
            let consumed = baseline * multiplier
            if consumed.isFinite, consumed > 0 { return unit.display(consumed) }
        }
        let percent = multiplier == 1 && portionUnit != .percent ? "" : PortionUnit.percent.display(multiplier * 100)
        return [portion, percent].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static let primaryFields: [(field: String, value: KeyPath<Food, Double?>)] = [
        ("kcal", \.kcal), ("protein", \.protein), ("fat", \.fat), ("carbs", \.carbs), ("fiber", \.fiber)
    ]

    func isEstimated(_ field: String) -> Bool {
        guard sourceType != "unknown", let nutrient = Self.primaryFields.first(where: { $0.field == field }),
              self[keyPath: nutrient.value] != nil else { return false }
        return estimatedFields?.contains(field) ?? (sourceType == "menu" || sourceType == "estimate")
    }

    var hasEstimatedNutrition: Bool {
        Self.primaryFields.contains { isEstimated($0.field) }
    }

    var hasMixedMenuNutrition: Bool {
        sourceType == "menu" && hasEstimatedNutrition &&
            Self.primaryFields.contains { field, nutrient in self[keyPath: nutrient] != nil && !isEstimated(field) }
    }

    func unchangedEstimatedFields(in updated: Food) -> [String]? {
        let unchanged = Self.primaryFields.compactMap { field, nutrient in
            isEstimated(field) && self[keyPath: nutrient] == updated[keyPath: nutrient] ? field : nil
        }
        return unchanged.isEmpty ? nil : unchanged
    }
}

struct Analysis {
    var items: [Food]
    var summary: String
    var searched = false
    var quantityChanged = false
}

extension Array where Element == Food {
    func nutrientSummary(_ field: KeyPath<Food, Double?>) -> (value: Double, count: Int, complete: Bool) {
        var total = 0.0
        var count = 0
        var hasLowerBound = false
        for food in self {
            guard let reading = food.nutrients[field] else { continue }
            count += 1
            total += reading.value * food.multiplier
            hasLowerBound = hasLowerBound || reading.isLowerBound
        }
        return (total, count, count == self.count && !hasLowerBound)
    }

    func total(_ field: KeyPath<Food, Double?>) -> (value: Double, complete: Bool) {
        let summary = nutrientSummary(field)
        return (summary.value, summary.complete)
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

enum DayLogStatus: String, Codable {
    case recorded, incomplete, notLogged, fasting, unresolved

    fileprivate var isEmptyDayDecision: Bool { self == .notLogged || self == .fasting }
}

struct DayLogReview: Identifiable {
    enum Response {
        case complete, incomplete, fasting, open, later
    }

    let day: String
    let calories: Double
    let averageCalories: Double
    let comparedDays: Int
    let hasFood: Bool
    var id: String { day }
}

struct FoodSaveWarning: Equatable {
    let day: String
    let replacesHealth: Bool
    let awaitingSource: Bool
    let endsFast: Bool
    let before: NutrientAmount
    let after: NutrientAmount

    var title: String {
        if endsFast { return "End fasting for this day?" }
        return awaitingSource ? "Use only Ainsi entries?" : "Replace Apple Health total?"
    }
    var confirmTitle: String {
        if endsFast { return "End fast and save" }
        return awaitingSource ? "Save in Ainsi" : "Replace and save"
    }
    var message: String {
        func total(_ value: NutrientAmount) -> String {
            value == .unknown ? "unknown" : value.formatted(unit: "kcal")
        }
        var lines = ["The total in Ainsi for \(day) will change from \(total(before)) to \(total(after))."]
        if awaitingSource {
            lines.append("Several apps have nutrition data for this day. Choose a source in Apple Health settings to review it first. Saving now will give your Ainsi entries priority.")
        } else if replacesHealth {
            lines.append("Ainsi will use its own entries instead of the imported daily total to avoid counting meals twice.")
        }
        if endsFast { lines.append("All saved foods for this day will count again.") }
        return lines.joined(separator: "\n\n")
    }
}

struct WaterEntry: Codable, Identifiable, Equatable {
    static let validVolume = 1...10_000
    let id: UUID
    var ml: Int
    let loggedAt: Date?
}

enum JournalEntry: Identifiable, Equatable {
    case food(Food)
    case water(WaterEntry)

    var foodItem: Food? {
        if case .food(let item) = self { return item }
        return nil
    }

    var id: String {
        switch self {
        case .food(let item): return "food." + item.id.uuidString
        case .water(let item): return "water." + item.id.uuidString
        }
    }
}

enum FoodLogSort: String, CaseIterable {
    case newest, oldest, calories, protein, fat, carbs, fiber

    var metric: NutritionMetric? {
        switch self {
        case .newest, .oldest: nil
        case .calories: .energy
        case .protein: .protein
        case .fat: .fat
        case .carbs: .carbs
        case .fiber: .fiber
        }
    }

    var title: String {
        metric?.name ?? (self == .oldest ? "Oldest first" : "Newest first")
    }
}

@MainActor final class Diary: ObservableObject {
    // Scene and in-process widget intents must never hold two writers to the same file.
    static let live = Diary(widgetPublisher: { day in
        var snapshot = day
        let theme = ThemeSelection(defaults: .standard, icon: .current)
        snapshot.themeBackground = theme.background.rawValue
        snapshot.themeMode = theme.mode.rawValue
        snapshot.themeIcon = theme.icon.rawValue
        AinsiWidgetStore.publish(snapshot)
        PhoneWatchSession.shared.publish(snapshot)
    })

    struct State: Codable, Equatable {
        var cloud: CloudIndex?
        var storageID: UUID?
        var meals = [String: [Food]]()
        var water: [String: [WaterEntry]]?
        var weights = [String: Double]()
        var settings = CoachSettings()
        var health: HealthState?
        var dayExceptions: [String: DayLogStatus]?
        var dayDecisions: [String: HealthDayDecision]?
        var lastDayLogReview: String?
        var weeklyPlan: WeeklyPlan?
        var favourites: [Food]?

        var nutritionImports: [String: HealthNutrition] {
            health?.nutritionByDay ?? [:]
        }

        func logStatus(_ day: String, hasFood: Bool) -> DayLogStatus {
            let exception = dayExceptions?[day]
            if exception == .fasting { return .fasting }
            if hasFood { return exception == .incomplete ? .incomplete : .recorded }
            if exception == .notLogged { return .notLogged }
            return .unresolved
        }

        mutating func setException(_ status: DayLogStatus?, day: String) {
            guard status != dayExceptions?[day] else { return }
            let change = HealthDayDecision(status: status, after: dayDecisions?[day])
            applyDecision(change, day: day)
            guard health?.settings.shareDayLabels == true else { return }
            let local = meals[day] ?? []
            for item in local {
                health?.recordFood(item, day: day, decision: change)
            }
            // A remote-only day can carry the label on its actual Ainsi energy sample.
            if local.allSatisfy(\.isPlainWater) { health?.recordRemoteDecision(change, day: day) }
        }

        mutating func applyDecision(_ change: HealthDayDecision, day: String) {
            if dayDecisions == nil { dayDecisions = [:] }
            dayDecisions?[day] = change
            let status = change.status
            var exceptions = dayExceptions ?? [:]
            exceptions[day] = status
            dayExceptions = exceptions.isEmpty ? nil : exceptions
        }

        mutating func clearEmptyDayDecisionsForImports(previous: State) {
            guard let existing = dayExceptions, existing.values.contains(where: \.isEmptyDayDecision) else { return }
            let imports = nutritionImports
            let priorImports = previous.nutritionImports
            let priorDevices = previous.health?.deviceMeals ?? [:]
            let remaining = existing.filter { day, status in
                guard status.isEmptyDayDecision, imports[day] != nil else { return true }
                // Only an empty day that just acquired food loses its status.
                // Refreshing an already populated day must preserve a confirmed fast.
                return previous.meals[day]?.allSatisfy(\.isPlainWater) == false ||
                    priorDevices[day]?.allSatisfy(\.isPlainWater) == false || priorImports[day] != nil
            }
            for day in existing.keys where remaining[day] == nil { setException(nil, day: day) }
        }
    }

    // Day.key uses the local time zone. Cache only imported data so local
    // edits and Health write acknowledgements can reuse these aggregates.
    private struct HealthDays {
        let timeZone: TimeZone
        let nutrition: [String: HealthNutrition]
        let pendingSourceDays: Set<String>
        let deviceMeals: [String: [Food]]
        let weights: [String: HealthSample]
    }

    private var cachedHealthDays: HealthDays?
    private var healthDays: HealthDays? {
        guard let health = state.health, health.displaysData else { return nil }
        let timeZone = Day.calendar.timeZone
        if let cachedHealthDays, cachedHealthDays.timeZone == timeZone { return cachedHealthDays }
        let sources = health.sources
        let needsSource = health.settings.enabled && health.settings.readNutrition && sources.count > 1 &&
            health.settings.resolvedNutritionSource(in: sources) == nil
        let pending = needsSource ? health.nutritionDates : []
        let days = HealthDays(timeZone: timeZone, nutrition: health.nutritionByDay, pendingSourceDays: pending,
                              deviceMeals: health.deviceMeals, weights: health.weightsByDay)
        cachedHealthDays = days
        return days
    }

    private let url: URL
    private let widgetPublisher: ((AinsiDaySnapshot) -> Void)?
    @Published private(set) var readFailed = false
    private enum UndoableChange {
        case quickAdd(Food, day: String, decision: HealthDayDecision?, previousStatus: DayLogStatus?, priorIDs: [UUID])
        case entry(Food, day: String, index: Int, decision: HealthDayDecision?, status: DayLogStatus?)
        case draft(CaptureDraftRemoval)

        var title: String {
            switch self {
            case .entry: return "Entry deleted"
            case .draft: return "Draft deleted"
            case .quickAdd: return "Added to diary"
            }
        }
    }

    // Each operation needs its own announcement and timer, even for the same food.
    @Published private(set) var deletionNotice: (id: UUID, title: String)?
    private var deletion: UndoableChange? {
        didSet { deletionNotice = deletion.map { (UUID(), $0.title) } }
    }

    var deletedEntry: Food? {
        if case .entry(let food, _, _, _, _) = deletion { return food }
        return nil
    }

    private func invalidateStaleUndo() {
        switch deletion {
        case .quickAdd(let item, let day, _, _, _):
            if state.meals[day]?.contains(item) != true { deletion = nil }
        case .entry(let item, _, _, _, _):
            if state.meals.values.contains(where: { $0.contains(where: { $0.id == item.id }) }) { deletion = nil }
        case .draft, nil: break
        }
    }

    // Recent foods respond to both local saves and incoming edits. Refreshing
    // this list shouldn't trigger an otherwise unrelated Health synchronization.
    private(set) var mealRevision: UInt64 = 0
    private(set) var stateRevision: UInt64 = 0
    @Published private var state = State() {
        didSet {
            stateRevision &+= 1
            if state.meals != oldValue.meals {
                mealRevision &+= 1
                if deletion != nil { invalidateStaleUndo() }
            }
            if state.health?.settings != oldValue.health?.settings || state.health?.samples != oldValue.health?.samples ||
                state.health?.history?.indexID != oldValue.health?.history?.indexID ||
                state.health?.deviceSamples != oldValue.health?.deviceSamples {
                cachedHealthDays = nil
            }
            publishWidget()
        }
    }
    @Published var error: String?
    @Published private(set) var cloudRevision = 0
    var cloudState: State { state }
    func commitCloud(_ next: State) throws {
        guard !readFailed else { throw CocoaError(.fileReadUnknown) }
        guard next != state else { return }
        try persist(next)
        let pendingChanged = next.health?.pending != state.health?.pending
        state = next
        if pendingChanged { localRevision += 1 }
    }
    @Published private(set) var localRevision = 0
    var localWeights: [String: Double] { state.weights }
    var weights: [String: Double] {
        var result = localWeights
        for (day, sample) in healthDays?.weights ?? [:] where result[day] == nil || sample.syncID != nil {
            result[day] = sample.value
        }
        return result
    }
    var settings: CoachSettings { state.settings }
    var storageID: UUID? { state.storageID }
    private func storageURL(_ id: UUID?) -> URL {
        guard let id else { return url }
        return url.deletingLastPathComponent().appendingPathComponent(".ritm-" + id.uuidString, isDirectory: true)
            .appendingPathComponent(url.lastPathComponent)
    }
    var barcodeStore: BarcodeStore { BarcodeStore(diaryURL: storageURL(storageID)) }
    var cloudSyncURL: URL { storageURL(storageID).appendingPathExtension("icloud") }
    var captureDraftStore: CaptureDraftStore { CaptureDraftStore(diaryURL: storageURL(storageID)) }
    var weeklyPlan: WeeklyPlan? { state.weeklyPlan }
    var favourites: [Food] { state.favourites ?? [] }
    var loggedFoods: [LoggedFood] {
        state.meals.keys.sorted(by: >).flatMap { day in
            (state.meals[day] ?? []).reversed().map { LoggedFood(day: day, food: $0) }
        }
    }
    var hasHealthConfiguration: Bool { state.health != nil }
    var healthSettings: HealthSettings { state.health?.settings ?? HealthSettings() }
    var healthSources: [HealthSource] { state.health?.sources ?? [] }
    var needsHealthNutritionSource: Bool { healthDays?.pendingSourceDays.isEmpty == false }

    private func awaitingSource(_ day: String) -> Bool {
        healthDays?.pendingSourceDays.contains(day) == true && !hasFood(day)
    }
    var healthSamples: [HealthSample] { state.health?.samples ?? [] }
    var healthHistory: HealthHistory { state.health?.history ?? HealthHistory() }
    var healthIndexURL: URL {
        url.deletingLastPathComponent()
            .appendingPathComponent("." + url.lastPathComponent + "-health", isDirectory: true)
            .appendingPathComponent("nutrition.index")
    }
    var healthImportedDays: Int {
        guard let health = state.health, health.displaysData else { return 0 }
        var dates = health.settings.readNutrition ? health.nutritionDates : []
        if health.settings.readWeight {
            for sample in health.samples where sample.metric == .weight { dates.insert(Day.key(sample.date)) }
        }
        return dates.count
    }
    var healthPendingWrites: [HealthWrite] {
        state.health?.pending.values.sorted { $0.version < $1.version } ?? []
    }
    func isCurrentHealthWrite(_ write: HealthWrite) -> Bool {
        state.health?.pending[write.id]?.version == write.version
    }
    var healthLastSync: Date? { state.health?.lastSync }

    private var nutritionDays: Set<String> {
        let health = healthDays
        return Set(state.meals.keys).union((health?.deviceMeals ?? [:]).keys)
            .union((health?.nutrition ?? [:]).keys).union((state.dayExceptions ?? [:]).keys)
    }

    func progressInput(through today: String) -> ProgressNutrition.Input {
        ProgressNutrition.Input(today: today, weights: weights, snapshots: weeklyPlan?.snapshots ?? [],
                                days: nutritionDays, nutrition: nutritionSnapshot)
    }

    var dailyCalories: [String: Double] {
        var calories = [String: Double]()
        for day in nutritionDays {
            calories[day] = knownCalories(on: day)
        }
        return calories
    }

    // A full Health import can span years. The weekly recommendation only
    // examines the recent window, independent of the selected Progress range.
    func coachCalories(through today: String) -> [String: Double] {
        let calendar = Day.calendar
        let end = Day.date(today)
        var calories = [String: Double]()
        for offset in Coach.observationOffsets {
            guard let date = calendar.date(byAdding: .day, value: offset, to: end) else { continue }
            let day = Day.key(date)
            calories[day] = knownCalories(on: day)
        }
        return calories
    }

    private func knownCalories(on day: String) -> Double? {
        let local = foods(day).filter { !$0.isPlainWater }
        let imported = healthDays?.nutrition[day]
        switch state.logStatus(day, hasFood: !local.isEmpty || imported != nil) {
        case .fasting:
            return 0
        case .recorded:
            if local.isEmpty { return imported?.totals[.energy] }
            let total = local.total(\.kcal)
            guard total.complete, total.value.isFinite, total.value >= 0 else { return nil }
            return total.value
        case .incomplete, .notLogged, .unresolved:
            return nil
        }
    }

    func foods(_ day: String) -> [Food] {
        let local = state.meals[day] ?? []
        return local + (healthDays?.deviceMeals[day] ?? [])
    }

    func waterEntries(day: String) -> [WaterEntry] {
        state.water?[day] ?? []
    }

    func loggingTime(for food: Food) -> Date? {
        guard food.sourceType != "apple_health",
              let stamp = state.cloud?.versions[JournalEntry.food(food).id] else { return nil }
        let loggedAt = stamp.loggedAt ?? stamp.time
        return loggedAt == .distantPast ? nil : loggedAt
    }

    // Merge only for display. Water never becomes a meal or contributes to day status.
    func journalEntries(day: String, sort: FoodLogSort = .newest) -> [JournalEntry] {
        // In descending order, even a known zero precedes an unknown amount.
        enum Rank: Comparable { case water, unknown, amount(Double) }
        let metric = sort.metric
        let visible = foods(day) + [healthFood(day)].compactMap { $0 }
        let meals = visible.map { food in
            // Health imports have no individual logging time. Keep them below timed entries.
            let fallback: Date = food.sourceType == "apple_health" && sort == .oldest ? .distantFuture : .distantPast
            let rank: Rank
            if let metric {
                rank = food.isPlainWater ? .water : metric.amount(in: food).map(Rank.amount) ?? .unknown
            } else {
                rank = .unknown
            }
            return (entry: JournalEntry.food(food), time: loggingTime(for: food) ?? fallback, rank: rank)
        }
        let water = waterEntries(day: day).map {
            (entry: JournalEntry.water($0), time: $0.loggedAt ?? .distantPast, rank: Rank.water)
        }
        // Stable sorting keeps items logged together in their original order.
        return (meals + water).sorted { lhs, rhs in
            if metric != nil, lhs.rank != rhs.rank { return lhs.rank > rhs.rank }
            return sort == .oldest ? lhs.time < rhs.time : lhs.time > rhs.time
        }.map(\.entry)
    }

    func hydration(day: String) -> (water: Double, fluids: Double) {
        let manual = waterEntries(day: day).reduce(0.0) { $0 + Double($1.ml) }
        var water = manual, fluids = manual
        for food in foods(day) {
            // Both readings describe the entire original line. Water is a subset of fluids.
            let plain = max(0, food.nutrients[.waterMl]?.value ?? 0)
            let total = max(plain, food.nutrients[.fluidsMl]?.value ?? 0)
            water += plain * food.multiplier
            fluids += total * food.multiplier
        }
        return (water, fluids)
    }

    @discardableResult
    func saveWater(ml: Int, day: String, id: UUID? = nil) -> Bool {
        guard WaterEntry.validVolume.contains(ml), WeeklyPlan.isValidDay(day) else { return false }
        var entries = waterEntries(day: day)
        if let id {
            guard let index = entries.firstIndex(where: { $0.id == id }) else {
                error = "This water entry has been deleted."
                return false
            }
            entries[index].ml = ml
        } else {
            entries.append(WaterEntry(id: UUID(), ml: ml, loggedAt: Date()))
        }
        return update {
            if $0.water == nil { $0.water = [:] }
            $0.water?[day] = entries
        }
    }

    func importWidgetWater(from inbox: WidgetWaterInbox? = .shared) {
        guard !readFailed, let inbox else { return }
        let taps = inbox.pending.filter { WeeklyPlan.isValidDay($0.day) }
        guard !taps.isEmpty else { return }
        let saved = update { next in
            for tap in taps {
                // Cloud versions survive edits and deletions, including a retry after a crash.
                guard next.cloud?.versions["water." + tap.id.uuidString] == nil,
                      next.water?[tap.day]?.contains(where: { $0.id == tap.id }) != true else { continue }
                if next.water == nil { next.water = [:] }
                next.water?[tap.day, default: []].append(
                    WaterEntry(id: tap.id, ml: WidgetWaterTap.volume, loggedAt: tap.date))
            }
        }
        if saved { inbox.remove(taps) }
    }

    @discardableResult
    func deleteWater(id: UUID, day: String) -> Bool {
        var entries = waterEntries(day: day)
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        entries.remove(at: index)
        return update {
            $0.water?[day] = entries.isEmpty ? nil : entries
            if $0.water?.isEmpty == true { $0.water = nil }
        }
    }

    func isFavourite(_ food: Food) -> Bool {
        favouriteIndex(for: food) != nil
    }

    private func favouriteIndex(for food: Food) -> Int? {
        let identity = RecentFoods.Identity(food)
        return favourites.firstIndex { RecentFoods.Identity($0) == identity }
    }

    func toggleFavourite(_ food: Food) {
        guard food.sourceType != "apple_health" else { return }
        var foods = favourites
        if let index = favouriteIndex(for: food) {
            foods.remove(at: index)
        } else {
            foods.insert(RecentFoods.repeatFood(food), at: 0)
        }
        update { $0.favourites = foods.isEmpty ? nil : foods }
    }

    func effectiveFoods(_ day: String) -> [Food] {
        Self.effectiveFoods(day, local: state.meals[day] ?? [], healthDays: healthDays)
    }

    private nonisolated static func effectiveFoods(_ day: String, local: [Food], healthDays: HealthDays?) -> [Food] {
        let meals = (local + (healthDays?.deviceMeals[day] ?? [])).filter { !$0.isPlainWater }
        if !meals.isEmpty { return meals }
        return healthDays?.nutrition[day].map { [$0.food] } ?? []
    }
    func healthFood(_ day: String) -> Food? {
        guard foods(day).allSatisfy(\.isPlainWater) else { return nil }
        return healthDays?.nutrition[day]?.food
    }
    func healthWeightSource(_ day: String) -> String? {
        guard localWeights[day] == nil || healthDays?.weights[day]?.syncID != nil else { return nil }
        return healthDays?.weights[day]?.sourceName
    }
    func isHealthWeight(_ day: String) -> Bool { healthWeightSource(day) != nil }

    private func hasFood(_ day: String) -> Bool {
        foods(day).contains { !$0.isPlainWater } || healthDays?.nutrition[day] != nil
    }

    func logStatus(_ day: String) -> DayLogStatus { state.logStatus(day, hasFood: hasFood(day)) }

    func previousDayLogReview(at now: Date) -> DayLogReview? {
        let calendar = Day.calendar
        let today = calendar.startOfDay(for: now)
        guard !readFailed, calendar.component(.hour, from: now) >= 4,
              let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
        let day = Day.key(yesterday)
        guard state.lastDayLogReview.map({ $0 < day }) ?? true else { return nil }

        let status = logStatus(day)
        let calories: Double
        switch status {
        case .unresolved:
            guard !awaitingSource(day) else { return nil }
            calories = 0
        case .recorded:
            guard let total = knownCalories(on: day), total.isFinite, total >= 0 else { return nil }
            calories = total
        case .incomplete, .notLogged, .fasting:
            return nil
        }

        let previousTotals = (1...7).compactMap { offset -> Double? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: yesterday),
                  let total = knownCalories(on: Day.key(date)), total.isFinite, total >= 0 else { return nil }
            return total
        }
        guard !previousTotals.isEmpty else { return nil }
        let average = previousTotals.reduce(0, +) / Double(previousTotals.count)
        guard average.isFinite, calories < average / 2 else { return nil }
        return DayLogReview(day: day, calories: calories, averageCalories: average,
                            comparedDays: previousTotals.count, hasFood: status == .recorded)
    }

    func resolveDayLogReview(_ review: DayLogReview, with response: DayLogReview.Response, at now: Date) {
        // Health or iCloud can update yesterday while the review is visible.
        guard response != .open && response != .later,
              let current = previousDayLogReview(at: now), current.day == review.day else { return }
        if response == .complete && !current.hasFood { return }
        if response != .incomplete && (current.hasFood != review.hasFood || current.calories != review.calories) { return }
        update {
            switch response {
            case .complete, .open, .later:
                break
            case .incomplete:
                $0.setException(current.hasFood ? .incomplete : .notLogged, day: current.day)
            case .fasting:
                $0.setException(.fasting, day: current.day)
            }
            $0.lastDayLogReview = current.day
        }
    }

    func nutrition(on date: Date) -> DayNutrition {
        nutritionSnapshot(date)
    }

    // A report can read both periods off the main actor from one diary revision.
    var nutritionSnapshot: @Sendable (Date) -> DayNutrition {
        { [state, healthDays] date in
            let day = Day.key(date)
            let foods = Diary.effectiveFoods(day, local: state.meals[day] ?? [], healthDays: healthDays)
            return DayNutrition(date: date, foods: foods, status: state.logStatus(day, hasFood: !foods.isEmpty),
                                awaitingSource: foods.isEmpty && healthDays?.pendingSourceDays.contains(day) == true)
        }
    }

    func widgetSnapshot(for date: Date, defaults: UserDefaults = .standard) -> AinsiDaySnapshot {
        let day = Day.key(date)
        let nutrition = nutrition(on: date)
        let kcal = nutrition.overviewAmount(\.kcal, isToday: true)
        let protein = nutrition.overviewAmount(\.protein, isToday: true)
        let fat = nutrition.overviewAmount(\.fat, isToday: true)
        let carbs = nutrition.overviewAmount(\.carbs, isToday: true)
        let fiber = nutrition.overviewAmount(\.fiber, isToday: true)
        let amounts = ["kcal": kcal, "protein": protein, "fat": fat, "carbs": carbs, "fiber": fiber]
        let goals = targets(on: day)
        let drinks = hydration(day: day)
        let fluidGoal = defaults.object(forKey: "fluidGoalMl") as? Int ?? FluidProgress.defaultGoal
        let readings = weights
        // Rolling means change when old readings expire, even if the app stays closed.
        // Only derived summaries are shared. All current weigh-ins age out within a week.
        var following = [String: WidgetWeight]()
        for offset in 1...6 {
            guard let next = Day.calendar.date(byAdding: .day, value: offset, to: date),
                  let summary = widgetWeight(readings, through: Day.key(next)) else { break }
            following[Day.key(next)] = summary
        }
        return AinsiDaySnapshot(
            day: day, kcal: kcal.value, target: goals?.calories.map(Double.init),
            protein: protein.value, fat: fat.value, carbs: carbs.value,
            partial: Set(amounts.filter { $0.value.isPartial }.keys),
            fiber: fiber.value, proteinGoal: goals?.macros?.protein, fatGoal: goals?.macros?.fat,
            carbsGoal: goals?.macros?.carbs, fiberGoal: goals?.macros?.fiber,
            water: drinks.water, fluids: drinks.fluids, fluidGoal: Double(fluidGoal),
            weight: widgetWeight(readings, through: day),
            followingWeights: following.isEmpty ? nil : following,
            waterIDs: state.water?[day].map { Set($0.map(\.id)) }
        )
    }

    private func widgetWeight(_ readings: [String: Double], through day: String) -> WidgetWeight? {
        guard !readings.isEmpty else { return nil }
        let history = WeightHistory(weights: readings, through: day, range: .week)
        guard let last = history.days.last, let average = last.average else { return nil }
        let range = settings.weightRange
        let status = range?.assessment(weights: readings, today: day).status
        return WidgetWeight(average: average, count: last.measurementCount,
                            averages: history.days.suffix(7).map(\.average),
                            lower: range?.lower, upper: range?.upper,
                            status: status == .insufficient ? nil : status?.title)
    }

    func publishWidget() {
        guard !readFailed, let widgetPublisher else { return }
        widgetPublisher(widgetSnapshot(for: .now))
    }

    private(set) var loadedExistingDiary = false

    init(url: URL = URL.documentsDirectory.appendingPathComponent("diary.json"),
         widgetPublisher: ((AinsiDaySnapshot) -> Void)? = nil) {
        self.url = url
        self.widgetPublisher = widgetPublisher
        loadDiary(initial: true)
    }

    func retryRead() {
        guard readFailed else { return }
        loadDiary(initial: false)
    }

    private func loadDiary(initial: Bool) {
        do {
            let saved = try JSONDecoder().decode(State.self, from: Data(contentsOf: url))
            if saved.health != nil { try Self.excludeFromBackup(url) }
            loadedExistingDiary = true
            state = saved
            readFailed = false
            error = nil
        } catch let e as CocoaError where initial && e.code == .fileReadNoSuchFile {
        } catch {
            readFailed = true
            self.error = "The diary couldn't be opened. Your data is still saved and editing is disabled."
        }
    }
    @discardableResult
    private func update(initializingPlan: Bool = false, _ change: (inout State) -> Void) -> Bool {
        guard !readFailed else {
            error = "Unlock your iPhone and retry opening the diary."
            return false
        }
        var next = state
        change(&next)
        guard next != state else { return true }
        do {
            let portable = next.versionChanges(from: state, initializingPlan: initializingPlan)
            try persist(next)
            let changedLocalRecords = next.meals != state.meals || next.weights != state.weights ||
                (next.dayDecisions != state.dayDecisions && next.health?.pending != state.health?.pending)
            state = next
            if changedLocalRecords { localRevision += 1 }
            if portable { cloudRevision += 1 }
            return true
        } catch {
            self.error = "Changes couldn't be saved. Check the available storage."
            return false
        }
    }

    private func persist(_ next: State) throws {
        guard next.health != nil else {
            try JSONEncoder().encode(next).write(to: url, options: [.atomic, .completeFileProtection])
            return
        }
        let replacement = try Self.stage(next, at: url)
        defer { try? FileManager.default.removeItem(at: replacement.deletingLastPathComponent()) }
        try publish(replacement)
    }

    private nonisolated static func stage(_ next: State, at url: URL) throws -> URL {
        let data = try JSONEncoder().encode(next)
        // Protect the replacement before publishing it at the diary path.
        let staging = url.deletingLastPathComponent().appendingPathComponent(".diary-\(UUID())", isDirectory: true)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            try Self.excludeFromBackup(staging)
            let replacement = staging.appendingPathComponent(url.lastPathComponent)
            try data.write(to: replacement, options: [.atomic, .completeFileProtection])
            try Self.excludeFromBackup(replacement)
            return replacement
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    private func publish(_ replacement: URL) throws {
        try replacement.withUnsafeFileSystemRepresentation { source in
            try url.withUnsafeFileSystemRepresentation { destination in
                guard let source, let destination else { throw POSIXError(.EINVAL) }
                if rename(source, destination) != 0 {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
    }

    nonisolated static func excludeFromBackup(_ path: URL) throws {
        var path = path
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try path.setResourceValues(values)
    }

    // Preview and persistence use the same merge. No writes or day-label
    // revisions should happen while the user is still editing a portion.
    private func mealUpdate(_ items: [Food], day: String) -> (entries: [Food], clearsStatus: Bool) {
        var entries = state.meals[day] ?? []
        var addsFood = false
        for item in items {
            if let index = entries.firstIndex(where: { $0.id == item.id }) {
                if entries[index].isPlainWater && !item.isPlainWater { addsFood = true }
                entries[index] = item
            } else {
                if !item.isPlainWater { addsFood = true }
                entries.append(item)
            }
        }
        return (entries, addsFood && state.dayExceptions?[day]?.isEmptyDayDecision == true)
    }

    func nutritionAfterSaving(_ items: [Food], day: String) -> DayNutrition {
        let change = mealUpdate(items, day: day)
        let meals = Self.effectiveFoods(day, local: change.entries, healthDays: healthDays)
        let status = change.clearsStatus ? .recorded : state.logStatus(day, hasFood: !meals.isEmpty)
        return DayNutrition(date: Day.date(day), foods: meals, status: status)
    }

    func foodSaveWarning(for items: [Food], day: String) -> FoodSaveWarning? {
        guard items.contains(where: { !$0.isPlainWater }) else { return nil }
        let status = logStatus(day)
        let imported = healthFood(day) != nil
        let pending = awaitingSource(day)
        guard imported || pending || status == .fasting else { return nil }
        let after = nutritionAfterSaving(items, day: day)
        let endsFast = status == .fasting && after.status != .fasting
        guard imported || pending || endsFast else { return nil }
        let before = DayNutrition(date: after.date, foods: effectiveFoods(day), status: status)
        return FoodSaveWarning(day: day, replacesHealth: imported, awaitingSource: pending, endsFast: endsFast,
                               before: before.amount(\.kcal), after: after.amount(\.kcal))
    }

    @discardableResult
    func save(_ items: [Food], day: String, movingFrom source: String? = nil) -> Bool {
        guard !items.isEmpty else { return false }
        if let source, source != day {
            guard items.count == 1, let item = items.first,
                  foods(source).contains(where: { $0.id == item.id }),
                  !foods(day).contains(where: { $0.id == item.id }) else {
                error = "This entry could not be moved. Reopen it in the diary."
                return false
            }
        }
        let change = mealUpdate(items, day: day)
        return update { next in
            if let source, source != day {
                next.meals[source]?.removeAll { $0.id == items[0].id }
            }
            next.meals[day] = change.entries
            if change.clearsStatus { next.setException(nil, day: day) }
            for item in items { next.health?.recordFood(item, day: day, decision: next.dayDecisions?[day]) }
        }
    }

    // The caller checks foodSaveWarning before committing the repeat.
    func quickAdd(_ source: Food, day: String) -> Bool {
        let item = RecentFoods.repeatFood(source)
        let previous = state.dayExceptions?[day]
        let priorIDs = (state.meals[day] ?? []).map(\.id)
        guard save([item], day: day) else { return false }
        forgetDeletion()
        deletion = .quickAdd(item, day: day, decision: state.dayDecisions?[day],
                             previousStatus: previous, priorIDs: priorIDs)
        return true
    }

    func delete(_ item: Food, day: String) {
        guard let entries = state.meals[day], let index = entries.firstIndex(where: { $0.id == item.id }) else { return }
        let saved = entries[index]
        let previous = UndoableChange.entry(saved, day: day, index: index, decision: state.dayDecisions?[day],
                                      status: state.dayExceptions?[day])
        guard update({ next in
            next.meals[day]?.remove(at: index)
            next.health?.recordFood(saved, day: day, deleted: true)
        }) else { return }
        forgetDeletion()
        deletion = previous
    }

    func deleteDraft(_ draft: CaptureDraftStore) {
        do {
            guard let removal = try captureDraftStore.stageMealRemoval(draft) else { return }
            forgetDeletion()
            deletion = .draft(removal)
        } catch {
            self.error = "The draft couldn’t be deleted. Try again."
        }
    }

    func discardInterruptedDraftRemovals() {
        guard !readFailed else { return }
        let active: CaptureDraftRemoval?
        if case .draft(let removal) = deletion { active = removal }
        else { active = nil }
        try? captureDraftStore.clearInterruptedMealRemovals(except: active)
    }

    func forgetDeletion() {
        guard deletion != nil else { return }
        if case .draft(let removal) = deletion { try? captureDraftStore.finishMealRemoval(removal) }
        deletion = nil
    }

    func undoDeletion() {
        if case .quickAdd(let item, let day, let decision, let status, let priorIDs) = deletion {
            // Never remove the user's newer edits, including a moved or synced entry.
            guard let index = state.meals[day]?.firstIndex(of: item) else {
                forgetDeletion()
                return
            }
            if update({ next in
                next.meals[day]?.remove(at: index)
                next.health?.recordFood(item, day: day, deleted: true)
                if next.dayDecisions?[day] == decision, next.meals[day]?.map(\.id) == priorIDs {
                    next.setException(status, day: day)
                }
            }) { forgetDeletion() }
            return
        }
        if case .draft(let removal) = deletion {
            do {
                try captureDraftStore.undoMealRemoval(removal)
                deletion = nil
            } catch {
                self.error = "The draft couldn’t be restored. Try again."
            }
            return
        }
        guard case .entry(let food, let day, let index, let decision, let status) = deletion else { return }
        guard !state.meals.values.contains(where: { $0.contains(where: { $0.id == food.id }) }) else {
            forgetDeletion()
            return
        }
        if update({ next in
            let destination = min(index, next.meals[day]?.count ?? 0)
            next.meals[day, default: []].insert(food, at: destination)
            // Never roll back a day decision made after deletion.
            if next.dayDecisions?[day] == decision {
                next.setException(status, day: day)
            }
            next.health?.recordFood(food, day: day, decision: next.dayDecisions?[day])
        }) { forgetDeletion() }
    }

    func setLogStatus(_ status: DayLogStatus?, day: String, overridingFood: Bool = false) {
        switch status {
        case .incomplete?, .recorded?:
            guard hasFood(day) else { return }
        case .fasting?:
            guard overridingFood || !hasFood(day) else { return }
        case .notLogged?, .unresolved?:
            guard !hasFood(day) else { return }
        case nil:
            break
        }
        let exception = status == .recorded || status == .unresolved ? nil : status
        update { $0.setException(exception, day: day) }
    }

    func toggleIncomplete(_ day: String) {
        switch logStatus(day) {
        case .recorded: setLogStatus(.incomplete, day: day)
        case .incomplete: setLogStatus(nil, day: day)
        case .notLogged, .fasting, .unresolved: break
        }
    }
    func setWeight(_ value: Double?, day: String, explicitlyReplacing: Bool = false) {
        // Re-saving an unchanged local field must not supersede a newer Health value.
        if !explicitlyReplacing, value == state.weights[day] || value == weights[day] { return }
        let replacingRemoteOnly = explicitlyReplacing && value == state.weights[day] && value != weights[day]
        let saved = update {
            $0.weights[day] = value
            $0.health?.recordWeight(value, day: day)
        }
        if saved && replacingRemoteOnly { localRevision += 1 }
    }
    @discardableResult
    func preparePlan(today: String) -> Bool {
        guard weeklyPlan?.didSetFibreDefault != true else { return true }
        guard validPlanDate(today) else { return false }
        var plan = weeklyPlan ?? initialPlan(today: today, settings: settings)
        var targets = plan.targets(on: today) ?? initialTargets(today: today, settings: settings)
        if targets.macros?.fiber == nil {
            var macros = targets.macros ?? MacroTargets()
            macros.fiber = NutrientGuide.dailyFibreGrams
            targets.macros = macros
            plan.setTargets(targets, on: today)
        }
        plan.didSetFibreDefault = true
        return update(initializingPlan: true) { next in
            next.weeklyPlan = plan
            next.settings.macroTargets = targets.macros
            next.settings.reviewWeekday = resolvedWeekday(settings, today: today)
        }
    }

    #if DEBUG
    func makeReviewDueForTesting(today: String) {
        guard preparePlan(today: today) else { return }
        _ = update { $0.weeklyPlan?.nextReviewDay = today }
    }
    #endif

    func targets(on day: String) -> DailyTargets? {
        guard WeeklyPlan.isValidDay(day) else { return nil }
        return weeklyPlan?.targets(on: day)
    }

    private var reviewCache: (revision: UInt64, day: String, proposal: WeeklyProposal)?

    func weeklyProposal(today: String) -> WeeklyProposal {
        if let cache = reviewCache, cache.revision == stateRevision, cache.day == today { return cache.proposal }
        guard WeeklyPlan.isValidDay(today) else {
            return WeeklyProposal(current: DailyTargets(), suggested: DailyTargets(),
                                  coach: CoachResult(explanation: "Choose a valid review date."),
                                  nutritionDays: 0, weightDays: 0, unresolvedDays: [], incompleteDays: [],
                                  canAdapt: false, macroMessage: "Your existing macro targets are unchanged.")
        }
        let calories = coachCalories(through: today)
        let weights = weights
        let coach = Coach.result(weights: weights, calories: calories, settings: settings, today: today)
        let current = weeklyPlan?.targets(on: today) ?? initialTargets(today: today, settings: settings)
        let days = (-7..<0).map { offset in
            Day.key(Day.calendar.date(byAdding: .day, value: offset, to: Day.date(today))!)
        }
        let nutritionDays = days.filter { day in
            calories[day].map { $0.isFinite && (0...20_000).contains($0) } ?? false
        }.count
        let weightDays = days.filter { day in
            weights[day].map { Coach.weightRange.contains($0) } ?? false
        }.count
        var proposal = WeeklyProposal(current: current, suggested: current, coach: coach,
                                      nutritionDays: nutritionDays, weightDays: weightDays,
                                      unresolvedDays: days.filter { logStatus($0) == .unresolved },
                                      incompleteDays: days.filter { logStatus($0) == .incomplete || (logStatus($0) == .recorded && calories[$0] == nil) },
                                      canAdapt: coach.isAdaptive && coach.target != nil,
                                      macroMessage: "Your existing macro targets are unchanged.",
                                      referenceKg: ProteinBasis.referenceKg(weights: weights, today: today),
                                      assessment: settings.weightRange?.assessment(weights: weights, today: today))
        proposal.evaluate(settings: settings, plan: weeklyPlan, today: today)
        reviewCache = (stateRevision, today, proposal)
        return proposal
    }

    @discardableResult
    func finishWeeklyReview(_ decision: WeeklyReviewDecision, targets: DailyTargets? = nil, today: String,
                            configuration: CoachSettings? = nil, recordReview: Bool = true) -> Bool {
        commitPlan(decision, targets: targets, today: today, configuration: configuration,
                   action: recordReview ? .review : .edit)
    }

    // Start from the exact preview. Blank targets, including an omitted fibre goal,
    // must remain blank when the diary later prepares its first dashboard.
    @discardableResult
    func startInitialPlan(targets: DailyTargets, today: String, configuration: CoachSettings) -> Bool {
        commitPlan(.apply, targets: targets, today: today, configuration: configuration,
                   action: .edit, onboarding: true)
    }

    private enum PlanAction { case review, edit, automatic, monitor, beginReturn, endReturn }

    private func commitPlan(_ decision: WeeklyReviewDecision, targets: DailyTargets? = nil, today: String,
                            configuration: CoachSettings? = nil, action: PlanAction, onboarding: Bool = false) -> Bool {
        guard validPlanDate(today) else { return false }
        var chosen = decision == .apply ? configuration ?? settings : settings
        let proposal = weeklyProposal(today: today)
        if decision == .apply, action == .review, proposal.review.returning {
            error = "Stop the temporary adjustment before changing your regular targets."
            return false
        }
        if decision == .apply, action == .review, targets == nil, proposal.review.macroConflict {
            error = proposal.macroMessage
            return false
        }
        let applied = decision == .keep ? proposal.current : targets ?? proposal.suggested
        guard applied.isValid else {
            error = "Enter calories from 1,500 to 5,000 and macro targets from 0 to 1,000 g, or leave a field empty."
            return false
        }
        let resetGoal = chosen.goal != settings.goal || chosen.goalWeight != settings.goalWeight ||
            chosen.maintenanceWeight != settings.maintenanceWeight || chosen.tolerance != settings.tolerance ||
            chosen.targetDate != settings.targetDate || chosen.manualTargets != settings.manualTargets
        if chosen.targetDate == nil {
            chosen.startDay = nil
            chosen.startWeight = nil
        } else if resetGoal || chosen.startDay == nil {
            chosen.startDay = today
            chosen.startWeight = chosen.planningWeight?.value(on: today, reference: proposal.referenceKg) ?? proposal.referenceKg
        } else if action == .review, decision == .apply, let pace = proposal.review.pace,
                  WeightEquation.paceRange.contains(pace) {
            chosen.rate = pace
        }
        guard validConfiguration(chosen) else {
            error = "Check your weight goal, pace, maintenance calories and review day."
            return false
        }
        // Frozen grams can survive unrelated edits or the end of a temporary adjustment.
        if decision == .apply, action != .endReturn, let basis = applied.proteinBasis,
           (basis != proposal.current.proteinBasis ||
                (action == .review && basis != proposal.suggested.proteinBasis && chosen.lockedMacros?.contains(.protein) != true)),
           !(action == .edit && basis == weeklyPlan?.temporaryReturn?.original.proteinBasis),
           proposal.proteinBasis(rate: basis.rate) != basis {
            error = "Check the latest weight and protein target in Weekly review before applying."
            return false
        }
        let weekday = resolvedWeekday(chosen, today: today)
        var plan = weeklyPlan ?? initialPlan(today: today, settings: chosen)
        var context = proposal.review
        context.auto = action == .automatic
        plan.undoDay = context.auto && proposal.current != applied ? today : nil
        if resetGoal { plan.monitoring = nil }
        if action == .monitor || action == .beginReturn {
            guard let assessment = proposal.assessment, assessment.status == .outside,
                  let episode = assessment.episodeStart, let side = assessment.side,
                  let end = Day.calendar.date(byAdding: .day, value: 14, to: Day.date(today)) else { return false }
            if action == .monitor {
                plan.monitoring = MonitoringPeriod(episode: episode, side: side, until: Day.key(end))
                context.snoozedUntil = Day.key(end)
            } else {
                plan.temporaryReturn = TemporaryReturn(started: today, original: proposal.current, side: side, until: Day.key(end))
                context.returnEnd = Day.key(end)
                context.returning = true
                plan.monitoring = nil
            }
        } else if action == .endReturn || action == .edit || resetGoal || (decision == .apply && applied != proposal.current) {
            plan.temporaryReturn = nil
        }
        if decision == .apply && action != .beginReturn && action != .endReturn &&
            (resetGoal || applied.calories != proposal.current.calories || plan.acceptedBurn == nil) {
            plan.acceptedBurn = proposal.coach.supportedExpenditure.map { Int($0.rounded()) } ?? chosen.baseline
        }
        // A late launch must not extend a temporary adjustment past its agreed end.
        let effective = action == .endReturn ? min(today, weeklyPlan?.temporaryReturn?.until ?? today) : today
        plan.setTargets(applied, on: effective)
        if action != .edit {
            plan.reviews.append(WeeklyReviewRecord(day: today, decision: decision, previous: proposal.current,
                proposed: action == .beginReturn || action == .endReturn ? applied : proposal.suggested,
                applied: applied, manualOverride: action == .review && decision == .apply && targets != nil && targets != proposal.suggested,
                coach: proposal.coach, nutritionDays: proposal.nutritionDays, weightDays: proposal.weightDays,
                unresolvedDays: proposal.unresolvedDays, incompleteDays: proposal.incompleteDays,
                canAdapt: proposal.canAdapt, macroMessage: proposal.macroMessage, context: context))
        }
        let startsAutomatic = chosen.automatic == true && settings.automatic != true
        if action != .edit || weekday != settings.reviewWeekday || resetGoal || startsAutomatic {
            plan.nextReviewDay = WeeklyPlan.nextReviewDay(after: today, weekday: weekday)
        }
        if onboarding { plan.didSetFibreDefault = true }
        return update { next in
            if onboarding && next.cloud?.owner == nil {
                var index = next.cloud ?? CloudIndex()
                index.checkInitialPlan = true
                next.cloud = index
            }
            next.weeklyPlan = plan
            next.settings = chosen
            next.settings.reviewWeekday = weekday
            if decision == .apply { next.settings.macroTargets = applied.macros }
        }
    }

    /// Called on foreground, day and diary changes. Reopening the app cannot apply a second adjustment.
    @discardableResult
    func processPlan(today: String, canUseEstimates: Bool = true) -> Bool {
        guard !readFailed, let plan = weeklyPlan, plan.didSetFibreDefault == true,
              settings.manualTargets != true, settings.weightRange != nil, WeeklyPlan.isValidDay(today) else { return false }
        if let temporary = plan.temporaryReturn {
            if today >= temporary.until { return endReturn(today: today) }
            guard canUseEstimates else { return false }
            let assessment = weeklyProposal(today: today).assessment
            let newEpisode = assessment?.episodeStart.map { $0 > temporary.started } ?? false
            guard newEpisode || assessment?.side != temporary.side else { return false }
            return endReturn(today: today)
        }
        guard canUseEstimates, settings.automatic == true, plan.isReviewDue(on: today) else { return false }
        let proposal = weeklyProposal(today: today)
        guard proposal.assessment?.status == .within, proposal.canAdapt, proposal.current.calories != nil,
              !proposal.review.macroConflict, proposal.coach.supportedExpenditure != nil else { return false }
        let changed = proposal.current != proposal.suggested
        return commitPlan(changed ? .apply : .keep, today: today, action: .automatic)
    }

    func canUndoAutomatic(today: String) -> Bool {
        guard let plan = weeklyPlan, plan.undoDay == today, let last = plan.reviews.last,
              last.day == today, last.context?.auto == true, last.context?.undone == false,
              last.applied != last.previous, last.applied == plan.targets(on: today) else { return false }
        return true
    }

    @discardableResult
    func undoAutomatic(today: String) -> Bool {
        guard canUndoAutomatic(today: today), validPlanDate(today),
              var plan = weeklyPlan, let last = plan.reviews.last, last.previous.isValid else { return false }
        plan.setTargets(last.previous, on: today)
        plan.reviews[plan.reviews.count - 1].context?.undone = true
        plan.acceptedBurn = last.context?.previousBurn
        plan.undoDay = nil
        return update { next in
            next.settings.macroTargets = last.previous.macros
            next.weeklyPlan = plan
        }
    }

    @discardableResult
    func beginReturn(today: String) -> Bool {
        guard let targets = weeklyProposal(today: today).review.returnTargets else { return false }
        return commitPlan(.apply, targets: targets, today: today, action: .beginReturn)
    }

    @discardableResult
    func keepMonitoring(today: String) -> Bool {
        guard weeklyPlan?.temporaryReturn == nil else { return false }
        return commitPlan(.keep, today: today, action: .monitor)
    }

    @discardableResult
    func endReturn(today: String) -> Bool {
        guard let original = weeklyPlan?.temporaryReturn?.original else { return false }
        return commitPlan(.apply, targets: original, today: today, action: .endReturn)
    }

    func reviewNotice(today: String) -> ReviewNotice? {
        guard let plan = weeklyPlan, settings.manualTargets != true, plan.temporaryReturn == nil else { return nil }
        let due = plan.isReviewDue(on: today)
        if settings.weightRange != nil {
            let proposal = weeklyProposal(today: today)
            if proposal.assessment?.status == .outside, proposal.review.snoozedUntil == nil {
                let above = proposal.assessment?.side == .above
                return ReviewNotice(title: above ? "Above your weight range" : "Below your weight range",
                                    detail: "Your 7-day average is outside the range. Review options.")
            }
            if canUndoAutomatic(today: today), let last = plan.reviews.last,
               let old = last.previous.calories, let new = last.applied.calories {
                return ReviewNotice(title: "Daily targets updated", detail: "\(old) → \(new) kcal · Details and undo",
                                    needsAttention: false, showsTargetChange: true)
            }
            return nil
        }
        guard due, settings.goal != .maintain || plan.targets(on: today)?.calories != nil else { return nil }
        let proposal = weeklyProposal(today: today)
        if proposal.coach.goalReached {
            return ReviewNotice(title: "Goal reached", detail: "Review your next goal or maintain this weight.")
        }
        if proposal.review.dateProblem != nil {
            return ReviewNotice(title: "Review your target date", detail: "Your plan needs a new date or pace.")
        }
        if let old = proposal.current.calories, let new = proposal.suggested.calories, old != new {
            return ReviewNotice(title: "Weekly review", detail: "\(old) → \(new) kcal · See why and decide",
                                showsTargetChange: true)
        }
        if proposal.review.macroConflict {
            return ReviewNotice(title: "Review your macros", detail: "Check the proposed calories and locked amounts.")
        }
        // Leave routine reviews available in Progress without interrupting Today.
        return ReviewNotice(title: "Weekly review", detail: "Your targets are unchanged. See the details.",
                            needsAttention: !proposal.canAdapt, showOnToday: false)
    }

    func goalCalories(for value: CoachSettings, today: String) -> Int? {
        let current = targets(on: today)?.calories
        let changed = value.goal != settings.goal || value.rate != settings.rate ||
            value.baseline != settings.baseline || value.goalWeight != settings.goalWeight
        guard changed || weeklyPlan == nil else { return current }
        return initialTargets(today: today, settings: value).calories ?? current
    }

    private func validConfiguration(_ value: CoachSettings) -> Bool {
        DailyTargets(calories: value.baseline, macros: value.macroTargets).isValid &&
        value.rate.isFinite && (value.goal == .maintain || (0.1...0.4).contains(value.rate)) &&
        (value.goalWeight.map { Coach.weightRange.contains($0) } ?? true) &&
        (value.maintenanceWeight.map { Coach.weightRange.contains($0) && value.goal == .maintain } ?? true) &&
        (value.tolerance.map { (0.1...2.0).contains($0) } ?? true) &&
        (value.targetDate.map { deadline in
            guard let start = value.startDay, let kg = value.startWeight else { return false }
            return value.goal != .maintain && value.goalWeight != nil && WeeklyPlan.isValidDay(start) &&
                WeeklyPlan.isValidDay(deadline) && deadline > start && Coach.weightRange.contains(kg)
        } ?? true) &&
        (value.planningWeight.map { plan in
            WeeklyPlan.isValidDay(plan.day) && Coach.weightRange.contains(plan.kg) &&
                (plan.reference.map { Coach.weightRange.contains($0) } ?? true)
        } ?? true) &&
        (value.reviewWeekday.map { (1...7).contains($0) } ?? true)
    }

    @discardableResult
    func setSettings(_ value: CoachSettings, today: String = Day.key(.now), suggestion: MacroSuggestion? = nil) -> Bool {
        guard validPlanDate(today) else { return false }
        guard validConfiguration(value) else {
            error = "Check the calorie, macro, weight, pace and review day values before saving."
            return false
        }
        var value = value
        value.reviewWeekday = resolvedWeekday(value, today: today)
        var plan = weeklyPlan ?? initialPlan(today: today, settings: value)
        var targets = plan.targets(on: today) ?? DailyTargets()
        targets.calories = goalCalories(for: value, today: today)
        if value.macroTargets != settings.macroTargets {
            if value.macroTargets?.protein != targets.macros?.protein { targets.proteinBasis = nil }
            targets.macros = value.macroTargets
        }
        if let suggestion {
            guard suggestion.protein == targets.macros?.protein,
                  suggestion.basis == nil || suggestion.basis?.usedKg == ProteinBasis.referenceKg(weights: weights, today: today) else {
                error = "Your weight or protein target changed. Check the suggestion again."
                return false
            }
            // An explicit fixed split also replaces a rate that yields the same grams.
            targets.proteinBasis = suggestion.basis
        }
        plan.undoDay = nil
        if value.goal != settings.goal || value.maintenanceWeight != settings.maintenanceWeight || targets != plan.targets(on: today) {
            plan.temporaryReturn = nil
            plan.monitoring = nil
        }
        plan.setTargets(targets, on: today)
        if value.reviewWeekday != settings.reviewWeekday {
            plan.nextReviewDay = WeeklyPlan.nextReviewDay(after: today, weekday: value.reviewWeekday!)
        }
        return update { next in
            next.settings = value
            next.weeklyPlan = plan
        }
    }

    private func validPlanDate(_ today: String) -> Bool {
        guard WeeklyPlan.isValidDay(today) else {
            error = "Choose a valid date for your plan."
            return false
        }
        let latestDecision = ((weeklyPlan?.snapshots.map(\.effectiveDay) ?? []) +
                              (weeklyPlan?.reviews.map(\.day) ?? [])).max()
        guard latestDecision.map({ today >= $0 }) ?? true else {
            error = "Plan changes must be on or after your latest saved decision."
            return false
        }
        return true
    }

    private func resolvedWeekday(_ settings: CoachSettings, today: String) -> Int {
        if let weekday = settings.reviewWeekday, (1...7).contains(weekday) { return weekday }
        if let weekday = state.settings.reviewWeekday, (1...7).contains(weekday) { return weekday }
        return WeeklyPlan.weekday(on: today)
    }

    private func initialTargets(today: String, settings: CoachSettings) -> DailyTargets {
        let coach = Coach.result(weights: weights, calories: coachCalories(through: today), settings: settings, today: today)
        let macros = DailyTargets(macros: settings.macroTargets).isValid ? settings.macroTargets : nil
        return DailyTargets(calories: coach.target, macros: macros)
    }

    private func initialPlan(today: String, settings: CoachSettings) -> WeeklyPlan {
        WeeklyPlan(snapshots: [TargetSnapshot(effectiveDay: today, targets: initialTargets(today: today, settings: settings))],
                   reviews: [], nextReviewDay: WeeklyPlan.nextReviewDay(after: today, weekday: resolvedWeekday(settings, today: today)))
    }

    func setHealthSettings(_ value: HealthSettings) {
        guard value != healthSettings else { return }
        update { next in
            var health = next.health ?? HealthState()
            let oldSettings = health.settings
            health.settings = value
            if value.enabled { health.reconnect() }
            if !value.enabled || !value.readWeight { health.history?.anchors[.weight] = nil }
            if !value.enabled || !value.readNutrition {
                for metric in HealthMetric.nutrition { health.history?.anchors[metric] = nil }
            }
            if !value.shareDayLabels { health.forgetRemoteChanges() }
            if !value.syncAinsi {
                health.deviceSamples = nil
                health.deviceSnapshotDate = nil
            }
            let exportChanged = !oldSettings.enabled || !oldSettings.writeNutrition ||
                oldSettings.syncAinsi != value.syncAinsi || oldSettings.shareDayLabels != value.shareDayLabels
            if value.enabled, value.writeNutrition, exportChanged {
                for (day, meals) in next.meals {
                    if next.dayDecisions?[day] == nil, let status = next.dayExceptions?[day] {
                        next.applyDecision(HealthDayDecision(status: status, after: nil), day: day)
                    }
                    for food in meals { health.recordFood(food, day: day, decision: next.dayDecisions?[day]) }
                }
            }
            if value.enabled, value.writeWeight, !oldSettings.enabled || !oldSettings.writeWeight {
                let remote = health.weightsByDay
                for (day, weight) in next.weights where remote[day]?.syncID == nil {
                    health.recordWeight(weight, day: day)
                }
            }
            next.health = health
            next.clearEmptyDayDecisionsForImports(previous: state)
        }
    }

    @discardableResult
    func applyAinsiSnapshot(_ samples: [HealthSample], at date: Date) -> Bool {
        update { next in
            guard var health = next.health, health.settings.enabled, health.settings.syncAinsi else { return }
            guard health.deviceSnapshotDate.map({ $0 <= date }) ?? true else { return }
            let priorDays = health.deviceMeals
            let local = Set(next.meals.values.joined().map { "food." + $0.id.uuidString + ".energy" })
            let index = next.cloud
            let visible = samples.filter { !local.contains($0.syncID ?? "") && (index?.owner == nil || index?.owns($0) != true) }
            health.replaceDeviceSamples(visible, at: date)
            var labelled = Set<String>()
            for sample in samples where health.settings.shareDayLabels && health.settings.readNutrition && sample.metric == .energy {
                guard let meal = sample.meal, let change = meal.decision,
                      change.isValid, sample.syncVersion.map({ $0 > 0 }) == true,
                      Day.key(Day.date(meal.day)) == meal.day else { continue }
                labelled.insert(meal.day)
                guard change.isNewer(than: next.dayDecisions?[meal.day]) else { continue }
                next.applyDecision(change, day: meal.day)
            }
            next.health = health
            for day in health.deviceMeals.keys where priorDays[day] == nil && next.meals[day]?.allSatisfy(\.isPlainWater) != false && !labelled.contains(day) {
                if next.dayExceptions?[day]?.isEmptyDayDecision == true { next.setException(nil, day: day) }
            }
        }
    }

    func invalidateHealthAnchors() -> Bool {
        guard state.health?.history?.anchors.isEmpty == false else { return true }
        return update { $0.health?.history?.anchors = [:] }
    }

    @discardableResult
    func applyHealthSnapshot(_ samples: [HealthSample], at date: Date, history: HealthHistory? = nil) -> Bool {
        update { next in
            guard var health = next.health, health.settings.enabled,
                  health.snapshotDate.map({ $0 <= date }) ?? true else { return }
            if let history, health.history == history && health.samples == samples { return }
            // Upgrading can surface an old app that wasn't in the 90-day window.
            // Keep the single source already in use if it still owns all recent meals.
            if health.history == nil, let history, !history.archive.isEmpty,
               health.settings.readNutrition, health.settings.nutritionSourceID == nil,
               health.sources.count == 1, let prior = health.sources.first?.id,
               history.archive.keys.contains(where: { $0 != prior }),
               Set(samples.lazy.filter { $0.metric != .weight }.map(\.sourceID)) == [prior] {
                health.settings.nutritionSourceID = prior
            }
            health.samples = history == nil ? HealthSample.normalized(samples) : samples
            health.history = history
            health.snapshotDate = date
            next.health = health
            next.clearEmptyDayDecisionsForImports(previous: state)
        }
    }

    @discardableResult
    func acknowledgeHealthWrite(_ write: HealthWrite) -> Bool {
        acknowledgeHealthWrites([write])
    }

    @discardableResult
    func acknowledgeHealthWrites(_ writes: [HealthWrite]) -> Bool {
        guard !writes.isEmpty else { return true }
        return update { next in
            for write in writes { next.health?.acknowledge(write) }
        }
    }

    // The only main-actor file operation on the normal batch path is the atomic rename.
    // If a user edits while encoding, rebase the acknowledgements on the new state.
    static let healthBatchSize = 256
    func persistHealthBatch(_ writes: [HealthWrite]) async -> Bool {
        guard !writes.isEmpty else { return true }
        guard !readFailed, state.health != nil else { return false }
        for _ in 0..<2 {
            let revision = stateRevision
            let snapshot = state
            do {
                let (next, replacement) = try await Task.detached(priority: .utility) { [url] in
                    var next = snapshot
                    for write in writes { next.health?.acknowledge(write) }
                    return (next, try Self.stage(next, at: url))
                }.value
                defer { try? FileManager.default.removeItem(at: replacement.deletingLastPathComponent()) }
                guard stateRevision == revision else { continue }
                try publish(replacement)
                state = next
                return true
            } catch {
                self.error = "Changes couldn't be saved. Check the available storage."
                return false
            }
        }
        return acknowledgeHealthWrites(writes)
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
