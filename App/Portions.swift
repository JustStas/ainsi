import Foundation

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

    func display(_ quantity: Double) -> String {
        let amount = Self.format(quantity)
        switch self {
        case .hundredGrams, .hundredMillilitres: return amount + " × " + title
        case .percent: return amount + title
        default: return amount + " " + title(for: amount)
        }
    }

    /// Round the final displayed amount only. Keep portion calculations and daily sums precise.
    static func macroGrams(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        let whole = value.rounded()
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
