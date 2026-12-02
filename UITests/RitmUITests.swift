import XCTest

final class RitmUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString]
        app.launch()
        return app
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), file: file, line: line)
        element.tap()
    }

    private func enter(_ value: String, into element: XCUIElement) {
        tap(element)
        element.typeText(value)
    }

    private func tab(_ label: String, in app: XCUIApplication) {
        tap(app.tabBars.buttons[label])
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        if app.keyboards.firstMatch.exists, app.buttons["Done"].isHittable {
            app.buttons["Done"].tap()
        }
        for _ in 0..<8 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }

    private func manualEntry(in app: XCUIApplication) {
        tab("Add", in: app)
        let manual = app.buttons["scan.manual"]
        reveal(manual, in: app)
        tap(manual)
    }

    func testThreePagesAndPortionConversionPreserveCalories() {
        let app = launch()
        XCTAssertTrue(app.tabBars.buttons["Overview"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.tabBars.buttons.count, 3)
        tab("Add", in: app)
        let manual = app.buttons["scan.manual"]
        reveal(manual, in: app)
        tap(manual)
        enter("Бургер", into: app.textFields["food.name"])
        let calories = app.textFields["food.kcal"]
        reveal(calories, in: app)
        enter("800", into: calories)
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        app.swipeDown()
        tap(app.buttons["food.measurements"])
        enter("320", into: app.textFields["food.servingGrams"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["food.half"])
        tap(app.buttons["food.unit.grams"])
        XCTAssertEqual(app.textFields["food.quantity"].value as? String, "160")
        tap(app.buttons["food.unit.hundredGrams"])
        XCTAssertEqual(app.textFields["food.quantity"].value as? String, "1.6")
        tap(app.buttons["food.unit.serving"])
        XCTAssertEqual(app.textFields["food.quantity"].value as? String, "0.5")
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["diary.food"].label.contains("400"))
        tab("Overview", in: app)
        XCTAssertTrue(app.staticTexts["overview.today.energy"].waitForExistence(timeout: 8))
    }

    func testHistoricalDayAndDescriptionSurviveTabChanges() {
        let app = launch()
        tab("Diary", in: app)
        tap(app.buttons["diary.week.previous"])
        tab("Add", in: app)
        enter("Овсянка с бананом", into: app.textFields["scan.note"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        let selectedDay = app.staticTexts["scan.day"].label
        tab("Overview", in: app)
        tab("Add", in: app)
        XCTAssertEqual(app.textFields["scan.note"].value as? String, "Овсянка с бананом")
        XCTAssertEqual(app.staticTexts["scan.day"].label, selectedDay)
        let manual = app.buttons["scan.manual"]
        reveal(manual, in: app)
        tap(manual)
        enter("Historical meal", into: app.textFields["food.name"])
        let calories = app.textFields["food.kcal"]
        reveal(calories, in: app)
        enter("300", into: calories)
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["diary.food"].label.contains("Historical meal"))
        tab("Add", in: app)
        XCTAssertEqual(app.textFields["scan.note"].value as? String, "Овсянка с бананом")
        tab("Overview", in: app)
        XCTAssertTrue(app.staticTexts["overview.today.energy"].label.contains("300"))
        tab("Diary", in: app)
        tap(app.buttons["diary.week.next"])
        XCTAssertFalse(app.buttons["diary.food"].exists)
    }

    func testManualEntry() {
        let app = launch()
        manualEntry(in: app)
        enter("Toast", into: app.textFields["food.name"])
        reveal(app.textFields["food.kcal"], in: app)
        enter("320", into: app.textFields["food.kcal"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["food.save"])
        let row = app.buttons["diary.food"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("320"))
        let incomplete = app.switches["diary.status.incomplete"]
        reveal(incomplete, in: app)
        tap(incomplete)
        XCTAssertEqual(incomplete.value as? String, "1")
        app.terminate()
        app.launch()
        tab("Diary", in: app)
        tap(row)
        tap(app.buttons["food.half"])
        tap(app.buttons["food.save"])
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("160"))
        reveal(incomplete, in: app)
        XCTAssertEqual(incomplete.value as? String, "1", "Editing food must preserve the incomplete-day exception")
        tap(incomplete)
        XCTAssertEqual(incomplete.value as? String, "0")
    }

    private func dayKey(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    func testDateArrowsCalendarSwipesAndToday() {
        let app = launch()
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: Date())
        let yesterday = dayKey(calendar.date(byAdding: .day, value: -1, to: today)!)
        let lastWeek = dayKey(calendar.date(byAdding: .day, value: -7, to: today)!)
        let todayKey = dayKey(today)
        let homeDate = app.buttons["overview.date.calendar"]
        XCTAssertTrue(homeDate.waitForExistence(timeout: 8))
        XCTAssertEqual(homeDate.value as? String, todayKey)
        XCTAssertFalse(app.buttons["overview.date.next"].isEnabled)
        tap(app.buttons["overview.date.previous"])
        XCTAssertEqual(homeDate.value as? String, yesterday)
        tap(app.buttons["overview.date.today"])
        XCTAssertEqual(homeDate.value as? String, todayKey)

        tab("Diary", in: app)
        let diaryDate = app.buttons["diary.calendar"]
        let strip = app.otherElements["diary.week.strip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 8))
        strip.swipeRight()
        XCTAssertEqual(diaryDate.value as? String, lastWeek)
        strip.swipeLeft()
        XCTAssertEqual(diaryDate.value as? String, todayKey)
        tap(app.buttons["diary.date.previous"])
        XCTAssertEqual(diaryDate.value as? String, yesterday)
        tap(app.buttons["diary.date.today"])
        XCTAssertEqual(diaryDate.value as? String, todayKey)
        tap(app.buttons["diary.date.previous"])
        tap(diaryDate)
        tap(app.buttons["date.picker.today"])
        XCTAssertEqual(diaryDate.value as? String, todayKey)
        XCTAssertFalse(app.buttons["diary.date.next"].isEnabled)
    }

    func testEmptyDayStatusPersistsAndCanBeChanged() {
        let app = launch()
        let today = dayKey(Date())
        let fasting = app.buttons["overview.status.fasting." + today]
        reveal(fasting, in: app)
        tap(fasting)
        for _ in 0..<6 where !app.buttons["overview.date.calendar"].isHittable { app.swipeDown() }
        let energy = app.staticTexts["overview.today.energy"]
        XCTAssertTrue(energy.waitForExistence(timeout: 8))
        XCTAssertTrue(energy.label.contains("0"))
        tab("Diary", in: app)
        XCTAssertTrue(app.buttons["diary.status.clear"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["diary.food"].exists, "Fasting is a status, not a synthetic meal")
        app.terminate()
        app.launch()
        tab("Diary", in: app)
        tap(app.buttons["diary.status.clear"])
        tap(app.buttons["diary.status.notLogged"])
        tab("Overview", in: app)
        XCTAssertFalse(energy.label.contains("0"), "Not logged must not show zero calories")
        XCTAssertFalse(app.buttons["overview.status.fasting." + today].exists,
                       "Acknowledged empty dates should no longer prompt")
    }

    func testHealthSettingsAreOptIn() {
        let app = launch()
        tap(app.buttons["diary.health"])
        let backupNotice = app.staticTexts["health.backupNotice"]
        XCTAssertTrue(backupNotice.waitForExistence(timeout: 8))
        XCTAssertTrue(backupNotice.label.contains("entire diary"))
        XCTAssertTrue(backupNotice.label.contains("turn off sync"))
        XCTAssertTrue(app.switches["health.readWeight"].exists)
        let connect = app.buttons["health.connect"]
        for _ in 0..<4 where !connect.isHittable { app.swipeUp() }
        XCTAssertTrue(connect.isHittable)
        XCTAssertTrue(app.switches["health.writeNutrition"].exists)
        XCTAssertFalse(app.buttons["health.sync"].exists)
        tap(app.buttons["health.close"])
        XCTAssertTrue(app.tabBars.buttons["Overview"].waitForExistence(timeout: 8))
    }

    func testWeightAndGoal() {
        let app = launch()
        let reminder = app.otherElements["overview.weight.reminder"]
        XCTAssertTrue(reminder.waitForExistence(timeout: 8))
        tap(app.buttons["overview.date.previous"])
        XCTAssertFalse(reminder.exists, "Past days must not prompt for weight")
        tap(app.buttons["overview.date.today"])
        XCTAssertTrue(reminder.waitForExistence(timeout: 8))
        tap(app.buttons["overview.weight.log"])
        XCTAssertEqual(app.buttons["weight.date"].value as? String, dayKey(Date()))
        enter("81", into: app.textFields["weight.value"])
        tap(app.buttons["weight.save"])
        XCTAssertFalse(reminder.exists, "Saving today's weight should dismiss the reminder")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["overview.date.calendar"].waitForExistence(timeout: 8))
        XCTAssertFalse(reminder.exists, "A saved weigh-in must suppress the reminder after relaunch")
        reveal(app.buttons["weight.add"], in: app)
        XCTAssertTrue(app.staticTexts["81.0 kg"].firstMatch.waitForExistence(timeout: 8))
        let average = app.staticTexts["weight.average"]
        XCTAssertTrue(average.waitForExistence(timeout: 8))
        XCTAssertTrue(average.label.contains("81"))
        XCTAssertTrue(app.staticTexts["weight.chart.legend"].exists)
        let chart = app.descendants(matching: .any)["weight.chart"]
        XCTAssertTrue(chart.label.contains("The vertical line marks today"))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Weight chart with Today marker"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["Lose"])
        enter("2200", into: app.textFields["goal.baseline"])
        tap(app.buttons["goal.save"])
        let target = app.staticTexts["goal.target"]
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        XCTAssertEqual(target.label, "1980 kcal")
    }

    func testDailyMacroTargetsPersistAndOnlyAppearForToday() {
        let app = launch()
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        for (field, value) in [("protein", "160"), ("fat", "60,5"), ("carbs", "220"), ("fiber", "30")] {
            let input = app.textFields["goal." + field]
            reveal(input, in: app)
            enter(value, into: input)
        }
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["goal.save"])
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["overview.date.calendar"].waitForExistence(timeout: 8))
        for (field, value) in [("protein", "160"), ("fat", "60.5"), ("carbs", "220"), ("fiber", "30")] {
            let nutrient = app.descendants(matching: .any)["overview.today." + field]
            XCTAssertTrue(nutrient.label.contains("of " + value + " g"))
            XCTAssertTrue(nutrient.label.contains("—"), "A target must not turn unknown intake into zero")
        }
        tap(app.buttons["overview.date.previous"])
        XCTAssertFalse(app.descendants(matching: .any)["overview.today.protein"].label.contains("of 160 g"))
        tap(app.buttons["overview.date.today"])
        XCTAssertTrue(app.descendants(matching: .any)["overview.today.protein"].label.contains("of 160 g"))
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        let protein = app.textFields["goal.protein"]
        reveal(protein, in: app)
        XCTAssertEqual(protein.value as? String, "160")
        XCTAssertEqual(app.textFields["goal.fat"].value as? String, "60.5")
        let baseline = app.textFields["goal.baseline"]
        for _ in 0..<4 where !baseline.isHittable { app.swipeDown() }
        enter("2200", into: baseline)
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["goal.save"])
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["overview.date.calendar"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["overview.today.protein"].label.contains("of 160 g"))
    }

    func testNearby() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE"] == "1",
                          "Requires location permission and a simulated location in London.")
        let app = launch()
        tab("Add", in: app)
        reveal(app.buttons["scan.restaurantOptions"], in: app)
        tap(app.buttons["scan.restaurantOptions"])
        tap(app.buttons["scan.nearby"])
        let pick = app.buttons["nearby.pick"].firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 45))
        let label = pick.label
        pick.tap()
        let restaurant = app.textFields["scan.restaurant"]
        XCTAssertTrue(restaurant.waitForExistence(timeout: 8))
        let name = try XCTUnwrap(restaurant.value as? String)
        XCTAssertFalse(name.isEmpty)
        XCTAssertTrue(label.contains(name))
        XCTAssertTrue(app.buttons["scan.country"].label.contains("United Kingdom"))
    }

    func testLiveOrder() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_AI"] == "1",
                          "Requires prior sign-in with ChatGPT and consumes plan usage.")
        let app = launch()
        tab("Add", in: app)
        reveal(app.buttons["scan.sample"], in: app)
        tap(app.buttons["scan.sample"])
        tap(app.buttons["scan.analyze"])
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 240))
        let searched = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Web search completed.")).firstMatch
        XCTAssertTrue(searched.exists, "A branded order must invoke live web search")
        let snapshot = XCTAttachment(screenshot: app.screenshot())
        snapshot.name = "McDonald’s UK order check"
        snapshot.lifetime = .keepAlways
        add(snapshot)
        let sources = app.descendants(matching: .any).matching(identifier: "food.source")
        XCTAssertEqual(sources.count, 2)
        for n in 0..<2 {
            XCTAssertTrue(sources.element(boundBy: n).label.contains("Verified against website"))
            let calories = app.staticTexts.matching(identifier: "food.consumedCalories").element(boundBy: n)
            let numeric = calories.label.components(separatedBy: " ").first ?? ""
            XCTAssertGreaterThan(try XCTUnwrap(Double(numeric.replacingOccurrences(of: ",", with: "."))), 0)
        }
        tap(save)
        XCTAssertTrue(app.buttons["diary.food"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.food").count, 2)
    }
}
