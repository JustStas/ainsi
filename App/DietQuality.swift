import Foundation

enum QualityMetric: String, CaseIterable, Identifiable {
    case produce, fibre, salt, freeSugar, saturated
    case fish, oilyFish, redMeat, processedMeat, grains, legumes, nuts, plants
    case calcium, potassium, iron, magnesium, vitaminD, b12
    case juice, sugaryDrinks, alcohol, caffeine, processedEnergy
    var id: String { rawValue }

    enum Guide {
        case minimum(Double), maximum(Double), varies(Double, Double), less, context
    }
    struct Spec {
        let name, unit, target: String
        let guide: Guide
        let key: MealSchema.QualityKey?
        init(_ name: String, _ unit: String, _ target: String, _ guide: Guide, _ key: MealSchema.QualityKey? = nil) {
            self.name = name
            self.unit = unit
            self.target = target
            self.guide = guide
            self.key = key
        }
    }

    var weekly: Bool { [.fish, .oilyFish, .redMeat, .processedMeat, .alcohol, .plants].contains(self) }
    static let core: [Self] = [.produce, .fibre, .salt, .freeSugar, .saturated]
    var spec: Spec {
        switch self {
        case .produce: Spec("Fruit & veg", "portions", "At least 5 portions", .minimum(400))
        case .fibre: Spec("Fibre", "g", "At least 30 g", .minimum(30))
        case .salt: Spec("Salt", "g", "Up to 6 g", .maximum(6), .sodiumMg)
        case .freeSugar: Spec("Free sugars", "g", "Up to 30 g", .maximum(30), .freeSugarsG)
        case .saturated: Spec("Saturated fat", "%", "Up to 10% of energy", .maximum(10), .saturatedFatG)
        case .fish: Spec("Fish", "g", "At least 280 g", .minimum(280), .fishG)
        case .oilyFish: Spec("Oily fish", "g", "Include 140 g", .minimum(140), .oilyFishG)
        case .redMeat: Spec("Red meat", "g", "Up to 500 g cooked", .maximum(500), .redMeatG)
        case .processedMeat: Spec("Processed meat", "g", "As little as possible", .less, .processedMeatG)
        case .grains: Spec("Whole grains", "g", "At least 90 g dry", .minimum(90), .wholeGrainsG)
        case .legumes: Spec("Pulses", "g", "Include regularly", .context, .legumesG)
        case .nuts: Spec("Nuts", "g", "Aim for 20–30 g", .minimum(20), .nutsG)
        case .plants: Spec("Plant variety", "types", "More variety", .context)
        case .calcium: Spec("Calcium", "mg", "Aim for 700 mg", .minimum(700), .calciumMg)
        case .potassium: Spec("Potassium", "mg", "Aim for 3,500 mg", .minimum(3500), .potassiumMg)
        case .iron: Spec("Iron", "mg", "8.7 or 14.8 mg", .varies(8.7, 14.8), .ironMg)
        case .magnesium: Spec("Magnesium", "mg", "270 or 300 mg", .varies(270, 300), .magnesiumMg)
        case .vitaminD: Spec("Vitamin D", "µg", "Aim for 10 µg", .minimum(10), .vitaminDUg)
        case .b12: Spec("Vitamin B12", "µg", "Aim for 1.5 µg", .minimum(1.5), .vitaminB12Ug)
        case .juice: Spec("Juice & smoothies", "ml", "Up to 150 ml", .maximum(150), .juiceMl)
        case .sugaryDrinks: Spec("Sugary drinks", "ml", "Limit where possible", .less, .sugaryDrinksMl)
        case .alcohol: Spec("Alcohol", "units", "Up to 14 UK units", .maximum(14), .alcoholUnits)
        case .caffeine: Spec("Caffeine", "mg", "Up to 400 mg", .maximum(400), .caffeineMg)
        case .processedEnergy: Spec("Ultra-processed", "%", "Share of energy", .context, .ultraProcessedKcal)
        }
    }
}

struct QualityRow: Identifiable {
    let metric: QualityMetric
    let value: Double?
    let estimated, partial: Bool
    var daysWithData = 0
    // Allows the summary to express saturated fat in grams without changing
    // the share used for scoring or including days without a reading.
    var averageEnergy: Double?
    var id: QualityMetric { metric }
    var isEstimatedZero: Bool { value == 0 && estimated }

    enum Status: String {
        case met = "Met", within = "Within limit", high = "Over", low = "Below", varies = "Depends", limit = "Limit"
        case missing = "No data", partial = "Partial", context = "For context"
    }

    var status: Status {
        guard let value else { return .missing }
        if partial {
            if case .maximum(let limit) = metric.spec.guide, value > limit { return .high }
            return .partial
        }
        switch metric.spec.guide {
        case .maximum(let target): return value > target ? .high : .within
        case .minimum(let target): return value < target ? .low : .met
        case .varies(let low, let high): return value < low ? .low : value >= high ? .met : .varies
        case .less: return value > 0 ? .limit : .within
        case .context: return .context
        }
    }

    var points: Double? {
        guard let value, !partial else { return nil }
        switch metric.spec.guide {
        case .minimum(let target): return min(1, value / target) * 20
        case .maximum(let target): return min(1, max(0, 2 - value / target)) * 20
        default: return nil
        }
    }
}

struct QualityReport {
    struct Point: Identifiable {
        let date: Date
        let components: [QualityMetric: Double]
        var score: Double { QualityMetric.core.reduce(0) { $0 + (components[$1] ?? 0) } }
        let segment: Int
        var id: Date { date }
    }
    let points: [Point]
    let recorded: Int
    let window: Int
    private let rows: [QualityMetric: QualityRow]
    struct Contribution {
        let loss: Double
        let affected: [Date]
    }

    // Keep each component paired with its scored day. Applying the daily
    // limits to period averages would allow low days to cancel high days.
    func contribution(_ metric: QualityMetric) -> Contribution? {
        guard !points.isEmpty, QualityMetric.core.contains(metric) else { return nil }
        var loss = 0.0
        var affected = [Date]()
        for point in points {
            guard let earned = point.components[metric], earned < 20 else { continue }
            loss += 20 - earned
            affected.append(point.date)
        }
        return Contribution(loss: loss / Double(points.count), affected: affected)
    }

    var average: Double? {
        points.isEmpty ? nil : points.reduce(0) { $0 + $1.score } / Double(points.count)
    }
    var score: Int? { average.map { Int($0.rounded()) } }
    var displayScore: String? { average.map(Self.scoreText) }
    static func scoreText(_ value: Double) -> String {
        if value < 100 && value.rounded() == 100 { return "<100" }
        if value > 0 && value.rounded() == 0 { return "<1" }
        return String(Int(value.rounded()))
    }
    func row(_ metric: QualityMetric) -> QualityRow { rows[metric]! }

    init(days: [DayNutrition]) {
        window = days.count
        let eligible = days.filter { $0.status == .recorded && !$0.foods.isEmpty }
        recorded = eligible.count
        var history = [Point]()
        var segment = 0
        var daily = [[QualityMetric: QualityRow]]()
        for day in days {
            guard day.status == .recorded, !day.foods.isEmpty else { segment += 1; continue }
            let values = Dictionary(uniqueKeysWithValues: QualityMetric.allCases.map { ($0, Self.sum($0, day.foods)) })
            daily.append(values)
            let components = values.filter { QualityMetric.core.contains($0.key) }.compactMapValues(\.points)
            guard components.count == QualityMetric.core.count else { segment += 1; continue }
            history.append(Point(date: day.date, components: components, segment: segment))
        }
        points = history
        let count = days.count
        rows = Dictionary(uniqueKeysWithValues: QualityMetric.allCases.map { metric in
            let readings = daily.compactMap { $0[metric] }
            let values = readings.compactMap(\.value)
            // A missing day is excluded from daily averages. A partially
            // measured day still contributes a lower bound.
            var partial = readings.contains { $0.value != nil && $0.partial } ||
                (metric.weekly && (values.count < readings.count || eligible.count < max(7, count)))
            var result: Double?
            var averageEnergy: Double?
            if !values.isEmpty {
                if metric == .plants {
                    // Keep whole-week reports unchanged. For 3M and 1Y use
                    // rolling weeks so the final 6 or 1 days aren't a full week.
                    let step = count.isMultiple(of: 7) ? 7 : 1
                    let sets = stride(from: 0, through: max(0, count - 7), by: step).map { start in
                        Set(days[start..<min(start + 7, count)].filter { $0.status == .recorded }
                            .flatMap(\.foods).flatMap { $0.plantFoods ?? [] })
                    }
                    result = Double(sets.reduce(0) { $0 + $1.count }) / Double(sets.count)
                } else if metric.weekly {
                    result = values.reduce(0,+) / max(1, Double(count) / 7)
                } else if metric == .saturated || metric == .processedEnergy {
                    let known = readings.indices.filter { readings[$0].value != nil }
                    let energies = known.map { eligible[$0].foods.total(\.kcal).value }
                    let energy = energies.reduce(0,+)
                    // Pair each percentage with the calories from that same day.
                    if energy > 0 {
                        if metric == .saturated { averageEnergy = energy / Double(values.count) }
                        result = zip(values, energies).reduce(0) { $0 + $1.0 * $1.1 } / energy
                    }
                } else {
                    result = values.reduce(0,+) / Double(values.count)
                }
            }
            if result == nil { partial = false }
            let estimated = readings.contains { $0.value != nil && $0.estimated }
            return (metric, QualityRow(metric: metric, value: result,
                                       estimated: estimated, partial: partial, daysWithData: values.count,
                                       averageEnergy: averageEnergy))
        })
    }

    static func sum(_ metric: QualityMetric, _ foods: [Food]) -> QualityRow {
        var estimated = false, partial = false, known = false
        var total = 0.0
        func add(_ value: Double?, _ food: Food, estimate: Bool) {
            guard let value, value.isFinite, value >= 0 else { partial = true; return }
            known = true
            estimated = estimated || estimate
            total += value * food.multiplier
        }
        func read(_ key: MealSchema.QualityKey, _ food: Food) -> Double? {
            let entry = food.nutrients[key]
            estimated = estimated || entry?.estimated == true
            return entry?.value
        }
        if metric == .plants {
            let lists = foods.compactMap(\.plantFoods)
            return QualityRow(metric: metric, value: lists.isEmpty ? nil : Double(Set(lists.joined()).count),
                              estimated: true, partial: lists.count < foods.count)
        }
        var pulses = 0.0, juice = 0.0
        for food in foods {
            if metric == .produce {
                add(read(.fruitVegG, food), food, estimate: false)
                if let g = read(.legumesG, food) { pulses += g * food.multiplier; known = true } else { partial = true }
                if let ml = read(.juiceMl, food) { juice += ml * food.multiplier; known = true } else { partial = true }
            } else if metric == .fibre {
                // Fibre is a nullable field outside the sparse quality array.
                // It can also arrive after the energy sample from Apple Health.
                let fibre = food.nutrients[\.fiber]
                add(fibre?.value, food, estimate: fibre?.estimated == true)
            } else if let key = metric.spec.key {
                add(read(key, food), food, estimate: false)
            }
        }
        if metric == .produce { total += min(80, pulses) + min(150, juice) * 80 / 150 }
        if metric == .salt { total /= SaltEquivalent.sodiumMgPerGram }
        if metric == .saturated || metric == .processedEnergy {
            let kcal = foods.total(\.kcal)
            if kcal.complete && kcal.value > 0 {
                total *= (metric == .saturated ? 900 : 100) / kcal.value
                // An estimated denominator cannot change an explicitly recorded zero.
                if total > 0 && foods.contains(where: { $0.isEstimated("kcal") }) { estimated = true }
            } else { known = false }
        }
        return QualityRow(metric: metric, value: known && total.isFinite ? total : nil, estimated: estimated, partial: partial)
    }
}

/// One reading per nutrient, in the original serving units. Older diaries and
/// Health snapshots store published values and sparse estimates separately.
struct FoodNutrients {
    struct Reading {
        let value: Double
        let estimated: Bool
        var isLowerBound = false
    }

    let food: Food

    subscript(_ key: MealSchema.QualityKey) -> Reading? {
        if key == .sodiumMg, let value = food.sodium { return Reading(value: value, estimated: false) }
        if key == .saturatedFatG, let value = food.saturatedFat { return Reading(value: value, estimated: false) }
        if let value = food.publishedQuality?[key.rawValue] { return Reading(value: value, estimated: false) }
        guard food.rejectedQuality?.contains(key.rawValue) != true, let analysis = food.quality else { return nil }
        // A completed analysis lists only nonzero amounts.
        return Reading(value: analysis[key.rawValue] ?? 0, estimated: true)
    }

    subscript(_ field: KeyPath<Food, Double?>) -> Reading? {
        if field == \.saturatedFat { return self[.saturatedFatG] }
        if field == \.sodium { return self[.sodiumMg] }
        // Free sugars are part of total sugars. A zero for free sugars
        // tells us nothing about the amount of other sugars.
        if field == \.sugars, food.sugars == nil, let free = self[.freeSugarsG], free.value > 0 {
            return Reading(value: free.value, estimated: free.estimated, isLowerBound: true)
        }
        guard let value = food[keyPath: field] else { return nil }
        let name = Food.primaryFields.first { $0.value == field }?.field
        return Reading(value: value, estimated: name.map(food.isEstimated) ?? false)
    }
}

extension Food {
    var nutrients: FoodNutrients { FoodNutrients(food: self) }

    // Clearing an override must not resurrect an older estimate or imply zero.
    mutating func clearAlternateValues(for key: MealSchema.QualityKey) {
        quality?[key.rawValue] = nil
        publishedQuality?[key.rawValue] = nil
        if publishedQuality?.isEmpty == true { publishedQuality = nil }
        if quality != nil && rejectedQuality?.contains(key.rawValue) != true {
            rejectedQuality = (rejectedQuality ?? []) + [key.rawValue]
        }
    }

    /// Omission is meaningful only after successful analysis. A rejected amount stays
    /// unknown until the user or a subsequent analysis supplies a valid replacement.
    mutating func revalidateQuality() {
        var rejected = Set(rejectedQuality ?? [])
        func reject(_ key: MealSchema.QualityKey, over limit: Double?) {
            guard let limit else { return }
            if let amount = quality?[key.rawValue], amount > limit + 1e-8 {
                quality?[key.rawValue] = nil
                rejected.insert(key.rawValue)
            }
            if let amount = publishedQuality?[key.rawValue], amount > limit + 1e-8 {
                publishedQuality?[key.rawValue] = nil
                rejected.insert(key.rawValue)
            }
        }
        if let saturatedFat, let fat, saturatedFat > fat + 1e-8 {
            self.saturatedFat = nil
            rejected.insert("saturatedFatG")
        }
        reject(.freeSugarsG, over: sugars)
        reject(.freeSugarsG, over: carbs)
        reject(.saturatedFatG, over: fat)
        reject(.oilyFishG, over: publishedQuality?["fishG"] ?? quality?["fishG"])
        reject(.ultraProcessedKcal, over: kcal)
        // Plain water is part of the drink total. An estimate must never
        // increase a total supplied by the user.
        if let water = publishedQuality?["waterMl"] ?? quality?["waterMl"],
           water > (publishedQuality?["fluidsMl"] ?? quality?["fluidsMl"] ?? 0) {
            if publishedQuality?["waterMl"] != nil {
                publishedQuality?["fluidsMl"] = water
                quality?["fluidsMl"] = nil
            } else if let total = publishedQuality?["fluidsMl"] {
                reject(.waterMl, over: total)
            } else {
                quality?["fluidsMl"] = water
            }
        }
        rejected = rejected.filter { key in
            quality?[key] == nil && publishedQuality?[key] == nil &&
                !(key == "sodiumMg" && sodium != nil) && !(key == "saturatedFatG" && saturatedFat != nil)
        }
        rejectedQuality = rejected.isEmpty ? nil : rejected.sorted()
    }
}

/// The chart always spans the selected period. The headline, breakdown and
/// applicable meals are computed from the same selection, including after edits.
struct QualityFocus {
    struct Entry: Identifiable {
        let day: String
        let food: Food
        var id: String { day + food.id.uuidString }
        var editable: Bool { food.sourceType != "apple_health" }
        var missing: [QualityMetric] {
            QualityMetric.core.filter { metric in
                if metric == .saturated && food.kcal == 0 {
                    return food.nutrients[.saturatedFatG] == nil
                }
                return QualityReport.sum(metric, [food]).points == nil
            }
        }
    }
    let period: QualityReport
    let selected: DayNutrition?
    let visible: QualityReport
    let entries: [Entry]
    var needingReview: [Entry] { entries.filter { $0.editable && !$0.missing.isEmpty } }
    var priority: QualityMetric? {
        QualityMetric.core.compactMap { metric -> (QualityMetric, Double)? in
            guard let contribution = visible.contribution(metric), contribution.loss > 0 else { return nil }
            return (metric, contribution.loss)
        }.max { $0.1 < $1.1 }?.0
    }

    func affectedEntries(_ metric: QualityMetric) -> [Entry] {
        let keys = Set(visible.contribution(metric)?.affected.map { Day.key($0) } ?? [])
        return entries.filter { keys.contains($0.day) }
    }

    init(days: [DayNutrition], selected date: Date?) {
        period = QualityReport(days: days)
        selected = date.flatMap { date in days.first { Day.calendar.isDate($0.date, inSameDayAs: date) } }
        let scope = selected.map { [$0] } ?? days
        visible = selected == nil ? period : QualityReport(days: scope)
        entries = scope.reversed().filter { $0.status == .recorded }.flatMap(\.mealEntries)
    }
}

extension QualityMetric {
    func basis(for food: Food, value: QualityRow) -> String {
        let keys = self == .produce ? ["fruitVegG", "legumesG", "juiceMl"] : [spec.key?.rawValue].compactMap { $0 }
        if keys.contains(where: { food.rejectedQuality?.contains($0) == true }) {
            return "Value unavailable · review this food"
        }
        if value.value == nil { return "No value available" }
        if self == .plants {
            if value.isEstimatedZero { return "No plants identified in analysis" }
            return (food.plantFoods ?? []).joined(separator: ", ").capitalized
        }
        if food.sourceType == "apple_health" { return food.note }
        if value.estimated {
            let omitted = keys.allSatisfy { food.quality?[$0] == nil && food.publishedQuality?[$0] == nil }
            if value.value == 0 && !keys.isEmpty && omitted &&
                !(self == .salt && food.sodium != nil) && !(self == .saturated && food.saturatedFat != nil) {
                return "Counted as zero after analysis"
            }
            return "Estimated for this portion"
        }
        switch food.sourceType {
        case "label": return "Nutrition label"
        case "menu", "official", "verified", "merchant": return "Menu"
        case "openfoodfacts": return "Open Food Facts"
        case "manual": return "Diary entry"
        default: return "Recorded nutrition"
        }
    }
}
