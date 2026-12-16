import Combine
import UIKit

/// One local decision per installation. A new notice version requires a new opt-in.
/// No food content, credentials or account identifiers belong in this record.
@MainActor final class AnalysisConsent: ObservableObject {
    static let shared: AnalysisConsent = {
        #if DEBUG && targetEnvironment(simulator)
        if let id = UserDefaults.standard.string(forKey: "testDiary"), UUID(uuidString: id) != nil,
           let defaults = UserDefaults(suiteName: "AinsiConsentTests." + id) {
            return AnalysisConsent(defaults: defaults)
        }
        #endif
        return AnalysisConsent(defaults: .standard)
    }()

    private static let key = "openAI.mealConsent.v1"
    private let defaults: UserDefaults
    private let isBackground: @MainActor () -> Bool
    @Published private(set) var allowed: Bool
    @Published private(set) var background: Bool
    private var observer: AnyCancellable?
    private var active = [UUID: (purpose: Purpose, cancel: () -> Void)]()

    init(defaults: UserDefaults, isBackground: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .background }) {
        self.defaults = defaults
        self.isBackground = isBackground
        let record = defaults.dictionary(forKey: Self.key)
        let valid = record?["allowedAt"] is Date
        allowed = valid
        background = valid && record?["backgroundAllowedAt"] is Date
        // A scene can leave the foreground before the app-level change is posted.
        let notifications = NotificationCenter.default
        observer = notifications.publisher(for: UIApplication.didEnterBackgroundNotification)
            .merge(with: notifications.publisher(for: UIScene.didEnterBackgroundNotification))
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.enteredBackground() }
            }
    }

    func allow(background: Bool) {
        let now = Date()
        var record = ["allowedAt": now]
        if background { record["backgroundAllowedAt"] = now }
        defaults.set(record, forKey: Self.key)
        allowed = true
        self.background = background
    }

    func setBackground(_ enabled: Bool) {
        guard allowed, var record = defaults.dictionary(forKey: Self.key) else { return }
        record["backgroundAllowedAt"] = enabled ? Date() : nil
        defaults.set(record, forKey: Self.key)
        background = enabled
        if !enabled && isBackground() { enteredBackground() }
    }

    func revoke() {
        defaults.removeObject(forKey: Self.key)
        if defaults.bool(forKey: "barcodeAutoFill") { defaults.set(false, forKey: "barcodeAutoFill") }
        allowed = false
        background = false
        for request in active.values where request.purpose == .food { request.cancel() }
    }

    enum Purpose { case food, connectionTest }

    func enteredBackground() {
        for request in active.values where request.purpose == .connectionTest || !background {
            request.cancel()
        }
    }

    func check(_ purpose: Purpose) throws {
        try Task.checkCancellation()
        guard purpose != .food || allowed else {
            throw AnalysisFailure("Allow meal sharing with OpenAI in Settings → ChatGPT to analyse food.")
        }
        guard !isBackground() || (purpose == .food && background) else {
            throw InterruptedResponse()
        }
    }

    // All meal endpoints pass through this gate, including requests from minimised
    // editors. A fixed connection probe never sends food and runs only in the foreground.
    func perform<T>(_ purpose: Purpose, operation: @escaping () async throws -> T) async throws -> T {
        try check(purpose)
        let id = UUID()
        let job = Task {
            try check(purpose)
            let value = try await operation()
            try Task.checkCancellation()
            return value
        }
        active[id] = (purpose, { job.cancel() })
        defer { active[id] = nil }
        do {
            return try await withTaskCancellationHandler {
                try await job.value
            } onCancel: { job.cancel() }
        } catch {
            if job.isCancelled && !Task.isCancelled { throw InterruptedResponse() }
            throw error
        }
    }
}
