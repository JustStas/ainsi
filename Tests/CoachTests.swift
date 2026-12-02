import XCTest
@testable import Ritm

final class CoachTests: XCTestCase {
    func testMacroTargetsSurviveSettingsDecodeAndEncode() throws {
        let data = Data(#"{"goal":"lose","rate":0.2,"baseline":2200,"goalWeight":75,"macroTargets":{"protein":160.5,"fat":70,"carbs":0,"fiber":30}}"#.utf8)
        let settings = try JSONDecoder().decode(CoachSettings.self, from: data)
        let encoded = try JSONEncoder().encode(settings)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let macros = try XCTUnwrap(object["macroTargets"] as? [String: Double])
        XCTAssertEqual(macros, ["protein": 160.5, "fat": 70, "carbs": 0, "fiber": 30])
        XCTAssertEqual(settings.goal, .lose)
        XCTAssertEqual(settings.baseline, 2200)
        XCTAssertEqual(settings.goalWeight, 75)
    }

    func testLegacySettingsDecodeWithoutMacroTargets() throws {
        let data = Data(#"{"goal":"maintain","rate":0.2,"baseline":2300}"#.utf8)
        let settings = try JSONDecoder().decode(CoachSettings.self, from: data)
        XCTAssertNil(settings.macroTargets)
        XCTAssertEqual(settings.baseline, 2300)
        XCTAssertEqual(settings.goal, .maintain)
    }

    func testMacroInputDistinguishesBlankFromZeroAndAcceptsDecimalSeparators() {
        XCTAssertNil(MacroTargets.parse(" \n "))
        XCTAssertTrue(MacroTargets.isValid(" \n "))
        XCTAssertEqual(MacroTargets.parse("0"), 0)
        XCTAssertEqual(MacroTargets.parse(" 160,5 \n"), 160.5)
        XCTAssertEqual(MacroTargets.parse("160.5"), 160.5)
        XCTAssertEqual(MacroTargets.parse("1000"), 1000)
        XCTAssertTrue(MacroTargets.isValid("0"))
        XCTAssertTrue(MacroTargets().isEmpty)
        XCTAssertFalse(MacroTargets(carbs: 0).isEmpty)
    }

    func testMacroInputRejectsNonfiniteNegativeAndOutOfRangeValues() {
        for text in ["-1", "1000.01", "NaN", "inf", "Infinity", "1e999", "1,2,3", "abc"] {
            XCTAssertNil(MacroTargets.parse(text), text)
            XCTAssertFalse(MacroTargets.isValid(text), text)
        }
    }

    func testManualMacroTargetsDoNotChangeAdaptiveCalorieGoal() {
        let result = run(CoachSettings(goal: .lose, macroTargets: MacroTargets(protein: 160, fat: 70, carbs: 0, fiber: 30)))
        XCTAssertEqual(result.target, 2180)
        XCTAssertTrue(result.isAdaptive)
        XCTAssertEqual(result.averageIntake, 2400)
    }

    private let today = "2026-03-31"
    private func key(_ day: Int) -> String {
        Day.key(Calendar.current.date(byAdding: .day, value: day, to: Day.date(today))!)
    }

    private func run(_ settings: CoachSettings = CoachSettings(),
                     weights: (Int) -> Double? = { _ in 80 },
                     calories: (Int) -> Double? = { _ in 2400 }) -> CoachResult {
        var w = [String: Double]()
        var c = [String: Double]()
        for day in -31...1 {
            w[key(day)] = weights(day)
            c[key(day)] = calories(day)
        }
        return Coach.result(weights: w, calories: c, settings: settings, today: today)
    }

    func testFirstDayNeedsExplicitBaseline() {
        XCTAssertNil(run(weights: { _ in nil }).target)
        let result = run(CoachSettings(goal: .lose, rate: 0.2, baseline: 2200), weights: { _ in nil })
        XCTAssertFalse(result.isAdaptive)
        XCTAssertEqual(result.target, 1980)
    }

    func testStableWeightUsesActualCaloriesAndSelectedGoal() {
        XCTAssertEqual(run().target, 2400)
        XCTAssertEqual(run(CoachSettings(goal: .lose, rate: 0.2, baseline: 2000)).target, 2180)
        XCTAssertEqual(run(CoachSettings(goal: .gain, rate: 0.2)).target, 2620)
        XCTAssertTrue(run().isAdaptive)
    }

    func testLosingOrGainingAtDesiredRateKeepsActualIntake() {
        for goal in [CoachGoal.lose, CoachGoal.gain] {
            let rate = goal == .lose ? -0.2 : 0.2
            let result = run(CoachSettings(goal: goal, rate: 0.2),
                             weights: { 80 + Double($0) * rate / 7 })
            XCTAssertEqual(result.target, 2400)
        }
    }

    func testRisingIntakeMovesTargetAndFutureDaysAreIgnored() {
        let result = run(weights: { $0 > 0 ? 100 : 80 },
                         calories: { $0 < -14 ? 2000 : ($0 < 0 ? 2400 : 8000) })
        XCTAssertEqual(result.target, 2200)
    }

    func testLatestMorningWeightClosesPriorDayOnly() {
        let result = run(weights: { $0 <= -2 ? 80 : nil },
                         calories: { $0 >= -2 ? 6000 : 2300 })
        XCTAssertEqual(result.target, 2300)
    }

    func testMissingDaysAreNeverZeros() {
        let result = run(calories: { $0 % 7 == 0 ? nil : 2200 })
        XCTAssertEqual(result.target, 2200)
        XCTAssertEqual(result.intakeDays, 24)
        XCTAssertFalse(run(calories: { $0 % 2 == 0 ? nil : 2200 }).isAdaptive)
    }

    func testTrustedZeroIntakeCountsTowardCoverageAndAverages() {
        let result = run(calories: { $0 % 7 == 0 ? 0 : 2800 })
        XCTAssertEqual(result.intakeDays, 28)
        XCTAssertEqual(result.averageIntake, 2400)
        XCTAssertEqual(result.target, 2400)
    }

    func testEnoughRecentDataFollowingBreak() {
        XCTAssertTrue(run(calories: { $0 >= -14 ? 2100 : nil }).isAdaptive)
        XCTAssertTrue(run(weights: { $0 >= -14 && $0 % 2 == 0 ? 80 : nil }).isAdaptive)
        XCTAssertFalse(run(weights: { $0 >= -13 ? 80 : nil }).isAdaptive)
        XCTAssertFalse(run(weights: { $0 % 10 == 0 ? 80 : nil }).isAdaptive)
        XCTAssertFalse(run(weights: { $0 <= -8 ? 80 : nil }).isAdaptive)
        XCTAssertFalse(run(weights: { $0 <= -19 || $0 >= -10 ? 80 : nil }).isAdaptive)
    }

    func testSingleSpikeDoesNotTriggerWeightGoal() {
        let settings = CoachSettings(goal: .lose, goalWeight: 79)
        XCTAssertEqual(run(settings, weights: { $0 == 0 ? 77 : 80 }).target, 2180)
        XCTAssertEqual(run(settings, weights: { _ in 79 }).target, 2400)
        XCTAssertEqual(run(CoachSettings(goal: .gain, goalWeight: 79)).target, 2400)
    }

    func testNoSuggestionForUnsafeInputsAndExtremeTrends() {
        XCTAssertNil(run(calories: { _ in 1200 }).target)
        XCTAssertNil(run(weights: { 80 - Double($0) * 0.3 }).target)
        XCTAssertNil(run(CoachSettings(goal: .lose), calories: { _ in 1550 }).target)
        XCTAssertNil(run(CoachSettings(goal: .gain, rate: .nan)).target)
        XCTAssertNil(run(weights: { _ in .infinity }).target)
        XCTAssertNil(run(calories: { _ in .nan }).target)
    }
}
