import Foundation
import WidgetKit

struct WidgetWeight: Codable, Equatable {
    var average: Double?
    var count: Int
    var averages: [Double?]
    var lower, upper: Double?
    var status: String?
}

struct AinsiDaySnapshot: Codable, Equatable {
    var day: String
    var kcal, target, protein, fat, carbs: Double?
    var partial: Set<String> = []
    // Optional additions keep existing Lock Screen snapshots readable after an upgrade.
    var fiber, proteinGoal, fatGoal, carbsGoal, fiberGoal: Double?
    var water, fluids, fluidGoal: Double?
    var weight: WidgetWeight?
    var followingWeights: [String: WidgetWeight]?
    var themeBackground, themeMode, themeIcon: String?
    var waterIDs: Set<UUID>?

    static func key(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    func forDate(_ date: Date) -> Self {
        let key = Self.key(date)
        if key == day { return self }
        return Self(day: key, kcal: 0, target: target, protein: 0, fat: 0, carbs: 0,
                    fiber: 0, proteinGoal: proteinGoal, fatGoal: fatGoal, carbsGoal: carbsGoal, fiberGoal: fiberGoal,
                    water: 0, fluids: 0, fluidGoal: fluidGoal,
                    weight: followingWeights?[key],
                    themeBackground: themeBackground, themeMode: themeMode, themeIcon: themeIcon)
    }

    var balance: Double? {
        guard let target, target > 0, let kcal, !partial.contains("kcal") else { return nil }
        return target - kcal
    }

    var percent: Double? {
        guard let target, target > 0, let kcal else { return nil }
        return min(1, max(0, kcal / target))
    }

    private func text(_ number: Double?, _ field: String) -> String {
        guard let number, number.isFinite else { return "—" }
        return (partial.contains(field) ? "≥" : "") + Self.number(number)
    }

    static func number(_ value: Double) -> String {
        value.rounded().formatted(.number.grouping(.never).precision(.fractionLength(0)))
    }

    var energyText: String { text(kcal, "kcal") }
    var proteinText: String { text(protein, "protein") }
    var fatText: String { text(fat, "fat") }
    var carbsText: String { text(carbs, "carbs") }
    var balanceText: String {
        guard let balance else { return partial.contains("kcal") ? "Partial" : target == nil ? "No goal" : "—" }
        return Self.number(abs(balance)) + (balance < 0 ? " over" : " left")
    }
}

enum AinsiWidgetStore {
    static let energyKind = "RitmDailyNutrition"
    static let macroKind = "RitmDailyMacros"

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.local.ration.Ritm")
    }

    private static var file: URL? {
        container?.appendingPathComponent("today.json")
    }

    static func load() -> AinsiDaySnapshot? {
        guard let url = file, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AinsiDaySnapshot.self, from: data)
    }

    @MainActor static func publish(_ snapshot: AinsiDaySnapshot) {
        guard var url = file, load() != snapshot else { return }
        do {
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try? url.setResourceValues(flags)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // A later foreground refresh retries the write. Never log nutrition data.
            NSLog("Ainsi could not update the widget snapshot (%ld)", (error as NSError).code)
        }
    }
}
