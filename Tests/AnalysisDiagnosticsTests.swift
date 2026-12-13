import UIKit
import XCTest
@testable import Ainsi

@MainActor final class AnalysisDiagnosticsTests: XCTestCase {
    private typealias Trace = AnalysisDiagnostics

    private func rows(_ store: Trace) throws -> [[String: Any]] {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: store.report()) as? [String: Any])
        return try XCTUnwrap(root["attempts"] as? [[String: Any]])
    }

    func testNewInstallIncludesVersionsWithNoAttempts() async throws {
        let store = Trace(file: nil)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: store.report()) as? [String: Any])
        for key in ["appVersion", "build", "iOS"] {
            XCTAssertFalse(try XCTUnwrap(root[key] as? String).isEmpty)
        }
        XCTAssertTrue(try rows(store).isEmpty)
    }

    func testExportIsNamedAndRemovedAfterSharing() async throws {
        let store = Trace(file: nil)
        await Trace.track(.connectionTest, store: store) {}
        let snapshot = store.report()
        var first: DiagnosticReport? = DiagnosticReport(store: store)
        let url = try XCTUnwrap(first?.file)
        XCTAssertEqual(url.lastPathComponent, "Ainsi Diagnostics.json")
        XCTAssertEqual(try Data(contentsOf: url), snapshot)
        let second = DiagnosticReport(store: store)
        XCTAssertNotEqual(url, second.file)
        first = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(second.file)), snapshot)
    }

    func testReportKeepsTypedErrorsButDropsUntrustedContent() async throws {
        let store = Trace(file: nil)
        let secret = "PRIVATE@example.invalid"
        do {
            try await Trace.track(.photo, preferred: "gpt-6-sol-\(secret)", store: store) { @MainActor in
                Trace.step(.sending, model: secret)
                Trace.step(.sending, httpStatus: 429)
                throw AnalysisFailure("Provider said \(secret)", issue: .http)
            }
            XCTFail("A failed request must still throw")
        } catch is AnalysisFailure {}
        do {
            try await Trace.track(.connectionTest, store: store) { @MainActor in
                Trace.step(.models, httpStatus: 200)
                Trace.step(.sending, model: "gpt-6.1-terra")
                throw URLError(.cannotFindHost, userInfo: [
                    NSLocalizedDescriptionKey: secret, NSURLErrorFailingURLStringErrorKey: "https://\(secret)"
                ])
            }
            XCTFail("A network error must still throw")
        } catch is URLError {}
        let entries = try rows(store)
        XCTAssertFalse(String(decoding: store.report(), as: UTF8.self).contains("PRIVATE"))
        XCTAssertEqual(entries.compactMap { $0["issue"] as? String }, ["http", "network"])
        let http = try XCTUnwrap(entries.first)
        XCTAssertEqual(http["httpStatus"] as? Int, 429)
        XCTAssertEqual(http["selectedModel"] as? String, "other")
        XCTAssertEqual(http["resolvedModel"] as? String, "other")
        let network = try XCTUnwrap(entries.last)
        XCTAssertEqual(network["resolvedModel"] as? String, "gpt-6.1-terra")
        XCTAssertEqual(network["urlErrorCode"] as? Int, URLError.Code.cannotFindHost.rawValue)
        XCTAssertNil(network["httpStatus"], "Do not report the catalog status for a failed POST")
    }

    func testHTTPFailureRetainsTheStatusAndFailingPhase() async throws {
        let store = Trace(file: nil)
        let url = try XCTUnwrap(URL(string: "https://example.invalid"))
        let codes = [401, 403, 429, 500]
        for code in codes {
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil))
            do {
                try await Trace.track(.connectionTest, store: store) {
                    try await Analyzer.check(response, stage: code == 401 ? .models : .sending)
                }
                XCTFail("HTTP failure should prevent verification")
            } catch {}
        }
        let entries = try rows(store)
        XCTAssertEqual(entries.compactMap { $0["httpStatus"] as? Int }, codes)
        XCTAssertEqual(entries.compactMap { $0["stage"] as? String }, ["models", "sending", "sending", "sending"])
        XCTAssertEqual(entries.compactMap { $0["issue"] as? String }, ["authentication", "authentication", "http", "http"])
    }

    func testOnlyLatestTwentyAttemptsAndOneEntryForNestedAnalysis() async throws {
        let store = Trace(file: nil)
        await Trace.track(.description, store: store) {}
        for _ in 0..<19 { await Trace.track(.correction, store: store) {} }
        await Trace.track(.label, store: store) {
            await Trace.track(.photo, store: store) { @MainActor in Trace.step(.reviewing) }
        }
        let entries = try rows(store)
        XCTAssertEqual(entries.compactMap { $0["kind"] as? String }, Array(repeating: "correction", count: 19) + ["label"])
        XCTAssertEqual(entries.last?["stage"] as? String, "reviewing")
    }

    func testCancellationPartialRecoveryAndNoFoodHaveDistinctOutcomes() async throws {
        let store = Trace(file: nil)
        let cancellations: [Error] = [CancellationError(), URLError(.cancelled)]
        for error in cancellations {
            _ = try? await Trace.track(.photo, store: store) { throw error }
        }
        await Trace.track(.photo, store: store) { @MainActor in Trace.recovered(URLError(.networkConnectionLost)) }
        await Trace.track(.description, store: store) { @MainActor in Trace.noFood() }
        let entries = try rows(store)
        XCTAssertEqual(entries.compactMap { $0["outcome"] as? String }, ["cancelled", "cancelled", "partial", "noFood"])
        XCTAssertEqual(entries.compactMap { $0["issue"] as? String }, ["connectionLost"])
    }

    func testOverlappingRequestsKeepTheirOwnStagesAndModels() async throws {
        let store = Trace(file: nil)
        let started = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        let check = Task {
            await Trace.track(.connectionTest, store: store) { @MainActor in
                started.continuation.finish()
                for await _ in resume.stream {}
                Trace.step(.verifyingReply, model: "gpt-6-luna")
            }
        }
        for await _ in started.stream {}
        await Trace.track(.correction, store: store) { @MainActor in
            Trace.step(.reviewing, model: "gpt-6-sol")
            resume.continuation.finish()
            await check.value
        }
        let entries = try rows(store)
        XCTAssertEqual(entries.compactMap { $0["stage"] as? String }, ["verifyingReply", "reviewing"])
        XCTAssertEqual(entries.compactMap { $0["resolvedModel"] as? String }, ["gpt-6-luna", "gpt-6-sol"])
    }

    func testReloadMarksOnlyRunningRequestsInterruptedAndKeepsBackgroundFlag() async throws {
        let store = Trace(file: nil)
        await Trace.track(.description, store: store) {}
        let snapshot = await Trace.track(.photo, store: store) { @MainActor in
            Trace.step(.streaming, httpStatus: 200)
            NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            return store.report()
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try snapshot.write(to: file)
        let restored = try rows(Trace(file: file))
        XCTAssertEqual(restored.compactMap { $0["outcome"] as? String }, ["success", "interrupted"])
        XCTAssertEqual(restored.last?["stage"] as? String, "streaming")
        XCTAssertEqual(restored.last?["backgrounded"] as? Bool, true)
    }
}
