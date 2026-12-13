import XCTest
@testable import Ainsi

final class QualityTests: XCTestCase {
    func testHistoricalNutrientsUseOneValuePerFood() throws {
        let estimate = Food(name: "Plate", kcal: 600, fat: 30, quality: [
            "saturatedFatG": 12, "sodiumMg": 800, "freeSugarsG": 3
        ])
        let label = Food(name: "Bowl", kcal: 400, sugars: 8, saturatedFat: 3.5, sodium: 600,
                         quality: ["saturatedFatG": 8, "sodiumMg": 200])
        let data = try JSONEncoder().encode([estimate, label])
        let foods = try JSONDecoder().decode([Food].self, from: data)
        let summary = day(foods)
        XCTAssertEqual(summary.amount(\.saturatedFat), .complete(15.5))
        XCTAssertEqual(summary.amount(\.sodium), .complete(1400))
        XCTAssertEqual(summary.reportingCount(\.saturatedFat), 2)
        XCTAssertEqual(summary.amount(\.sugars), .partial(11))
        XCTAssertEqual(try XCTUnwrap(QualityReport.sum(.saturated, foods).value), 15.5 * 900 / 1000, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(QualityReport.sum(.salt, foods).value), 3.5, accuracy: 1e-8)
        XCTAssertEqual(FoodDraft(estimate).food, estimate)
    }

    func testFreeSugarsProvideOnlyALowerBoundForMissingTotal() throws {
        let brownie = Food(name: "Brownie", kcal: 300, carbs: 40, sourceType: "merchant",
                           quality: ["freeSugarsG": 20])
        XCTAssertEqual(day([brownie]).amount(\.sugars), .partial(20))
        XCTAssertNil(FoodDraft(brownie).food?.sugars)
        var half = brownie
        half.multiplier = 0.5
        let labelled = Food(name: "Bowl", kcal: 400, sugars: 8, quality: ["freeSugarsG": 4])
        XCTAssertEqual(day([half, labelled]).amount(\.sugars), .partial(18))
        XCTAssertEqual(day([Food(kcal: 180, quality: [:])]).amount(\.sugars), .unknown)
        var edited = FoodDraft(brownie)
        edited.sugars = "25"
        let saved = try XCTUnwrap(edited.food)
        XCTAssertEqual(day([saved]).amount(\.sugars), .complete(25))
        XCTAssertEqual(QualityReport.sum(.freeSugar, [saved]).value, 20)
    }

    func testNutrientCoverageRespectsPortionsAndMissingValues() {
        let half = Food(name: "Half", kcal: 200, multiplier: 0.5, quality: ["saturatedFatG": 8])
        let zero = Food(name: "Zero", kcal: 100, quality: [:])
        let rejected = Food(name: "Invalid", kcal: 100, quality: [:], rejectedQuality: ["saturatedFatG"])
        let published = Food(name: "Published", kcal: 100, quality: ["saturatedFatG": 5],
                             publishedQuality: ["saturatedFatG": 0])
        let summary = day([half, zero, rejected, published, Food(name: "Unknown", kcal: 50)])
        XCTAssertEqual(summary.amount(\.saturatedFat), .partial(4))
        XCTAssertEqual(summary.reportingCount(\.saturatedFat), 3)
        XCTAssertEqual(summary.reportingCount(\.sodium), 4)
        XCTAssertEqual(day([zero]).amount(\.sodium), .complete(0))
        XCTAssertEqual(day([rejected]).amount(\.saturatedFat), .unknown)
    }

    func testManualOverridesSurviveReopeningAndClearing() throws {
        var draft = FoodDraft(Food(name: "Plate", kcal: 600, fat: 30, quality: [
            "saturatedFatG": 12, "sodiumMg": 800, "freeSugarsG": 3
        ]))
        draft.saturatedFat = "0"
        draft.salt = "2"
        let saved = try XCTUnwrap(draft.food)
        XCTAssertEqual(saved.nutrients[.saturatedFatG]?.estimated, false)
        XCTAssertEqual(saved.quality, ["freeSugarsG": 3])
        XCTAssertEqual(day([saved]).amount(\.sodium), .complete(800))
        var edit = FoodDraft(saved)
        edit.saturatedFat = ""
        edit.sodium = ""
        let cleared = try XCTUnwrap(edit.food)
        XCTAssertEqual(day([cleared]).amount(\.saturatedFat), .unknown)
        XCTAssertNil(QualityReport.sum(.salt, [cleared]).value)
        XCTAssertEqual(QualityReport.sum(.freeSugar, [cleared]).value, 3)
    }

    func testClearingAnEstimateLeavesAnUnknownValue() throws {
        var draft = FoodDraft(meal())
        draft.saturatedFat = ""
        draft.salt = ""
        draft[quality: .freeSugarsG] = ""
        let food = try XCTUnwrap(draft.food)
        for key in [MealSchema.QualityKey.saturatedFatG, .sodiumMg, .freeSugarsG] {
            XCTAssertNil(food.nutrients[key])
        }
        XCTAssertEqual(food.nutrients[.fishG]?.value, 40)
        XCTAssertTrue(draft.needsQualityEstimate)
    }

    private func meal() -> Food {
        Food(name: "Meals", kcal: 2000, fiber: 30, quality: [
            "fruitVegG": 240, "legumesG": 160, "juiceMl": 300, "saturatedFatG": 20,
            "freeSugarsG": 25, "sodiumMg": 2400, "fishG": 40, "calciumMg": 300
        ], plantFoods: ["orange", "bean"])
    }
    private func day(_ foods: [Food], _ status: DayLogStatus = .recorded, offset: Int = 0) -> DayNutrition {
        DayNutrition(date: Day.calendar.date(byAdding: .day, value: offset, to: Day.date("2026-12-03"))!,
                     foods: foods, status: status)
    }

    func testGapsSplitLinesAndNeverImproveScores() {
        var low = meal()
        low.fiber = 0
        let report = QualityReport(days: [day([low], offset: -2), day([], .unresolved, offset: -1), day([meal()])])
        XCTAssertEqual(report.points.map(\.segment), [0,1])
        XCTAssertEqual(report.score, 90)
        XCTAssertEqual(report.row(.fibre).value, 15)
        XCTAssertEqual(report.row(.fibre).status, .low)
    }

    func testAggregateSaltAndSaturatesUseActualAmounts() {
        var food = meal()
        food.kcal = 1000
        food.saturatedFat = 20
        food.sodium = 3000
        let report = QualityReport(days: [day([meal()], offset: -1), day([food])])
        XCTAssertEqual(report.row(.saturated).value, 12)
        XCTAssertEqual(report.row(.salt).status, .high)
        XCTAssertEqual(report.row(.saturated).status, .high)
    }

    func testScorePeriodComparesScoredDaysBeforeRoundingAndKeepsTheDayScope() {
        var previous = meal()
        previous.fiber = 15.6 // 90.4 points
        var current = meal()
        current.fiber = 15.9 // 90.6 points
        let days = [day([current], offset: -1), day([meal()], .incomplete)]
        let earlier = [day([], .unresolved, offset: -3), day([previous], offset: -2)]
        let period = ScorePeriod(days: days, previous: earlier)
        XCTAssertEqual(period.change, 0)
        XCTAssertEqual(period.average.visible.score, 91)
        XCTAssertEqual(period.focus(on: days[0].date).selected?.date, days[0].date)
        XCTAssertEqual(period.focus(on: nil).visible.window, 2)
        let gap = [day([], .unresolved), day([], .unresolved, offset: -1)]
        XCTAssertNil(ScorePeriod(days: days, previous: gap).change)
        XCTAssertNil(ScorePeriod(days: gap, previous: earlier).change)
    }

    @MainActor func testScoreRequestUsesOneDiaryRevisionForBothPeriods() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let today = Day.date("2026-12-03")
        var lowFibre = meal()
        lowFibre.fiber = 0
        XCTAssertTrue(diary.save([lowFibre], day: "2026-11-26"))
        XCTAssertTrue(diary.save([meal()], day: "2026-11-27"))
        XCTAssertTrue(diary.save([lowFibre], day: "2026-12-02"))
        diary.setLogStatus(.incomplete, day: "2026-12-02")
        let week = ScorePeriod.Request(today: today, length: 7, mealRevision: diary.mealRevision,
                                       exceptions: diary.cloudState.dayExceptions, health: nil)
        let snapshot = diary.nutritionSnapshot
        diary.setLogStatus(.recorded, day: "2026-12-02")
        XCTAssertTrue(diary.save([meal()], day: "2026-11-25"))
        let loaded = await week.load(using: snapshot)
        let result = try XCTUnwrap(loaded)
        XCTAssertEqual(result.days.first?.id, "2026-11-27")
        XCTAssertEqual(result.days.last?.date, today)
        XCTAssertEqual(result.average.visible.window, 7)
        XCTAssertEqual(result.average.visible.points.map { Day.key($0.date) }, ["2026-11-27"])
        XCTAssertEqual(result.change, 20)
    }

    func testScoreSummaryUsesEquivalentGramsAndKeepsReportingUnitsInDetails() {
        var first = meal()
        first.kcal = 900
        first.saturatedFat = 0
        var second = meal()
        second.kcal = 2700
        second.saturatedFat = 60
        var missing = meal()
        missing.quality?["saturatedFatG"] = nil
        missing.rejectedQuality = ["saturatedFatG"]
        let report = QualityReport(days: [day([first], offset: -2), day([second], offset: -1), day([missing])])
        XCTAssertEqual(report.row(.saturated).scoreAmount, "30 g")
        XCTAssertEqual(report.row(.saturated).amount, "15%")
        XCTAssertEqual(report.row(.saturated).daysWithData, 2)
        XCTAssertEqual(report.contribution(.saturated)?.loss, 10)
        XCTAssertEqual(report.row(.produce).scoreAmount, "400 g")
        XCTAssertEqual(report.row(.produce).amount, "5 portions")
        XCTAssertEqual(QualityReport(days: [day([missing])]).row(.saturated).scoreAmount, "—")
        XCTAssertEqual(QualityReport(days: [day([first])]).row(.saturated).scoreAmount, "0 g")
    }

    func testScoreSummaryShowsLostDaysWhenTheMeanMeetsTheTarget() throws {
        var salty = meal()
        salty.sodium = 4800
        var low = meal()
        low.sodium = 0
        let report = QualityReport(days: [day([salty], offset: -1), day([low])])
        let row = report.row(.salt)
        let impact = try XCTUnwrap(report.contribution(.salt))
        XCTAssertEqual(row.scoreAmount, "6 g")
        XCTAssertEqual(row.comparison(impact, scored: report.points.count, daily: false), "1 day over target")
        XCTAssertEqual(impact.loss, 10)
    }

    func testDailyCapsAndScore() {
        let report = QualityReport(days: [day([meal()])])
        XCTAssertEqual(report.row(.produce).value, 400)
        XCTAssertEqual(report.row(.saturated).value, 9)
        XCTAssertEqual(report.row(.salt).value, 6)
        XCTAssertEqual(report.score, 100)
        var food = meal()
        food.sodium = 4800
        XCTAssertEqual(QualityReport(days: [day([food])]).score, 80)
    }

    func testPortionPublishedPriorityAndRoundTrip() throws {
        var food = meal()
        food.multiplier = 0.5
        food.publishedQuality = ["calciumMg": 700]
        food.sodium = 1000
        let loaded = try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(food))
        let report = QualityReport(days: [day([loaded])])
        XCTAssertEqual(report.row(.calcium).value, 350)
        XCTAssertFalse(report.row(.calcium).estimated)
        XCTAssertEqual(report.row(.salt).value, 1.25)
        XCTAssertEqual(report.row(.produce).value, 280)
        XCTAssertEqual(report.row(.freeSugar).value, 12.5)
        XCTAssertTrue(report.row(.freeSugar).estimated)
    }

    func testNoBonusForUnknownFastingOrIncomplete() {
        let report = QualityReport(days: [day([meal()], .incomplete), day([meal()], .fasting, offset: -1),
                                          day([meal(), Food(kcal: 300)], offset: -2)])
        XCTAssertNil(report.score)
        XCTAssertEqual(report.row(.salt).value, 6)
        XCTAssertTrue(report.row(.salt).partial)
        XCTAssertEqual(report.row(.iron).value, 0)
        XCTAssertTrue(report.row(.iron).partial)
        XCTAssertNil(QualityReport(days: [day([Food(sugars: 40)])]).row(.freeSugar).value)
    }

    func testWeeklyRateAndMissingDay() {
        let week = (0..<7).map { day([meal()], offset: -$0) }
        let report = QualityReport(days: week)
        XCTAssertEqual(report.row(.fish).value, 280)
        XCTAssertEqual(report.row(.plants).value, 2)
        XCTAssertFalse(report.row(.fish).partial)
        let sparse = QualityReport(days: week + [day([], .unresolved, offset: -7)])
        XCTAssertTrue(sparse.row(.fish).partial)
        XCTAssertEqual(sparse.points.count, 7)
    }

    func testLongScorePeriodsComparePlantVarietyAcrossFullWeeks() {
        let days = (0..<365).map { index in
            day([Food(name: "Fruit", kcal: 80, plantFoods: ["fruit-\(index % 7)"])], offset: index)
        }
        for length in [90, 365] {
            let report = QualityReport(days: Array(days.prefix(length)))
            XCTAssertEqual(report.row(.plants).value, 7)
            XCTAssertFalse(report.row(.plants).partial)
        }
    }

    func testWeeklyLowerBoundUsesAllFourWeeksAndShowsDaysWithData() {
        var fish = meal()
        fish.quality?["oilyFishG"] = 15
        let days = (0..<14).map { day([fish], offset: -$0) }
        let gaps = (14..<28).map { day([], .unresolved, offset: -$0) }
        let fortnight = QualityReport(days: days)
        let month = QualityReport(days: gaps + days)
        XCTAssertEqual(fortnight.score, month.score)
        XCTAssertEqual(fortnight.row(.oilyFish).amount, "105 g")
        XCTAssertEqual(fortnight.row(.oilyFish).coverage(in: 14), "14 of 14 days with data")
        XCTAssertEqual(month.row(.oilyFish).amount, "≥ 52.5 g")
        XCTAssertEqual(month.row(.oilyFish).coverage(in: 28), "Lower bound over 4 weeks · 14 of 28 days with data")
        XCTAssertEqual(month.row(.fibre).coverage(in: 28), "14 of 28 days with data")
        let missing = QualityReport(days: gaps)
        XCTAssertEqual(missing.row(.oilyFish).amount, "—")
        XCTAssertEqual(missing.row(.oilyFish).coverage(in: 14), "0 of 14 days with data")
    }

    func testEstimatedZerosAreDistinctFromExplicitZerosAndMissingValues() {
        let estimated = Food(name: "Plate", kcal: 500, quality: [:])
        let entered = Food(name: "Label", kcal: 100, saturatedFat: 0, estimatedFields: ["kcal"],
                           quality: [:], publishedQuality: ["potassiumMg": 0])
        let missing = Food(name: "Unknown", kcal: 100)
        let analysed = QualityReport(days: [day([estimated])])
        let explicit = QualityReport(days: [day([entered])])
        XCTAssertTrue(analysed.row(.potassium).isEstimatedZero)
        XCTAssertFalse(explicit.row(.potassium).isEstimatedZero)
        XCTAssertFalse(explicit.row(.saturated).isEstimatedZero)
        XCTAssertFalse(QualityReport(days: [day([missing])]).row(.potassium).isEstimatedZero)
        let entries = day([estimated, entered, missing]).mealEntries
        let rows = MealMetric.quality(.potassium).sections(entries, includeZero: true).flatMap(\.rows)
        XCTAssertEqual(rows.map(\.detail), ["Counted as zero after analysis", "Diary entry"])
    }
}

extension QualityTests {
    @MainActor func testLiveQuality() async throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_QUALITY"] == "1", "Uses ChatGPT and Open Food Facts.")
        let fetched = try await BarcodeProduct.fetch("5010029000016")
        let food = try XCTUnwrap(fetched)
        let result = try await Analyzer.enrichQuality(food)
        XCTAssertEqual(result.kcal, food.kcal)
        XCTAssertEqual(result.sodium, food.sodium)
        XCTAssertNotNil(result.quality?["freeSugarsG"])
        XCTAssertNotNil(result.publishedQuality?["magnesiumMg"] ?? result.quality?["magnesiumMg"])
        XCTAssertNotNil(QualityReport(days: [day([result])]).score)
        let analysis = try await Analyzer.analyze(images: [], note: "100 g plain rolled oats with 1 medium banana and 200 ml semi-skimmed milk",
                                                   restaurant: "", country: "GB", city: "", website: "")
        XCTAssertFalse(analysis.items.isEmpty)
        XCTAssertNotNil(QualityReport(days: [day(analysis.items)]).score)
        XCTAssertTrue(analysis.items.contains { ($0.quality?["calciumMg"] ?? 0) > 0 })
        #else
        throw XCTSkip("Simulator only")
        #endif
    }
}

extension QualityTests {
    func testOmittedPulsesCountAsZeroAndHealthDaysDoNotDiluteAverages() throws {
        var food = meal()
        food.quality?["legumesG"] = nil
        let imported = Food(kcal: 1800, fiber: 20, sourceType: "apple_health")
        let report = QualityReport(days: [day([imported], offset: -1), day([food])])
        XCTAssertEqual(report.score, 96)
        XCTAssertEqual(report.row(.saturated).daysWithData, 1)
        XCTAssertEqual(report.points.count, 1)
        XCTAssertFalse(report.row(.produce).partial)
        XCTAssertEqual(report.row(.saturated).value, 9)
        XCTAssertEqual(report.row(.salt).value, 6)
        XCTAssertEqual(report.row(.fibre).value, 25)
        food.quality?["sodiumMg"] = nil
        XCTAssertEqual(QualityReport(days: [day([food])]).score, 96)
    }

    func testOmittedMetricsOnlyCountAsZeroAfterAnalysis() {
        var food = meal()
        food.quality?["freeSugarsG"] = nil
        XCTAssertEqual(QualityReport.sum(.freeSugar, [food]).value, 0)
        for key in ["fruitVegG", "legumesG", "juiceMl"] { food.quality?[key] = nil }
        food.quality?["freeSugarsG"] = 10
        XCTAssertEqual(QualityReport(days: [day([food])]).score, 80)
        food.quality?["fishG"] = nil
        XCTAssertEqual(QualityReport.sum(.fish, [food]).value, 0)
        XCTAssertEqual(QualityReport.sum(.iron, [food]).value, 0)
        XCTAssertNil(QualityReport.sum(.fish, [Food(kcal: 300)]).value)
        XCTAssertNil(QualityReport.sum(.fish, [Food(kcal: 300, sourceType: "apple_health")]).value)
    }

    func testSparseGroupsPreserveAmountsAndExcludeAbsentGroups() async throws {
        let json = #"{"name":"Toast","sourceType":"estimate","kcal":210,"quality":[{"key":"sodiumMg","amount":200},{"key":"redMeatG","amount":30},{"key":"wholeGrainsG","amount":15}]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let food = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertEqual(QualityReport.sum(.redMeat, [food]).value, 30)
        XCTAssertEqual(QualityReport.sum(.grains, [food]).value, 15)
        XCTAssertEqual(QualityReport.sum(.fish, [food]).value, 0)
        XCTAssertEqual(QualityReport.sum(.saturated, [food]).value, 0)
        XCTAssertNil(QualityReport.sum(.fibre, [food]).value)
        XCTAssertEqual(QualityReport.sum(.salt, [food]).value, 0.5)
    }

    func testEmptyAnalysisDiffersFromUnanalysedFood() async throws {
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(#"{"name":"Water","sourceType":"estimate","kcal":0,"quality":[]}"#.utf8))
        let food = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertEqual(QualityReport.sum(.fish, [food]).value, 0)
        XCTAssertNil(QualityReport.sum(.fish, [Food(name: "Water", kcal: 0)]).value)
    }

}

extension QualityTests {
    func testRejectedQualityCannotBecomeAPerfectScore() async throws {
        let json = #"{"name":"Toast","sourceType":"estimate","kcal":300,"fat":5,"quality":[{"key":"saturatedFatG","amount":12},{"key":"sodiumMg","amount":300},{"key":"freeSugarsG","amount":-1}]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let item = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        let saved = try JSONDecoder().decode(Food.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(saved.quality, ["sodiumMg": 300])
        XCTAssertNil(QualityReport.sum(.saturated, [saved]).points)
        XCTAssertNil(QualityReport.sum(.freeSugar, [saved]).points)
        XCTAssertEqual(QualityReport.sum(.salt, [saved]).value, 0.75)
        XCTAssertEqual(QualityReport.sum(.fish, [saved]).value, 0)
        XCTAssertNil(QualityReport(days: [day([saved])]).score)
        let corrected = #"{"name":"Toast","quantity":1,"kcal":300,"fiber":2,"quality":[{"key":"saturatedFatG","amount":3},{"key":"freeSugarsG","amount":0}]}"#
        let replacement = try JSONDecoder().decode(Analyzer.Line.self, from: Data(corrected.utf8))
        let filled = try Analyzer.mergeQuality([replacement], into: saved)
        XCTAssertEqual(QualityReport.sum(.saturated, [filled]).value, 9)
        XCTAssertEqual(QualityReport.sum(.freeSugar, [filled]).value, 0)
        XCTAssertNotNil(QualityReport(days: [day([filled])]).score)
    }

    func testEditingMacrosRevalidatesDependentFieldsOnly() throws {
        var draft = FoodDraft(Food(name: "Toast", kcal: 300, protein: 8, fat: 20, carbs: 20, fiber: 2,
                                   quality: ["saturatedFatG": 12, "freeSugarsG": 9, "sodiumMg": 300]))
        draft.fat = "5"
        draft.carbs = "6"
        let food = try XCTUnwrap(draft.food)
        XCTAssertEqual(food.quality, ["sodiumMg": 300])
        XCTAssertNil(QualityReport.sum(.saturated, [food]).value)
        XCTAssertNil(QualityReport.sum(.freeSugar, [food]).value)
        XCTAssertTrue(draft.needsQualityEstimate)
        draft.saturatedFat = "2"
        XCTAssertEqual(QualityReport.sum(.saturated, [try XCTUnwrap(draft.food)]).value, 6)
    }

    func testCorrectionPreservesPieceSelectionWhenModelOmitsPieceMetadata() throws {
        var draft = FoodDraft(Food(name: "Wrap", kcal: 730, servingCount: 1, piecesPerServing: 4))
        XCTAssertTrue(draft.selectUnit(.piece))
        draft.quantity = "2"
        let request = try XCTUnwrap(draft.correction("High-protein tortilla", summary: ""))
        let revised = try XCTUnwrap(draft.corrected(with: Food(name: "Protein wrap", kcal: 680), request: request))
        XCTAssertEqual(revised.unit, .piece)
        XCTAssertEqual(revised.quantity, "2")
        XCTAssertEqual(revised.food?.piecesPerServing, 4)
        XCTAssertEqual(revised.food?.multiplier, 0.5)
    }
}

extension QualityTests {
    func testPointLossKeepsZeroFibreDaysAndOmitsUnknownReadings() throws {
        var zero = meal()
        zero.fiber = 0
        let anotherZero = Food(name: "Tea", kcal: 5, fiber: 0, quality: [:])
        var unknown = meal()
        unknown.fiber = nil
        let days = [day([zero, anotherZero], offset: -2), day([unknown], offset: -1), day([meal()])]
        let focus = QualityFocus(days: days, selected: nil)
        XCTAssertEqual(focus.priority, .fibre)
        let fibre = MealMetric.quality(.fibre)
        let affected = fibre.sections(focus.affectedEntries(.fibre), showStatus: true)
        XCTAssertEqual(affected.map(\.day), [days[0].id])
        XCTAssertEqual(affected.first?.total, "0 g · Below")
        XCTAssertEqual(affected.first?.rows.map(\.entry.food.id), [zero.id, anotherZero.id])
        XCTAssertTrue(fibre.sections(days[1].mealEntries, showStatus: true).isEmpty)
        XCTAssertEqual(fibre.sections(focus.entries).map(\.day), [days[2].id])
    }

    func testPointLossShowsZeroProduceButDoesNotInventMissingProduce() {
        var empty = meal()
        empty.quality = [:]
        let focus = QualityFocus(days: [day([empty])], selected: nil)
        let produce = MealMetric.quality(.produce)
        let affected = produce.sections(focus.affectedEntries(.produce), showStatus: true)
        XCTAssertEqual(affected.first?.rows.first?.amount, "0 portions")
        XCTAssertEqual(affected.first?.rows.first?.entry.food.id, empty.id)
        let incomplete = Food(name: "Partial", kcal: 100, publishedQuality: ["fruitVegG": 0])
        XCTAssertTrue(produce.sections(day([incomplete]).mealEntries, showStatus: true).isEmpty)
    }

    func testContributorsSkipEmptyDaysAndKeepWholeDayDenominator() throws {
        let positive = Food(name: "Plate", kcal: 200, multiplier: 0.5, quality: ["saturatedFatG": 4])
        let zero = Food(name: "Fruit", kcal: 100, quality: [:])
        let unknown = Food(name: "Unknown", kcal: 50)
        let days = [day([positive, zero], offset: -2), day([zero, unknown], offset: -1), day([positive])]
        let focus = QualityFocus(days: days, selected: nil)
        let groups = MealMetric.quality(.saturated).sections(focus.entries)
        XCTAssertEqual(groups.map(\.day), [days[2].id, days[0].id])
        XCTAssertEqual(groups.map { $0.rows.map(\.entry.food.name) }, [["Plate"], ["Plate"]])
        XCTAssertEqual(groups.last?.total, "9%")
        XCTAssertTrue(MealMetric.quality(.fish).sections(focus.entries).isEmpty)
        XCTAssertEqual(MealMetric.quality(.saturated).sections(
            QualityFocus(days: days, selected: days[0].date).entries).map(\.day), [days[0].id])
    }

    func testMacroContributorsUseConsumedAmountsAndSelectedDay() throws {
        let half = Food(name: "Half", kcal: 200, protein: 8, fat: 4, carbs: 20, fiber: 3, multiplier: 0.5)
        let zero = Food(name: "Zero", kcal: 0, protein: 0, fat: 0, carbs: 0, fiber: 0)
        let unknown = Food(name: "Missing", kcal: 100)
        let selected = day([half, zero, unknown], .incomplete, offset: -1)
        for (metric, amount) in zip(NutritionMetric.macros, ["4 g", "2 g", "10 g", "1.5 g"]) {
            let group = try XCTUnwrap(MealMetric.macro(metric).sections(selected.mealEntries).first)
            XCTAssertEqual(group.day, selected.id)
            XCTAssertEqual(group.rows.map(\.amount), [amount])
            XCTAssertTrue(MealMetric.macro(metric).sections(day([half], .fasting).mealEntries).isEmpty)
        }
    }

    func testFocusKeepsChartAndFiltersMetricsMealsAndPointsToOneDay() throws {
        var low = meal()
        low.fiber = 0
        let days = [day([low], offset: -1), day([meal()])]
        let all = QualityFocus(days: days, selected: nil)
        XCTAssertEqual(all.visible.score, 90)
        XCTAssertEqual(all.visible.row(.fibre).value, 15)
        let focused = QualityFocus(days: days, selected: days[0].date.addingTimeInterval(500))
        XCTAssertEqual(focused.period.points.count, 2)
        XCTAssertEqual(focused.visible.score, 80)
        XCTAssertEqual(focused.visible.row(.fibre).value, 0)
        XCTAssertEqual(focused.visible.row(.fibre).points, 0)
        XCTAssertEqual(focused.priority, .fibre)
        XCTAssertEqual(focused.entries.map(\.food.id), [low.id])
        XCTAssertNil(QualityFocus(days: [days[1]], selected: days[0].date).selected)
    }

    func testReviewLinksIgnoreExcludedAndCompleteFoodsAndSeparateImports() {
        let missing = Food(name: "Toast", kcal: 400)
        let other = Food(name: "Drink", kcal: 100)
        let remote = Food(name: "Health", kcal: 200, sourceType: "apple_health")
        let days = [day([other], .incomplete, offset: -3), day([other], .fasting, offset: -2),
                    day([remote], offset: -1), day([missing, meal()])]
        let focus = QualityFocus(days: days, selected: nil)
        XCTAssertEqual(focus.needingReview.map(\.food.id), [missing.id])
        XCTAssertEqual(focus.needingReview.first?.day, "2026-12-03")
        XCTAssertEqual(focus.entries.count, 3)
        XCTAssertNil(focus.visible.score)
    }
}

extension QualityTests {
    func testManualFibreFillIsAvailableWithoutRepeatingAutomaticEnrichment() throws {
        let food = Food(name: "Toast", kcal: 300, protein: 8, fat: 4, carbs: 52, quality: [:])
        let draft = FoodDraft(food)
        XCTAssertFalse(draft.needsQualityEstimate)
        XCTAssertTrue(draft.canFillMissingNutrients)
        var updated = food
        updated.fiber = 3
        let result = try XCTUnwrap(draft.enriched(with: updated, requestedFor: draft))
        XCTAssertEqual(result.food?.fiber, 3)
        XCTAssertFalse(result.canFillMissingNutrients)
    }

    func testConflictingLabelExtrasDoNotBecomeZeros() async throws {
        let json = #"{"name":"Toast","quantity":1,"sourceType":"label","kcal":300,"fat":5,"extras":{"basis":"serving","saturatedFatG":12,"saltG":2,"sodiumMg":100},"quality":[]}"#
        let line = try JSONDecoder().decode(Analyzer.Line.self, from: Data(json.utf8))
        let food = await Analyzer.review(line, restaurant: "", country: "GB", stream: ResponseStream())
        XCTAssertNil(QualityReport.sum(.saturated, [food]).points)
        XCTAssertNil(QualityReport.sum(.salt, [food]).points)
        XCTAssertEqual(QualityReport.sum(.fish, [food]).value, 0)
    }
}

extension QualityTests {
    func testIngredientOnlyCorrectionKeepsOriginalCountEvenIfResponseChangesIt() throws {
        var draft = FoodDraft(Food(name: "Wraps", kcal: 730, servingCount: 2, piecesPerServing: 4))
        XCTAssertTrue(draft.selectUnit(.piece))
        draft.quantity = "2"
        let request = try XCTUnwrap(draft.correction("Use protein tortillas", summary: ""))
        let result = Food(name: "Protein wraps", kcal: 680, servingCount: 1, piecesPerServing: 1)
        let revised = try XCTUnwrap(draft.corrected(with: result, request: request))
        XCTAssertEqual(revised.food?.servingCount, 2)
        XCTAssertEqual(revised.food?.piecesPerServing, 4)
        XCTAssertEqual(revised.quantity, "2")
        XCTAssertEqual(revised.food?.multiplier, 0.25)
    }

    func testExplicitCorrectionMayChangeTheOriginalCount() throws {
        let draft = FoodDraft(Food(name: "Wrap", kcal: 730, servingCount: 1, piecesPerServing: 4))
        let request = try XCTUnwrap(draft.correction("Two wraps, each cut into three pieces", summary: ""))
        let result = Food(name: "Wraps", kcal: 1460, servingCount: 2, piecesPerServing: 3)
        let revised = try XCTUnwrap(draft.corrected(with: result, request: request, quantityChanged: true))
        XCTAssertEqual(revised.food?.servingCount, 2)
        XCTAssertEqual(revised.food?.piecesPerServing, 3)
        XCTAssertEqual(revised.quantity, "2")
    }

    func testCorrectionShowsOnlyIngredientChangesForSelectedShare() {
        func row(_ name: String, _ grams: Double) -> FoodIngredient {
            FoodIngredient(name: name, grams: grams, kcal: 120, protein: 10, fat: 3, carbs: 10)
        }
        let before = FoodDraft(Food(name: "Wrap", kcal: 400, multiplier: 0.5,
                                    ingredients: [row("Tortilla", 100), row("Cheese", 60), row("Ham", 40)]))
        let after = FoodDraft(Food(name: "Wrap", kcal: 380, multiplier: 0.5,
                                   ingredients: [row("Protein wrap", 100), row("Ham", 40), row("Cheese", 40)]))
        XCTAssertEqual(after.ingredientChanges(from: before),
                       ["Removed Tortilla", "Added Protein wrap", "Cheese 30 → 20 g"])
    }
}

extension QualityTests {
    func testPriorityUsesDailyLossOnScoredDaysOnly() throws {
        var days = (0..<7).map { index in
            var food = meal()
            food.sodium = index < 3 ? 4800 : 600
            return day([food], offset: index - 7)
        }
        let week = QualityFocus(days: days, selected: nil)
        XCTAssertEqual(week.visible.score, 91)
        XCTAssertEqual(week.visible.row(.salt).value, 6)
        XCTAssertEqual(week.priority, .salt)
        let salt = try XCTUnwrap(week.visible.contribution(.salt))
        XCTAssertEqual(salt.loss, 60.0 / 7, accuracy: 0.00001)
        XCTAssertEqual(salt.affected, days.prefix(3).map(\.date))
        XCTAssertEqual(week.affectedEntries(.salt).map(\.day), days.prefix(3).reversed().map(\.id))
        days = days.map { original in
            var food = original.foods[0]
            food.fiber = 29
            return DayNutrition(date: original.date, foods: [food])
        }
        var unscored = meal()
        unscored.fiber = nil
        unscored.sodium = 6000
        let focus = QualityFocus(days: days + [day([unscored])], selected: nil)
        XCTAssertEqual(focus.priority, .salt)
        XCTAssertEqual(focus.visible.contribution(.salt)?.affected, salt.affected)
        XCTAssertEqual(focus.visible.contribution(.fibre)?.affected.count, 7)
        XCTAssertEqual(focus.visible.row(.fibre).daysWithData, 7)
        XCTAssertEqual(focus.visible.row(.salt).daysWithData, 8)
        XCTAssertEqual(focus.needingReview.first?.missing, [.fibre])
    }

    func testFibreIsUnknownUntilExpectedHealthSampleArrives() throws {
        let key = "2026-12-03", food = meal()
        var metadata = HealthMeal(food, day: key)
        metadata.fieldVersions = ["fiber": 2]
        var health = HealthState()
        health.settings.enabled = true
        health.settings.syncAinsi = true
        func sample(_ metric: HealthMetric, _ value: Double, _ version: Int) -> HealthSample {
            HealthSample(id: UUID(), metric: metric, value: value, date: Day.date(key),
                         sourceID: "ainsi", sourceName: "Ainsi", syncID: "food.\(food.id.uuidString).\(metric.rawValue)",
                         syncVersion: version, meal: metric == .energy ? metadata : nil)
        }
        let energy = sample(.energy, 2000, 3)
        let deliveries: [([HealthSample], Double?)] = [([], nil), ([sample(.fiber, 6, 1)], nil),
                              ([sample(.fiber, 0, 2)], 0.0), ([sample(.fiber, 8, 2)], 8.0)]
        for (index, pair) in deliveries.enumerated() {
            health.replaceDeviceSamples([energy] + pair.0, at: Day.date(key).addingTimeInterval(Double(index)))
            let foods = try XCTUnwrap(health.deviceMeals[key])
            let report = QualityReport(days: [day(foods)])
            XCTAssertEqual(report.row(.fibre).value, pair.1)
            XCTAssertEqual(report.score == nil, pair.1 == nil)
            XCTAssertEqual(report.row(.fish).value, 40)
        }
    }

    func testThresholdRoundingAndEnergyWeighting() {
        var food = meal()
        food.fiber = 29.96
        food.sodium = 2401
        let report = QualityReport(days: [day([food])])
        XCTAssertEqual(report.row(.fibre).amount, "< 30 g")
        XCTAssertEqual(report.row(.salt).amount, "> 6 g")
        XCTAssertEqual(report.displayScore, "<100")
        var light = meal(), heavy = meal()
        light.kcal = 900
        light.saturatedFat = 0
        heavy.kcal = 2700
        heavy.saturatedFat = 60
        let weighted = QualityReport(days: [day([light], offset: -1), day([heavy])])
        XCTAssertEqual(weighted.row(.saturated).value, 15)
        XCTAssertEqual(weighted.contribution(.saturated)?.loss, 10)
    }
}

extension QualityTests {
    func testWaterIsIncludedOnceInEstimatedAndPublishedFluids() {
        var estimate = Food(name: "Water", kcal: 0, quality: ["waterMl": 250, "fluidsMl": 50])
        estimate.revalidateQuality()
        XCTAssertEqual(estimate.quality?["fluidsMl"], 250)
        XCTAssertNil(estimate.publishedQuality)

        var mixed = Food(name: "Water and tea", kcal: 0, quality: ["waterMl": 250, "fluidsMl": 500])
        mixed.revalidateQuality()
        XCTAssertEqual(mixed.quality?["fluidsMl"], 500)

        var manual = Food(name: "Water", kcal: 0, publishedQuality: ["waterMl": 330])
        manual.revalidateQuality()
        XCTAssertEqual(manual.publishedQuality?["fluidsMl"], 330)
        XCTAssertNil(manual.quality)
    }

    func testManualFluidTotalTakesPriorityOverIncompatibleWaterEstimate() {
        var manual = Food(name: "Water", kcal: 0, quality: ["waterMl": 330], publishedQuality: ["fluidsMl": 250])
        manual.revalidateQuality()
        XCTAssertEqual(manual.nutrients[.fluidsMl]?.value, 250)
        XCTAssertNil(manual.nutrients[.waterMl])
    }
}
