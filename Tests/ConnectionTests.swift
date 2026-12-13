import XCTest
@testable import Ainsi

final class ConnectionTests: XCTestCase {
    private let delta = #"data: {"type":"response.output_text.delta","delta":"OK"}"#
    private let done = #"data: {"type":"response.completed"}"#

    private func lines(_ events: [String]) -> AsyncStream<String> {
        AsyncStream { sender in
            for event in events { sender.yield(event) }
            sender.finish()
        }
    }

    func testProbeHasOnlyFixedTextAndNoMealToolsOrInstructions() throws {
        let payload = Analyzer.connectionPayload(model: "gpt-6.1-terra")
        XCTAssertEqual(Set(payload.keys), ["model", "instructions", "input", "stream", "store"])
        XCTAssertEqual(payload["model"] as? String, "gpt-6.1-terra")
        XCTAssertEqual(payload["stream"] as? Bool, true)
        XCTAssertEqual(payload["store"] as? Bool, false)
        XCTAssertEqual(payload["instructions"] as? String, "Reply with exactly the two uppercase letters OK and nothing else.")
        let input = try XCTUnwrap(payload["input"] as? [[String: Any]])
        XCTAssertEqual(input.count, 1)
        XCTAssertEqual(input.first?["content"] as? [[String: String]], [["type": "input_text", "text": "Connection test"]])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(payload))
    }

    func testVerifiedCompletionWithDeltasOrFinalMessage() async throws {
        try await Analyzer.verifyConnection(lines([
            #"data: {"type":"response.output_text.delta","delta":"O"}"#,
            #"data: {"type":"response.output_text.delta","delta":"K\n"}"#, done
        ]))
        try await Analyzer.verifyConnection(lines([
            #"data: {"type":"response.completed","response":{"output":[{"type":"message","content":[{"type":"output_text","text":"OK"}]}]}}"#
        ]))
    }

    func testInterruptedRefusedOrNonMatchingRepliesFailWithoutEchoingContent() async {
        let cases = [
            [delta, "data: [DONE]"], [done], [delta, #"data: {"type":"response.failed"}"#],
            [delta, #"data: {"type":"response.incomplete"}"#], [#"data: {"type":"response.refusal.done"}"#],
            [#"data: {"type":"error","message":"private"}"#], ["data: malformed"],
            [#"data: {"type":"response.output_text.delta","delta":"ok"}"#, done],
            [#"data: {"type":"response.output_text.delta","delta":"OK."}"#, done],
            [delta, #"data: {"type":"response.completed","response":{"output":[{"type":"message","content":[{"type":"output_text","text":"OK private"}]}]}}"#]
        ]
        for events in cases {
            do {
                try await Analyzer.verifyConnection(lines(events))
                XCTFail("Unexpected pass for \(events)")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains("private"))
            }
        }
    }

    @MainActor func testLiveConnection() async throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_CONNECTION"] == "1",
                          "Uses a signed-in simulator and a small amount of ChatGPT usage.")
        try XCTSkipUnless(Auth.shared.connected, "Requires a signed-in simulator.")
        let model = try await Analyzer.testConnection(preferred: "")
        XCTAssertFalse(model.isEmpty)
        #else
        throw XCTSkip("Run this test on a simulator.")
        #endif
    }
}
