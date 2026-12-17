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
    enum PrimaryNutrient: String, CaseIterable {
        case kcal, protein, fat, carbs, fiber

        fileprivate var fields: (input: KeyPath<FoodDraft, String>, value: WritableKeyPath<Food, Double?>) {
            switch self {
            case .kcal: (\.kcal, \.kcal)
            case .protein: (\.protein, \.protein)
            case .fat: (\.fat, \.fat)
            case .carbs: (\.carbs, \.carbs)
            case .fiber: (\.fiber, \.fiber)
            }
        }

        fileprivate var maximum: Double { self == .kcal ? 50_000 : 10_000 }
        fileprivate var roundsToWholeGrams: Bool { self != .kcal && self != .fiber }
        fileprivate var inputName: String {
            switch self {
            case .kcal: "calories"
            case .fiber: "fibre"
            default: rawValue
            }
        }
    }

    enum AdditionalNutrient: Equatable {
        case sugars, saturatedFat, salt, sodium, quality(MealSchema.QualityKey)

        var id: String {
            switch self {
            case .sugars: "sugars"
            case .saturatedFat: "saturatedFat"
            case .salt: "salt"
            case .sodium: "sodium"
            case .quality(let key): key.rawValue
            }
        }
    }

    let original: Food
    var id: UUID { original.id }
    // A non-nil flag keeps order controls visible even after removing rows.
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
    // Preserve the raw input and the quantity it describes, including unfinished edits.
    private struct PortionNutritionEdit: Codable, Equatable {
        let text: String
        let multiplier: Double
    }
    private var portionNutritionEdits: [String: PortionNutritionEdit]?
    // Optional overrides keep saved drafts from earlier builds decodable.
    // A nil override preserves the source. An empty override clears its value.
    private var sugarsEdit: String?
    private var saturatedFatEdit: String?
    private var qualityEdits: [String: String]?
    private var discardIngredients: Bool?
    private var drinkUsesServingVolume: Bool?

    // A volume alone can describe soup or sauce. Only link it to fluids by
    // explicit choice, and never replace an existing manual or estimated drink.
    var canUseServingVolumeForDrink: Bool {
        countAsDrink || (original.sourceType == "manual" && servingVolume != nil &&
            (additionalValue(.quality(.fluidsMl)) ?? 0) == 0 &&
            (additionalValue(.quality(.waterMl)) ?? 0) == 0 &&
            self[quality: .fluidsMl].isEmpty && self[quality: .waterMl].isEmpty)
    }

    var countAsDrink: Bool {
        get { drinkUsesServingVolume == true }
        set {
            // Enrichment may already have copied this linked volume into
            // the new baseline while the editor was open.
            if countAsDrink && !newValue && original.nutrients[.fluidsMl] != nil {
                self[quality: .fluidsMl] = ""
            }
            drinkUsesServingVolume = newValue ? true : nil
            portionNutritionEdits?[MealSchema.QualityKey.fluidsMl.rawValue] = nil
        }
    }

    // A cleared estimate is an explicit unknown. An untouched estimate must
    // never be promoted to a published value just by opening the editor.
    private func overrideText(_ input: String, for key: MealSchema.QualityKey, published: Double?) -> String? {
        if input.isEmpty && original.nutrients[key] != nil { return "" }
        return input == Self.format(published) ? nil : input
    }

    subscript(quality key: MealSchema.QualityKey) -> String {
        get {
            if key == .fluidsMl && countAsDrink { return Self.format(baselineQuantity(for: .millilitres)) }
            return qualityEdits?[key.rawValue] ?? Self.format(original.publishedQuality?[key.rawValue])
        }
        set {
            if key == .fluidsMl { drinkUsesServingVolume = nil }
            let field = key.rawValue
            var edits = qualityEdits ?? [:]
            edits[field] = overrideText(newValue, for: key, published: original.publishedQuality?[field])
            qualityEdits = edits.isEmpty ? nil : edits
        }
    }

    var removeIngredients: Bool { discardIngredients == true }

    var recipeNutritionChanged: Bool {
        PrimaryNutrient.allCases.contains { primaryValue($0) != original[keyPath: $0.fields.value] }
    }

    var nutrientConflict: String? {
        if let fluids = number(self[quality: .fluidsMl], preserving: original.publishedQuality?["fluidsMl"]) {
            let water: Double?
            if let input = qualityEdits?["waterMl"] { water = number(input) }
            else { water = original.nutrients[.waterMl]?.value }
            if let water, water > fluids + 1e-8 {
                return "Water exceeds total fluids. Check both amounts in More nutrients."
            }
        }
        if let saturated = number(saturatedFat, preserving: original.saturatedFat),
           let total = primaryValue(.fat), saturated > total + 1e-8 {
            return "Saturated fat exceeds total fat. Check both amounts in More nutrients and Fat."
        }
        if let free = number(self[quality: .freeSugarsG], preserving: original.publishedQuality?["freeSugarsG"]) {
            if let total = number(sugars, preserving: original.sugars), free > total + 1e-8 {
                return "Free sugars exceed total sugars. Check both in More nutrients."
            }
            if let total = primaryValue(.carbs), free > total + 1e-8 {
                return "Free sugars exceed carbs. Check Free sugars in More nutrients or adjust Carbs."
            }
        }
        return nil
    }

    private enum SaltEdit: Codable, Equatable {
        case grams(String), sodiumMg(String)
    }
    private var saltEdit: SaltEdit?
    var needsQualityEstimate: Bool {
        guard let food, food.sourceType != "apple_health" else { return false }
        return food.quality == nil || food.rejectedQuality?.isEmpty == false || food.protein == nil || food.carbs == nil || food.fat == nil
    }

    var canFillMissingNutrients: Bool {
        guard let food, food.sourceType != "apple_health" else { return false }
        return needsQualityEstimate || food.fiber == nil
    }

    // A change in how much was eaten doesn't change the original serving
    // analysed by ChatGPT. Discard the response if the recipe itself changed.
    func enriched(with result: Food, requestedFor snapshot: FoodDraft) -> FoodDraft? {
        guard var current = food, let requested = snapshot.food, result.id == id,
              result.quality != nil, canFillMissingNutrients else { return nil }
        current.multiplier = requested.multiplier
        current.portionUnit = requested.portionUnit
        guard current == requested else { return nil }
        var updated = FoodDraft(result)
        updated.unit = unit
        updated.quantity = quantity
        updated.convertedAmount = convertedAmount
        updated.isExcluded = isExcluded
        updated.correctionComments = correctionComments
        updated.drinkUsesServingVolume = drinkUsesServingVolume
        return updated
    }

    var sugars: String {
        get { sugarsEdit ?? Self.format(original.sugars) }
        set { sugarsEdit = newValue == Self.format(original.sugars) ? nil : newValue }
    }
    var saturatedFat: String {
        get { saturatedFatEdit ?? Self.format(original.saturatedFat) }
        set {
            saturatedFatEdit = overrideText(newValue, for: .saturatedFatG, published: original.saturatedFat)
        }
    }
    var sodium: String {
        get {
            if case .sodiumMg(let input) = saltEdit { return input }
            return Self.format(sodiumMg)
        }
        set {
            saltEdit = overrideText(newValue, for: .sodiumMg, published: original.sodium).map(SaltEdit.sodiumMg)
        }
    }
    var salt: String {
        get {
            if case .grams(let input) = saltEdit { return input }
            return Self.format(sodiumMg.map { $0 / SaltEquivalent.sodiumMgPerGram })
        }
        set {
            let initial = original.sodium.map { $0 / SaltEquivalent.sodiumMgPerGram }
            saltEdit = overrideText(newValue, for: .sodiumMg, published: initial).map(SaltEdit.grams)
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
                                                       millilitres: item.millilitresPerServing, pieces: item.resolvedPiecesPerServing),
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
        guard let nutrient = PrimaryNutrient(rawValue: field), nutrient.roundsToWholeGrams,
              let amount = primaryValue(nutrient) else { return nil }
        return PortionUnit.macroGrams(amount * multiplier)
    }

    func portionNutritionText(for nutrient: PrimaryNutrient, editing: Bool, roundMacros: Bool = true) -> String {
        guard let multiplier = consumedMultiplier else { return "" }
        let edit = portionNutritionEdits?[nutrient.rawValue]
        if editing, let edit, edit.multiplier == multiplier { return edit.text }
        guard let value = primaryValue(nutrient) else { return edit?.text ?? "" }
        let amount = value * multiplier
        if editing { return Self.format(amount) }
        if roundMacros && nutrient.roundsToWholeGrams { return PortionUnit.macroGrams(amount) }
        return amount.formatted(.number.locale(journalLocale).grouping(.never).precision(.fractionLength(0...1)))
    }

    mutating func setPortionNutrition(_ text: String, for nutrient: PrimaryNutrient) {
        guard let multiplier = consumedMultiplier,
              text != portionNutritionText(for: nutrient, editing: true) || primaryInputNeedsReentry(nutrient)
        else { return }
        if portionNutritionEdits == nil { portionNutritionEdits = [:] }
        portionNutritionEdits?[nutrient.rawValue] = PortionNutritionEdit(text: text, multiplier: multiplier)
    }

    // Older drafts, labels and analysis results store the full line. The
    // editor always shows and accepts amounts for the selected quantity.
    private func additionalValue(_ field: AdditionalNutrient) -> Double? {
        switch field {
        case .sugars: return number(sugars, preserving: original.sugars)
        case .saturatedFat:
            if let saturatedFatEdit { return number(saturatedFatEdit) }
            return original.nutrients[.saturatedFatG]?.value
        case .salt, .sodium:
            let value = saltEdit == nil ? original.nutrients[.sodiumMg]?.value : sodiumMg
            return field == .salt ? value.map { $0 / SaltEquivalent.sodiumMgPerGram } : value
        case .quality(let key):
            if key == .fluidsMl && countAsDrink { return baselineQuantity(for: .millilitres) }
            if let input = qualityEdits?[key.rawValue] { return number(input) }
            return original.nutrients[key]?.value
        }
    }

    func additionalNutritionText(for field: AdditionalNutrient) -> String {
        guard let multiplier = consumedMultiplier else { return "" }
        let edit = portionNutritionEdits?[field.id]
        if let edit, edit.multiplier == multiplier { return edit.text }
        guard let value = additionalValue(field) else { return edit?.text ?? "" }
        return Self.format(value * multiplier)
    }

    mutating func setAdditionalNutrition(_ text: String, for field: AdditionalNutrient) {
        guard let multiplier = consumedMultiplier else { return }
        let old = portionNutritionEdits?[field.id]
        guard text != additionalNutritionText(for: field) ||
            (old != nil && old?.multiplier != multiplier && additionalValue(field) == nil) else { return }

        // Keep incomplete input as entered and retain enough precision for
        // amounts like 1 g entered against a 30% portion.
        let base = number(text).map { amount -> String in
            let value = amount / multiplier
            let display = Self.format(value)
            if Double(display) == value { return display }
            return value.formatted(.number.locale(journalLocale).grouping(.never).precision(.significantDigits(1...17)))
        } ?? text
        switch field {
        case .sugars: sugars = base
        case .saturatedFat: saturatedFat = base
        case .salt:
            salt = base
            portionNutritionEdits?[AdditionalNutrient.sodium.id] = nil
        case .sodium:
            sodium = base
            portionNutritionEdits?[AdditionalNutrient.salt.id] = nil
        case .quality(let key): self[quality: key] = base
        }
        if portionNutritionEdits == nil { portionNutritionEdits = [:] }
        portionNutritionEdits?[field.id] = PortionNutritionEdit(text: text, multiplier: multiplier)
    }

    private func primaryValue(_ nutrient: PrimaryNutrient) -> Double? {
        let reference = original[keyPath: nutrient.fields.value]
        guard let edit = portionNutritionEdits?[nutrient.rawValue] else {
            return number(self[keyPath: nutrient.fields.input], limit: nutrient.maximum, preserving: reference)
        }
        guard let amount = number(edit.text), edit.multiplier.isFinite, edit.multiplier > 0 else { return nil }
        let value = amount / edit.multiplier
        guard (0...nutrient.maximum.nextUp).contains(value) else { return nil }
        // Keep the original precision when the entered amount reproduces the source.
        if let reference, reference <= nutrient.maximum, amount == reference * edit.multiplier { return reference }
        return min(value, nutrient.maximum)
    }

    private func primaryInputIsMissing(_ nutrient: PrimaryNutrient) -> Bool {
        let text = portionNutritionEdits?[nutrient.rawValue]?.text ?? self[keyPath: nutrient.fields.input]
        return trimmed(text).isEmpty
    }

    private func primaryInputNeedsReentry(_ nutrient: PrimaryNutrient) -> Bool {
        guard let edit = portionNutritionEdits?[nutrient.rawValue], let multiplier = consumedMultiplier,
              edit.multiplier != multiplier, !trimmed(edit.text).isEmpty else { return false }
        return primaryValue(nutrient) == nil
    }

    private func primaryInputProblem(_ nutrient: PrimaryNutrient) -> String {
        if primaryInputNeedsReentry(nutrient) {
            return "Re-enter \(nutrient.inputName) for the selected quantity."
        }
        let multiplier = portionNutritionEdits?[nutrient.rawValue] == nil ? 1 : consumedMultiplier ?? 1
        let limit = (nutrient.maximum * multiplier)
            .formatted(.number.locale(journalLocale).precision(.fractionLength(0...6)))
        if nutrient == .kcal { return "Enter calories between 0 and \(limit) kcal." }
        return "Enter a value between 0 and \(limit) g or leave the field blank."
    }

    static func recognized(_ items: [Food], restaurant: String = "") -> [FoodDraft] {
        items.map { raw in
            var item = raw
            if item.restaurant.isEmpty { item.restaurant = restaurant }
            var draft = FoodDraft(item)
            draft.correctionComments = []
            if items.count >= 3 { draft.isExcluded = false }
            return draft
        }
    }

    func correction(_ text: String, summary: String) -> FoodCorrection? {
        let comment = trimmed(text)
        guard !comment.isEmpty, let current = correctionInput else { return nil }
        return FoodCorrection(current: current, comment: comment,
                              previousComments: correctionComments ?? [], summary: summary)
    }

    func ingredientChanges(from previous: FoodDraft) -> [String] {
        guard let old = previous.original.ingredients, var remaining = original.ingredients else { return [] }
        var removed = [String]()
        var changed = [String]()
        for row in old {
            guard let index = remaining.firstIndex(where: { $0.name.caseInsensitiveCompare(row.name) == .orderedSame }) else {
                removed.append("Removed " + row.name)
                continue
            }
            let update = remaining.remove(at: index)
            guard let oldGrams = row.grams, let newGrams = update.grams else { continue }
            let before = (oldGrams * (previous.consumedMultiplier ?? 1)).formatted(.number.precision(.fractionLength(0...1)))
            let after = (newGrams * (consumedMultiplier ?? 1)).formatted(.number.precision(.fractionLength(0...1)))
            if before != after { changed.append(update.name + " " + before + " → " + after + " g") }
        }
        return removed + remaining.map { "Added " + $0.name } + changed
    }

    func corrected(with result: Food, request: FoodCorrection, quantityChanged: Bool = false) -> FoodDraft? {
        guard correctionInput == request.current, request.previousComments == (correctionComments ?? []),
              request.current.ingredients == nil || result.ingredients?.isEmpty == false else { return nil }
        var item = result
        item.id = id
        item.multiplier = request.current.multiplier
        let current = request.current
        if quantityChanged {
            item.servingCount = item.servingCount ?? current.servingCount
            if item.countUnit == nil {
                item.piecesPerServing = item.piecesPerServing ?? current.resolvedPiecesPerServing
            }
            if item.gramsPerServing == nil && item.millilitresPerServing == nil {
                // A box and one loose cookie have different reference weights.
                // Convert only when the response names the same counted item.
                let oldPieces = current.resolvedPiecesPerServing ?? 1
                let newPieces = item.resolvedPiecesPerServing ?? 1
                let sameUnit = current.countUnit != nil && current.countUnit == item.countUnit
                if sameUnit || (oldPieces == newPieces && (item.countUnit == nil || current.countUnit == nil)) {
                    let scale = Double(newPieces) / Double(oldPieces)
                    item.gramsPerServing = current.gramsPerServing.map { $0 * scale }
                    item.millilitresPerServing = current.millilitresPerServing.map { $0 * scale }
                    item.portionWeightEstimated = current.portionWeightEstimated
                }
            }
        } else {
            // Preserve the whole quantity description together. Combining the old
            // five loose servings with a returned five-piece box would give 25.
            if current.servingCount != nil || current.compactCountInfo != nil {
                item.servingCount = current.servingCount
                item.piecesPerServing = current.resolvedPiecesPerServing
                item.portion = current.portion
                if current.compactCountInfo != nil || item.servingCount != result.servingCount ||
                    item.piecesPerServing != result.resolvedPiecesPerServing {
                    item.countUnit = current.countUnit
                }
            }
            // Use the original measurements if present. A legacy entry may
            // have only a total weight, while the correction adds a count.
            let measured = current.gramsPerServing != nil || current.millilitresPerServing != nil ? current : result
            let scale = (measured.servingCount ?? 1) / (item.servingCount ?? 1)
            item.gramsPerServing = measured.gramsPerServing.map { $0 * scale }
            item.millilitresPerServing = measured.millilitresPerServing.map { $0 * scale }
            item.portionWeightEstimated = measured.portionWeightEstimated
        }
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
                              pieces: unit == .piece ? original.resolvedPiecesPerServing : nil)
    }

    // Count and weight are alternate inputs for one selection. Keep the user's
    // in-progress text only in the field that most recently supplied the amount.
    var compactCountInfo: (label: FoodCountUnit, basis: PortionUnit, baseline: Double)? {
        var reference = original
        reference.portion = portion
        return reference.compactCountInfo
    }

    var compactCountBasis: PortionUnit? { compactCountInfo?.basis }

    func compactUnit(choosing preferred: PortionUnit? = nil) -> PortionUnit {
        if let preferred, baselineQuantity(for: preferred) != nil { return preferred }
        if let basis = compactCountBasis { return basis }
        let available = baselineQuantity(for: unit) != nil
        if !available || (unit == .serving && (original.servingCount ?? 1) == 1) {
            if servingMass != nil { return .grams }
            if servingVolume != nil { return .millilitres }
        }
        if available { return unit }
        return baselineQuantity(for: .serving) != nil ? .serving : .percent
    }

    var compactCountUnit: String? {
        guard let info = compactCountInfo else { return nil }
        return info.label.noun(for: info.baseline * (consumedMultiplier ?? 1))
    }

    var compactCount: String {
        get { compactCountBasis.map(selectedAmount) ?? "" }
        set { if let basis = compactCountBasis { setSelectedAmount(newValue, in: basis) } }
    }

    var compactWeight: String {
        get { selectedAmount(in: .grams) }
        set { setSelectedAmount(newValue, in: .grams) }
    }

    func selectedAmount(in target: PortionUnit) -> String {
        if unit == target { return quantity }
        guard let baseline = baselineQuantity(for: target), let multiplier = consumedMultiplier else { return "" }
        return Self.format(baseline * multiplier)
    }

    mutating func setSelectedAmount(_ input: String, in target: PortionUnit) {
        guard baselineQuantity(for: target) != nil, input != selectedAmount(in: target) else { return }
        unit = target
        convertedAmount = nil
        quantity = input
    }

    struct PortionPreset {
        let label: String
        let multiplier: Double
    }

    var compactPresets: (smaller: PortionPreset, larger: PortionPreset) {
        if let info = compactCountInfo {
            let count = info.baseline
            // A whole is relative to the food, not the quantity in the photo.
            // Keep both choices within the editor's 10× limit.
            if count >= 0.1 && count < 1 {
                return (PortionPreset(label: info.label.display(count), multiplier: 1),
                        PortionPreset(label: info.label.display(1), multiplier: 1 / count))
            }
            return (PortionPreset(label: info.label.display(count / 2), multiplier: 0.5),
                    PortionPreset(label: info.label.display(count), multiplier: 1))
        }
        for unit in [PortionUnit.grams, .millilitres] {
            if let amount = baselineQuantity(for: unit) {
                func preset(_ fraction: Double) -> PortionPreset {
                    let label = FoodCountUnit.compactNumber(amount * fraction) + " " + unit.title
                    return PortionPreset(label: label, multiplier: fraction)
                }
                return (preset(0.5), preset(1))
            }
        }
        return (PortionPreset(label: "Half amount", multiplier: 0.5),
                PortionPreset(label: "Original amount", multiplier: 1))
    }

    mutating func selectCompactFraction(_ fraction: Double) {
        let target = compactUnit()
        guard let baseline = baselineQuantity(for: target) else { return }
        unit = target
        quantity = Self.format(baseline * fraction)
        convertedAmount = Amount(multiplier: fraction, baseline: baseline)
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

    var canDefineManualServing: Bool {
        original.sourceType == "manual" && original.servingCount == nil &&
        original.gramsPerServing == nil && original.millilitresPerServing == nil
    }

    /// A new meal's first weight or volume describes the selected amount.
    /// Preserve the number of servings the nutrition was entered for.
    mutating func defineManualServing(_ amount: String, in measurement: PortionUnit, servings: Double = 1) {
        guard canDefineManualServing, measurement == .grams || measurement == .millilitres,
              servings.isFinite, servings > 0 else { return }
        if measurement == .grams && countAsDrink { countAsDrink = false }
        let reference = number(amount).map { Self.format($0 / servings) } ?? amount
        gramsPerServing = measurement == .grams ? reference : ""
        millilitresPerServing = measurement == .millilitres ? reference : ""
        unit = measurement
        quantity = amount
        convertedAmount = baselineQuantity(for: measurement).map { Amount(multiplier: servings, baseline: $0) }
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
        guard (allowMissingCalories && primaryInputIsMissing(.kcal)) || primaryValue(.kcal) != nil else {
            return primaryInputProblem(.kcal)
        }
        if let invalid = [PrimaryNutrient.protein, .fat, .carbs, .fiber].first(where: {
            !primaryInputIsMissing($0) && primaryValue($0) == nil
        }) { return primaryInputProblem(invalid) }
        guard [sugars, saturatedFat].allSatisfy({
            trimmed($0).isEmpty || number($0, limit: 10_000) != nil
        }) else { return "Check total sugars and saturated fat in More nutrients." }
        if let qualityEdits, qualityEdits.values.contains(where: {
            !trimmed($0).isEmpty && number($0, limit: 10_000) == nil
        }) { return "Enter a value between 0 and 10,000 in More nutrients or leave it blank." }
        if countAsDrink, !(baselineQuantity(for: .millilitres).map { $0 <= 10_000 } ?? false) {
            return "Enter a drink volume up to 10,000 mL or turn off Count towards fluids."
        }
        if let nutrientConflict { return nutrientConflict }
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
        if item.name.caseInsensitiveCompare(trimmed(original.name)) != .orderedSame { item.icon = nil }
        item.portion = trimmed(portion)
        for nutrient in PrimaryNutrient.allCases {
            item[keyPath: nutrient.fields.value] = primaryValue(nutrient)
        }
        item.sugars = number(sugars, limit: 10_000, preserving: original.sugars)
        item.saturatedFat = number(saturatedFat, limit: 10_000, preserving: original.saturatedFat)
        item.sodium = sodiumMg
        if saturatedFatEdit != nil { item.clearAlternateValues(for: .saturatedFatG) }
        if saltEdit != nil { item.clearAlternateValues(for: .sodiumMg) }
        if removeIngredients || recipeNutritionChanged { item.ingredients = nil }
        if qualityEdits != nil || countAsDrink {
            var published = item.publishedQuality ?? [:]
            var rejected = Set(item.rejectedQuality ?? [])
            for (field, input) in qualityEdits ?? [:] {
                published[field] = number(input, limit: 10_000)
                item.quality?[field] = nil
                // An analysed food otherwise treats an omitted key as zero.
                if published[field] == nil && item.quality != nil { rejected.insert(field) }
            }
            if countAsDrink {
                published["fluidsMl"] = baselineQuantity(for: .millilitres)
                item.quality?["fluidsMl"] = nil
            }
            item.publishedQuality = published.isEmpty ? nil : published
            item.rejectedQuality = rejected.isEmpty ? nil : rejected.sorted()
        }
        item.revalidateQuality()
        if item != original {
            item.piecesPerServing = original.resolvedPiecesPerServing
            item.verifiedPackName = nil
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

