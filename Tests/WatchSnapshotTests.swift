import XCTest
@testable import Ainsi

final class WatchSnapshotTests: XCTestCase {
    func testPreUpdateAndOtherVersionTransfersAreRejectedEvenForToday() throws {
        let bytes = try XCTUnwrap(WatchSnapshot(day: .example(on: .now)).data)
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(payload["acknowledgmentsVersion"] as? Int, Acknowledgments.currentVersion)
        payload.removeValue(forKey: "acknowledgmentsVersion")
        XCTAssertNil(WatchSnapshot.decode(try JSONSerialization.data(withJSONObject: payload)))
        payload["acknowledgmentsVersion"] = Acknowledgments.currentVersion + 1
        XCTAssertNil(WatchSnapshot.decode(try JSONSerialization.data(withJSONObject: payload)))
    }

    func testWatchReceivesOnlyTheVisibleDay() throws {
        let timestamp = Date(timeIntervalSince1970: 1_740_083_789)
        var day = AinsiDaySnapshot.example(on: timestamp)
        day.partial = ["fat"]
        day.themeIcon = "Coast"
        var source = day
        source.waterIDs = [UUID()]
        source.followingWeights = ["2025-03-01": try XCTUnwrap(source.weight)]
        source.themeMode = "system"
        source.themeBackground = "berry"
        let bytes = try XCTUnwrap(WatchSnapshot(day: source, sentAt: timestamp).data)
        let snapshot = try XCTUnwrap(WatchSnapshot.decode(bytes))
        XCTAssertEqual(snapshot.current(at: timestamp), day)
        XCTAssertEqual(snapshot.sentAt, timestamp)
        XCTAssertLessThan(bytes.count, 4096)
        XCTAssertNil(WatchSnapshot.decode(Data("{}".utf8)))
        XCTAssertNil(WatchSnapshot.decode(bytes.dropLast()))
    }

    func testOlderTransferCannotUndoAnEditOrDelete() {
        let now = Date()
        var day = AinsiDaySnapshot.example(on: now)
        let original = WatchSnapshot(day: day, sentAt: now)
        day.kcal = 0
        day.weight = nil
        let corrected = WatchSnapshot(day: day, sentAt: now.addingTimeInterval(1))
        XCTAssertTrue(original.replaces(nil, at: now))
        XCTAssertTrue(corrected.replaces(original, at: now))
        XCTAssertFalse(original.replaces(corrected, at: now))
        XCTAssertFalse(corrected.replaces(corrected, at: now))
    }

    func testMidnightHidesOldNumbersUntilPhoneSendsNewData() throws {
        let now = Date()
        let midnight = try XCTUnwrap(Calendar.current.dateInterval(of: .day, for: now)?.end)
        let old = WatchSnapshot(day: .example(on: now), sentAt: now)
        let next = WatchSnapshot(day: .example(on: midnight), sentAt: midnight)
        XCTAssertNotNil(old.current(at: midnight.addingTimeInterval(-1)))
        XCTAssertNil(old.current(at: midnight))
        XCTAssertFalse(old.replaces(nil, at: midnight))
        XCTAssertTrue(next.replaces(old, at: midnight))
        XCTAssertFalse(next.replaces(old, at: now))
    }
}
