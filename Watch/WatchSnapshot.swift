import Foundation
#if os(watchOS)
import Security
import WidgetKit
#endif

/// One replaceable summary. No food entries, photos, water IDs or future weight projections.
struct WatchSnapshot: Codable, Equatable {
    static let transferKey = "ainsi.snapshot"
    static let request = Data("ainsi.today".utf8)
    static let refreshInterval: TimeInterval = 3600

    let day: AinsiDaySnapshot
    let sentAt: Date
    private let acknowledgmentsVersion: Int

    init(day: AinsiDaySnapshot, sentAt: Date = .now) {
        acknowledgmentsVersion = Acknowledgments.currentVersion
        self.day = AinsiDaySnapshot(
            day: day.day, kcal: day.kcal, target: day.target, protein: day.protein, fat: day.fat,
            carbs: day.carbs, partial: day.partial, fiber: day.fiber, proteinGoal: day.proteinGoal,
            fatGoal: day.fatGoal, carbsGoal: day.carbsGoal, fiberGoal: day.fiberGoal,
            water: day.water, fluids: day.fluids, fluidGoal: day.fluidGoal,
            weight: day.weight, themeIcon: day.themeIcon
        )
        self.sentAt = sentAt
    }

    var data: Data? { try? JSONEncoder().encode(self) }

    static func decode(_ data: Data) -> WatchSnapshot? {
        // Reject pre-update keychain values and queued transfers, even if dated today.
        guard let snapshot = try? JSONDecoder().decode(Self.self, from: data),
              snapshot.acknowledgmentsVersion == Acknowledgments.currentVersion else { return nil }
        return snapshot
    }

    func current(at now: Date) -> AinsiDaySnapshot? {
        day.day == AinsiDaySnapshot.key(now) ? day : nil
    }

    func replaces(_ previous: WatchSnapshot?, at now: Date) -> Bool {
        guard current(at: now) != nil else { return false }
        guard let previous, previous.current(at: now) != nil else { return true }
        return sentAt > previous.sentAt
    }
}

#if os(watchOS)
/// The watch app and its complication have the same default keychain access group.
/// Only the app writes. The item never syncs to iCloud or migrates to another device.
enum WatchSnapshotStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Ainsi.WatchSnapshot",
         kSecAttrAccount as String: "today"]
    }

    static func load() -> WatchSnapshot? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return WatchSnapshot.decode(data)
    }

    @MainActor static func save(_ snapshot: WatchSnapshot) -> Bool {
        let previous = load()
        guard snapshot.replaces(previous, at: .now), let data = snapshot.data else { return false }
        let values: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { return false }
        if previous?.day != snapshot.day { WidgetCenter.shared.reloadAllTimelines() }
        return true
    }
}
#endif
