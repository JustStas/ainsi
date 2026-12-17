import SwiftUI

/// A single serving definition and the selected amount. Keep the file schema
/// independent of diary storage so new private fields never get exported implicitly.
enum SharedFood {
    static let fileExtension = "ainsifood"
    private static let byteLimit = 1_048_576

    enum Problem: LocalizedError {
        case invalid, unsupported, tooLarge, unavailable

        var errorDescription: String? {
            switch self {
            case .invalid: "This file doesn’t contain a valid food. Ask the sender for a new copy."
            case .unsupported: "This file uses a different format. Update Ainsi and try again."
            case .tooLarge: "Choose a single Ainsi food file up to 1 MB."
            case .unavailable: "Make sure the file is downloaded and try opening it again."
            }
        }
    }

    private struct Document: Codable {
        let version: Int
        let food: Details
    }

    private struct Details: Codable {
        let name, portion: String
        let kcal, protein, fat, carbs, fiber, sugars, saturatedFat, sodium: Double?
        let sourceURL: String?
        let sourceType: String
        let estimatedFields: [String]?
        let note: String
        let multiplier: Double
        let restaurant: String
        let servingCount, gramsPerServing, millilitresPerServing: Double?
        let portionWeightEstimated: Bool?
        let portionUnit: PortionUnit?
        let verifiedPackName: String?
        let ingredients: [FoodIngredient]
        let piecesPerServing: Int?
        let quality: [String: Double]?
        let rejectedQuality: [String]?
        let publishedQuality: [String: Double]?
        let plantFoods: [String]?
        let productIngredients, icon: String?
        let countUnit: FoodCountUnit?

        init(_ item: Food) {
            name = item.name
            portion = item.portion
            kcal = item.kcal
            protein = item.protein
            fat = item.fat
            carbs = item.carbs
            fiber = item.fiber
            sugars = item.sugars
            saturatedFat = item.saturatedFat
            sodium = item.sodium
            sourceURL = item.sourceURL
            sourceType = item.sourceType
            estimatedFields = item.estimatedFields
            note = item.note
            multiplier = item.multiplier
            restaurant = item.restaurant
            servingCount = item.servingCount
            gramsPerServing = item.gramsPerServing
            millilitresPerServing = item.millilitresPerServing
            portionWeightEstimated = item.portionWeightEstimated
            portionUnit = item.portionUnit
            verifiedPackName = item.verifiedPackName
            ingredients = item.ingredients ?? []
            piecesPerServing = item.piecesPerServing
            quality = item.quality
            rejectedQuality = item.rejectedQuality
            publishedQuality = item.publishedQuality
            plantFoods = item.plantFoods
            productIngredients = item.productIngredients
            icon = item.icon
            countUnit = item.countUnit
        }

        func makeFood() -> Food {
            Food(name: name, portion: portion, kcal: kcal, protein: protein, fat: fat, carbs: carbs,
                 fiber: fiber, sugars: sugars, saturatedFat: saturatedFat, sodium: sodium,
                 sourceURL: sourceURL, sourceType: sourceType, estimatedFields: estimatedFields,
                 note: note, multiplier: multiplier, restaurant: restaurant, servingCount: servingCount,
                 gramsPerServing: gramsPerServing, millilitresPerServing: millilitresPerServing,
                 portionWeightEstimated: portionWeightEstimated, portionUnit: portionUnit,
                 verifiedPackName: verifiedPackName, ingredients: ingredients.isEmpty ? nil : ingredients,
                 piecesPerServing: piecesPerServing, quality: quality, rejectedQuality: rejectedQuality,
                 publishedQuality: publishedQuality, plantFoods: plantFoods,
                 productIngredients: productIngredients, icon: icon, countUnit: countUnit)
        }

        // Validate the file before any portion arithmetic, formatting or diary previews.
        // FoodDraft also checks cross-field conflicts such as saturated fat exceeding fat.
        func validate(_ food: Food) throws {
            guard sourceType != "apple_health", sourceURL == nil || food.sourceLink != nil,
                  countUnit == countUnit?.validated,
                  name.utf8.count <= 4096, ingredients.count <= 512, (plantFoods?.count ?? 0) <= 512,
                  (estimatedFields?.count ?? 0) <= Food.primaryFields.count,
                  (rejectedQuality?.count ?? 0) <= MealSchema.QualityKey.allCases.count else { throw Problem.invalid }

            guard (0.0001...10).contains(multiplier), (servingCount ?? 1) > 0, (servingCount ?? 1) <= 1000,
                  (1...1000).contains(piecesPerServing ?? 1),
                  validSize(gramsPerServing), validSize(millilitresPerServing),
                  let kcal, (0...50_000).contains(kcal), (0...4_000_000).contains(sodium ?? 0),
                  validGrams(protein, fat, carbs, fiber, sugars, saturatedFat) else { throw Problem.invalid }

            for (key, value) in quality ?? [:] {
                guard let field = MealSchema.QualityKey(rawValue: key),
                      (0...field.maximum).contains(value) else { throw Problem.invalid }
            }
            for (key, value) in publishedQuality ?? [:] {
                guard let field = MealSchema.QualityKey(rawValue: key),
                      (0...max(10_000, field.maximum)).contains(value) else { throw Problem.invalid }
            }
            for row in ingredients {
                guard !row.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      (0...50_000).contains(row.kcal), validSize(row.grams),
                      validGrams(row.protein, row.fat, row.carbs, row.fiber) else { throw Problem.invalid }
            }
            guard FoodDraft(food).problem == nil else { throw Problem.invalid }
        }

        private func validSize(_ value: Double?) -> Bool {
            guard let value else { return true }
            return value > 0 && value <= 100_000
        }

        private func validGrams(_ values: Double?...) -> Bool {
            values.allSatisfy { (0...10_000).contains($0 ?? 0) }
        }
    }

    static func filename(for food: Food) -> String {
        let separators = CharacterSet(charactersIn: "/\\:").union(.controlCharacters).union(.whitespacesAndNewlines)
        let title = food.name.components(separatedBy: separators).filter { !$0.isEmpty }.joined(separator: " ")
        var base = ""
        for letter in title.drop(while: { $0 == "." || $0 == " " }).prefix(64) {
            guard base.utf8.count + letter.utf8.count <= 180 else { break }
            base.append(letter)
        }
        return (base.isEmpty ? "Ainsi Food" : base) + "." + fileExtension
    }

    static func data(for food: Food) throws -> Data {
        let details = Details(food)
        try details.validate(food)
        let data = try JSONEncoder().encode(Document(version: 1, food: details))
        guard data.count <= byteLimit else { throw Problem.tooLarge }
        return data
    }

    static func decode(_ data: Data) throws -> Food {
        guard data.count <= byteLimit else { throw Problem.tooLarge }
        guard let document = try? JSONDecoder().decode(Document.self, from: data) else { throw Problem.invalid }
        guard document.version == 1 else { throw Problem.unsupported }
        let food = document.food.makeFood()
        try document.food.validate(food)
        return food
    }

    static func accepts(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == fileExtension
    }

    // A provider may need to download the file. Coordinate on a background
    // thread, hold access only while reading, and never write to the original.
    static func read(from url: URL) throws -> Food {
        guard accepts(url) else { throw Problem.invalid }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var result: Result<Data, Error>?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { file in
            result = Result {
                guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw Problem.invalid
                }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                return try handle.read(upToCount: byteLimit + 1) ?? Data()
            }
        }
        guard error == nil, let data = try? result?.get() else { throw Problem.unavailable }
        return try decode(data)
    }
}

struct FoodShareButton: View {
    let food: Food
    @Binding var attachment: ShareAttachment?
    @State private var problem: String?

    var body: some View {
        Button("Share food", systemImage: "square.and.arrow.up") {
            do {
                attachment = try ShareAttachment(filename: SharedFood.filename(for: food),
                                                 data: SharedFood.data(for: food))
            } catch SharedFood.Problem.invalid {
                problem = "Check the portion, nutrition and source before sharing this food."
            } catch {
                problem = (error as? SharedFood.Problem)?.errorDescription
                    ?? "Check the free space on your iPhone and try again."
            }
        }
        .accessibilityHint("Shares this portion, nutrition, ingredients and food notes as one Ainsi file.")
        .accessibilityIdentifier("food.share")
        .alert("Couldn’t share food", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }
}
