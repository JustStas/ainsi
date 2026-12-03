import XCTest
@testable import Ritm

final class WeightHistoryTests: XCTestCase {
    func testLongerChartKeepsTheSameRecentAverageAndWeekComparison() {
        let measurements = ["2026-10-02": 82.0, "2026-11-22": 80.0, "2026-11-30": 79.5]
        let short = WeightHistory(weights: measurements, through: "2026-12-02")
        let long = WeightHistory(weights: measurements, through: "2026-12-02", range: .quarter)
        XCTAssertEqual(long.days.count, 90)
        XCTAssertEqual(long.days.last?.average, short.days.last?.average)
        XCTAssertEqual(short.weeklyDifference, -0.5)
        XCTAssertEqual(long.weeklyDifference, -0.5)
        XCTAssertNil(WeightHistory(weights: ["2026-12-02": 80], through: "2026-12-02").weeklyDifference)
        XCTAssertNil(WeightHistory(weights: ["2026-11-22": 80], through: "2026-12-02").weeklyDifference)
    }
    func testAverageFollowsChangesInTheMeasurements() {
        let history = WeightHistory(weights: [
            "2026-03-23": 80, "2026-03-24": 90, "2026-03-25": 76, "2026-03-26": 98
        ], through: "2026-03-26")

        XCTAssertEqual(history.days.suffix(4).map(\.weight), [80, 90, 76, 98])
        XCTAssertEqual(history.days.suffix(4).map(\.average), [80, 85, 82, 86])
    }

    func testAverageUsesSevenCalendarDaysAndIgnoresUnmeasuredDays() {
        let history = WeightHistory(weights: [
            "2026-01-01": 100, "2026-01-03": 80, "2026-01-07": 84, "2026-01-08": 88
        ], through: "2026-01-08")

        XCTAssertEqual(history.days.suffix(3).map(\.weight), [nil, 84, 88])
        XCTAssertEqual(history.days.suffix(3).map(\.average), [90, 88, 84])
    }

    func testOnlySegmentsTouchingUnmeasuredDaysAreDashed() {
        let history = WeightHistory(weights: [
            "2026-03-09": 80, "2026-03-10": 81, "2026-03-12": 84, "2026-03-13": 82
        ], through: "2026-03-13")

        XCTAssertEqual(history.segments.map(\.start.day), [
            "2026-03-09", "2026-03-10", "2026-03-11", "2026-03-12"
        ])
        XCTAssertEqual(history.segments.map(\.end.day), [
            "2026-03-10", "2026-03-11", "2026-03-12", "2026-03-13"
        ])
        XCTAssertEqual(history.segments.map(\.isDashed), [false, true, true, false])
        XCTAssertEqual(Set(history.segments.map(\.id)).count, history.segments.count)
    }

    func testExpiredAverageLeavesAGapBeforeMeasurementsResume() {
        let history = WeightHistory(weights: ["2026-01-01": 78, "2026-01-10": 86], through: "2026-01-12")

        XCTAssertEqual(history.days.suffix(6).map(\.average), [78, nil, nil, 86, 86, 86])
        XCTAssertEqual(history.segments.map(\.start.day), [
            "2026-01-01", "2026-01-02", "2026-01-03", "2026-01-04",
            "2026-01-05", "2026-01-06", "2026-01-10", "2026-01-11"
        ])
        XCTAssertEqual(history.segments.map(\.end.day), [
            "2026-01-02", "2026-01-03", "2026-01-04", "2026-01-05",
            "2026-01-06", "2026-01-07", "2026-01-11", "2026-01-12"
        ])
    }

    func testFutureAndInvalidMeasurementsAreExcluded() {
        let history = WeightHistory(weights: [
            "2026-01-05": 34.99, "2026-01-06": 350.01, "2026-01-07": .nan, "2026-01-08": .infinity,
            "2026-01-10": 35, "2026-01-11": 350, "2026-01-12": 200
        ], through: "2026-01-11")

        XCTAssertEqual(history.days.last?.day, "2026-01-11")
        XCTAssertEqual(history.days.suffix(7).map(\.weight), [nil, nil, nil, nil, nil, 35, 350])
        XCTAssertEqual(history.days.last?.average, 192.5)
    }

    func testFirstVisibleAverageUsesEarlierMeasurementsWithinTheWindow() {
        let history = WeightHistory(weights: [
            "2026-02-24": 140, "2026-02-25": 90, "2026-03-03": 78
        ], through: "2026-03-31")

        XCTAssertEqual(history.days.count, 29)
        XCTAssertEqual(history.days.first?.day, "2026-03-03")
        XCTAssertEqual(history.days.prefix(2).map(\.average), [84, 78])
    }

    func testCalendarDatesStayConsecutiveAcrossSpringClockChangeAndMonthEnd() {
        let history = WeightHistory(weights: [
            "2026-03-27": 70, "2026-03-29": 84, "2026-04-02": 80
        ], through: "2026-04-02")

        XCTAssertEqual(history.days.suffix(7).map(\.day), [
            "2026-03-27", "2026-03-28", "2026-03-29", "2026-03-30",
            "2026-03-31", "2026-04-01", "2026-04-02"
        ])
        XCTAssertEqual(history.days.last?.average, 78)
    }
}
