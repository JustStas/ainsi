import XCTest
import UniformTypeIdentifiers
@testable import Ainsi

final class SharedFoodTests: XCTestCase {
    func testRoundTripPreservesEditablePortionAndNutritionWithoutSharingDiaryIdentity() throws {
        let ingredient = FoodIngredient(name: "Avocado", grams: 80, kcal: 128, protein: 1.6, fat: 11.8, carbs: 6.8, fiber: 5.4)
        let original = Food(name: "Ролл с авокадо", portion: "2 wraps", kcal: 680, protein: 24.5,
                            fat: 32, carbs: 74, fiber: 12, sugars: 9, saturatedFat: 6, sodium: 880,
                            sourceURL: "https://example.org/menu", sourceType: "menu", estimatedFields: ["fiber"],
                            note: "Without sauce", multiplier: 0.375, restaurant: "Café", servingCount: 2,
                            gramsPerServing: 200, portionWeightEstimated: true, portionUnit: .grams,
                            ingredients: [ingredient], piecesPerServing: 2, quality: ["fruitVegG": 80],
                            rejectedQuality: ["ironMg"], publishedQuality: ["calciumMg": 100],
                            plantFoods: ["avocado"], productIngredients: "Tortilla, avocado",
                            fromRitmDevice: true, icon: "burrito")

        let data = try SharedFood.data(for: original)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.localizedCaseInsensitiveContains(original.id.uuidString))
        XCTAssertFalse(json.contains("fromRitmDevice"))
        let received = try SharedFood.decode(data)
        XCTAssertNotEqual(received.id, original.id)
        XCTAssertNotEqual(try SharedFood.decode(data).id, received.id)
        var expected = original
        expected.id = received.id
        expected.fromRitmDevice = nil
        XCTAssertEqual(received, expected)

        var draft = FoodDraft(received)
        XCTAssertEqual(draft.quantity, "150")
        XCTAssertEqual(draft.food, received)
        draft.quantity = "200"
        XCTAssertEqual(draft.food?.multiplier, 0.5)
        XCTAssertEqual(draft.food?.ingredients, [ingredient])
    }

    func testRejectsMalformedOrUnsupportedFilesAndInvalidAmounts() throws {
        let data = try SharedFood.data(for: Food(name: "Soup", kcal: 250))
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(document["version"] as? Int, 1)
        let food = try XCTUnwrap(document["food"] as? [String: Any])
        XCTAssertThrowsError(try SharedFood.decode(Data("broken".utf8)))
        document["version"] = 2
        XCTAssertThrowsError(try SharedFood.decode(JSONSerialization.data(withJSONObject: document)))
        document["version"] = 1
        for (key, value) in ["multiplier": 0.0, "kcal": -1, "protein": 1e100, "gramsPerServing": -2] {
            var invalid = food
            invalid[key] = value
            document["food"] = invalid
            let payload = try JSONSerialization.data(withJSONObject: document)
            XCTAssertThrowsError(try SharedFood.decode(payload), key)
        }
    }

    func testReadsOneNamedFileAndRejectsOversizedValidJSON() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let food = Food(name: "../Кофе/молоко:\n" + String(repeating: "☕️", count: 100), kcal: 65)
        let name = SharedFood.filename(for: food)
        XCTAssertTrue(name.hasSuffix(".ainsifood"))
        XCTAssertFalse(name.hasPrefix("."))
        XCTAssertNil(name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\n")))
        XCTAssertLessThanOrEqual(name.utf8.count, 255)
        let file = folder.appending(path: name)
        var data = try SharedFood.data(for: food)
        try data.write(to: file)
        XCTAssertEqual(try SharedFood.read(from: file).name, food.name)
        data.append(Data(repeating: 0x20, count: 1_048_577 - data.count))
        try data.write(to: file)
        XCTAssertThrowsError(try SharedFood.read(from: file))
    }

    func testUntrustedReferencesAndHiddenNutrientsCannotEnterTheDiary() throws {
        let data = try SharedFood.data(for: Food(name: "Tea", kcal: 0, millilitresPerServing: 250,
                                                 portionUnit: .millilitres, quality: [:],
                                                 publishedQuality: ["fluidsMl": 250]))
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let original = try XCTUnwrap(document["food"] as? [String: Any])
        let id = UUID()
        var food = original
        food["id"] = id.uuidString
        food["fromRitmDevice"] = true
        document["food"] = food
        let imported = try SharedFood.decode(JSONSerialization.data(withJSONObject: document))
        XCTAssertNotEqual(imported.id, id)
        XCTAssertNil(imported.fromRitmDevice)
        XCTAssertEqual(imported.quality, [:])
        XCTAssertEqual(imported.nutrients[.fluidsMl]?.value, 250)
        for (field, value) in [
            "sourceURL": "file:///private/file", "sourceType": "apple_health",
            "quality": ["waterMl": 1e100], "publishedQuality": ["ironMg": -1],
            "ingredients": [["name": "Incomplete ingredient"]], "piecesPerServing": 0
        ] as [String: Any] {
            var invalid = original
            invalid[field] = value
            document["food"] = invalid
            XCTAssertThrowsError(try SharedFood.decode(JSONSerialization.data(withJSONObject: document)), field)
        }
        XCTAssertFalse(SharedFood.accepts(URL(string: "https://example.org/a.ainsifood")!))
        XCTAssertFalse(SharedFood.accepts(URL(fileURLWithPath: "/tmp/food.json")))
    }

    func testAppOwnsTheExportedFoodDocumentType() throws {
        let exports = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UTExportedTypeDeclarations") as? [[String: Any]])
        let declaration = try XCTUnwrap(exports.first {
            let tags = $0["UTTypeTagSpecification"] as? [String: Any]
            return (tags?["public.filename-extension"] as? [String])?.contains("ainsifood") == true
        })
        let type = try XCTUnwrap(declaration["UTTypeIdentifier"] as? String)
        let registered = try XCTUnwrap(UTType(filenameExtension: "ainsifood"))
        XCTAssertEqual(registered.identifier, type)
        XCTAssertTrue(registered.conforms(to: .data))
        XCTAssertTrue(registered.conforms(to: .content))
        let documents = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let food = try XCTUnwrap(documents.first { ($0["LSItemContentTypes"] as? [String])?.contains(type) == true })
        XCTAssertEqual(food["LSHandlerRank"] as? String, "Owner")
    }

    func testExportUsesOnlyTheSelectedFoodAndCleansUpAfterDismissal() throws {
        var draft = FoodDraft(Food(name: "Toast", kcal: 300, protein: 12, servingCount: 2))
        draft.quantity = "1"
        let food = try XCTUnwrap(draft.food)
        var file: ShareAttachment? = try ShareAttachment(filename: SharedFood.filename(for: food),
                                                        data: SharedFood.data(for: food))
        let url = try XCTUnwrap(file?.url)
        let received = try SharedFood.read(from: url)
        XCTAssertEqual(received.name, "Toast")
        XCTAssertEqual(received.multiplier, 0.5)
        XCTAssertEqual([received].total(\.protein).value, 6)
        XCTAssertEqual([received].total(\.kcal).value, 150)
        file = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
