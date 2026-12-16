import XCTest
@testable import Ainsi

@MainActor
final class AnalysisConsentTests: XCTestCase {
    private let suite = "Consent." + UUID().uuidString
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    func testExistingLoginOrBarcodePreferenceDoesNotGrantAccess() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "barcodeAutoFill")
        let consent = AnalysisConsent(defaults: defaults, isBackground: { false })
        XCTAssertFalse(consent.allowed)
        consent.setBackground(true)
        XCTAssertFalse(consent.background)
        do {
            try await consent.perform(.food) { XCTFail("Should not start the request") }
            XCTFail("Meal upload needs consent")
        } catch is AnalysisFailure {}
        let reply = try await consent.perform(.connectionTest) { "OK" }
        XCTAssertEqual(reply, "OK")
    }

    func testGrantAndWithdrawalSurviveRelaunch() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let consent = AnalysisConsent(defaults: defaults, isBackground: { false })
        consent.allow(background: false)
        XCTAssertNoThrow(try consent.check(.food))
        let restored = AnalysisConsent(defaults: defaults, isBackground: { true })
        XCTAssertTrue(restored.allowed)
        XCTAssertFalse(restored.background)
        XCTAssertThrowsError(try restored.check(.food))
        restored.setBackground(true)
        let optedIn = AnalysisConsent(defaults: defaults, isBackground: { true })
        XCTAssertNoThrow(try optedIn.check(.food))
        XCTAssertThrowsError(try optedIn.check(.connectionTest))
        optedIn.setBackground(false)
        XCTAssertThrowsError(try optedIn.check(.food))
        XCTAssertTrue(optedIn.allowed)
        optedIn.setBackground(true)
        defaults.set(true, forKey: "barcodeAutoFill")
        optedIn.revoke()
        let revoked = AnalysisConsent(defaults: defaults, isBackground: { false })
        XCTAssertFalse(revoked.allowed)
        XCTAssertFalse(revoked.background)
        XCTAssertFalse(defaults.bool(forKey: "barcodeAutoFill"))
        XCTAssertThrowsError(try revoked.check(.food))
    }

    func testBackgroundStopsForegroundOnlyRequestsAndRevocationStopsAllFoodRequests() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let consent = AnalysisConsent(defaults: defaults, isBackground: { false })
        consent.allow(background: false)
        do {
            try await consent.perform(.food) {
                consent.enteredBackground()
                try Task.checkCancellation()
                XCTFail("Should be cancelled on backgrounding")
            }
            XCTFail("Unexpected completion")
        } catch is InterruptedResponse {}
        consent.setBackground(true)
        try await consent.perform(.food) {
            consent.enteredBackground()
            try Task.checkCancellation()
        }
        do {
            try await consent.perform(.food) {
                consent.revoke()
                try Task.checkCancellation()
                XCTFail("Should be cancelled on withdrawal")
            }
            XCTFail("Unexpected completion")
        } catch is InterruptedResponse {}
    }
}
