import Foundation
import Combine

struct Food: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var portion = ""
    var kcal, protein, fat, carbs, fiber: Double?
    var sourceURL: String?
    var sourceType = "manual"
    var note = ""
    var multiplier = 1.0
    var restaurant = ""
}

struct Analysis {
    var items: [Food]
    var summary: String
}

extension Array where Element == Food {
    func total(_ field: KeyPath<Food, Double?>) -> (value: Double, complete: Bool) {
        (reduce(0) { $0 + ($1[keyPath: field] ?? 0) * $1.multiplier },
         allSatisfy { $0[keyPath: field] != nil })
    }
}

enum Day {
    static var calendar: Calendar { Calendar(identifier: .gregorian) }
    static func key(_ date: Date) -> String {
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }
    static func date(_ key: String) -> Date {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return .now }
        return calendar.date(from: DateComponents(year:p[0], month:p[1], day:p[2])) ?? .now
    }
}

@MainActor final class Diary: ObservableObject {
    struct State: Codable {
        var meals = [String: [Food]]()
        var completed = Set<String>()
        var weights = [String: Double]()
        var settings = CoachSettings()
    }

    private let url: URL
    private var readFailed = false
    @Published private var state = State()
    @Published var error: String?
    var weights: [String:Double] { state.weights }
    var settings: CoachSettings { state.settings }
    var dailyCalories: [String:Double] {
        Dictionary(uniqueKeysWithValues: state.completed.map { ($0, foods($0).total(\.kcal).value) })
    }
    func foods(_ day: String) -> [Food] { state.meals[day] ?? [] }
    func complete(_ day: String) -> Bool { state.completed.contains(day) }

    init(url: URL = URL.documentsDirectory.appendingPathComponent("diary.json")) {
        self.url = url
        do {
            state = try JSONDecoder().decode(State.self, from: Data(contentsOf:url))
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile {
        } catch {
            readFailed = true
            self.error = "Дневник не открылся. Данные сохранены, изменения заблокированы."
        }
    }
    private func update(_ change: (inout State) -> Void) {
        guard !readFailed else { error = "Дневник недоступен. Перезапустите приложение."; return }
        var next = state
        change(&next)
        do {
            try JSONEncoder().encode(next).write(to: url, options:[.atomic, .completeFileProtection])
            state = next
        } catch { self.error = "Изменения не сохранены. Проверьте свободное место." }
    }
    func save(_ items: [Food], day: String) {
        update { next in
            var entries = foods(day)
            for item in items {
                if let i = entries.firstIndex(where: { $0.id == item.id }) { entries[i] = item }
                else { entries.append(item) }
            }
            next.meals[day] = entries
            next.completed.remove(day)
        }
    }
    func delete(_ item: Food, day: String) {
        update {
            $0.meals[day]?.removeAll { $0.id == item.id }
            $0.completed.remove(day)
        }
    }
    func toggleComplete(_ day: String) {
        guard !foods(day).isEmpty, foods(day).total(\.kcal).complete else { return }
        update { if !$0.completed.insert(day).inserted { $0.completed.remove(day) } }
    }
    func setWeight(_ value: Double?, day: String) { update { $0.weights[day] = value } }
    func setSettings(_ value: CoachSettings) { update { $0.settings = value } }
}
