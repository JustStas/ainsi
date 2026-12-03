import Foundation

struct FoodDraft: Identifiable, Codable, Equatable {
    let original: Food
    var id: UUID { original.id }
    var name: String
    var portion: String
    var kcal: String
    var protein: String
    var fat: String
    var carbs: String
    var fiber: String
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
                                                       millilitres: item.millilitresPerServing),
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
        unit.baselineQuantity(servingCount: original.servingCount, grams: servingMass, millilitres: servingVolume)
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

    var problem: String? {
        guard !trimmed(name).isEmpty else { return "Enter a food name." }
        guard number(kcal, limit: 50_000) != nil else { return "Enter calories between 0 and 50,000 kcal." }
        guard [protein, fat, carbs, fiber].allSatisfy({
            trimmed($0).isEmpty || number($0, limit: 10_000) != nil
        }) else { return "Enter a value between 0 and 10,000 g or leave the field blank." }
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

    var food: Food? {
        guard problem == nil, let multiplier = consumedMultiplier else { return nil }
        var item = original
        item.name = trimmed(name)
        item.portion = trimmed(portion)
        item.kcal = number(kcal, limit: 50_000, preserving: original.kcal)
        item.protein = number(protein, limit: 10_000, preserving: original.protein)
        item.fat = number(fat, limit: 10_000, preserving: original.fat)
        item.carbs = number(carbs, limit: 10_000, preserving: original.carbs)
        item.fiber = number(fiber, limit: 10_000, preserving: original.fiber)
        if item != original {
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

