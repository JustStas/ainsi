import Foundation
import CoreFoundation

enum BarcodeProduct {
    private enum Failure: LocalizedError {
        case invalidResponse, busy, offline, unavailable

        var errorDescription: String? {
            switch self {
            case .invalidResponse: return "Open Food Facts returned unreadable product data. Try the nutrition label."
            case .busy: return "Open Food Facts is busy. Try again in a minute or use the nutrition label."
            case .offline: return "You’re offline. Reconnect to look up this barcode or enter the food manually."
            case .unavailable: return "Couldn’t reach Open Food Facts. Try again or use the nutrition label."
            }
        }
    }

    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)

    static func fetch(_ code: String) async throws -> Food? {
        guard isDigits(code) else { return nil }
        let fields = "code,product_name,product_name_en,ingredients_text_en,ingredients_text,brands,quantity,product_quantity_unit,nutrition_data_per,serving_quantity,serving_quantity_unit,serving_size,nutriments"
        guard let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(code).json?fields=\(fields)") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 12)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1"
        request.setValue("Ainsi/\(version) (https://apps.apple.com/app/id6842441394)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: return try parse(data, code: code)
            case 404: return nil
            case 429, 503: throw Failure.busy
            default: throw Failure.unavailable
            }
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw error.code == .notConnectedToInternet ? Failure.offline : Failure.unavailable
        }
    }

    private static func isDigits(_ code: String) -> Bool {
        [8, 12, 13, 14].contains(code.utf8.count) && code.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func text(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func number(_ raw: Any?) -> Double? {
        let n: Double?
        if let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() {
            n = value.doubleValue
        } else {
            n = text(raw).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
        }
        guard let n, n.isFinite, n >= 0 else { return nil }
        return n
    }

    private typealias Fields = [String: Any]

    // OFF uses the suffix "_100g" for drinks as well. An amount without a
    // unit, the number of pieces and the pack weight are not serving sizes.
    private struct Serving {
        let amount: Double
        let liquid: Bool

        init?(_ product: Fields) {
            let label = text(product["serving_size"])?.lowercased() ?? ""
            let match = label.firstMatch(of: #/\b(\d+(?:[.,]\d+)?)\s*(ml|g|grams?|millilitres?|milliliters?)\b/#)
            let unit = text(product["serving_quantity_unit"])?.lowercased()
            let value: Double?
            if let unit, ["g", "ml"].contains(unit), let quantity = number(product["serving_quantity"]) {
                value = quantity
                liquid = unit == "ml"
            } else if let match {
                value = number(String(match.1))
                liquid = match.2.hasPrefix("m")
            } else { return nil }
            guard let value, value > 0, value <= 5000 else { return nil }
            amount = value
        }
    }

    static func parse(_ data: Data, code: String) throws -> Food? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? Fields else { throw Failure.invalidResponse }
        guard isDigits(code), number(object["status"]) == 1, let product = object["product"] as? Fields,
              let nutrients = product["nutriments"] as? Fields,
              var name = text(product["product_name_en"]) ?? text(product["product_name"]) else { return nil }
        let ids = [text(object["code"]), text(product["code"])].compactMap { $0 }
        guard !ids.isEmpty, ids.allSatisfy({ isDigits($0) && $0.drop(while: { $0 == "0" }) == code.drop(while: { $0 == "0" }) })
        else { return nil }
        if let brands = text(product["brands"]), let brand = brands.split(separator: ",").last,
           !name.localizedCaseInsensitiveContains(brand.trimmingCharacters(in: .whitespaces)) {
            name += " · " + brand.trimmingCharacters(in: .whitespaces)
        }

        let basis = text(product["nutrition_data_per"])?.lowercased()
        let serving = Serving(product)
        let quantity = text(product["quantity"])?.lowercased() ?? ""
        let liquid = basis == "100ml" || serving?.liquid == true ||
            (serving == nil && (["ml", "l", "cl"].contains(text(product["product_quantity_unit"])?.lowercased() ?? "") ||
                                quantity.contains(#/\d\s*(?:ml|cl|l)\b/#)))
        let measured = serving?.liquid == liquid ? serving : nil
        func calories(_ suffix: String) -> Double? {
            if let kcal = number(nutrients["energy-kcal" + suffix]) { return kcal }
            let kj = number(nutrients["energy-kj" + suffix]) ?? number(nutrients["energy" + suffix])
            return kj.map { $0 / 4.184 }
        }
        func energyFromMacros(_ suffix: String) -> Double? {
            guard let protein = number(nutrients["proteins" + suffix]),
                  let fat = number(nutrients["fat" + suffix]),
                  let carbs = number(nutrients["carbohydrates" + suffix]),
                  protein + fat + carbs <= (suffix == "_100g" ? 101 : 5000) else { return nil }
            return (protein + carbs) * 4 + fat * 9
        }
        var perHundred = calories("_100g")
        var perServing = calories("_serving")
        let estimatedEnergy = perHundred == nil && perServing == nil
        if estimatedEnergy {
            perHundred = energyFromMacros("_100g")
            perServing = energyFromMacros("_serving")
        }
        let useServing = (basis == "serving" || perHundred == nil) && perServing != nil &&
            (measured != nil || text(product["serving_size"]) != nil || basis == "serving")
        let amount = measured?.amount ?? (useServing ? nil : 100.0)
        let scale = useServing ? 1.0 : (amount ?? 100) / 100
        guard let energy = useServing ? perServing : perHundred,
              energy <= (useServing ? 50_000 : 1000), energy * scale <= 50_000 else { return nil }
        let suffix = useServing ? "_serving" : "_100g"
        func grams(_ key: String, maximum: Double? = nil) -> Double? {
            guard let raw = number(nutrients[key + suffix]), raw <= (useServing ? 10_000 : 100),
                  raw * scale <= (maximum ?? 10_000) else { return nil }
            return raw * scale
        }

        var item = Food(name: name, kcal: energy * scale, protein: grams("proteins"), fat: grams("fat"),
                        carbs: grams("carbohydrates"), fiber: grams("fiber"))
        let ingredients = text(product["ingredients_text_en"]) ?? text(product["ingredients_text"])
        item.productIngredients = ingredients.map { String($0.prefix(3000)) }
        item.sugars = grams("sugars", maximum: item.carbs)
        item.saturatedFat = grams("saturated-fat", maximum: item.fat)
        // Normalized nutrient values are in grams, independent of *_unit on the original label.
        item.sodium = grams("sodium", maximum: 4000).map { $0 * 1000 }
            ?? grams("salt").map { $0 * SaltEquivalent.sodiumMgPerGram }
        // OFF normalizes minerals, vitamins and caffeine to grams on both bases.
        // Preserve explicit zeros, but leave bounds and traces out of the totals.
        let micronutrients: [(key: String, field: String, factor: Double)] = [
            ("calcium", "calciumMg", 1000), ("potassium", "potassiumMg", 1000),
            ("iron", "ironMg", 1000), ("magnesium", "magnesiumMg", 1000),
            ("caffeine", "caffeineMg", 1000), ("vitamin-d", "vitaminDUg", 1_000_000),
            ("vitamin-b12", "vitaminB12Ug", 1_000_000)
        ]
        var published = [String: Double]()
        for (key, field, factor) in micronutrients {
            if let modifier = text(nutrients[key + "_modifier"]), modifier != "=" { continue }
            if let value = grams(key) { published[field] = value * factor }
        }
        item.publishedQuality = published.isEmpty ? nil : published
        item.servingCount = 1
        item.gramsPerServing = liquid ? nil : amount
        item.millilitresPerServing = liquid ? amount : nil
        item.portionWeightEstimated = amount == nil ? nil : false
        if measured == nil && !useServing {
            item.portion = liquid ? "100 mL" : "100 g"
            item.portionUnit = liquid ? .millilitres : .grams
        } else {
            item.portion = text(product["serving_size"]) ?? "1 serving"
        }
        item.sourceURL = "https://world.openfoodfacts.org/product/" + code
        item.sourceType = "openfoodfacts"
        if estimatedEnergy { item.estimatedFields = ["kcal"] }
        item.note = "Open Food Facts contributors · ODbL. Check the serving and nutrition against your pack."
        return item
    }
}

extension Analyzer {
    static func readProductLabel(images: [Data], note: String, country: String,
                                 preview: Preview? = nil, progress: Progress? = nil) async throws -> Analysis {
        try await AnalysisDiagnostics.track(.label, preferred: FoodAnalysisPreferences.current().model) {
            guard !images.isEmpty else { throw LabelFailure() }
            let description = """
            Read exactly one packaged product from its visible nutrition table. Use the printed serving basis, or
            100 g / 100 ml when no serving is specified. Do not use the entire package as the portion unless stated.
            Use sourceType label. Preserve printed values. If energy is absent but protein, fat and carbohydrate
            are readable, estimate calories from those macros and mark kcal estimated. If neither energy nor
            all three macros are legible, return no items. Infer all other relevant nutrients using the product,
            ingredients and serving, even when the label only lists macros.
            User's optional product description: \(note)
            """
            let result = try await analyze(images: images, note: description, restaurant: "", country: country,
                                           city: "", website: "", preview: preview, progress: progress)
            guard result.items.count == 1, let item = result.items.first, item.sourceType == "label",
                  item.kcal != nil else { throw LabelFailure() }
            if item.isEstimated("kcal") {
                guard item.protein != nil, item.fat != nil, item.carbs != nil,
                      !item.isEstimated("protein"), !item.isEstimated("fat"), !item.isEstimated("carbs")
                else { throw LabelFailure() }
            }
            return result
        }
    }

    private struct LabelFailure: LocalizedError {
        var errorDescription: String? {
            "Couldn’t read calories or all three macros on one label. Try a clearer photo or enter the details manually."
        }
    }
}
