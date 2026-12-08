import Foundation

struct BarcodeCode: Identifiable {
    let id: String

    // Read GS1 Digital Link locally. Never open the scanned URL or forward its
    // host, qualifiers, serial number or query to the product lookup.
    private static func digitalLinkGTIN(_ raw: String) -> String? {
        guard let link = URLComponents(string: raw),
              let scheme = link.scheme?.lowercased(), ["http", "https"].contains(scheme),
              link.host?.isEmpty == false, link.user == nil, link.password == nil else { return nil }
        let path = link.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        guard let index = path.firstIndex(of: "01"), index + 1 < path.count,
              !stride(from: index + 2, to: path.count, by: 2).contains(where: { path[$0] == "01" })
        else { return nil }
        return String(path[index + 1])
    }

    static func validated(_ raw: String) -> String? {
        let digits: String
        if raw.contains(":") {
            guard let gtin = digitalLinkGTIN(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
            digits = gtin
        } else {
            digits = raw.filter { !$0.isWhitespace && $0 != "-" }
        }
        guard [8, 12, 13, 14].contains(digits.count), digits.contains(where: { $0 != "0" }),
              digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let checksum = digits.utf8.reversed().enumerated().reduce(0) {
            $0 + Int($1.element - 48) * ($1.offset.isMultiple(of: 2) ? 1 : 3)
        }
        guard checksum.isMultiple(of: 10) else { return nil }
        // Digital Links pad to 14 digits. Use the same cache key as the printed
        // EAN/UPC and retain the indicator digit on true GTIN-14 packages.
        if digits.count == 14, digits.hasPrefix("000000") { return String(digits.suffix(8)) }
        let ean = digits.count == 14 && digits.first == "0" ? digits.dropFirst() : digits[...]
        return String(ean.count == 13 && ean.first == "0" ? ean.dropFirst() : ean)
    }
}

struct BarcodeBudget {
    private var requests = [Date]()

    mutating func take(at now: Date) -> Bool {
        requests.removeAll { now.timeIntervalSince($0) >= 60 }
        guard requests.count < 15 else { return false }
        requests.append(now)
        return true
    }
}

struct BarcodeStore {
    private let directory: URL
    @MainActor private static var budget = BarcodeBudget()

    init(diaryURL: URL) {
        directory = diaryURL.deletingLastPathComponent()
            .appendingPathComponent(".\(diaryURL.lastPathComponent).barcodes", isDirectory: true)
    }

    private func file(_ raw: String) throws -> URL {
        guard let code = BarcodeCode.validated(raw) else { throw CocoaError(.fileWriteInvalidFileName) }
        return directory.appendingPathComponent(code + ".json")
    }

    func load(_ code: String) -> Food? {
        guard let data = try? Data(contentsOf: file(code)),
              let food = try? JSONDecoder().decode(Food.self, from: data),
              FoodDraft(food).food != nil else { return nil }
        return RecentFoods.repeatFood(food)
    }

    func save(_ food: Food, code: String) throws {
        let url = try file(code)
        var product = food
        product.multiplier = 1
        guard FoodDraft(product).food != nil else { throw CocoaError(.fileWriteUnknown) }
        try prepareDirectory()
        try JSONEncoder().encode(product).write(to: url, options: [.atomic, .completeFileProtection])
        NotificationCenter.default.post(name: .init("AinsiSidecarChanged"), object: directory)
    }

    private func prepareDirectory() throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.complete])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
    }

    func cloudEntries() throws -> [String: Data] {
        let files: [URL]
        do { files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [:] }
        var entries = [String: Data]()
        for path in files where path.pathExtension == "json" {
            let code = path.deletingPathExtension().lastPathComponent
            let data = try Data(contentsOf: path)
            try validateProduct(data, code: code)
            // Keep the original ID and bytes. load() intentionally gives each scan a fresh ID.
            entries[code] = data
        }
        return entries
    }

    private func validateProduct(_ data: Data, code: String) throws {
        guard BarcodeCode.validated(code) == code,
              FoodDraft(try JSONDecoder().decode(Food.self, from: data)).food != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    func applyCloudEntries(_ entries: [String: Data]) throws {
        let existing = try cloudEntries()
        guard existing != entries else { return }
        for (code, bytes) in entries { try validateProduct(bytes, code: code) }
        if !entries.isEmpty { try prepareDirectory() }
        for (code, bytes) in entries where existing[code] != bytes {
            try bytes.write(to: file(code), options: [.atomic, .completeFileProtection])
        }
        for code in existing.keys where entries[code] == nil {
            try FileManager.default.removeItem(at: file(code))
        }
    }

    @MainActor func fetch(_ code: String) async throws -> Food? {
        guard let code = BarcodeCode.validated(code) else { return nil }
        #if DEBUG
        if UserDefaults.standard.string(forKey: "testDiary") != nil {
            if UserDefaults.standard.bool(forKey: "testBarcodeOffline") { throw URLError(.notConnectedToInternet) }
            if UserDefaults.standard.bool(forKey: "testBarcode") {
                guard code == "4006381333931" else { return nil }
                return Food(name: "Test oats", kcal: 360, protein: 12, fat: 6, carbs: 60, fiber: 8,
                            sourceType: "openfoodfacts", servingCount: 1, gramsPerServing: 100)
            }
        }
        #endif
        guard Self.budget.take(at: Date()) else { throw BudgetExceeded() }
        return try await BarcodeProduct.fetch(code)
    }

    private struct BudgetExceeded: LocalizedError {
        var errorDescription: String? { "Too many lookups. Try again in a minute or enter the label manually." }
    }
}
