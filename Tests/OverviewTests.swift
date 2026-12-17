import SwiftUI
import XCTest
@testable import Ainsi

final class ThemeCatalogTests: XCTestCase {
    func testDefaultThemeFollowsSystemAndIcon() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let selection = ThemeSelection(defaults: defaults, icon: .classic)
        XCTAssertEqual(selection.mode, .system)
        XCTAssertEqual(selection.background, .neutral)
        XCTAssertEqual(selection.surfaceName(system: .light), "Linen")
        XCTAssertEqual(selection.surfaceName(system: .dark), "Charcoal")
        XCTAssertEqual(selection.palette(system: .light).heroAppearance, .light)
        XCTAssertEqual(selection.palette(system: .dark).heroAppearance, .dark)
    }

    func testLegacyThemeMigrationAndIndependentIconRestoration() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for legacy in AinsiTheme.allCases {
            defaults.set(legacy.rawValue, forKey: AinsiTheme.storageKey)
            let selection = ThemeSelection(defaults: defaults, icon: .garden)
            XCTAssertEqual(selection.background, legacy.background)
            XCTAssertEqual(selection.mode.override, legacy.appearance)
        }
        var choice = ThemeSelection(defaults: defaults, icon: .garden)
        choice.mode = .system
        choice.background = .blue
        choice.save(to: defaults)
        let restored = ThemeSelection(defaults: defaults, icon: .coast)
        XCTAssertEqual(restored.background, .blue)
        XCTAssertEqual(restored.mode, .system)
        XCTAssertEqual(restored.icon, .coast)
        XCTAssertEqual(restored.surfaceName(system: .dark), "Midnight")
        XCTAssertEqual(restored.surfaceName(system: .light), "Cobalt")
    }
}

@MainActor final class LockScreenSnapshotTests: XCTestCase {
    func testSnapshotUsesTodaysPortionsAndTargetAndPreservesMissingNutrients() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-05"
        let today = Day.date(day)
        let empty = diary.widgetSnapshot(for: today)
        XCTAssertEqual(empty.day, day)
        XCTAssertEqual(empty.kcal, 0)
        XCTAssertEqual(empty.protein, 0)
        XCTAssertNil(empty.target)
        XCTAssertTrue(diary.setSettings(CoachSettings(goal: .maintain, baseline: 2400), today: day))
        diary.save([Food(kcal: 300, protein: 22, carbs: 0, multiplier: 0.5),
                    Food(kcal: 100, carbs: 0)], day: day)
        let meal = diary.widgetSnapshot(for: today)
        XCTAssertEqual(meal.kcal, 250)
        XCTAssertEqual(meal.target, 2400)
        XCTAssertEqual(meal.protein, 11)
        XCTAssertNil(meal.fat)
        XCTAssertEqual(meal.carbs, 0)
        XCTAssertEqual(meal.partial, ["protein"])
        diary.setLogStatus(.incomplete, day: day)
        XCTAssertEqual(diary.widgetSnapshot(for: today).partial, ["kcal", "protein", "carbs"])
        diary.setLogStatus(.fasting, day: day, overridingFood: true)
        XCTAssertEqual(diary.widgetSnapshot(for: today).kcal, 0)
        let tomorrow = diary.widgetSnapshot(for: Day.date("2026-12-06"))
        XCTAssertEqual(tomorrow.kcal, 0)
        XCTAssertEqual(tomorrow.target, 2400)
        XCTAssertTrue(tomorrow.partial.isEmpty)
    }

    func testUpdatesFromHealthAndCloudUseTheSameSourceAsOverview() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var last: AinsiDaySnapshot?
        let diary = Diary(url: url, widgetPublisher: { last = $0 })
        let now = Date()
        let day = Day.key(now)
        diary.setHealthSettings(HealthSettings(enabled: true))
        let sample = HealthSample(id: UUID(), metric: .energy, value: 710, date: now,
                                  sourceID: "example.food", sourceName: "Example")
        XCTAssertTrue(diary.applyHealthSnapshot([sample], at: now))
        XCTAssertEqual(last?.kcal, 710)
        var synced = diary.cloudState
        synced.meals[day] = [Food(kcal: 450, protein: 30)]
        try diary.commitCloud(synced)
        XCTAssertEqual(last?.kcal, 450)
        XCTAssertEqual(last?.protein, 30)
        diary.delete(try XCTUnwrap(diary.foods(day).first), day: day)
        XCTAssertEqual(last?.kcal, 710)
    }
}

final class EstimateDisplayTests: XCTestCase {
    func testCaloriesUsePlainNumbersAndKeepIncompleteTotalsDistinct() {
        var food = Food(kcal: 673, fat: 18, sourceType: "label", estimatedFields: ["fat"])
        let mixed = DayNutrition(date: .now, foods: [food])
        XCTAssertEqual(mixed.energyDescription, "673 kcal")
        food.estimatedFields = ["fat", "kcal"]
        let estimated = DayNutrition(date: .now, foods: [food])
        XCTAssertEqual(estimated.energyDescription, "673 kcal")
        let incomplete = DayNutrition(date: .now, foods: [food], status: .incomplete)
        XCTAssertEqual(incomplete.energyDescription, "≥ 673 kcal")
    }
}

final class OverviewTests: XCTestCase {
    func testPinnedSummaryFollowsActualListTravelWithoutFollowingBounce() {
        let fold = DiarySummaryFold(expandedHeight: 230, compactHeight: 66)
        XCTAssertEqual(fold.distance(offset: -15, maximum: 400), 0)
        XCTAssertEqual(fold.distance(offset: 29, maximum: 400), 29)
        XCTAssertEqual(fold.distance(offset: 82, maximum: 400), 82)
        XCTAssertEqual(fold.distance(offset: 201, maximum: 400), 164)
        XCTAssertEqual(fold.distance(offset: 90, maximum: 42), 42)
        XCTAssertEqual(fold.distance(offset: 54, maximum: -12), 0)
    }

    func testDiaryColumnUsesTheConsumedMeasurementOnlyOnce() {
        var meal = Food(name: "Wraps", portion: "2 large wraps with garlic and coriander dressing",
                        multiplier: 0.25, servingCount: 2, gramsPerServing: 180)
        XCTAssertEqual(meal.diaryQuantity, "90 g")
        XCTAssertEqual(meal.portionDisplay, "0.5 servings")
        meal.portionUnit = .hundredGrams
        XCTAssertEqual(meal.diaryQuantity, "90 g")
        let drink = Food(name: "Latte", multiplier: 0.5, servingCount: 2, millilitresPerServing: 160)
        XCTAssertEqual(drink.diaryQuantity, "160 mL")
        let legacy = Food(name: "Lasagna", portion: "Large with extra cheese", multiplier: 0.5)
        XCTAssertEqual(legacy.diaryQuantity, "50%")
        var percent = legacy
        percent.portionUnit = .percent
        XCTAssertEqual(percent.diaryQuantity, "50%")
        XCTAssertEqual(Food(name: "Apple", portion: "1 medium").diaryQuantity, "1 medium")
    }

    func testFluidBarFollowsSelectedModeAndDisappearsWithoutAGoal() {
        let progress = FluidProgress(water: 300, fluids: 500, goal: 2000)
        XCTAssertEqual(progress.bar(showRemaining: false), .consumed(water: 0.15, other: 0.1))
        XCTAssertEqual(progress.bar(showRemaining: true), .remaining(0.75))
        let over = FluidProgress(water: 1800, fluids: 2400, goal: 2000)
        XCTAssertEqual(over.bar(showRemaining: true), .remaining(0))
        XCTAssertEqual(over.bar(showRemaining: false), .consumed(water: 0.75, other: 0.25))
        let off = FluidProgress(water: 100, fluids: 100, goal: 0)
        XCTAssertNil(off.bar(showRemaining: false))
        XCTAssertNil(off.bar(showRemaining: true))
    }

    func testFluidSegmentsUseGoalAndPreserveMixAboveGoalOrWhenOff() {
        let partial = FluidProgress(water: 500, fluids: 750, goal: FluidProgress.defaultGoal)
        XCTAssertEqual(partial.waterFraction, 0.25)
        XCTAssertEqual(partial.otherFraction, 0.125)
        XCTAssertEqual(partial.remaining, 1250)
        for goal in [0, 2000] {
            let full = FluidProgress(water: 1800, fluids: 2400, goal: goal)
            XCTAssertEqual(full.waterFraction, 0.75)
            XCTAssertEqual(full.otherFraction, 0.25)
            XCTAssertEqual(full.remaining, 0)
        }
        let empty = FluidProgress(water: 0, fluids: 0, goal: 0)
        XCTAssertEqual(empty.waterFraction + empty.otherFraction, 0)
    }

    func testMacroGramsKeepPartialAndUnknownStatesAndFibrePrecision() {
        XCTAssertEqual(NutrientAmount.partial(72.5).formatted(unit: "g"), "≥ 73 g")
        XCTAssertEqual(NutrientAmount.complete(72.5).formatted(unit: "g", showUnit: false), "73")
        XCTAssertEqual(NutrientAmount.unknown.formatted(unit: "g"), "—")
        XCTAssertEqual(NutritionBudget.over(0.7).caption(unit: "g", fractionDigits: 0), "1 g over")
        XCTAssertEqual(NutrientAmount.complete(5.4).formatted(unit: "g", fractionDigits: 1), "5.4 g")
    }

    func testEmptyTodayStartsAtZeroWithoutRecordingAFastingDay() {
        let empty = DayNutrition(date: .now, foods: [])
        for field: KeyPath<Food, Double?> in [\.kcal, \.protein, \.fat, \.carbs, \.fiber] {
            XCTAssertEqual(empty.overviewAmount(field, isToday: true), .complete(0))
            XCTAssertEqual(empty.overviewAmount(field, isToday: false), .unknown)
            XCTAssertEqual(empty.amount(field), .unknown)
        }
        let energy = empty.overviewAmount(\.kcal, isToday: true)
        XCTAssertEqual(NutritionBudget(intake: energy, target: 2200), .remaining(2200))
        XCTAssertEqual(NutritionBudget(intake: energy, target: nil), .unknown)
        XCTAssertFalse(empty.qualifiesForAverage)
    }

    func testOverviewPreservesMissingAndIncompleteDataToday() {
        let skipped = DayNutrition(date: .now, foods: [], status: .notLogged)
        XCTAssertEqual(skipped.overviewAmount(\.kcal, isToday: true), .unknown)
        let logged = DayNutrition(date: .now, foods: [Food(kcal: 100)])
        XCTAssertEqual(logged.overviewAmount(\.protein, isToday: true), .unknown)
        let incomplete = DayNutrition(date: .now, foods: [Food(kcal: 0)], status: .incomplete)
        XCTAssertEqual(incomplete.overviewAmount(\.kcal, isToday: true), .partial(0))
    }

    @MainActor func testPreviewReplacesEditedFoodOrHealthTotalAndKeepsPartialDay() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-01"
        let food = Food(kcal: 400)
        var half = food
        half.multiplier = 0.5
        diary.setLogStatus(.fasting, day: day)
        XCTAssertEqual(diary.nutritionAfterSaving([half], day: day).status, .recorded)
        diary.save([food], day: day)
        diary.setLogStatus(.incomplete, day: day)
        XCTAssertEqual(diary.nutritionAfterSaving([half], day: day).amount(\.kcal), .partial(200))
        diary.setLogStatus(.fasting, day: day, overridingFood: true)
        XCTAssertEqual(diary.nutritionAfterSaving([half], day: day).amount(\.kcal), .complete(0))
        XCTAssertEqual(diary.nutritionAfterSaving([half, Food(kcal: 20)], day: day).amount(\.kcal), .complete(220))
        diary.save([Food(kcal: 100)], day: day)
        XCTAssertEqual(diary.nutritionAfterSaving([half], day: day).amount(\.kcal), .complete(300))
        XCTAssertEqual(diary.dailyCalories[day], 500, "A preview must not change the diary")
    }

    @MainActor func testWaterPreviewPreservesEmptyDayFastingAndImportedTotals() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-01"
        let water = Food(name: "Still water", kcal: 0, quality: ["waterMl": 250, "fluidsMl": 250])
        XCTAssertEqual(diary.nutritionAfterSaving([water], day: day).status, .unresolved)
        diary.setLogStatus(.notLogged, day: day)
        XCTAssertEqual(diary.nutritionAfterSaving([water], day: day).status, .notLogged)
        diary.setLogStatus(.fasting, day: day)
        XCTAssertEqual(diary.nutritionAfterSaving([water], day: day).amount(\.kcal), .complete(0))
        diary.setHealthSettings(HealthSettings(enabled: true))
        let imported = HealthSample(id: UUID(), metric: .energy, value: 1800, date: Day.date(day),
                                    sourceID: "tracker", sourceName: "Test tracker")
        diary.applyHealthSnapshot([imported], at: Day.date("2026-12-02"))
        XCTAssertEqual(diary.nutritionAfterSaving([water], day: day).amount(\.kcal), .complete(1800))
        let breakfast = Food(name: "Toast", kcal: 300, protein: 12)
        let withMeal = diary.nutritionAfterSaving([water, breakfast], day: day)
        XCTAssertEqual(withMeal.foods, [breakfast])
        XCTAssertEqual(withMeal.amount(\.protein), .complete(12))
    }

    func testBudgetDistinguishesRemainingOverAndUnknownIntake() {
        XCTAssertEqual(NutritionBudget(intake: .complete(800), target: 2200), .remaining(1400))
        XCTAssertEqual(NutritionBudget(intake: .complete(2400), target: 2200), .over(200))
        XCTAssertEqual(NutritionBudget(intake: .complete(2200), target: 2200), .remaining(0))
        XCTAssertEqual(NutritionBudget(intake: .complete(0), target: 0), .remaining(0))
        XCTAssertEqual(NutritionBudget(intake: .complete(5), target: 0), .over(5))
        XCTAssertEqual(NutritionBudget(intake: .unknown, target: 2200), .unknown)
        XCTAssertEqual(NutritionBudget(intake: .partial(800), target: 2200), .unknown)
        XCTAssertEqual(NutritionBudget(intake: .partial(2400), target: 2200), .unknown)
        XCTAssertEqual(NutritionBudget(intake: .complete(800), target: nil), .unknown)
        XCTAssertEqual(NutritionBudget(intake: .complete(.infinity), target: 2200), .unknown)
        XCTAssertEqual(NutritionBudget(intake: .complete(800), target: .nan), .unknown)
    }

    func testWeekStartsOnMondayAndIncludesSevenDatesAcrossYearBoundary() {
        let week = DiaryWeek(containing: Day.date("2026-01-01"))
        XCTAssertEqual(week.days.map(Day.key), [
            "2025-12-29", "2025-12-30", "2025-12-31", "2026-01-01",
            "2026-01-02", "2026-01-03", "2026-01-04"
        ])
    }

    func testWeekNavigationKeepsTheWeekdayAndStopsAtToday() {
        let selected = Day.date("2026-11-27")
        let today = Day.date("2026-12-02")

        XCTAssertEqual(DiaryWeek.selection(from: selected, movingBy: -1, through: today).map(Day.key), "2026-11-20")
        XCTAssertEqual(DiaryWeek.selection(from: selected, movingBy: 1, through: today).map(Day.key), "2026-12-02")
        XCTAssertNil(DiaryWeek.selection(from: today, movingBy: 1, through: today))
    }

    func testDayNavigationCrossesTheYearBoundaryAndStopsAtToday() {
        let today = Day.date("2026-01-01")
        let previous = Day.date("2025-12-31")

        let days = DiaryStripDays(around: previous, through: today)
        XCTAssertEqual(days.day(at: days.lastIndex - 1), previous)
        XCTAssertEqual(days.day(at: days.lastIndex), today)
    }

    func testDailyNutritionDistinguishesUnknownFromKnownZeroAndPartialTotals() {
        let day = DayNutrition(date: Day.date("2026-11-30"), foods: [
            Food(kcal: 0, protein: 10, multiplier: 0.5),
            Food(kcal: 0, fat: 0)
        ])

        XCTAssertEqual(day.amount(\.kcal), .complete(0))
        XCTAssertEqual(day.amount(\.protein), .partial(5))
        XCTAssertEqual(day.amount(\.fat), .partial(0))
        XCTAssertEqual(day.amount(\.carbs), .unknown)
        XCTAssertEqual(DayNutrition(date: day.date, foods: []).amount(\.kcal), .unknown)
    }

    func testWeeklyNutritionSkipsMissingDaysAndReportsPerNutrientCoverage() {
        let foods = [
            "2026-11-30": [Food(kcal: 250, protein: 30)],
            "2026-12-01": [Food(kcal: 100, fat: 10), Food(kcal: 50)],
            "2026-12-02": [Food(protein: 10)],
            "2026-12-06": [Food(kcal: 200)],
            "2026-11-29": [Food(kcal: 999, protein: 999)]
        ]
        let week = NutritionWeek(containing: Day.date("2026-12-02"), through: Day.date("2026-12-02")) {
            foods[$0] ?? []
        }

        XCTAssertEqual(week.recordedDays, 3)
        XCTAssertEqual(week.days.count, 7)
        XCTAssertEqual(week.amount(\.kcal).total, .partial(400))
        XCTAssertEqual(week.amount(\.kcal).average, .complete(200))
        XCTAssertEqual(week.amount(\.kcal).coveredDays, 2)
        XCTAssertEqual(week.amount(\.protein).total, .partial(40))
        XCTAssertEqual(week.amount(\.protein).average, .complete(20))
        XCTAssertEqual(week.amount(\.fat).average, .partial(10))
        XCTAssertEqual(week.amount(\.fiber).average, .unknown)
    }

    func testFastingSuppliesKnownZeroForEachNutrient() {
        let date = Day.date("2026-11-30")
        let fasting = DayNutrition(date: date, foods: [], status: .fasting)

        for field: KeyPath<Food, Double?> in [\.kcal, \.protein, \.fat, \.carbs, \.fiber] {
            XCTAssertEqual(fasting.amount(field), .complete(0))
            XCTAssertEqual(DayNutrition(date: date, foods: [], status: .notLogged).amount(field), .unknown)
        }
    }

    func testIncompleteAmountsStayVisibleButAreExcludedFromWeeklyAnalysis() {
        let foods = [
            "2026-11-30": [Food(kcal: 250, protein: 20)],
            "2026-12-01": [Food(kcal: 50, protein: 8)]
        ]
        let statuses: [String: DayLogStatus] = ["2026-12-01": .incomplete, "2026-12-02": .fasting, "2026-12-03": .notLogged]
        let week = NutritionWeek(containing: Day.date("2026-11-30"), through: Day.date("2026-12-03"),
                                 statusForDay: { statuses[$0] }) { foods[$0] ?? [] }

        XCTAssertEqual(week.days.first { $0.id == "2026-12-01" }?.amount(\.kcal), .partial(50))
        XCTAssertEqual(week.amount(\.kcal).total, .complete(250))
        XCTAssertEqual(week.amount(\.kcal).average, .complete(125))
        XCTAssertEqual(week.amount(\.protein).total, .complete(20))
        XCTAssertEqual(week.amount(\.protein).average, .complete(10))
        XCTAssertEqual(week.elapsedDays, 4)
        XCTAssertEqual(week.recordedDays, 2)
        let historical = NutritionWeek(containing: Day.date("2026-11-30"), through: Day.date("2026-12-12")) { foods[$0] ?? [] }
        XCTAssertEqual(historical.elapsedDays, 7)
    }

    func testOnlyUnresolvedEmptyDaysThroughTodayNeedADecision() {
        let status: [String: DayLogStatus] = ["2026-11-30": .notLogged, "2026-12-01": .fasting]
        let week = NutritionWeek(containing: Day.date("2026-11-30"), through: Day.date("2026-12-04"),
                                 statusForDay: { status[$0] }) {
            $0 == "2026-12-03" ? [Food(kcal: 150)] : []
        }

        XCTAssertEqual(week.emptyDays.map(\.id), ["2026-11-30", "2026-12-01", "2026-12-02", "2026-12-04"])
        XCTAssertEqual(week.emptyDays.prefix(2).map(\.status), [.notLogged, .fasting])
        XCTAssertEqual(week.unresolvedDays.map(\.id), ["2026-12-02", "2026-12-04"])
    }

    @MainActor func testSelectedHistoricalWeekUsesLocalNutritionBeforeHealthImports() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        diary.setHealthSettings(HealthSettings(enabled: true))
        let localDay = "2026-11-24"
        let importedDay = "2026-11-25"
        let imports = [
            HealthSample(id: UUID(), metric: .energy, value: 600, date: Day.date(localDay),
                         sourceID: "test.source", sourceName: "Source"),
            HealthSample(id: UUID(), metric: .energy, value: 300, date: Day.date(importedDay),
                         sourceID: "test.source", sourceName: "Source")
        ]
        XCTAssertTrue(diary.applyHealthSnapshot(imports, at: Day.date("2026-12-02")))
        diary.save([Food(kcal: 100)], day: localDay)
        diary.save([Food(kcal: 700)], day: "2026-12-02")

        let week = NutritionWeek(containing: Day.date(localDay), through: Day.date("2026-12-02"),
                                 foodsForDay: diary.effectiveFoods)

        XCTAssertEqual(week.recordedDays, 2)
        XCTAssertEqual(week.amount(\.kcal).total, .complete(400))
        XCTAssertEqual(week.amount(\.kcal).average, .complete(200))
        XCTAssertEqual(week.days.filter { !$0.foods.isEmpty }.map { Day.key($0.date) }, [localDay, importedDay])
    }
}

#if targetEnvironment(simulator)

/// Fixed dates, locale, scale, widths and OS keep differences attributable to app changes.
/// Record missing baselines explicitly with TEST_RUNNER_AINSI_RECORD=1, then review the PNGs.
final class ReviewSnapshotTests: XCTestCase {
    @MainActor func testTodayNutritionCardLayouts() throws {
        let date = Day.date("2026-12-05")
        let meal = Food(name: "Lunch", kcal: 730, protein: 44, fat: 32, carbs: 64, fiber: 4)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let cases: [(CGFloat, DynamicTypeSize, DayLogStatus)] = [
            (343, .large, .unresolved), (288, .large, .unresolved),
            (343, .accessibility3, .unresolved), (288, .accessibility5, .unresolved),
            (343, .large, .recorded), (288, .xxxLarge, .incomplete)
        ]
        for (width, size, status) in cases {
            let theme: AinsiTheme = width == 343 ? .emerald : .graphite
            let day = DayNutrition(date: date, foods: status == .unresolved ? [] : [meal], status: status)
            let card = DayNutritionCard(nutrition: day,
                                        fluids: FluidProgress(water: 750, fluids: 1200, goal: 2000),
                                        target: 1860,
                                        macroTargets: MacroTargets(protein: 123, fat: 62, carbs: 202, fiber: 30),
                                        isToday: true, compact: false, onToggle: {}, onLogWeight: {})
                .dynamicTypeSize(size).environment(\.locale, journalLocale)
                .environment(\.ainsiTheme, theme.palette).background(theme.palette.bg)
            let host = UIHostingController(rootView: card)
            host.safeAreaRegions = []
            host.overrideUserInterfaceStyle = theme.appearance == .dark ? .dark : .light
            window.rootViewController = host
            window.isHidden = false
            let bounds = host.sizeThatFits(in: CGSize(width: width, height: 3000))
            XCTAssertLessThanOrEqual(bounds.width, width + 0.5)
            window.frame = CGRect(origin: .zero, size: CGSize(width: width, height: ceil(bounds.height)))
            window.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
                XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "TodaySummary-\(Int(width))-\(size)-\(status)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor func testReferenceCards() async throws {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        try XCTSkipUnless(os.majorVersion == 26 && os.minorVersion == 2, "Reference images are for iOS 26.2.")
        let date = Day.date("2026-12-03")
        let day = DayNutrition(date: date, foods: [Food(name: "Lunch", kcal: 730, protein: 44, fat: 32, carbs: 64, fiber: 4)])
        for theme in [AinsiTheme.graphite, .emerald] {
            let suffix = theme.appearance == .light ? "light" : "dark"
            let header = JournalDateStrip(date: .constant(date), today: date)
                .environmentObject(Diary(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
            try compare(header, theme: theme, name: "date-" + suffix)
            let card = DayNutritionCard(nutrition: day,
                                        fluids: FluidProgress(water: 750, fluids: 1200, goal: 2000),
                                        target: 2200,
                                        macroTargets: MacroTargets(protein: 128, fat: 73, carbs: 257, fiber: 30),
                                        isToday: true, compact: false, onToggle: {})
            try compare(card, theme: theme, name: "intake-" + suffix, pureSwiftUI: true)
            let controls = DayStatusActions(status: .incomplete, prefix: "test", hasFood: true, onSelect: { _ in })
            try compare(controls, theme: theme, name: "status-" + suffix)
        }
    }

    @MainActor private func compare<V: View>(_ content: V, theme: AinsiTheme, name: String, pureSwiftUI: Bool = false) throws {
        let palette = theme.palette
        let view = content.padding(16).frame(width: 375).background(palette.bg).foregroundStyle(palette.ink)
            .tint(palette.accent).environment(\.locale, journalLocale)
            .environment(\.ainsiTheme, palette).environment(\.colorScheme, theme.appearance)
            .dynamicTypeSize(.large).environment(\.displayScale, 2)
        // The new summary has no UIKit controls, so it can render at a
        // fixed scale without depending on the simulator's screen.
        if pureSwiftUI {
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            return try compareImage(XCTUnwrap(renderer.uiImage), name: name, useHost2x: false)
        }
        let (image, useHost2x) = try hostedSnapshot(view, width: 375, appearance: theme.appearance)
        try compareImage(image, name: name, useHost2x: useHost2x)
    }

    @MainActor func testEnergyAxisFitsBesideTabRail() throws {
        let end = "2026-12-13"
        let dates = (1...400).map { Day.key(Day.calendar.date(byAdding: .day, value: -$0, to: Day.date(end))!) }
        let weights = Dictionary(uniqueKeysWithValues: dates.enumerated().map { ($1, 77 + Double($0) * 0.004) })
        let goals = [TargetSnapshot(effectiveDay: dates.last!, targets: DailyTargets(calories: 1900))]
        let input = ProgressNutrition.Input(today: end, weights: weights, snapshots: goals, days: Set(dates)) { date in
            DayNutrition(date: date, foods: [Food(kcal: 2100 + sin(date.timeIntervalSince1970 / 86400 / 5) * 250)])
        }
        let reports = ProgressNutrition.reports(input)
        let palette = ThemeBackground.neutral.palette(for: .dark, accent: .classic)
        for range in WeightHistory.Range.allCases {
            let card = ProgressEnergyCard(report: try XCTUnwrap(reports[range]), range: range,
                                          selection: .constant(nil), viewTargets: {})
                .frame(width: 325)
                .padding(16).background(palette.bg).foregroundStyle(palette.ink)
                .environment(\.locale, journalLocale).environment(\.ainsiTheme, palette)
                .environment(\.colorScheme, .dark).dynamicTypeSize(.large)
                .environment(\.displayScale, 2)
            let (image, _) = try hostedSnapshot(card, width: 357, appearance: .dark)
            let attachment = XCTAttachment(image: image)
            attachment.name = "Progress energy " + range.title
            attachment.lifetime = .keepAlways
            add(attachment)

            // In this 2x fixture the caption sits 60–75 pt above the bottom.
            // Count distinct labels separated by at least 8 pt of blank columns.
            let bitmap = try XCTUnwrap(image.cgImage)
            let pixels = try rgba(bitmap)
            let rows = (bitmap.height - 150)..<(bitmap.height - 120)
            var lastInk = -17, labels = 0
            for x in 0..<bitmap.width {
                guard rows.contains(where: { pixels[4 * ($0 * bitmap.width + x)] > 100 }) else { continue }
                if x - lastInk > 16 { labels += 1 }
                lastInk = x
            }
            XCTAssertEqual(labels, range == .week ? 7 : 4, range.title)
        }
    }

    @MainActor private func hostedSnapshot<V: View>(_ view: V, width: CGFloat,
                                                    appearance: ColorScheme) throws -> (UIImage, Bool) {
        let host = UIHostingController(rootView: view)
        host.safeAreaRegions = []
        host.overrideUserInterfaceStyle = appearance == .dark ? .dark : .light
        let size = host.sizeThatFits(in: CGSize(width: width, height: 1400))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let parent = UIViewController()
        window.rootViewController = parent
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.isHidden = false
        defer { window.isHidden = true }
        parent.addChild(host)
        parent.view.addSubview(host.view)
        host.didMove(toParent: parent)
        // Hosted collection cells respect the window's safe area independently
        // of the SwiftUI root. Place the card below the status bar as in the app.
        window.layoutIfNeeded()
        host.view.frame = CGRect(origin: CGPoint(x: 0, y: window.safeAreaInsets.top), size: size)
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
        }
        return (image, scene.screen.scale == 2)
    }

    private func compareImage(_ image: UIImage, name: String, useHost2x: Bool) throws {
        let actual = try XCTUnwrap(image.cgImage)
        let pixels = try rgba(actual)
        let first = pixels[0]
        let varied = stride(from: 0, to: pixels.count, by: 4).filter { abs(Int(pixels[$0]) - Int(first)) > 20 }.count
        guard varied > pixels.count / 1000 else { return XCTFail("Blank snapshot: " + name) }
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ReferenceImages/iOS26.2")
        // Native controls are rasterised at the host screen scale before the
        // renderer downsamples them. Keep the SE and 3x reference sets distinct.
        let references = useHost2x ? directory.appendingPathComponent("2x") : directory
        let path = references.appendingPathComponent(name + ".png")
        if ProcessInfo.processInfo.environment["AINSI_RECORD"] == "1" {
            try FileManager.default.createDirectory(at: references, withIntermediateDirectories: true)
            try XCTUnwrap(image.pngData()).write(to: path, options: .atomic)
            return
        }
        let reference = try XCTUnwrap(UIImage(contentsOfFile: path.path)?.cgImage, "Missing reference for " + name)
        let baseline = try rgba(reference)
        let changed = zip(pixels, baseline).reduce(0) { sum, pair in
            sum + (abs(Int(pair.0) - Int(pair.1)) > 12 ? 1 : 0)
        }
        if actual.width != reference.width || actual.height != reference.height || changed > pixels.count / 200 {
            let attachment = XCTAttachment(image: image)
            attachment.name = name + "-actual"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Unexpected layout or colour change in " + name)
        }
    }

    private func rgba(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                                   bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                                   space: CGColorSpaceCreateDeviceRGB(),
                                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }
}
#endif

#if targetEnvironment(simulator)
extension ReviewSnapshotTests {
    @MainActor func testMainTabSideRail() async throws {
        func outerScrollViews(in view: UIView) -> [UIScrollView] {
            if let scroll = view as? UIScrollView { return [scroll] }
            return view.subviews.flatMap { outerScrollViews(in: $0) }
        }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let parent = UIViewController()
        window.rootViewController = parent
        window.isHidden = false
        defer { window.isHidden = true }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let date = Day.date("2026-12-03")
        diary.save([Food(name: "Wholegrain chicken and avocado sandwich with salad", portion: "1 serving", kcal: 405),
                    Food(name: "Cheddar", portion: "2 slices", kcal: 180)], day: Day.key(date))
        let palette = AinsiTheme.emerald.palette
        for (width, rail, size) in [(320, 0, DynamicTypeSize.large), (454, 84, .large),
                                    (454, 84, .xxxLarge), (844, 84, .large), (740, 84, .large)] {
            let available = width - rail
            for tab in ["Progress", "Today", "Score"] {
                let title = "\(tab)-\(width)-\(size)"
                let page = Group {
                    switch tab {
                    case "Progress": ProgressScreen(today: Day.key(date))
                    case "Today": DiaryScreen(date: .constant(date), today: date, onEdit: { _ in },
                                              onRepeat: { _ in }, onCopy: { _ in })
                    default: QualityScreen(today: date, onAdd: {})
                    }
                }
                .environmentObject(diary).environment(\.locale, journalLocale)
                .environment(\.horizontalSizeClass, width >= 700 ? .regular : .compact)
                .environment(\.ainsiTheme, palette)
                .dynamicTypeSize(size).tint(palette.accent)
                .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: CGFloat(rail)) }
                .background(palette.bg)
                let host = UIHostingController(rootView: page)
                host.safeAreaRegions = []
                host.overrideUserInterfaceStyle = .dark
                parent.addChild(host)
                parent.view.addSubview(host.view)
                host.didMove(toParent: parent)
                defer {
                    host.willMove(toParent: nil)
                    host.view.removeFromSuperview()
                    host.removeFromParent()
                }
                host.view.frame = CGRect(x: 0, y: 60, width: width, height: 570)
                host.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(120))
                let scrollers = outerScrollViews(in: host.view).filter { $0.bounds.height > 140 }
                XCTAssertFalse(scrollers.isEmpty, title)
                for scroll in scrollers {
                    XCTAssertTrue(scroll.isScrollEnabled, title)
                    XCTAssertFalse(scroll.showsVerticalScrollIndicator, title)
                }
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let shot = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
                    XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
                }
                let attachment = XCTAttachment(image: shot)
                attachment.name = title
                attachment.lifetime = .keepAlways
                add(attachment)
                // Sample real panel edges, including List separators that have no accessibility frame.
                let pixels = try rgba(XCTUnwrap(shot.cgImage))
                func green(_ x: Int, _ y: Int) -> Int { Int(pixels[4 * (width * y + x) + 1]) }
                let background = green(2, 46)
                // Sample the straight edges of the calendar, food log header and saved-food cards.
                let headerRow = size == .xxxLarge ? 160 : 125
                let sampleRows = tab == "Today" ? [40, headerRow, 235] : [Int(MainTabLayout.dashboardTop) + 22, 148]
                for y in sampleRows {
                    let content = (0..<width).filter { green($0, y) > background + 10 }
                    // Rounded edges are antialiased when rendered at 1x.
                    XCTAssertEqual(try XCTUnwrap(content.first), 16, accuracy: 1, title)
                    XCTAssertEqual(try XCTUnwrap(content.last), available - 17, accuracy: 1, title)
                }
                for x in [4, available - 5, width - 5] {
                    let brightest = (0..<570).map { green(x, $0) }.max() ?? 0
                    XCTAssertLessThanOrEqual(brightest, background + 10, title)
                }
            }
        }
    }

    // Exercising a fixed viewport lets us compare identical content across phone sizes
    // without launching a second simulator. Actual hardware input remains a UI test.
    @MainActor func testDiaryViewports() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AINSI_VIEWPORTS"] == "1")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let parent = UIViewController()
        window.rootViewController = parent
        window.isHidden = false
        defer { window.isHidden = true }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let date = Day.date("2026-12-03")
        diary.save([Food(name: "Wholegrain chicken, avocado and sun-dried tomato wrap with roasted vegetables",
                         portion: "2 large wraps with garlic and coriander dressing", kcal: 12345, protein: 123,
                         gramsPerServing: 350)], day: Day.key(date))
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let empty = Day.date("2026-12-02")
        let phones = [(375, 667), (375, 812), (402, 874), (430, 932), (440, 956), (820, 730)]
        for (width, height) in phones {
            for (label, size) in [("base", DynamicTypeSize.large), ("xxxl", .xxxLarge),
                                  ("ax4", .accessibility4), ("ax5", .accessibility5)] {
                let cases = [(date, "long"), (empty, "empty")] + (size == .large ? [(date, "protein")] : [])
                for (selection, scenario) in cases {
                    let title = "\(width)x\(height)-\(label)-\(scenario)"
                    let sort: FoodLogSort = scenario == "protein" ? .protein : .newest
                    defaults.set(sort.rawValue, forKey: "foodLogSort")
                    let theme: AinsiTheme = width == 430 || size == .accessibility5 ? .emerald : .graphite
                    let palette = theme.palette
                    let content = DiaryScreen(date: .constant(selection), today: date,
                                              onEdit: { _ in }, onRepeat: { _ in }, onCopy: { _ in })
                        .defaultAppStorage(defaults)
                        .environmentObject(diary).environment(\.locale, journalLocale)
                        .environment(\.horizontalSizeClass, width > 700 ? .regular : .compact)
                        .environment(\.ainsiTheme, palette)
                        .dynamicTypeSize(size).tint(palette.accent)
                    let host = UIHostingController(rootView: content)
                    host.safeAreaRegions = []
                    host.overrideUserInterfaceStyle = theme.appearance == .dark ? .dark : .light
                    host.traitOverrides.accessibilityContrast = size == .accessibility5 ? .high : .normal
                    parent.addChild(host)
                    parent.view.addSubview(host.view)
                    host.didMove(toParent: parent)
                    // Leave room for status, navigation and tab bars.
                    host.view.frame = CGRect(x: 0, y: 0, width: width, height: height - (height == 667 ? 118 : 175))
                    host.view.layoutIfNeeded()
                    try await Task.sleep(for: .milliseconds(110))
                    func strip(in view: UIView) -> UIView? {
                        if view.accessibilityIdentifier == "date.days" { return view }
                        return view.subviews.lazy.compactMap { strip(in: $0) }.first
                    }
                    let days = try XCTUnwrap(strip(in: host.view), title)
                    let frame = days.convert(days.bounds, to: host.view)
                    // Each 44-point week button is inside the 16-point page margin.
                    XCTAssertEqual(frame.minX, 60, accuracy: 1, title)
                    XCTAssertEqual(CGFloat(width) - frame.maxX, 60, accuracy: 1, title)
                    XCTAssertEqual(frame.minY, MainTabLayout.dashboardTop, accuracy: 1, title)
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 1
                    let shot = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
                        XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
                    }
                    let file = XCTAttachment(image: shot)
                    file.name = title
                    file.lifetime = .keepAlways
                    add(file)
                    host.willMove(toParent: nil)
                    host.view.removeFromSuperview()
                    host.removeFromParent()
                }
            }
        }
    }
}
#endif

#if targetEnvironment(simulator)
extension ReviewSnapshotTests {
    @MainActor func testFoodIconTemplatesAtDiarySize() throws {
        let rows = [
            ["wrapped_candy", "chocolate_bar", "snack_bar", "cake_slice", "ice_cream", "potato_crisps", "muffin", "doughnut", "brownie"],
            ["bread", "toast", "croissant", "porridge", "breakfast_cereal", "fried_egg", "bagel", "omelette", "syrniki"],
            ["sandwich", "dumplings", "chicken_nuggets", "chicken_breast", "meatballs", "dip", "mashed_potatoes", "popcorn", "mixed_nuts"],
            ["cookie", "wrap", "salad", "soup", "cheese", "pie", "milk", "pancakes", "black_coffee"]
        ]
        for key in rows.joined() {
            let drawing = try XCTUnwrap(FoodIcon.key(for: Food(name: "", icon: key)))
            let image = try XCTUnwrap(UIImage(named: "food-" + drawing))
            let pixels = try rgba(try XCTUnwrap(image.cgImage))
            let coverage = stride(from: 3, to: pixels.count, by: 4).reduce(0.0) { $0 + Double(pixels[$1]) / 255 }
            // Detect empty glyphs and opaque backgrounds that turn into a solid square when tinted.
            XCTAssertTrue((0.03...0.4).contains(coverage * 4 / Double(pixels.count)), key)
        }
        for scheme in [ColorScheme.dark, .light] {
            let palette = ThemeBackground.neutral.palette(for: scheme, accent: .classic)
            let roles: [FoodIcon.Role] = [.carbs, .fat, .protein]
            let sheet = VStack(spacing: 12) {
                ForEach(rows.indices, id: \.self) { row in
                    HStack(spacing: 12) {
                        ForEach(rows[row].indices, id: \.self) { i in
                            FoodIconBadge(key: rows[row][i], role: roles[(i + row) % roles.count], size: 44)
                        }
                    }
                }
            }.padding(20).background(palette.panel)
                .environment(\.ainsiTheme, palette).environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: sheet)
            renderer.scale = 3
            let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            attachment.name = scheme == .dark ? "food-icons-dark" : "food-icons-light"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor func testDiaryQuantityColumnStaysAlignedWhenNameWraps() throws {
        let meals = [
            Food(name: "Protein tortilla wraps with sweet chilli sauce", kcal: 715, servingCount: 1, icon: "wrap"),
            Food(name: "Трюфели", kcal: 60, servingCount: 1, icon: "wrapped_candy"),
            Food(name: "Золотое суфле черносмородиновое", kcal: 63, gramsPerServing: 15, portionUnit: .grams, icon: "wrapped_candy"),
            Food(name: "Мишка косолапый", kcal: 69, servingCount: 1, icon: "wrapped_candy"),
            Food(name: "Rot Front Птичье молоко", kcal: 69, gramsPerServing: 15, portionUnit: .grams, icon: "wrapped_candy")
        ]
        let palette = AinsiTheme.emerald.palette
        for (width, size) in [(CGFloat(266), DynamicTypeSize.large), (312, .large), (345, .xxxLarge), (280, .accessibility5)] {
            func render(_ food: Food) throws -> CGImage {
                let row = DiaryFoodRow(food: food)
                    .frame(width: width).padding(12).background(palette.panel)
                    .environment(\.ainsiTheme, palette).environment(\.colorScheme, .dark).dynamicTypeSize(size)
                let renderer = ImageRenderer(content: row)
                renderer.scale = 2
                return try XCTUnwrap(renderer.cgImage)
            }
            var wrapped = meals[0]
            // Two lines can still fit within the minimum 44-point tap target.
            wrapped.name += " with avocado, roasted peppers and hummus"
            let long = try render(wrapped)
            var short = meals[0]
            short.name = "Wrap"
            let compact = try render(short)
            // At default size two lines fit under the icon's 44 pt minimum.
            // Extra words must truncate rather than growing a five-line row.
            var veryLong = wrapped
            veryLong.name = String(repeating: "Большой ролл с запечённой курицей, авокадо и томатами ", count: 5)
            let russian = try render(veryLong)
            XCTAssertEqual(russian.height, long.height, accuracy: 2)
            if size == .large {
                XCTAssertEqual(long.height, compact.height, accuracy: 2)
                veryLong.restaurant = "Кафе с очень длинным названием и адресом филиала"
                veryLong.portion = "2 рулета с зеленью и дополнительным чесночным соусом"
                veryLong.servingCount = nil
                let verbose = try render(veryLong)
                // The one-line subtitle is the only extra vertical space allowed.
                XCTAssertLessThanOrEqual(verbose.height - compact.height, 2 * 22)
            }
            // A longer title may only change the height and the left column.
            // The calorie and serving text have the same horizontal positions.
            func rightColumn(_ image: CGImage) throws -> [Int] {
                let bytes = try rgba(image)
                return ((image.width - 200)..<image.width).map { x in
                    var count = 0
                    for y in 0..<image.height where bytes[(y * image.width + x) * 4 + 1] > 120 { count += 1 }
                    return count
                }
            }
            let first = try rightColumn(long), second = try rightColumn(compact)
            XCTAssertGreaterThan(first.reduce(0, +), 250)
            XCTAssertLessThan(zip(first, second).map { abs($0 - $1) }.reduce(0, +), first.reduce(0, +) / 5)
            let list = VStack(spacing: 0) {
                ForEach(meals) { meal in
                    DiaryFoodRow(food: meal).padding(.vertical, 12)
                    Divider()
                }
            }.frame(width: width).padding(16).background(palette.panel)
                .environment(\.ainsiTheme, palette).environment(\.colorScheme, .dark).dynamicTypeSize(size)
            let attachment = XCTAttachment(image: try XCTUnwrap(ImageRenderer(content: list).uiImage))
            attachment.name = "diary-column-\(Int(width))"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
#endif

extension LockScreenSnapshotTests {
    func testLockScreenLayoutsAtCompactWidths() throws {
        let samples = [
            AinsiDaySnapshot(day: "2026-12-05", kcal: 1475, target: 2010, protein: 96, fat: 48, carbs: 165),
            AinsiDaySnapshot(day: "2026-12-05", kcal: 0, target: 2010, protein: 0, fat: 0, carbs: 0),
            AinsiDaySnapshot(day: "2026-12-05", kcal: 3338, target: 2010, protein: 128, fat: 175, carbs: 322),
            AinsiDaySnapshot(day: "2026-12-05", kcal: 12345, target: 2010, protein: 125, fat: nil, carbs: 507, partial: ["kcal", "protein"]),
            AinsiDaySnapshot(day: "2026-12-05", kcal: 540, target: nil, protein: 35, fat: 20, carbs: 55)
        ]
        let grid = VStack(spacing: 16) {
            ForEach(samples.indices, id: \.self) { i in
                HStack(spacing: 15) {
                    AinsiWidgetContent(day: samples[i], layout: .calories).frame(width: 58, height: 58)
                    AinsiWidgetContent(day: samples[i], layout: .macros).frame(width: 58, height: 58)
                    AinsiWidgetContent(day: samples[i], layout: .summary).frame(width: 148, height: 58)
                }
            }
        }.padding(20).foregroundStyle(.white).background(Color(red: 0.07, green: 0.18, blue: 0.15))
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: grid)
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.uiImage)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Lock Screen layouts"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension ThemeCatalogTests {
    func testPalettesPairBothAppearancesWithEachIcon() {
        for background in ThemeBackground.allCases {
            let light = background.palette(for: .light, accent: .classic)
            let dark = background.palette(for: .dark, accent: .classic)
            XCTAssertNotEqual(background.lightName, background.darkName)
            XCTAssertNotEqual(light.bg, dark.bg)
            for scheme in [ColorScheme.light, .dark] {
                let base = scheme == .dark ? dark : light
                for icon in AppIconChoice.allCases {
                    let palette = background.palette(for: scheme, accent: icon)
                    XCTAssertEqual(palette.bg, base.bg)
                    XCTAssertEqual(palette.panel, base.panel)
                    XCTAssertEqual(palette.heroAppearance, scheme)
                    if icon != .classic {
                        XCTAssertNotEqual(palette.accent, base.accent)
                        XCTAssertNotEqual(palette.protein, base.protein)
                        XCTAssertNotEqual(palette.fat, base.fat)
                        XCTAssertNotEqual(palette.carbs, base.carbs)
                    }
                }
            }
        }
    }

    func testTextAndMacroContrastAcrossAllPalettes() {
        for background in ThemeBackground.allCases {
            for scheme in [ColorScheme.light, .dark] {
                for icon in AppIconChoice.allCases {
                    let theme = background.palette(for: scheme, accent: icon)
                    let name = "\(background.name) \(scheme) \(icon.rawValue)"
                    for ink in [theme.ink, theme.muted, theme.accent, theme.positive, theme.warning] {
                        XCTAssertGreaterThanOrEqual(contrast(ink, on: theme.panel), 4.5, name)
                    }
                    for surface in [theme.hero, theme.heroEnd] {
                        for metric in NutritionMetric.macros {
                            let fill = theme.macroFill(for: metric.color)
                            let line = theme[keyPath: metric.color]
                            XCTAssertGreaterThanOrEqual(contrast(theme.heroInk, on: surface, fill: fill), 4.5, name)
                            XCTAssertGreaterThanOrEqual(contrast(line, on: surface, fill: fill), 3, name + " " + metric.id)
                        }
                    }
                }
            }
        }
    }

    private func contrast(_ foreground: Color, on background: Color, fill: Color = .clear) -> Double {
        let environment = EnvironmentValues()
        let overlay = fill.resolve(in: environment)
        let base = background.resolve(in: environment)
        let ink = foreground.resolve(in: environment)

        func blend(_ channel: KeyPath<Color.Resolved, Float>) -> Float {
            overlay[keyPath: channel] * overlay.opacity + base[keyPath: channel] * (1 - overlay.opacity)
        }
        func luminance(_ red: Float, _ green: Float, _ blue: Float) -> Double {
            func linear(_ component: Float) -> Double {
                let value = Double(component)
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        let a = luminance(ink.red, ink.green, ink.blue)
        let b = luminance(blend(\.red), blend(\.green), blend(\.blue))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

@MainActor final class CompactFoodSummaryTests: XCTestCase {
    private func summary(_ food: Food) -> CompactFoodSummary {
        CompactFoodSummary(draft: FoodDraft(food), targets: MacroTargets(protein: 110, fat: 70, carbs: 210),
                           expanded: false, onToggle: {}, onCorrect: {})
    }

    func testSelectedPortionsAtPhoneWidths() throws {
        let wraps = Food(name: "Mortadella and cheddar wraps", kcal: 1288, protein: 57.5, fat: 78, carbs: 89, fiber: 8,
                         sourceType: "estimate", servingCount: 2, gramsPerServing: 205,
                         portionWeightEstimated: true, icon: "burrito",
                         countUnit: FoodCountUnit(singular: "wrap", plural: "wraps"))
        let sandwich = Food(name: "Chicken sandwich", kcal: 420, protein: 28, fat: 16, carbs: 41, fiber: 4,
                            sourceType: "estimate", servingCount: 1, gramsPerServing: 180,
                            portionWeightEstimated: true, icon: "sandwich",
                            countUnit: FoodCountUnit(singular: "sandwich", plural: "sandwiches"))
        let avocado = Food(name: "Chicken and avocado sandwich", kcal: 495, protein: 32, fat: 19, carbs: 49, fiber: 6,
                           sourceType: "estimate", servingCount: 1, gramsPerServing: 220,
                           portionWeightEstimated: true, icon: "sandwich", countUnit: sandwich.countUnit)
        var half = sandwich
        half.multiplier = 0.5
        let cookies = Food(name: "Chocolate chip cookies", kcal: 360, protein: 5, fat: 16, carbs: 49, fiber: 3,
                           sourceType: "estimate", servingCount: 5, gramsPerServing: 15,
                           portionWeightEstimated: true, icon: "cookie",
                           countUnit: FoodCountUnit(singular: "cookie", plural: "cookies"))
        var long = sandwich
        long.name = "Wholegrain chicken and avocado sandwich with grilled peppers and red onion"
        let incomplete = Food(name: "Iced tea", kcal: 0, protein: 0, millilitresPerServing: 300)

        XCTAssertTrue(summary(wraps).accessibilitySummary.contains("2 wraps · ≈410 g, 1,288 kcal"))
        XCTAssertTrue(summary(sandwich).accessibilitySummary.contains("1 sandwich · ≈180 g, 420 kcal"))
        XCTAssertTrue(summary(avocado).accessibilitySummary.contains("1 sandwich · ≈220 g, 495 kcal"))
        XCTAssertTrue(summary(half).accessibilitySummary.contains("½ sandwich · ≈90 g, 210 kcal"))
        XCTAssertTrue(summary(half).accessibilitySummary.contains("Protein 14 g, Fat 8 g, Carbs 20.5 g, Fibre 2 g"))
        XCTAssertTrue(summary(cookies).accessibilitySummary.contains("5 cookies · ≈75 g, 360 kcal"))
        XCTAssertTrue(summary(incomplete).accessibilitySummary.contains("0 kcal, Protein 0 g, Fat —, Carbs —, Fibre —"))

        for scheme in [ColorScheme.light, .dark] {
            let palette = ThemeBackground.neutral.palette(for: scheme, accent: .classic)
            func render<V: View>(_ content: V, width: CGFloat) throws -> UIImage {
                let view = content.environment(\.ainsiTheme, palette).environment(\.colorScheme, scheme)
                    .dynamicTypeSize(.large).environment(\.locale, journalLocale)
                let renderer = ImageRenderer(content: view)
                renderer.proposedSize = ProposedViewSize(width: width, height: nil)
                renderer.scale = 3
                return try XCTUnwrap(renderer.uiImage)
            }

            // Card widths exclude the 16 pt margins and, on Duo, the side rail.
            for width in [CGFloat(338), 343, 344, 370, 408] {
                for food in [wraps, sandwich, half, avocado, cookies, long, incomplete] {
                    let size = try render(summary(food), width: width).size
                    let context = "\(food.name), \(scheme), \(width)"
                    XCTAssertEqual(size.width, width, accuracy: 1, context)
                    if food == avocado {
                        // On narrower cards the weight moves below the count to preserve the full title.
                        XCTAssertEqual(size.height, width <= 344 ? 162 : 148, accuracy: 2, context)
                    } else if food == wraps || food == sandwich || food == half {
                        XCTAssertEqual(size.height, 148, accuracy: 2, context)
                    } else {
                        XCTAssertLessThanOrEqual(size.height, 174, context)
                    }
                }
            }

            let preview = VStack(spacing: 14) {
                summary(wraps).background(palette.panel, in: Theme.panelShape)
                summary(sandwich).background(palette.panel, in: Theme.panelShape)
                summary(avocado).background(palette.panel, in: Theme.panelShape)
                summary(half).background(palette.panel, in: Theme.panelShape)
                summary(cookies).background(palette.panel, in: Theme.panelShape)
            }.padding(16).background(palette.bg)
            for width in [338, 344, 370, 408] {
                let attachment = XCTAttachment(image: try render(preview, width: CGFloat(width + 32)))
                attachment.name = "compact-food-\(scheme == .dark ? "dark" : "light")-\(width)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }
}
