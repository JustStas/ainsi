import Foundation

enum SaltEquivalent {
    static let sodiumMgPerGram = 400.0
}

struct FoodCorrection: Encodable {
    let current: Food
    let comment: String
    let previousComments: [String]
    let summary: String
}

struct FoodDraft: Identifiable, Codable, Equatable {
    let original: Food
    var id: UUID { original.id }
    // Absent in older drafts. Require an explicit choice for newly scanned orders.
    var isExcluded: Bool?
    // Stored only while reviewing a meal. Never copied into diary or Health records.
    private(set) var correctionComments: [String]?
    var name: String
    var portion: String
    var kcal: String
    var protein: String
    var fat: String
    var carbs: String
    var fiber: String
    // Optional overrides keep saved drafts from earlier builds decodable.
    // A nil override preserves the source. An empty override clears its value.
    private var sugarsEdit: String?
    private var saturatedFatEdit: String?
    private enum SaltEdit: Codable, Equatable {
        case grams(String), sodiumMg(String)
    }
    private var saltEdit: SaltEdit?
    var sugars: String {
        get { sugarsEdit ?? Self.format(original.sugars) }
        set { sugarsEdit = newValue == Self.format(original.sugars) ? nil : newValue }
    }
    var saturatedFat: String {
        get { saturatedFatEdit ?? Self.format(original.saturatedFat) }
        set { saturatedFatEdit = newValue == Self.format(original.saturatedFat) ? nil : newValue }
    }
    var sodium: String {
        get {
            if case .sodiumMg(let input) = saltEdit { return input }
            return Self.format(sodiumMg)
        }
        set { saltEdit = newValue == Self.format(original.sodium) ? nil : .sodiumMg(newValue) }
    }
    var salt: String {
        get {
            if case .grams(let input) = saltEdit { return input }
            return Self.format(sodiumMg.map { $0 / SaltEquivalent.sodiumMgPerGram })
        }
        set {
            let initial = original.sodium.map { $0 / SaltEquivalent.sodiumMgPerGram }
            saltEdit = newValue == Self.format(initial) ? nil : .grams(newValue)
        }
    }

    private var sodiumMg: Double? {
        switch saltEdit {
        case .sodiumMg(let input): return number(input, limit: 4_000_000)
        case .grams(let input): return number(input, limit: 10_000).map { $0 * SaltEquivalent.sodiumMgPerGram }
        case nil: return original.sodium
        }
    }
    var gramsPerServing: String
    var millilitresPerServing: String
    private(set) var unit: PortionUnit
    var quantity: String {
        didSet {
            if quantity != oldValue { convertedAmount = nil }
        }
    }

    // The editor rounds display text. Keep its exact value until the user edits it.
    private struct Amount: Codable, Equatable {
        let multiplier: Double
        let baseline: Double
    }
    private var convertedAmount: Amount?

    var percent: String {
        get { unit == .percent ? quantity : Self.format(consumedMultiplier.map { $0 * 100 }) }
        set {
            if unit != .percent { convertedAmount = nil }
            unit = .percent
            quantity = newValue
        }
    }

    init(_ item: Food) {
        original = item
        name = item.name
        portion = item.portion
        kcal = Self.format(item.kcal)
        protein = Self.format(item.protein)
        fat = Self.format(item.fat)
        carbs = Self.format(item.carbs)
        fiber = Self.format(item.fiber)
        gramsPerServing = Self.format(item.gramsPerServing)
        millilitresPerServing = Self.format(item.millilitresPerServing)

        let preferred = item.portionUnit ?? .serving
        let selection = [preferred, .serving, .percent].lazy.compactMap { unit -> (PortionUnit, Double)? in
            guard let baseline = unit.baselineQuantity(servingCount: item.servingCount, grams: item.gramsPerServing,
                                                       millilitres: item.millilitresPerServing, pieces: item.piecesPerServing),
                  (baseline * item.multiplier).isFinite else { return nil }
            return (unit, baseline)
        }.first ?? (.percent, 100)
        unit = selection.0
        quantity = Self.format(selection.1 * item.multiplier)
        convertedAmount = Amount(multiplier: item.multiplier, baseline: selection.1)
    }

    static func format(_ value: Double?) -> String {
        PortionUnit.format(value)
    }

    /// Round only the displayed amount, after scaling the original nutrient value.
    func macroDisplay(_ field: String, multiplier: Double = 1) -> String? {
        let raw: String
        let source: Double?
        switch field {
        case "protein": (raw, source) = (protein, original.protein)
        case "fat": (raw, source) = (fat, original.fat)
        case "carbs": (raw, source) = (carbs, original.carbs)
        default: return nil
        }
        guard let amount = number(raw, limit: 10_000, preserving: source) else { return nil }
        return PortionUnit.macroGrams(amount * multiplier)
    }

    static func recognized(_ items: [Food], restaurant: String = "") -> [FoodDraft] {
        items.map { raw in
            var item = raw
            if item.restaurant.isEmpty { item.restaurant = restaurant }
            var draft = FoodDraft(item)
            draft.correctionComments = []
            if items.count >= 3 { draft.isExcluded = true }
            return draft
        }
    }

    func correction(_ text: String, summary: String) -> FoodCorrection? {
        let comment = trimmed(text)
        guard !comment.isEmpty, let current = correctionInput else { return nil }
        return FoodCorrection(current: current, comment: comment,
                              previousComments: correctionComments ?? [], summary: summary)
    }

    func corrected(with result: Food, request: FoodCorrection) -> FoodDraft? {
        guard correctionInput == request.current, request.previousComments == (correctionComments ?? []),
              request.current.ingredients == nil || result.ingredients?.isEmpty == false else { return nil }
        var item = result
        item.id = id
        item.multiplier = request.current.multiplier
        item.portionUnit = unit
        if item.restaurant.isEmpty { item.restaurant = request.current.restaurant }
        var updated = FoodDraft(item)
        guard updated.food != nil else { return nil }
        updated.isExcluded = isExcluded
        updated.correctionComments = request.previousComments + [request.comment]
        return updated
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func number(_ text: String, limit: Double = .greatestFiniteMagnitude,
                        preserving original: Double? = nil) -> Double? {
        let displayed = trimmed(text)
        let input = displayed.replacingOccurrences(of: ",", with: ".")
        guard input.allSatisfy({ $0.isNumber || $0 == "." }),
              let number = Double(input), number.isFinite, (0...limit).contains(number) else { return nil }
        if let original, (0...limit).contains(original), displayed == Self.format(original) { return original }
        return number
    }

    private var servingMass: Double? {
        guard let value = number(gramsPerServing, preserving: original.gramsPerServing), value > 0 else { return nil }
        return value
    }

    private var servingVolume: Double? {
        guard let value = number(millilitresPerServing, preserving: original.millilitresPerServing), value > 0 else { return nil }
        return value
    }

    private func baselineQuantity(for unit: PortionUnit) -> Double? {
        unit.baselineQuantity(servingCount: original.servingCount, grams: servingMass, millilitres: servingVolume,
                              pieces: unit == .piece ? original.piecesPerServing : nil)
    }

    var availableUnits: [PortionUnit] {
        PortionUnit.allCases.filter { baselineQuantity(for: $0) != nil }
    }

    var consumedMultiplier: Double? {
        guard let baseline = baselineQuantity(for: unit) else { return nil }
        let bounds = 0.0001...10.0
        let multiplier: Double
        if let convertedAmount {
            multiplier = convertedAmount.baseline == baseline
                ? convertedAmount.multiplier
                : (convertedAmount.multiplier * convertedAmount.baseline) / baseline
        } else {
            guard let amount = number(quantity), amount > 0 else { return nil }
            multiplier = amount / baseline
            if unit != .percent && !bounds.contains(multiplier) {
                let limit = multiplier < bounds.lowerBound ? bounds.lowerBound : bounds.upperBound
                // Accept the exact rounded limit that switching to this unit would display.
                if amount == number(Self.format(limit * baseline)) { return limit }
            }
        }
        // Dividing a quantity in another unit can round one step beyond an exact limit.
        let validationBounds = unit == .percent ? bounds : bounds.lowerBound.nextDown...bounds.upperBound.nextUp
        guard validationBounds.contains(multiplier) else { return nil }
        return min(max(multiplier, bounds.lowerBound), bounds.upperBound)
    }

    @discardableResult
    mutating func selectUnit(_ next: PortionUnit) -> Bool {
        guard let multiplier = consumedMultiplier, let baseline = baselineQuantity(for: next) else { return false }
        if next == unit { return true }
        let amount = multiplier * baseline
        guard amount.isFinite, amount > 0 else { return false }
        unit = next
        quantity = Self.format(amount)
        convertedAmount = Amount(multiplier: multiplier, baseline: baseline)
        return true
    }

    var problem: String? { validationProblem(allowMissingCalories: false) }

    private func validationProblem(allowMissingCalories: Bool) -> String? {
        guard !trimmed(name).isEmpty else { return "Enter a food name." }
        guard (allowMissingCalories && trimmed(kcal).isEmpty) || number(kcal, limit: 50_000) != nil else {
            return "Enter calories between 0 and 50,000 kcal."
        }
        guard [protein, fat, carbs, fiber].allSatisfy({
            trimmed($0).isEmpty || number($0, limit: 10_000) != nil
        }) else { return "Enter a value between 0 and 10,000 g or leave the field blank." }
        guard [sugars, saturatedFat].allSatisfy({
            trimmed($0).isEmpty || number($0, limit: 10_000) != nil
        }) else { return "Check total sugars and saturated fat in More nutrients." }
        if !trimmed(sodium).isEmpty || !trimmed(salt).isEmpty {
            guard let sodiumMg, (0...4_000_000).contains(sodiumMg) else {
                return "Check salt or sodium in More nutrients."
            }
        }
        if !trimmed(gramsPerServing).isEmpty && servingMass == nil {
            return "Enter a serving weight above zero or leave it blank."
        }
        if !trimmed(millilitresPerServing).isEmpty && servingVolume == nil {
            return "Enter a serving volume above zero or leave it blank."
        }
        guard baselineQuantity(for: unit) != nil else { return "Enter the serving size for the selected unit." }
        guard consumedMultiplier != nil else {
            return "Enter an amount between 0.01% and 1,000% of the original quantity."
        }
        return nil
    }

    var food: Food? { makeFood(allowMissingCalories: false) }
    var correctionInput: Food? { makeFood(allowMissingCalories: true) }

    private func makeFood(allowMissingCalories: Bool) -> Food? {
        guard validationProblem(allowMissingCalories: allowMissingCalories) == nil,
              let multiplier = consumedMultiplier else { return nil }
        var item = original
        item.name = trimmed(name)
        item.portion = trimmed(portion)
        item.kcal = number(kcal, limit: 50_000, preserving: original.kcal)
        item.protein = number(protein, limit: 10_000, preserving: original.protein)
        item.fat = number(fat, limit: 10_000, preserving: original.fat)
        item.carbs = number(carbs, limit: 10_000, preserving: original.carbs)
        item.fiber = number(fiber, limit: 10_000, preserving: original.fiber)
        item.sugars = number(sugars, limit: 10_000, preserving: original.sugars)
        item.saturatedFat = number(saturatedFat, limit: 10_000, preserving: original.saturatedFat)
        item.sodium = sodiumMg
        if item != original {
            if original.sourceType == "verified", original.piecesPerServing != nil {
                item.verifiedPackName = original.name
            }
            item.sourceType = "manual"
            item.estimatedFields = original.unchangedEstimatedFields(in: item)
            if original.sourceType != "manual" && !original.note.isEmpty {
                item.note = "Before editing — " + original.note
            }
        }
        item.gramsPerServing = servingMass
        item.millilitresPerServing = servingVolume
        if item.gramsPerServing != original.gramsPerServing {
            item.portionWeightEstimated = item.gramsPerServing.map { _ in false }
        }
        if unit != .serving || original.portionUnit != nil { item.portionUnit = unit }
        item.multiplier = multiplier
        return item
    }
}

extension Array where Element == FoodDraft {
    var selectedDrafts: [FoodDraft] { filter { $0.isExcluded != true } }
    // Keep selection controls reachable if other rows are removed from an order.
    var usesOrderReview: Bool { count >= 3 || contains { $0.isExcluded != nil } }
}

