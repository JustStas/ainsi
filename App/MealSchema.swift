import Foundation

// Responses Structured Outputs requires every property, including nullable ones.
enum MealSchema {
    private typealias Schema = [String: Any]

    private static func object(_ fields: [String: Schema], nullable: Bool = false) -> Schema {
        var schema: Schema = ["type": "object", "properties": fields,
                              "required": fields.keys.sorted(), "additionalProperties": false]
        if nullable { schema["type"] = ["object", "null"] }
        return schema
    }

    enum QualityKey: String, CodingKey, CaseIterable {
        case freeSugarsG, saturatedFatG, sodiumMg, fruitVegG, fishG, oilyFishG, redMeatG
        case processedMeatG, wholeGrainsG, legumesG, nutsG, juiceMl, sugaryDrinksMl
        case waterMl, fluidsMl, alcoholUnits, caffeineMg, calciumMg, potassiumMg, ironMg, magnesiumMg
        case vitaminDUg, vitaminB12Ug, ultraProcessedKcal

        // Generous line-level input bounds, not dietary recommendations.
        var maximum: Double {
            switch self {
            case .sodiumMg, .potassiumMg, .calciumMg: 100_000
            case .ultraProcessedKcal: 50_000
            case .ironMg, .vitaminDUg: 1_000
            case .alcoholUnits: 500
            default: 10_000
            }
        }
    }

    static func format(qualityOnly: Bool = false) -> [String: Any] {
        let string = ["type": "string"]
        let number = ["type": "number"]
        let optionalNumber = ["type": ["number", "null"]]
        let flag = ["type": "boolean"]
        let ingredient = object([
            "name": string, "grams": optionalNumber, "kcal": number, "protein": number,
            "fat": number, "carbs": number, "fiber": optionalNumber
        ])
        let extras = object([
            "basis": ["type": "string", "enum": ["serving", "100g", "100ml"]],
            "sugarsG": optionalNumber, "saturatedFatG": optionalNumber,
            "sodiumMg": optionalNumber, "saltG": optionalNumber
        ], nullable: true)
        let quality: Schema = ["type": "array", "items": object([
            "key": ["type": "string", "enum": QualityKey.allCases.map(\.rawValue)],
            "amount": number
        ])]
        let plants: Schema = ["type": ["array", "null"], "items": string]
        if qualityOnly {
            let product = object([
                "name": string, "quantity": ["type": "integer"], "servingGrams": optionalNumber,
                "servingMillilitres": optionalNumber, "kcal": optionalNumber, "protein": optionalNumber,
                "fat": optionalNumber, "carbs": optionalNumber, "fiber": optionalNumber,
                "quality": quality, "plantFoods": plants
            ])
            return ["type": "json_schema", "name": "product_quality", "strict": true,
                    "schema": object(["items": ["type": "array", "items": product]])]
        }
        let food = object([
            "icon": ["type": "string", "enum": FoodIcon.keys + [FoodIcon.other],
                     "description": "Choose the finished food or drink over ingredients or isolated words in its name. For Bird's Milk (Птичье молоко), use wrapped_candy for a sweet and cake_slice for cake. Reserve milk for actual milk. Use other if none fits. Never adapt the name or nutrition to the icon."],
            "name": string, "restaurant": string, "market": string, "portion": string,
            "quantity": number, "piecesPerServing": ["type": ["integer", "null"]],
            "countUnit": object(["singular": string, "plural": string], nullable: true),
            "servingGrams": optionalNumber, "servingMillilitres": optionalNumber,
            "servingWeightEstimated": ["type": ["boolean", "null"]],
            "standard": flag, "versionConflict": flag, "recipeChanged": flag, "quantityChanged": flag,
            "kcal": optionalNumber, "protein": optionalNumber, "fat": optionalNumber,
            "carbs": optionalNumber, "fiber": optionalNumber,
            "estimatedFields": ["type": "array", "items": ["type": "string",
                                "enum": ["kcal", "protein", "fat", "carbs", "fiber"]]],
            "ingredients": ["type": "array", "items": ingredient], "extras": extras,
            "quality": quality, "plantFoods": plants,
            "sourceURL": ["type": ["string", "null"]],
            "sourceType": ["type": "string", "enum": ["label", "official", "menu", "merchant", "estimate", "unknown"]],
            "note": string
        ])
        // Sorted request keys put these two short fields before the detailed items.
        return ["type": "json_schema", "name": "meal_analysis", "strict": true,
                "schema": object(["foodCount": ["type": "integer"], "foodNames": ["type": "array", "items": string],
                                  "items": ["type": "array", "items": food], "summary": string])]
    }
}

// Read only complete tokens from the stream. The final meal is decoded and validated separately.
struct MealPreview {
    private(set) var names: [String] = []
    private(set) var readingItems = false
    private var completedFields = 0
    private static let fieldsPerFood: Int = {
        let schema = MealSchema.format()["schema"] as? [String: Any]
        let fields = schema?["properties"] as? [String: Any]
        let array = fields?["items"] as? [String: Any]
        let item = array?["items"] as? [String: Any]
        return max(1, (item?["required"] as? [String])?.count ?? 1)
    }()
    var nutritionProgress: Int {
        min(100, 100 * completedFields / (max(1, names.count) * Self.fieldsPerFood))
    }
    private var depth = 0
    private var field = ""
    private var itemField = ""
    private var index = 0
    private var readingValue = false
    private var quoted = false
    private var escaped = false
    private var token = ""

    mutating func append(_ delta: String) {
        for scalar in delta.unicodeScalars {
            if quoted {
                token.unicodeScalars.append(scalar)
                if escaped { escaped = false }
                else if scalar == "\\" { escaped = true }
                else if scalar == "\"" {
                    quoted = false
                    if depth <= 3, let value = try? JSONDecoder().decode(String.self, from: Data(token.utf8)) {
                        consumeString(value)
                    }
                    token.removeAll(keepingCapacity: true)
                }
                continue
            }
            switch scalar {
            case "\"":
                quoted = true
                token = "\""
            case ":":
                readingValue = true
            case "{", "[":
                depth += 1
                readingValue = false
                if depth == 2 {
                    index = field == "items" ? -1 : 0
                    if field == "items" { readingItems = true }
                }
                if depth == 3, field == "items" {
                    index += 1
                    itemField = ""
                    if index < 50, index == names.count { names.append("") }
                }
            case ",", "}", "]":
                if depth == 3, field == "items", scalar != "]" { completedFields += 1 }
                if depth == 1, field == "foodCount", !readingItems,
                   let count = Int(token), (0...50).contains(count) {
                    names = Array(repeating: "", count: count)
                }
                token.removeAll(keepingCapacity: true)
                readingValue = false
                if scalar == "," {
                    if depth == 2, field == "foodNames" { index += 1 }
                } else {
                    if depth == 2, field == "items" {
                        names = Array(names.prefix(index + 1))
                    }
                    depth -= 1
                }
            default:
                if depth == 1, field == "foodCount", readingValue, !scalar.properties.isWhitespace {
                    token.unicodeScalars.append(scalar)
                }
            }
        }
    }

    private mutating func consumeString(_ value: String) {
        if depth == 1, !readingValue { field = value; return }
        if depth == 3, field == "items", !readingValue { itemField = value; return }
        guard (0..<50).contains(index),
              (depth == 2 && field == "foodNames" && !readingItems) ||
              (depth == 3 && field == "items" && itemField == "name" && readingValue) else { return }
        while names.count <= index { names.append("") }
        names[index] = value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
