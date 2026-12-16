import XCTest
@testable import Ainsi

final class DiaryStripTests: XCTestCase {
    @MainActor func testCalendarAndLogShareFractionalDaysAcrossMonthBoundaryAndReversal() {
        let today = Day.date("2024-04-01")
        let days = DiaryStripDays(around: today, through: today)
        let motion = DiaryDayMotion()
        let width: CGFloat = 56
        let inset: CGFloat = 112
        let todayX = CGFloat(days.lastIndex) * width - inset
        func drag(_ dx: CGFloat, time: TimeInterval) {
            motion.track(days.position(x: todayX - dx, width: width, inset: inset), in: days, time: time)
        }
        drag(28, time: 0)
        XCTAssertEqual(motion.pages.map(Day.key), ["2024-03-31", "2024-04-01"])
        XCTAssertEqual(motion.fraction, 0.5, accuracy: 0.001)
        drag(70, time: 0.4)
        XCTAssertEqual(motion.pages.map(Day.key), ["2024-03-30", "2024-03-31"])
        XCTAssertEqual(motion.fraction, 0.75, accuracy: 0.001)
        drag(14, time: 1)
        XCTAssertEqual(motion.pages.map(Day.key), ["2024-03-31", "2024-04-01"])
        XCTAssertEqual(motion.fraction, 0.75, accuracy: 0.001)
        XCTAssertFalse(motion.fast)
        drag(-50, time: 1.5)
        XCTAssertEqual(motion.pages, [today])
        XCTAssertEqual(motion.fraction, 0)
    }

    @MainActor func testFastCalendarGlideIsBoundedAndClearsWhenSettled() {
        let today = Day.date("2026-12-12")
        let days = DiaryStripDays(around: today, through: today)
        let motion = DiaryDayMotion()
        let start = CGFloat(days.lastIndex)
        motion.track(start, in: days, time: 0)
        motion.track(start - 20.25, in: days, time: 0.25)
        XCTAssertTrue(motion.fast)
        XCTAssertTrue(motion.showsEntries(for: today, selected: today))
        XCTAssertTrue(motion.showsEntries(for: Day.date("2026-12-11"), selected: today))
        XCTAssertFalse(motion.showsEntries(for: Day.date("2026-12-10"), selected: today))
        XCTAssertFalse(motion.showsEntries(for: Day.date("2026-11-22"), selected: today))
        XCTAssertEqual(motion.pages.map(Day.key), ["2026-11-21", "2026-11-22"])
        XCTAssertEqual(motion.fraction, 0.75, accuracy: 0.001)
        motion.track(start - 21, in: days, time: 0.55)
        XCTAssertFalse(motion.fast)
        motion.reset()
        XCTAssertTrue(motion.pages.isEmpty)
        XCTAssertTrue(motion.showsEntries(for: Day.date("2026-11-21"), selected: Day.date("2026-11-21")))
        XCTAssertEqual(motion.fraction, 0)
        motion.track(start - 21.5, in: days, time: 1)
        XCTAssertEqual(motion.pages.count, 2)
        XCTAssertEqual(motion.fraction, 0.5, accuracy: 0.001)
    }

    func testLogSwipeStepsByOneCalendarDayAndStopsAtToday() {
        let today = Day.date("2024-04-01")
        let yesterday = Day.date("2024-03-31")
        XCTAssertEqual(DiaryDaySwipe.neighbor(from: today, through: today, dx: 900), yesterday)
        XCTAssertEqual(DiaryDaySwipe.neighbor(from: yesterday, through: today, dx: -80), today)
        XCTAssertNil(DiaryDaySwipe.neighbor(from: today, through: today, dx: -900))
        XCTAssertNil(DiaryDaySwipe.neighbor(from: yesterday, through: today, dx: 0))
        XCTAssertEqual(DiaryDaySwipe.neighbor(from: Day.date("2024-03-01"), through: today, dx: 80),
                       Day.date("2024-02-29"))
    }

    func testLogSwipeAcceptsFlickOrLongDragButIgnoresJitterAndReversal() {
        XCTAssertTrue(DiaryDaySwipe.commits(dx: 135, projected: 135, width: 400))
        XCTAssertTrue(DiaryDaySwipe.commits(dx: -45, projected: -235, width: 400))
        XCTAssertFalse(DiaryDaySwipe.commits(dx: 18, projected: 300, width: 400))
        XCTAssertFalse(DiaryDaySwipe.commits(dx: -78, projected: -80, width: 400))
        XCTAssertFalse(DiaryDaySwipe.commits(dx: 130, projected: -60, width: 400))
    }

    func testFeedbackTracksOnlyDayCrossingsDuringDragAndGlide() {
        let today = Day.date("2026-12-03")
        let days = DiaryStripDays(around: today, through: today)
        func index(_ offset: CGFloat) -> Int {
            days.nearestIndex(x: CGFloat(days.lastIndex) * 48 - 144 + offset, width: 48, inset: 144)
        }
        var feedback = DiaryStripFeedback()
        XCTAssertFalse(feedback.crossedDay(at: index(0)))
        feedback.begin(at: index(0))
        XCTAssertFalse(feedback.crossedDay(at: index(-23)))
        XCTAssertTrue(feedback.crossedDay(at: index(-25)))
        XCTAssertFalse(feedback.crossedDay(at: index(-48)))
        XCTAssertTrue(feedback.crossedDay(at: index(-73)))
        // A second drag interrupts the glide, then reverses toward today.
        feedback.begin(at: index(-73))
        XCTAssertFalse(feedback.crossedDay(at: index(-80)))
        XCTAssertTrue(feedback.crossedDay(at: index(-48)))
        XCTAssertTrue(feedback.crossedDay(at: index(0)))
        XCTAssertFalse(feedback.crossedDay(at: index(60)))
        feedback.end()
        XCTAssertFalse(feedback.crossedDay(at: index(-336)))
    }

    func testReleaseSnapsToNearestDayAndCannotPassToday() {
        let days = DiaryStripDays(around: Day.date("2026-12-03"), through: Day.date("2026-12-03"))
        let width: CGFloat = 48
        let inset: CGFloat = 144
        let end = CGFloat(days.lastIndex) * width - inset
        func snapped(_ dx: CGFloat) -> String {
            Day.key(days.day(at: days.nearestIndex(x: end + dx, width: width, inset: inset)))
        }
        XCTAssertEqual(snapped(-20), "2026-12-03")
        XCTAssertEqual(snapped(-28), "2026-12-02")
        XCTAssertEqual(snapped(-151), "2026-11-30")
        XCTAssertEqual(snapped(100), "2026-12-03")
        XCTAssertEqual(days.nearestIndex(x: -800, width: width, inset: inset), 0)
    }

    func testWindowIsBoundedAndRecentresForHistoricalJumpsAndDayChanges() {
        let today = Day.date("2026-12-03")
        let selected = Day.date("2024-02-28")
        let days = DiaryStripDays(around: selected, through: today)
        XCTAssertLessThan(days.lastIndex, 800)
        XCTAssertEqual(Day.key(days.day(at: days.index(of: selected) + 1)), "2024-02-29")
        XCTAssertEqual(Day.key(days.day(at: days.index(of: Day.date("2024-03-31")) + 1)), "2024-04-01")
        XCTAssertTrue(days.includes(Day.date("2024-03-06"), through: today))
        XCTAssertFalse(days.includes(today, through: today))
        XCTAssertFalse(days.includes(selected, through: Day.date("2026-12-04")))
        XCTAssertFalse(days.includes(days.day(at: 0), through: today))
        let current = DiaryStripDays(around: today, through: today)
        XCTAssertTrue(current.includes(today, through: today))
        XCTAssertEqual(Day.key(current.day(at: current.lastIndex + 1)), "2026-12-04")
    }
}

@MainActor final class DiaryTests: XCTestCase {
    func testLegacyMealOrderSurvivesEditingAndReloadingAlongsideWater() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let day = "2026-12-12"
        let first = Food(name: "First", kcal: 100)
        var second = Food(name: "Second", kcal: 200)
        let last = Food(name: "Last", kcal: 300)
        let glass = WaterEntry(id: UUID(), ml: 250, loggedAt: Date(timeIntervalSince1970: 200))
        var old = Diary.State()
        old.meals[day] = [first, second, last]
        old.water = [day: [glass]]
        old.cloud = CloudIndex(versions: [
            "food." + second.id.uuidString: CloudVersion(time: Date(timeIntervalSince1970: 100), nonce: "b"),
            "food." + last.id.uuidString: CloudVersion(time: Date(timeIntervalSince1970: 300), nonce: "c")
        ])
        try JSONEncoder().encode(old).write(to: url)
        let diary = Diary(url: url)
        XCTAssertEqual(diary.journalEntries(day: day),
                       [.food(last), .water(glass), .food(second), .food(first)])
        XCTAssertEqual(diary.journalEntries(day: day, sort: .oldest),
                       [.food(first), .food(second), .water(glass), .food(last)])
        second.kcal = 210
        XCTAssertTrue(diary.save([second], day: day))
        let restored = Diary(url: url)
        XCTAssertEqual(restored.journalEntries(day: day),
                       [.food(last), .water(glass), .food(second), .food(first)])
        XCTAssertNil(restored.loggingTime(for: first))
        XCTAssertEqual(restored.loggingTime(for: second), Date(timeIntervalSince1970: 100))
        XCTAssertEqual(restored.hydration(day: day).water, 250)
        XCTAssertEqual(restored.dailyCalories[day], 610)
    }

    func testFoodLogSortUsesConsumedAmountsAndKeepsUnknownsAndWaterLast() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-12"
        let half = Food(name: "Half", kcal: 600, protein: 30, fat: 12, carbs: 80, fiber: 5, multiplier: 0.5)
        let full = Food(name: "Full", kcal: 350, protein: 14, fat: 8, carbs: 38, fiber: 2.6)
        let zero = Food(name: "Zero", kcal: 0, protein: 0, fat: 0, carbs: 0, fiber: 0)
        let missing = Food(name: "Unknown")
        let bottle = Food(name: "Still water", kcal: 0, quality: ["waterMl": 500])
        XCTAssertTrue(diary.save([half, bottle, full, zero, missing], day: day))
        XCTAssertTrue(diary.saveWater(ml: 250, day: day))
        let glass = try XCTUnwrap(diary.waterEntries(day: day).first)
        XCTAssertTrue(diary.save([Food(name: "Other day", kcal: 999)], day: "2026-12-11"))
        let state = diary.cloudState
        let tail: [JournalEntry] = [.food(zero), .food(missing), .water(glass), .food(bottle)]
        for sort in [FoodLogSort.calories, .fat, .fiber] {
            XCTAssertEqual(diary.journalEntries(day: day, sort: sort), [.food(full), .food(half)] + tail, sort.title)
        }
        for sort in [FoodLogSort.protein, .carbs] {
            XCTAssertEqual(diary.journalEntries(day: day, sort: sort), [.food(half), .food(full)] + tail, sort.title)
        }
        XCTAssertEqual(diary.journalEntries(day: day),
                       [.water(glass), .food(half), .food(bottle), .food(full), .food(zero), .food(missing)])
        XCTAssertEqual(diary.cloudState, state)

        let latest = Food(name: "Same protein", protein: 15)
        XCTAssertTrue(diary.save([latest], day: day))
        XCTAssertEqual(diary.journalEntries(day: day, sort: .protein),
                       [.food(latest), .food(half), .food(full)] + tail)
    }

    func testCloudMealChangesRefreshRecentFoodsWithoutHealthWrites() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-12"
        XCTAssertTrue(diary.quickAdd(Food(name: "Soup", kcal: 400), day: day))
        var item = try XCTUnwrap(diary.foods(day).first)
        let revision = diary.mealRevision
        let healthRevision = diary.localRevision
        var synced = diary.cloudState
        item.kcal = 500
        synced.meals[day] = [item]
        try diary.commitCloud(synced)
        XCTAssertEqual(diary.mealRevision, revision + 1)
        XCTAssertEqual(RecentFoods.entries(in: diary.loggedFoods).first?.food, item)
        XCTAssertNil(diary.deletionNotice)
        synced.meals[day] = nil
        try diary.commitCloud(synced)
        XCTAssertEqual(diary.mealRevision, revision + 2)
        XCTAssertEqual(diary.localRevision, healthRevision)
        XCTAssertTrue(diary.loggedFoods.isEmpty)
        XCTAssertTrue(diary.healthPendingWrites.isEmpty)
    }

    func testDeletingQuickAddStartsANewUndoNoticeAndCloudRestoreEndsIt() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-12"
        XCTAssertTrue(diary.quickAdd(Food(name: "Soup", kcal: 400), day: day))
        let item = try XCTUnwrap(diary.foods(day).first)
        let added = try XCTUnwrap(diary.deletionNotice)
        XCTAssertEqual(diary.deletionNotice?.id, added.id)
        diary.delete(item, day: day)
        let deleted = try XCTUnwrap(diary.deletionNotice)
        XCTAssertNotEqual(added.id, deleted.id)
        XCTAssertNotEqual(added.title, deleted.title)
        XCTAssertEqual(diary.deletedEntry, item)
        var synced = diary.cloudState
        synced.meals["2026-12-11"] = [item]
        try diary.commitCloud(synced)
        XCTAssertNil(diary.deletionNotice)
        diary.undoDeletion()
        XCTAssertTrue(diary.foods(day).isEmpty)
        XCTAssertEqual(diary.foods("2026-12-11"), [item])
    }

    func testUndoQuickAddRestoresOnlyTheAffectedMealAndDayStatus() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-12"
        let food = Food(name: "Soup", kcal: 400, multiplier: 0.5)
        diary.setLogStatus(.fasting, day: day)
        XCTAssertNotNil(diary.foodSaveWarning(for: [food], day: day))
        XCTAssertTrue(diary.quickAdd(food, day: day))
        XCTAssertEqual(diary.dailyCalories[day], 200)
        XCTAssertNotEqual(diary.foods(day).first?.id, food.id)
        diary.undoDeletion()
        XCTAssertEqual(diary.logStatus(day), .fasting)
        XCTAssertTrue(diary.foods(day).isEmpty)
        XCTAssertTrue(diary.quickAdd(food, day: day))
        let notice = try XCTUnwrap(diary.deletionNotice)
        diary.save([food], day: day)
        XCTAssertEqual(diary.deletionNotice?.id, notice.id)
        diary.undoDeletion()
        XCTAssertEqual(diary.foods(day), [food])
        XCTAssertEqual(diary.logStatus(day), .recorded)
        XCTAssertTrue(diary.quickAdd(food, day: day))
        var edited = try XCTUnwrap(diary.foods(day).last)
        edited.kcal = 500
        diary.save([edited], day: day)
        XCTAssertNil(diary.deletionNotice)
        diary.undoDeletion()
        XCTAssertEqual(diary.foods(day), [food, edited])
        XCTAssertTrue(diary.quickAdd(food, day: day))
        let moved = try XCTUnwrap(diary.foods(day).last)
        XCTAssertTrue(diary.save([moved], day: "2026-12-11", movingFrom: day))
        XCTAssertNil(diary.deletionNotice)
        diary.undoDeletion()
        XCTAssertEqual(diary.foods("2026-12-11"), [moved])
    }

    func testPlainWaterFromFoodPreservesFastingAndCannotCompleteAnEmptyDay() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-09"
        diary.save([Food(name: "Lunch", kcal: 1300, protein: 40)], day: day)
        diary.setLogStatus(.fasting, day: day, overridingFood: true)
        let water = Food(name: "Still", kcal: 0, multiplier: 0.5, publishedQuality: ["waterMl": 500, "fluidsMl": 500])
        XCTAssertTrue(diary.save([water], day: day))
        XCTAssertEqual(diary.logStatus(day), .fasting)
        XCTAssertEqual(diary.dailyCalories[day], 0)
        XCTAssertEqual(diary.hydration(day: day).water, 250)
        let other = "2026-12-08"
        let second = Food(name: "Sparkling", kcal: 0, quality: ["waterMl": 250])
        diary.save([second], day: other)
        XCTAssertEqual(diary.logStatus(other), .unresolved)
        XCTAssertNil(diary.dailyCalories[other])
        XCTAssertEqual(Diary(url: url).hydration(day: other).water, 250)
        diary.save([Food(name: "Rice", kcal: 100, protein: 2)], day: other)
        XCTAssertTrue(diary.effectiveFoods(other).total(\.protein).complete)
        XCTAssertEqual(diary.dailyCalories[other], 100)
        diary.save([Food(name: "Soup", kcal: 100, millilitresPerServing: 300)], day: day)
        XCTAssertEqual(diary.dailyCalories[day], 1400)
        XCTAssertEqual(diary.hydration(day: day).fluids, 250)
    }

    func testEmptyYesterdayCannotBeConfirmedAsLogged() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        diary.save([Food(kcal: 2000)], day: "2026-12-08")
        let review = try XCTUnwrap(diary.previousDayLogReview(at: reviewMorning))
        diary.resolveDayLogReview(review, with: .complete, at: reviewMorning)
        XCTAssertNotNil(diary.previousDayLogReview(at: reviewMorning))
        XCTAssertNil(diary.dailyCalories[review.day])
    }

    func testWaterEditAndDeleteTargetOnlyTheSelectedEntry() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-09"
        XCTAssertTrue(diary.saveWater(ml: 1000, day: day))
        XCTAssertTrue(diary.saveWater(ml: 500, day: day))
        let first = try XCTUnwrap(diary.waterEntries(day: day).first)
        let second = try XCTUnwrap(diary.waterEntries(day: day).last)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotNil(first.loggedAt)
        XCTAssertEqual(diary.hydration(day: day).water, 1500)
        XCTAssertTrue(diary.saveWater(ml: 500, day: day, id: first.id))
        let restored = Diary(url: url)
        let edited = try XCTUnwrap(restored.waterEntries(day: day).first)
        XCTAssertEqual(edited.ml, 500)
        XCTAssertEqual(edited.loggedAt, first.loggedAt)
        XCTAssertEqual(edited.id, first.id)
        XCTAssertEqual(restored.hydration(day: day).water, 1000)
        XCTAssertTrue(restored.deleteWater(id: first.id, day: day))
        XCTAssertEqual(restored.waterEntries(day: day), [second])
        XCTAssertEqual(Diary(url: url).hydration(day: day).water, 500)
    }

    func testLegacyWaterEntryHasNoInventedTime() throws {
        let legacy = #"{"id":"3182877C-C58B-42D8-91AF-C11612E9B9C1","ml":250}"#
        let entry = try JSONDecoder().decode(WaterEntry.self, from: Data(legacy.utf8))
        XCTAssertNil(entry.loggedAt)
        XCTAssertEqual(entry.ml, 250)
    }

    func testWaterSurvivesRelaunchAndEditingWithoutChangingMealStatus() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-09"
        diary.setLogStatus(.fasting, day: day)
        XCTAssertFalse(diary.saveWater(ml: 0, day: day))
        XCTAssertTrue(diary.saveWater(ml: 250, day: day))
        let id = try XCTUnwrap(diary.waterEntries(day: day).first?.id)
        let restored = Diary(url: url)
        XCTAssertEqual(restored.hydration(day: day).water, 250)
        XCTAssertTrue(restored.saveWater(ml: 330, day: day, id: id))
        XCTAssertEqual(restored.hydration(day: day).fluids, 330)
        XCTAssertEqual(restored.logStatus(day), .fasting)
        XCTAssertTrue(restored.loggedFoods.isEmpty)
        XCTAssertTrue(restored.deleteWater(id: id, day: day))
        XCTAssertFalse(restored.saveWater(ml: 125, day: day, id: id))
        XCTAssertEqual(Diary(url: url).hydration(day: day).water, 0)
    }

    func testHydrationIncludesWaterOnceAndScalesOriginalDrinkTotals() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-09"
        diary.saveWater(ml: 250, day: day)
        let tea = Food(name: "Tea", multiplier: 0.5, servingCount: 2, quality: ["fluidsMl": 600])
        let water = Food(name: "Water", quality: ["waterMl": 500, "fluidsMl": 500],
                         publishedQuality: ["waterMl": 400, "fluidsMl": 400])
        let oil = Food(name: "Oil", millilitresPerServing: 20)
        diary.save([tea, water, oil], day: day)
        XCTAssertEqual(diary.hydration(day: day).water, 650)
        XCTAssertEqual(diary.hydration(day: day).fluids, 950)
        diary.delete(tea, day: day)
        XCTAssertEqual(diary.hydration(day: day).fluids, 650)
        diary.undoDeletion()
        XCTAssertEqual(diary.hydration(day: day).fluids, 950)
        XCTAssertEqual(diary.hydration(day: "2026-12-08").fluids, 0)
    }

    private var reviewMorning: Date {
        Day.calendar.date(bySettingHour: 4, minute: 0, second: 0, of: Day.date("2026-12-10"))!
    }

    func testPreviousDayReviewUsesLocalCutoffAndSevenPriorCalendarDays() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        diary.save([Food(kcal: 12000)], day: "2026-12-02")
        diary.save([Food(kcal: 800, multiplier: 0.5)], day: "2026-12-09")
        diary.save([Food(kcal: 2000)], day: "2026-12-08")
        diary.setLogStatus(.fasting, day: "2026-12-07")
        diary.save([Food(kcal: 10000)], day: "2026-12-06")
        diary.setLogStatus(.incomplete, day: "2026-12-06")
        diary.save([Food(kcal: 9000), Food()], day: "2026-12-05")
        diary.save([Food(kcal: 1000)], day: "2026-12-03")
        diary.save([Food(kcal: 12000)], day: "2026-12-10")
        diary.save([Food(kcal: 12000)], day: "2026-12-01")
        XCTAssertNil(diary.previousDayLogReview(at: reviewMorning.addingTimeInterval(-1)))
        guard let review = diary.previousDayLogReview(at: reviewMorning) else {
            return XCTFail("Expected the review at 04:00")
        }
        XCTAssertEqual(review.day, "2026-12-09")
        XCTAssertEqual(review.calories, 400)
        XCTAssertEqual(review.averageCalories, 3750)
    }

    func testPreviousDayReviewRequiresPositiveBaselineAndStrictlyBelowHalf() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        diary.save([Food(kcal: 1000)], day: "2026-12-09")
        XCTAssertNil(diary.previousDayLogReview(at: reviewMorning))
        diary.setLogStatus(.fasting, day: "2026-12-08")
        XCTAssertNil(diary.previousDayLogReview(at: reviewMorning))
        diary.save([Food(kcal: 1000)], day: "2026-12-07")
        diary.save([Food(kcal: 3000)], day: "2026-12-06")
        diary.save([Food(kcal: 2000)], day: "2026-12-05")
        XCTAssertNil(diary.previousDayLogReview(at: reviewMorning))
        diary.save([Food(kcal: 2000)], day: "2026-12-08")
        XCTAssertNil(diary.previousDayLogReview(at: reviewMorning), "Exactly half does not qualify")
        diary.save([Food(kcal: 10)], day: "2026-12-08")
        XCTAssertNotNil(diary.previousDayLogReview(at: reviewMorning))
        diary.save([Food()], day: "2026-12-09")
        XCTAssertNil(diary.previousDayLogReview(at: reviewMorning), "An unknown calorie total is not a recorded zero")
    }

    func testPreviousDayConfirmationSurvivesRelaunchWithoutChangingCalories() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let yesterday = "2026-12-09"
        diary.save([Food(kcal: 400)], day: yesterday)
        diary.save([Food(kcal: 2000)], day: "2026-12-08")
        let review = try XCTUnwrap(diary.previousDayLogReview(at: reviewMorning))
        diary.resolveDayLogReview(review, with: .complete, at: reviewMorning)
        let restored = Diary(url: url)
        XCTAssertNil(restored.previousDayLogReview(at: reviewMorning))
        XCTAssertEqual(restored.logStatus(yesterday), .recorded)
        XCTAssertEqual(restored.dailyCalories[yesterday], 400)

        let nextMorning = try XCTUnwrap(Day.calendar.date(byAdding: .day, value: 1, to: reviewMorning))
        XCTAssertEqual(restored.previousDayLogReview(at: nextMorning)?.day, "2026-12-10")
    }

    func testPreviousDayReviewUsesExistingStatusAndRetainsFoodOnFasting() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let yesterday = "2026-12-09"
        let food = Food(name: "Lunch", kcal: 400)
        diary.save([food], day: yesterday)
        diary.save([Food(kcal: 2000)], day: "2026-12-08")
        let review = try XCTUnwrap(diary.previousDayLogReview(at: reviewMorning))
        diary.setLogStatus(.incomplete, day: yesterday)
        XCTAssertNil(diary.previousDayLogReview(at: reviewMorning))
        diary.resolveDayLogReview(review, with: .fasting, at: reviewMorning)
        XCTAssertEqual(diary.logStatus(yesterday), .incomplete, "A stale review cannot override a saved status")
        diary.setLogStatus(nil, day: yesterday)
        diary.resolveDayLogReview(review, with: .fasting, at: reviewMorning)
        XCTAssertEqual(diary.logStatus(yesterday), .fasting)
        XCTAssertEqual(diary.dailyCalories[yesterday], 0)
        XCTAssertEqual(diary.foods(yesterday), [food])
    }

    func testPreviousDayReviewCanMarkEmptyDayIncomplete() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let yesterday = "2026-12-09"
        diary.save([Food(kcal: 2000)], day: "2026-12-08")
        let review = try XCTUnwrap(diary.previousDayLogReview(at: reviewMorning))
        XCTAssertFalse(review.hasFood)
        XCTAssertEqual(review.calories, 0)
        diary.resolveDayLogReview(review, with: .incomplete, at: reviewMorning)
        XCTAssertEqual(diary.logStatus(yesterday), .notLogged)
        XCTAssertNil(diary.dailyCalories[yesterday])
        XCTAssertNil(diary.previousDayLogReview(at: reviewMorning))
    }

    func testPreviousDayReviewCanResolveAfterFoodIsSynced() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-09"
        diary.save([Food(kcal: 2000)], day: "2026-12-08")
        let review = try XCTUnwrap(diary.previousDayLogReview(at: reviewMorning))
        var synced = diary.cloudState
        synced.meals[day] = [Food(kcal: 400)]
        try diary.commitCloud(synced)
        diary.resolveDayLogReview(review, with: .incomplete, at: reviewMorning)
        XCTAssertEqual(diary.logStatus(day), .incomplete)
        XCTAssertEqual(diary.foods(day), synced.meals[day])
    }

    func testSourceLinksStayWithTheirFoodAcrossPortionChangesSavingAndReuse() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = Diary(url: file)
        let day = "2026-12-04"
        let page = "https://files.parent.example/menu.pdf?branch=4#page=7"
        let second = "https://files.parent.example/nutrition/tea"
        var drafts = FoodDraft.recognized([
            Food(name: "Toast", kcal: 250, sourceURL: page, sourceType: "menu"),
            Food(name: "Tea", kcal: 30, sourceURL: second, sourceType: "official"),
            Food(name: "Pear", kcal: 80, sourceType: "estimate")
        ])
        drafts[0].quantity = "0.5"
        let items = try drafts.map { try XCTUnwrap($0.food) }
        store.save(items, day: day)
        let restored = Diary(url: file).foods(day)
        for item in items {
            let saved = try XCTUnwrap(restored.first { $0.id == item.id })
            XCTAssertEqual(RecentFoods.repeatFood(saved).sourceLink?.absoluteString, item.sourceURL)
        }
    }

    func testInvalidSavedWebReferencesAreNotTappable() {
        for raw in ["http://example.com", "javascript:alert(1)", "https:///menu", "https://user@example.com"] {
            XCTAssertNil(Food(sourceURL: raw).sourceLink)
        }
    }

    func testMoveUpdatesTheSameHealthIdentityAndClearsDestinationFast() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = Diary(url: url)
        store.setHealthSettings(HealthSettings(enabled: true))
        var item = Food(name: "Lunch", kcal: 600)
        store.save([item], day: "2026-12-01")
        let first = try XCTUnwrap(store.healthPendingWrites.first)
        store.setLogStatus(.fasting, day: "2026-12-02")
        item.multiplier = 0.5
        store.save([item], day: "2026-12-02", movingFrom: "2026-12-01")
        let restored = Diary(url: url)
        XCTAssertEqual(restored.logStatus("2026-12-01"), .unresolved)
        XCTAssertEqual(restored.logStatus("2026-12-02"), .recorded)
        XCTAssertEqual(restored.foods("2026-12-02"), [item])
        let pending = try XCTUnwrap(restored.healthPendingWrites.first)
        XCTAssertEqual(pending.id, first.id)
        XCTAssertGreaterThan(pending.version, first.version)
        XCTAssertEqual(pending.date, Day.date("2026-12-02"))
        XCTAssertEqual(pending.value, 300)
    }
    func testMacroTargetsPersistThroughRelaunchUnrelatedGoalEditsAndClearing() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-02"
        let food = Food(name: "Lunch", kcal: 600, protein: 30)
        diary.save([food], day: day)
        diary.setWeight(81, day: day)
        diary.setSettings(CoachSettings(macroTargets: MacroTargets(protein: 160.5, fat: 70, carbs: 0)))

        let restored = Diary(url: url)
        XCTAssertEqual(restored.settings.macroTargets?.protein, 160.5)
        XCTAssertEqual(restored.settings.macroTargets?.fat, 70)
        XCTAssertEqual(restored.settings.macroTargets?.carbs, 0)
        XCTAssertNil(restored.settings.macroTargets?.fiber)

        var settings = restored.settings
        settings.goal = .lose
        settings.baseline = 2200
        settings.goalWeight = 75
        restored.setSettings(settings)
        let edited = Diary(url: url)
        XCTAssertEqual(edited.settings.macroTargets, MacroTargets(protein: 160.5, fat: 70, carbs: 0))
        XCTAssertEqual(edited.settings.goal, .lose)
        XCTAssertEqual(edited.settings.baseline, 2200)

        settings.macroTargets = nil
        edited.setSettings(settings)
        let cleared = Diary(url: url)
        XCTAssertNil(cleared.settings.macroTargets)
        XCTAssertEqual(cleared.foods(day), [food])
        XCTAssertEqual(cleared.weights[day], 81)
    }

    func testIncompleteDaySurvivesRelaunchAndFoodEdits() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let a = Diary(url: url)
        var item = Food()
        item.name = "Rice"
        item.kcal = 240
        item.protein = 6
        item.multiplier = 0.5
        let key = "2026-05-12"
        a.save([item], day: key)
        XCTAssertEqual(a.logStatus(key), .recorded)
        XCTAssertEqual(a.dailyCalories[key], 120)
        a.toggleIncomplete(key)
        a.setWeight(72.4, day: key)
        let b = Diary(url: url)
        XCTAssertEqual(b.weights[key], 72.4)
        XCTAssertEqual(b.logStatus(key), .incomplete)
        XCTAssertNil(b.dailyCalories[key])
        XCTAssertEqual(b.foods(key).total(\.protein).value, 3)
        XCTAssertFalse(b.foods(key).total(\.fiber).complete)
        item.kcal = 360
        b.save([item], day: key)
        XCTAssertEqual(b.foods(key).count, 1)
        XCTAssertEqual(Diary(url: url).logStatus(key), .incomplete)
        XCTAssertNil(b.dailyCalories[key])
        b.toggleIncomplete(key)
        XCTAssertEqual(b.logStatus(key), .recorded)
        XCTAssertEqual(b.dailyCalories[key], 180)
        b.delete(item, day: key)
        let restored = Diary(url: url)
        XCTAssertTrue(restored.foods(key).isEmpty)
        XCTAssertEqual(restored.logStatus(key), .unresolved)
        XCTAssertNil(restored.dailyCalories[key])
    }

    func testEmptyDecisionsSurviveRelaunchAndCanBeReplacedOrCleared() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let day = "2026-05-12"
        let diary = Diary(url: url)
        diary.toggleIncomplete(day)
        XCTAssertEqual(diary.logStatus(day), .unresolved)
        diary.setLogStatus(.notLogged, day: day)
        XCTAssertNil(diary.dailyCalories[day])

        let restored = Diary(url: url)
        XCTAssertEqual(restored.logStatus(day), .notLogged)
        restored.setLogStatus(.fasting, day: day)

        let fasting = Diary(url: url)
        XCTAssertEqual(fasting.logStatus(day), .fasting)
        XCTAssertTrue(fasting.effectiveFoods(day).isEmpty)
        XCTAssertEqual(fasting.dailyCalories[day], 0)
        fasting.setLogStatus(nil, day: day)
        XCTAssertEqual(Diary(url: url).logStatus(day), .unresolved)
        XCTAssertNil(fasting.dailyCalories[day])
    }

    func testConfirmedFastWithMealsIsReversibleAndAddingFoodRestoresTheTotal() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let day = "2026-12-02"
        let diary = Diary(url: url)
        diary.setHealthSettings(HealthSettings(enabled: true))
        let item = Food(name: "Lunch", kcal: 600)
        diary.save([item], day: day)
        let writes = diary.healthPendingWrites
        let revision = diary.localRevision
        diary.setLogStatus(.fasting, day: day, overridingFood: true)
        XCTAssertEqual(diary.localRevision, revision)
        let restored = Diary(url: url)
        XCTAssertEqual(restored.logStatus(day), .fasting)
        XCTAssertEqual(restored.effectiveFoods(day), [item])
        XCTAssertEqual(restored.dailyCalories[day], 0)
        restored.setLogStatus(.incomplete, day: day)
        XCTAssertEqual(restored.logStatus(day), .incomplete)
        XCTAssertNil(restored.dailyCalories[day])
        restored.setLogStatus(nil, day: day)
        XCTAssertEqual(restored.dailyCalories[day], 600)
        XCTAssertEqual(restored.healthPendingWrites, writes)

        restored.setLogStatus(.fasting, day: day, overridingFood: true)
        var renamed = item
        renamed.name = "Late lunch"
        restored.save([renamed], day: day)
        XCTAssertEqual(restored.logStatus(day), .fasting)
        XCTAssertEqual(restored.dailyCalories[day], 0)
        XCTAssertEqual(Diary(url: url).effectiveFoods(day), [renamed])
        restored.save([Food(name: "Snack", kcal: 100)], day: day)
        XCTAssertEqual(restored.logStatus(day), .recorded)
        XCTAssertEqual(restored.dailyCalories[day], 700)
    }

    func testSavingFoodClearsEmptyDayDecisions() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let day = "2026-05-12"
        let diary = Diary(url: url)
        let food = Food(name: "Soup", kcal: 200)
        for status in [DayLogStatus.fasting, .notLogged] {
            diary.setLogStatus(status, day: day)
            diary.save([food], day: day)
            diary.setLogStatus(status, day: day)
            XCTAssertEqual(diary.logStatus(day), .recorded)
            XCTAssertEqual(diary.dailyCalories[day], 200)
            diary.delete(food, day: day)
            XCTAssertEqual(diary.logStatus(day), .unresolved)
            XCTAssertNil(diary.dailyCalories[day])
        }
    }

    func testRecordedCaloriesDistinguishKnownZeroFromPartialDay() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-05-12"
        diary.save([Food(name: "Water", kcal: 0)], day: day)
        XCTAssertEqual(diary.logStatus(day), .recorded)
        XCTAssertEqual(diary.dailyCalories[day], 0)

        diary.save([Food(name: "Milk", kcal: 100), Food(name: "Sandwich", protein: 15)], day: day)
        XCTAssertEqual(diary.logStatus(day), .recorded)
        XCTAssertEqual(diary.effectiveFoods(day).total(\.kcal).value, 100)
        XCTAssertNil(diary.dailyCalories[day])
    }

    func testLegacyMenuFoodDecodesWithoutEstimatedFields() throws {
        let data = Data(#"{"id":"2FC16FB8-6B92-4FD1-8A18-F7722C4E8100","name":"Burger","portion":"1 serving","kcal":600,"protein":25,"sourceType":"menu","note":"","multiplier":1,"restaurant":"Example"}"#.utf8)
        let item = try JSONDecoder().decode(Food.self, from: data)
        XCTAssertEqual(item.kcal, 600)
        XCTAssertEqual(item.protein, 25)
        XCTAssertNil(try encodedFields(item))
        XCTAssertTrue(item.isEstimated("kcal"))
        XCTAssertFalse(item.isEstimated("fiber"))
        XCTAssertFalse(item.hasMixedMenuNutrition)
    }

    func testEstimatedFieldsSurviveScalingAndRelaunch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let key = "2026-05-12"
        var draft = FoodDraft(try mixedMenuFood())
        draft.percent = "50"
        let scaled = try XCTUnwrap(draft.food)
        Diary(url: url).save([scaled], day: key)
        let foods = Diary(url: url).foods(key)
        let saved = try XCTUnwrap(foods.first)
        XCTAssertEqual(saved.sourceType, "menu")
        XCTAssertEqual(try encodedFields(saved), ["protein", "fiber"])
        XCTAssertTrue(saved.hasMixedMenuNutrition)
        XCTAssertTrue(saved.isEstimated("protein"))
        XCTAssertFalse(saved.isEstimated("kcal"))
        XCTAssertEqual(foods.total(\.kcal).value, 300)
        XCTAssertEqual(foods.total(\.protein).value, 12.5)
        XCTAssertEqual(saved.fiber, 3.123456789)
    }

    func testManualNutritionEditClearsOnlyTheEditedEstimate() throws {
        let original = try mixedMenuFood()
        XCTAssertEqual(try encodedFields(original), ["protein", "fiber"])
        var draft = FoodDraft(original)
        draft.protein = "30"
        let edited = try XCTUnwrap(draft.food)
        XCTAssertEqual(edited.sourceType, "manual")
        XCTAssertEqual(edited.protein, 30)
        XCTAssertEqual(try encodedFields(edited), ["fiber"])
        XCTAssertFalse(edited.isEstimated("protein"))
        XCTAssertTrue(edited.isEstimated("fiber"))
    }

    func testRenamingPreservesEstimatesThroughRelaunchAndLaterEdits() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let key = "2026-05-12"
        var draft = FoodDraft(try mixedMenuFood())
        draft.name = "Smoky burger"
        draft.portion = "Whole burger"
        Diary(url: url).save([try XCTUnwrap(draft.food)], day: key)

        let saved = try XCTUnwrap(Diary(url: url).foods(key).first)
        XCTAssertEqual(saved.name, "Smoky burger")
        XCTAssertEqual(saved.portion, "Whole burger")
        XCTAssertEqual(saved.sourceType, "manual")
        XCTAssertTrue(saved.isEstimated("protein"))
        XCTAssertTrue(saved.isEstimated("fiber"))

        var reopened = FoodDraft(saved)
        reopened.fiber = "4"
        let edited = try XCTUnwrap(reopened.food)
        XCTAssertTrue(edited.isEstimated("protein"))
        XCTAssertFalse(edited.isEstimated("fiber"))
    }

    func testEstimatedFieldsOnlyApplyToPresentValuesWithAnalysisAttribution() throws {
        var item = try mixedMenuFood()
        item.sourceType = "verified"
        item.estimatedFields = ["fiber", "carbs"]
        XCTAssertTrue(item.isEstimated("fiber"))
        XCTAssertFalse(item.isEstimated("kcal"))
        XCTAssertFalse(item.isEstimated("carbs"))
        item.sourceType = "manual"
        XCTAssertTrue(item.isEstimated("fiber"))
        item.estimatedFields = nil
        XCTAssertFalse(item.hasEstimatedNutrition)
        item.sourceType = "unknown"
        item.estimatedFields = ["fiber"]
        XCTAssertFalse(item.hasEstimatedNutrition)
    }

    private func mixedMenuFood() throws -> Food {
        let data = Data(#"{"id":"2FC16FB8-6B92-4FD1-8A18-F7722C4E8100","name":"Burger","portion":"1 serving","kcal":600,"protein":25,"fiber":3.123456789,"sourceType":"menu","estimatedFields":["protein","fiber"],"note":"","multiplier":1,"restaurant":"Example"}"#.utf8)
        return try JSONDecoder().decode(Food.self, from: data)
    }

    private func encodedFields(_ item: Food) throws -> [String]? {
        let data = try JSONEncoder().encode(item)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return object["estimatedFields"] as? [String]
    }
}

@MainActor final class TargetSaveTests: XCTestCase {
    func testGoalEditKeepsConfirmedProteinUntilAReviewUpdatesIt() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let first = "2026-12-03", later = "2026-12-11"
        diary.setWeight(80, day: first)
        let original = DailyTargets(macros: MacroTargets(protein: 128), proteinBasis: ProteinBasis(rate: 1.6, usedKg: 80))
        XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: original, today: first))
        diary.setWeight(78, day: later)
        var edited = original
        edited.macros?.fiber = 30
        XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: edited, today: later, recordReview: false))
        XCTAssertEqual(Diary(url: url).targets(on: later), edited)
        XCTAssertEqual(diary.weeklyPlan?.reviews.count, 1)

        let stale = DailyTargets(macros: MacroTargets(protein: 144), proteinBasis: ProteinBasis(rate: 1.8, usedKg: 80))
        XCTAssertFalse(diary.finishWeeklyReview(.apply, targets: stale, today: later, recordReview: false))
        XCTAssertFalse(diary.finishWeeklyReview(.apply, targets: edited, today: later))
        XCTAssertTrue(diary.finishWeeklyReview(.apply, today: later))
        XCTAssertEqual(diary.targets(on: later)?.macros?.protein, 124.8)
        XCTAssertEqual(diary.targets(on: later)?.macros?.fiber, 30)
        XCTAssertEqual(diary.targets(on: first), original)
    }

    func testGoalEditIsAtomicAndDoesNotCountAsReview() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let today = "2026-12-03"
        var settings = CoachSettings(goal: .lose, baseline: 2500, goalWeight: 72, reviewWeekday: 3)
        let target = DailyTargets(calories: 2150, macros: MacroTargets(protein: 134, fat: 70, carbs: 246))
        XCTAssertTrue(diary.finishWeeklyReview(.apply, targets: target, today: today, configuration: settings, recordReview: false))
        let loaded = Diary(url: url)
        XCTAssertEqual(loaded.settings.goalWeight, 72)
        XCTAssertEqual(loaded.settings.macroTargets, target.macros)
        XCTAssertEqual(loaded.targets(on: today), target)
        XCTAssertTrue(loaded.weeklyPlan?.reviews.isEmpty == true)
        XCTAssertNil(loaded.targets(on: "2026-12-02"))
        settings.baseline = 900
        XCTAssertFalse(loaded.finishWeeklyReview(.apply, targets: target, today: today, configuration: settings))
        XCTAssertEqual(loaded.settings.baseline, 2500)
        settings.baseline = 2200
        XCTAssertTrue(loaded.finishWeeklyReview(.keep, today: today, configuration: settings))
        XCTAssertEqual(loaded.settings.baseline, 2500)
        XCTAssertEqual(loaded.weeklyPlan?.reviews.count, 1)
    }
}

final class PlanningWeightTests: XCTestCase {
    func testOverrideExpiresWithDayOrUpdatedAverage() throws {
        let value = PlanningWeight(day: "2026-12-03", kg: 77, reference: 80)
        XCTAssertEqual(value.value(on: "2026-12-03", reference: 80), 77)
        XCTAssertNil(value.value(on: "2026-12-04", reference: 80))
        XCTAssertNil(value.value(on: "2026-12-03", reference: 79.9))
        let legacy = try JSONDecoder().decode(CoachSettings.self, from: Data(#"{"goal":"lose","rate":0.2}"#.utf8))
        XCTAssertNil(legacy.planningWeight)
    }
}

final class WidgetDayTests: XCTestCase {
    func testLegacyLockScreenSnapshotDecodesWithoutHomeFields() throws {
        let json = #"{"day":"2026-12-04","kcal":800,"target":2000,"protein":40,"fat":10,"carbs":80,"partial":["protein"]}"#
        let snapshot = try JSONDecoder().decode(AinsiDaySnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.balance, 1200)
        XCTAssertEqual(snapshot.proteinText, "≥40")
        XCTAssertNil(snapshot.fiber)
        XCTAssertNil(snapshot.fluids)
        XCTAssertNil(snapshot.weight)
        XCTAssertNil(snapshot.themeIcon)
    }

    @MainActor func testHomeSnapshotUsesDiaryTotalsAndGoalsAndResetsAtMidnight() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: url)
            defaults.removePersistentDomain(forName: suite)
        }
        let diary = Diary(url: url)
        let day = "2026-12-09", date = Day.date(day)
        let macros = MacroTargets(protein: 140, fat: 72, carbs: 248, fiber: 30)
        XCTAssertTrue(diary.setSettings(CoachSettings(baseline: 2200, macroTargets: macros), today: day))
        XCTAssertEqual(diary.widgetSnapshot(for: date, defaults: defaults).fluidGoal, Double(FluidProgress.defaultGoal))
        defaults.set(0, forKey: "fluidGoalMl")
        XCTAssertEqual(diary.widgetSnapshot(for: date, defaults: defaults).fluidGoal, 0)
        defaults.set(2100, forKey: "fluidGoalMl")
        XCTAssertTrue(diary.saveWater(ml: 250, day: day))
        XCTAssertTrue(diary.save([Food(kcal: 400, fiber: 7, multiplier: 0.5),
                                  Food(name: "Tea", kcal: 0, multiplier: 0.5, quality: ["fluidsMl": 600])], day: day))
        var snapshot = diary.widgetSnapshot(for: date, defaults: defaults)
        XCTAssertEqual(snapshot.fiber, 3.5)
        XCTAssertEqual(snapshot.partial, ["fiber"])
        XCTAssertEqual(snapshot.proteinGoal, 140)
        XCTAssertEqual(snapshot.fatGoal, 72)
        XCTAssertEqual(snapshot.carbsGoal, 248)
        XCTAssertEqual(snapshot.fiberGoal, 30)
        XCTAssertEqual(snapshot.water, 250)
        XCTAssertEqual(snapshot.fluids, 550)
        snapshot.themeBackground = "green"
        snapshot.themeMode = "dark"
        snapshot.themeIcon = "Garden"
        let next = snapshot.forDate(Day.date("2026-12-10"))
        XCTAssertEqual(next.fiber, 0)
        XCTAssertEqual(next.fluids, 0)
        XCTAssertEqual(next.water, 0)
        XCTAssertTrue(next.partial.isEmpty)
        XCTAssertEqual(next.fiberGoal, 30)
        XCTAssertEqual(next.fluidGoal, 2100)
        XCTAssertEqual(next.themeBackground, "green")
        XCTAssertEqual(next.themeMode, "dark")
        XCTAssertEqual(next.themeIcon, "Garden")
    }

    @MainActor func testWeightFollowsRollingSevenDaysAndExpiresRangeStatus() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let diary = Diary(url: url)
        let day = "2026-12-09"
        XCTAssertTrue(diary.setSettings(CoachSettings(goal: .maintain, maintenanceWeight: 74), today: day))
        diary.setWeight(73, day: "2026-12-03")
        diary.setWeight(75, day: "2026-12-08")
        diary.setWeight(74, day: day)
        let snapshot = diary.widgetSnapshot(for: Day.date(day))
        let weight = try XCTUnwrap(snapshot.weight)
        XCTAssertEqual(weight.average, 74)
        XCTAssertEqual(weight.count, 3)
        XCTAssertEqual(weight.averages, [73, 73, 73, 73, 73, 74, 74])
        XCTAssertEqual(weight.lower, 73.5)
        XCTAssertEqual(weight.upper, 74.5)
        XCTAssertEqual(weight.status, "Within range")
        let tomorrow = Day.date("2026-12-10")
        let rolled = try XCTUnwrap(snapshot.forDate(tomorrow).weight)
        XCTAssertEqual(rolled, diary.widgetSnapshot(for: tomorrow).weight)
        XCTAssertEqual(rolled.average, 74.5)
        XCTAssertEqual(rolled.count, 2)
        XCTAssertNil(rolled.status)
        XCTAssertEqual(snapshot.forDate(Day.date("2026-12-15")).weight?.average, 74)
        XCTAssertEqual(snapshot.forDate(Day.date("2026-12-15")).weight?.count, 1)
        XCTAssertNil(snapshot.forDate(Day.date("2026-12-16")).weight)
        XCTAssertEqual(try JSONDecoder().decode(AinsiDaySnapshot.self, from: JSONEncoder().encode(snapshot)), snapshot)
    }

    func testRolloverClearsYesterdayButKeepsGoal() throws {
        let day = AinsiDaySnapshot(day: "2026-12-04", kcal: 1475, target: 2010, protein: 96, fat: 48, carbs: 165)
        XCTAssertEqual(day.balance, 535)
        let next = day.forDate(Day.date("2026-12-05"))
        XCTAssertEqual(next.day, "2026-12-05")
        XCTAssertEqual(next.balance, 2010)
        XCTAssertEqual(next.protein, 0)
        XCTAssertEqual(next.kcal, 0)
        XCTAssertEqual(try JSONDecoder().decode(AinsiDaySnapshot.self, from: JSONEncoder().encode(day)), day)
    }

    func testOverBudgetPartialAndMissingNumbers() {
        var day = AinsiDaySnapshot(day: "2026-12-04", kcal: 2150, target: 2000, protein: 105.8, fat: nil, carbs: 220)
        XCTAssertEqual(day.balance, -150)
        XCTAssertEqual(day.percent, 1)
        XCTAssertEqual(day.proteinText, "106")
        XCTAssertEqual(day.fatText, "—")
        day.partial = ["kcal", "protein"]
        XCTAssertNil(day.balance)
        XCTAssertEqual(day.proteinText, "≥106")
        day.partial = []
        day.target = nil
        XCTAssertNil(day.balance)
        XCTAssertNil(day.percent)
    }
}
