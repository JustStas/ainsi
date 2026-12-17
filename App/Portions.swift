import Foundation
import SwiftUI

enum PortionUnit: String, Codable, CaseIterable, Identifiable {
    case serving = "serving"
    case piece = "piece"
    case grams = "grams"
    case hundredGrams = "hundredGrams"
    case ounces = "ounces"
    case millilitres = "millilitres"
    case hundredMillilitres = "hundredMillilitres"
    case percent = "percent"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .serving: "servings"
        case .piece: "pieces"
        case .grams: "g"
        case .hundredGrams: "100 g"
        case .ounces: "oz"
        case .millilitres: "mL"
        case .hundredMillilitres: "100 mL"
        case .percent: "%"
        }
    }

    func baselineQuantity(servingCount: Double?, grams: Double?, millilitres: Double?, pieces: Int? = nil) -> Double? {
        let servings = servingCount ?? 1
        let quantity: Double
        switch self {
        case .serving: quantity = servings
        case .piece: quantity = servings * Double(pieces ?? 0)
        case .grams: quantity = servings * (grams ?? 0)
        case .hundredGrams: quantity = servings * ((grams ?? 0) / 100)
        case .ounces: quantity = servings * ((grams ?? 0) / 28.349523125)
        case .millilitres: quantity = servings * (millilitres ?? 0)
        case .hundredMillilitres: quantity = servings * ((millilitres ?? 0) / 100)
        case .percent: return 100
        }
        guard servings > 0, quantity > 0, quantity.isFinite else { return nil }
        return quantity
    }

    func title(for amount: String) -> String {
        if amount == "1" {
            if self == .serving { return "serving" }
            if self == .piece { return "piece" }
        }
        return title
    }

    var isHundredUnit: Bool { self == .hundredGrams || self == .hundredMillilitres }

    var quantitySuffix: String { isHundredUnit ? "× " + title : title }

    func equation(_ input: String, spoken: Bool = false) -> String? {
        guard isHundredUnit, let value = Double(input.replacingOccurrences(of: ",", with: ".")),
              value > 0, (value * 100).isFinite else { return nil }
        let result = Self.format(value * 100)
        if spoken {
            let unit = self == .hundredGrams ? "grams" : "millilitres"
            return "\(Self.format(value)) times 100 \(unit) equals \(result) \(unit)"
        }
        return "\(input) × \(title) = \(result) " + (self == .hundredGrams ? "g" : "mL")
    }

    func display(_ quantity: Double) -> String {
        let amount = Self.format(quantity)
        switch self {
        case .hundredGrams, .hundredMillilitres: return amount + " × " + title
        case .percent: return amount + title
        default: return amount + " " + title(for: amount)
        }
    }

    /// Round the final displayed amount only. Keep portion calculations and daily sums precise.
    static func roundedMacroGrams(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value.rounded()
    }

    static func macroGrams(_ value: Double?) -> String {
        guard let whole = roundedMacroGrams(value) else { return "" }
        return whole == 0 ? "0" : format(whole)
    }

    static func format(_ value: Double?) -> String {
        guard let value else { return "" }
        let style = FloatingPointFormatStyle<Double>.number.locale(Locale(identifier: "en_GB")).grouping(.never)
        let text = value.formatted(style.precision(.fractionLength(0...6)))
        if text == "0" && value > 0 {
            return value.formatted(style.precision(.significantDigits(1...6)))
        }
        return text
    }
}

/// A label, never a second quantity. A pack's count comes from piecesPerServing;
/// loose items use servingCount, including a photographed fraction of a whole.
struct FoodCountUnit: Codable, Hashable {
    let singular: String
    let plural: String

    var validated: Self? {
        for label in [singular, plural] {
            let words = label.split(separator: " ")
            guard (1...18).contains(label.count), (1...2).contains(words.count),
                  label == words.joined(separator: " "), label.contains(where: \.isLetter),
                  label.allSatisfy({ $0.isLetter || $0 == "-" || $0 == " " }),
                  !["serving", "servings", "portion", "portions", "item", "items",
                    "unit", "units", "g", "gram", "grams", "kg", "ml", "oz"].contains(label.lowercased())
            else { return nil }
        }
        return self
    }

    func noun(for quantity: Double) -> String {
        quantity <= 1 || Self.compactNumber(quantity) == "1" ? singular : plural
    }

    func display(_ value: Double) -> String {
        let whole = value.rounded(.down)
        let fraction = value - whole
        let number: String
        switch fraction {
        case 0.25, 0.5, 0.75:
            let symbol = fraction == 0.5 ? "½" : fraction == 0.25 ? "¼" : "¾"
            number = (whole == 0 ? "" : PortionUnit.format(whole)) + symbol
        default:
            number = Self.compactNumber(value)
        }
        return number + " " + noun(for: value)
    }

    static func compactNumber(_ value: Double) -> String {
        let text = value.formatted(.number.locale(journalLocale).grouping(.never).precision(.fractionLength(0...2)))
        return text == "0" ? PortionUnit.format(value) : text
    }

    // Older analyses stored just a description like “1 wrap”. Only reuse an
    // explicit count that agrees with the numeric data, never guess from a name.
    static func legacy(_ description: String, count: Double) -> Self? {
        let parts = description.lowercased().split(whereSeparator: \.isWhitespace)
        guard parts.count == 2, Double(parts[0]) == count else { return nil }
        let forms = ["wrap": "wraps", "sandwich": "sandwiches", "cookie": "cookies",
                     "biscuit": "biscuits", "slice": "slices", "roll": "rolls", "egg": "eggs",
                     "dumpling": "dumplings", "nugget": "nuggets", "piece": "pieces"]
        guard let match = forms.first(where: { $0.key == parts[1] || $0.value == parts[1] }) else { return nil }
        return Self(singular: match.key, plural: match.value)
    }
}

extension Food {
    var compactCountInfo: (label: FoodCountUnit, basis: PortionUnit, baseline: Double)? {
        let pieces = resolvedPiecesPerServing
        let basis: PortionUnit = pieces == nil ? .serving : .piece
        guard let baseline = basis.baselineQuantity(servingCount: servingCount, grams: nil,
                                                     millilitres: nil, pieces: pieces) else { return nil }
        if let label = countUnit?.validated ?? FoodCountUnit.legacy(portion, count: baseline) {
            return (label, basis, baseline)
        }
        if pieces != nil { return (FoodCountUnit(singular: "piece", plural: "pieces"), basis, baseline) }
        return nil
    }

    var compactPortion: String {
        var parts = [String]()
        if let info = compactCountInfo {
            let selected = info.baseline * multiplier
            if selected.isFinite, selected > 0 { parts.append(info.label.display(selected)) }
        }
        for unit in [PortionUnit.grams, .millilitres] {
            guard let base = unit.baselineQuantity(servingCount: servingCount, grams: gramsPerServing,
                                                   millilitres: millilitresPerServing) else { continue }
            let value = base * multiplier
            guard value.isFinite, value > 0 else { continue }
            let prefix = portionWeightEstimated == true ? "≈" : ""
            parts.append(prefix + FoodCountUnit.compactNumber(value) + " " + unit.title)
            break
        }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        let description = portion.trimmingCharacters(in: .whitespacesAndNewlines)
        if multiplier == 1, !description.isEmpty,
           !["1 serving", "1 portion"].contains(description.lowercased()) { return description }
        if let count = servingCount, count > 1 { return PortionUnit.serving.display(count * multiplier) }
        return multiplier == 1 ? "Full amount" : PortionUnit.percent.display(multiplier * 100)
    }
}

struct IngredientBreakdown: View {
    @Environment(\.ainsiTheme) private var theme
    let ingredients: [FoodIngredient]
    let multiplier: Double

    var body: some View {
        if !ingredients.isEmpty, multiplier.isFinite, multiplier > 0 {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(ingredients.indices, id: \.self) { index in
                        if index > 0 { Divider() }
                        row(ingredients[index])
                            .accessibilityIdentifier("food.ingredient.\(index)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)
            } label: {
                Text("Ingredients (\(ingredients.count))")
                    .font(.subheadline.bold())
                    .accessibilityIdentifier("food.ingredients")
            }
            .foregroundStyle(theme.ink)
            .tint(theme.accent)
        }
    }

    private func row(_ ingredient: FoodIngredient) -> some View {
        let weight = ingredient.grams.map { amount($0) + " g" }
        let calories = amount(ingredient.kcal) + " kcal"
        let details = [weight, calories].compactMap { $0 }.joined(separator: " · ")
        let macros = [
            "Protein " + grams(ingredient.protein),
            "Fat " + grams(ingredient.fat),
            "Carbs " + grams(ingredient.carbs),
            ingredient.fiber.map { "Fibre " + grams($0) }
        ].compactMap { $0 }
        let name = Text(verbatim: ingredient.name).font(.subheadline.bold())
        let values = Text(verbatim: details).font(.subheadline.monospacedDigit())

        return VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    name
                    Spacer(minLength: 0)
                    values
                }
                VStack(alignment: .leading, spacing: 2) {
                    name
                    values
                }
            }
            Text(verbatim: macros.joined(separator: " · "))
                .font(.caption.monospacedDigit()).foregroundStyle(theme.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([ingredient.name, details] + macros).joined(separator: ", "))
    }

    private func amount(_ value: Double) -> String {
        (value * multiplier).formatted(.number.locale(journalLocale).grouping(.never).precision(.fractionLength(0...1)))
    }

    private func grams(_ value: Double) -> String {
        PortionUnit.macroGrams(value * multiplier) + " g"
    }
}
