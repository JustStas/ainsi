import Foundation

enum PortionUnit: String, Codable, CaseIterable, Identifiable {
    case serving = "serving"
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
        case .grams: "g"
        case .hundredGrams: "100 g"
        case .ounces: "oz"
        case .millilitres: "mL"
        case .hundredMillilitres: "100 mL"
        case .percent: "%"
        }
    }

    func baselineQuantity(servingCount: Double?, grams: Double?, millilitres: Double?) -> Double? {
        let servings = servingCount ?? 1
        let quantity: Double
        switch self {
        case .serving: quantity = servings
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

    func display(_ quantity: Double) -> String {
        let amount = Self.format(quantity)
        switch self {
        case .serving: return amount + (amount == "1" ? " serving" : " servings")
        case .hundredGrams, .hundredMillilitres: return amount + " × " + title
        case .percent: return amount + title
        default: return amount + " " + title
        }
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
