import UIKit

// Only typed, non-content fields cross the boundary into storage and the share sheet.
// Never store the request, response, account, URLs, error descriptions or userInfo.
@MainActor
final class AnalysisDiagnostics: NSObject {
    static let shared = AnalysisDiagnostics(file: URL.cachesDirectory.appending(path: "AnalysisDiagnostics.json"))
    enum Kind: String, Codable { case photo, description, label, correction, nutrients, connectionTest }
    enum Stage: String, Codable {
        case preparing, authentication, models, selectingModel, sending, streaming, decoding, reviewing, applying, verifyingReply
    }
    enum Outcome: String, Codable { case running, success, failed, cancelled, interrupted, partial, noFood }
    enum Issue: String, Codable {
        case authentication, http, network, timedOut, offline, connectionLost, invalidData, unavailableModel
        case streamError, responseFailed, incomplete, refused, emptyResponse, unexpectedReply, rejectedResult, other
    }

    private enum Model: String, Codable {
        case automatic, other
        case luna = "gpt-6-luna", terra = "gpt-6.1-terra"
        case sol = "gpt-6-sol", sol61 = "gpt-6.1-sol", sol62 = "gpt-6.2-sol"
        case astra = "gpt-6-astra", astra62 = "gpt-6.2-astra", astra63 = "gpt-6.3-astra"

        init(_ slug: String) {
            self = slug.isEmpty ? .automatic : (Self(rawValue: slug) ?? .other)
        }
    }

    private struct Report: Codable {
        let appVersion: String
        let build: String
        let iOS: String
        let attempts: [Entry]
    }

    private static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    private final class Entry: Codable {
        var startedAt = Date()
        let build: String
        let kind: Kind
        let selectedModel: Model
        var resolvedModel: Model?
        var stage = Stage.preparing
        var outcome = Outcome.running
        var durationMs = 0
        var backgrounded = false
        var httpStatus: Int?
        var urlErrorCode: Int?
        var issue: Issue?

        @MainActor init(_ kind: Kind, preferred: String) {
            self.kind = kind
            selectedModel = Model(preferred)
            build = AnalysisDiagnostics.build
            backgrounded = UIApplication.shared.applicationState == .background
        }

        func capture(_ error: Error) {
            if let urlError = error as? URLError {
                urlErrorCode = urlError.code.rawValue
                switch urlError.code {
                case .timedOut: issue = .timedOut
                case .notConnectedToInternet: issue = .offline
                case .networkConnectionLost: issue = .connectionLost
                default: issue = .network
                }
            } else if let failure = error as? AuthFailure {
                httpStatus = failure.httpStatus ?? httpStatus
                issue = .authentication
            } else if let failure = error as? AnalysisFailure {
                issue = failure.issue
            } else if error is InterruptedResponse {
                issue = .incomplete
            } else if stage == .applying {
                issue = .rejectedResult
            } else if error is DecodingError || stage == .streaming {
                issue = .invalidData
            } else {
                issue = .other
            }
        }
    }

    // Identity follows the task through suspension and concurrent corrections.
    private struct Context {
        let store: AnalysisDiagnostics
        let entry: Entry
    }
    @TaskLocal private static var current: Context?
    private let file: URL?
    private var entries: [Entry] = []
    private static let writes = DispatchQueue(label: "Ainsi.analysisDiagnostics", qos: .utility)

    init(file: URL?) {
        self.file = file
        super.init()
        if let file, let data = try? Data(contentsOf: file) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let saved = try? decoder.decode(Report.self, from: data) {
                entries = Array(saved.attempts.suffix(20))
                for entry in entries where entry.outcome == .running { entry.outcome = .interrupted }
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(didEnterBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    @objc private func didEnterBackground() {
        for entry in entries where entry.outcome == .running {
            entry.backgrounded = true
            save(entry)
        }
    }

    private func save(_ entry: Entry) {
        entry.durationMs = max(0, Int(-entry.startedAt.timeIntervalSinceNow * 1000))
        guard let file else { return }
        let data = report()
        Self.writes.async {
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func report() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let snapshot = Report(appVersion: version, build: Self.build, iOS: UIDevice.current.systemVersion, attempts: entries)
        return (try? encoder.encode(snapshot)) ?? Data("{}".utf8)
    }

    private func begin(_ kind: Kind, preferred: String) -> Context {
        let entry = Entry(kind, preferred: preferred)
        if entries.count == 20 { entries.removeFirst() }
        entries.append(entry)
        save(entry)
        return Context(store: self, entry: entry)
    }

    static func step(_ stage: Stage, model: String? = nil, httpStatus: Int? = nil) {
        guard let context = current else { return }
        let entry = context.entry
        entry.stage = stage
        if let model { entry.resolvedModel = Model(model) }
        if let httpStatus { entry.httpStatus = httpStatus }
        if stage == .sending && httpStatus == nil { entry.httpStatus = nil }
        context.store.save(entry)
    }

    static func recovered(_ error: Error) { current?.entry.capture(error) }
    static func noFood() { current?.entry.outcome = .noFood }

    private static func finish(_ error: Error?) {
        guard let context = current else { return }
        let entry = context.entry
        if let error {
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                entry.outcome = .cancelled
            } else {
                entry.outcome = .failed
                entry.capture(error)
            }
        } else if entry.outcome == .running {
            entry.outcome = entry.issue == nil ? .success : .partial
        }
        context.store.save(entry)
    }

    static func track<T>(_ kind: Kind, preferred: String = "", store: AnalysisDiagnostics? = nil,
                         operation: () async throws -> T) async rethrows -> T {
        // Nested analysis and local validation belong to the same user action.
        if current != nil { return try await operation() }
        let context = (store ?? shared).begin(kind, preferred: preferred)
        return try await $current.withValue(context) {
            do {
                let result = try await operation()
                finish(nil)
                return result
            } catch {
                finish(error)
                throw error
            }
        }
    }
}
