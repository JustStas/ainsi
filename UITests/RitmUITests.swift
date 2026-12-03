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

    private func replace(_ value: String, in element: XCUIElement) {
        tap(element)
        let old = element.value as? String ?? ""
        let existing = old == "Optional" ? "" : old
        if !existing.isEmpty {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        }
        element.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count) + value)
        XCTAssertEqual(element.value as? String, value)
    }

    private func returnToTop(_ app: XCUIApplication) {
        for _ in 0..<8 where !app.buttons["overview.date.calendar"].isHittable { app.swipeDown() }
    }

    private func tab(_ label: String, in app: XCUIApplication) {
        tap(app.tabBars.buttons[label])
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        if app.buttons["Done"].exists, app.buttons["Done"].isHittable {
            app.buttons["Done"].tap()
        }
        for _ in 0..<8 where !element.isHittable { app.swipeUp() }
        for _ in 0..<6 where !element.isHittable { app.swipeDown() }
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
        let measurement = app.buttons["food.measurements"]
        reveal(measurement, in: app)
        if measurement.frame.maxY + 8 >= app.buttons["food.save"].frame.minY {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertLessThan(measurement.frame.maxY, app.buttons["food.save"].frame.minY)
        tap(measurement)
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
        let selectedDay = app.buttons["scan.day"].label
        tab("Overview", in: app)
        tab("Add", in: app)
        XCTAssertEqual(app.textFields["scan.note"].value as? String, "Овсянка с бананом")
        XCTAssertEqual(app.buttons["scan.day"].label, selectedDay)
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

    func testChangeDayWhileAddingAndRepeatingAndProtectUnsavedEdits() {
        let app = launch()
        tap(app.buttons["overview.date.previous"])
        manualEntry(in: app)
        XCTAssertTrue(app.buttons["food.day"].waitForExistence(timeout: 3))
        let yesterday = app.buttons["food.day"].label
        enter("Dated toast", into: app.textFields["food.name"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["food.close"])
        tap(app.buttons["Keep editing"])
        XCTAssertEqual(app.textFields["food.name"].value as? String, "Dated toast")
        tap(app.buttons["food.day"])
        tap(app.buttons["scan.picker.today"])
        XCTAssertNotEqual(app.buttons["food.day"].label, yesterday)
        reveal(app.textFields["food.kcal"], in: app)
        enter("400", into: app.textFields["food.kcal"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        tap(app.buttons["diary.date.previous"])
        XCTAssertFalse(app.buttons["diary.food"].exists)
        tab("Add", in: app)
        tap(app.buttons["scan.recent"])
        tap(app.buttons["recent.food"].firstMatch)
        XCTAssertEqual(app.buttons["food.day"].label, yesterday)
        tap(app.buttons["food.half"])
        tap(app.buttons["food.day"])
        tap(app.buttons["scan.picker.today"])
        tap(app.buttons["food.save"])
        let entries = app.buttons.matching(identifier: "diary.food")
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries.allElementsBoundByIndex.contains { $0.label.contains("200") })
        tap(app.buttons["diary.date.previous"])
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
        let incomplete = app.buttons["diary.status.incomplete"]
        reveal(incomplete, in: app)
        tap(incomplete)
        XCTAssertTrue(incomplete.isSelected)
        app.terminate()
        app.launch()
        tab("Diary", in: app)
        tap(row)
        tap(app.buttons["food.half"])
        tap(app.buttons["food.save"])
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("160"))
        reveal(incomplete, in: app)
        XCTAssertTrue(incomplete.isSelected, "Editing food must preserve the incomplete-day exception")
        tap(incomplete)
        XCTAssertFalse(incomplete.isSelected)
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
        let strip = app.collectionViews["diary.days"]
        XCTAssertTrue(strip.waitForExistence(timeout: 8))
        let initial = app.buttons["diary.day." + todayKey]
        guard initial.isHittable else {
            XCTFail("The selected date must be visible on the very first visit to Diary")
            return
        }
        XCTAssertEqual(initial.frame.midX, strip.frame.midX, accuracy: 2)
        tap(app.buttons["diary.week.previous"])
        XCTAssertEqual(diaryDate.value as? String, lastWeek)
        tap(app.buttons["diary.week.next"])
        let start = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: strip.frame.width / 7, dy: 0))
        start.press(forDuration: 0.09, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
        XCTAssertEqual(diaryDate.value as? String, yesterday, "A short drag moves one day")
        strip.swipeRight()
        let past = diaryDate.value as? String ?? todayKey
        XCTAssertLessThan(past, yesterday)
        strip.swipeLeft()
        XCTAssertGreaterThan(diaryDate.value as? String ?? past, past)
        if app.buttons["diary.date.today"].isEnabled { tap(app.buttons["diary.date.today"]) }
        XCTAssertEqual(diaryDate.value as? String, todayKey)
        tap(app.buttons["diary.day." + yesterday])
        XCTAssertEqual(diaryDate.value as? String, yesterday)
        tap(app.buttons["diary.date.today"])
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

    func testOverviewConsumedRemaining() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testSummary", "YES"]
        app.launch()

        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }

        let mode = app.segmentedControls["overview.mode"]
        let consumed = app.staticTexts["overview.today.energy"]
        let remaining = app.staticTexts["overview.remaining.energy"]
        let values = app.descendants(matching: .any)
        XCTAssertTrue(consumed.waitForExistence(timeout: 8))
        XCTAssertTrue(mode.buttons["Consumed"].isSelected)
        XCTAssertEqual(consumed.label, "1,300 kcal")
        XCTAssertTrue(values["overview.today.protein"].label.contains("40 of 160 g"))
        XCTAssertFalse(remaining.exists)
        XCTAssertFalse(values["overview.remaining.protein"].exists)
        capture("Consumed summary")

        tap(mode.buttons["Remaining"])
        XCTAssertTrue(remaining.waitForExistence(timeout: 5))
        XCTAssertEqual(remaining.label, "1,100 kcal")
        XCTAssertTrue(values["overview.remaining.protein"].label.contains("120 g"))
        XCTAssertTrue(values["overview.remaining.fat"].label.contains("10 g over"))
        XCTAssertFalse(consumed.exists)
        XCTAssertFalse(values["overview.today.protein"].exists)
        capture("Remaining summary")

        tap(app.buttons["overview.date.previous"])
        XCTAssertEqual(remaining.label, "No calorie target")
        tap(app.buttons["overview.date.today"])
        XCTAssertTrue(mode.buttons["Remaining"].isSelected)
        XCTAssertEqual(remaining.label, "1,100 kcal")
        tap(mode.buttons["Consumed"])
        XCTAssertEqual(consumed.label, "1,300 kcal")
        XCTAssertFalse(remaining.exists)
    }

    func testRecordedDayStatusOnOverview() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testRecordedYesterday", "YES"]
        app.launch()
        let yesterday = dayKey(Calendar.current.date(byAdding: .day, value: -1, to: Date())!)
        let incomplete = app.buttons["overview.status.incomplete." + yesterday]
        let fast = app.buttons["overview.status.fasting." + yesterday]
        let energy = app.staticTexts["overview.today.energy"]
        tap(app.buttons["overview.date.previous"])
        XCTAssertEqual(energy.label, "3,338 kcal")
        tap(incomplete)
        XCTAssertTrue(incomplete.isSelected)
        XCTAssertEqual(energy.label, "≥ 3,338 kcal")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Incomplete with food"
        shot.lifetime = .keepAlways
        add(shot)
        tap(app.buttons["overview.date.today"])
        tap(app.buttons["overview.date.previous"])
        XCTAssertTrue(incomplete.isSelected)
        tap(fast)
        XCTAssertTrue(fast.isSelected)
        XCTAssertEqual(energy.label, "0 kcal")
        app.terminate()
        app.launch()
        tap(app.buttons["overview.date.previous"])
        XCTAssertTrue(fast.isSelected)
        tab("Diary", in: app)
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["diary.status.fasting"].isSelected)
        tap(app.buttons["diary.status.fasting"])
        tab("Overview", in: app)
        XCTAssertEqual(energy.label, "3,338 kcal")
        XCTAssertFalse(fast.isSelected)
        XCTAssertFalse(incomplete.isSelected)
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
        XCTAssertFalse(energy.label.contains("0"), "Incomplete days must not show zero calories")
        let incomplete = app.buttons["overview.status.notLogged." + today]
        XCTAssertTrue(incomplete.isSelected)
        XCTAssertEqual(incomplete.label, "Incomplete")
        XCTAssertTrue(fasting.isEnabled)
        XCTAssertTrue(app.staticTexts["Mark day as"].exists)
        tap(app.buttons["overview.date.previous"])
        let yesterday = dayKey(Calendar.current.date(byAdding: .day, value: -1, to: Date())!)
        let pastIncomplete = app.buttons["overview.status.notLogged." + yesterday]
        let pastFasting = app.buttons["overview.status.fasting." + yesterday]
        tap(pastIncomplete)
        XCTAssertTrue(pastIncomplete.isSelected)
        tap(app.buttons["overview.date.today"])
        XCTAssertTrue(incomplete.isSelected)
        tap(app.buttons["overview.date.previous"])
        XCTAssertTrue(pastIncomplete.isSelected)
        XCTAssertFalse(pastFasting.isSelected)
        tap(pastFasting)
        XCTAssertTrue(pastFasting.isSelected)
        XCTAssertFalse(pastIncomplete.isSelected)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Selected day status"
        shot.lifetime = .keepAlways
        add(shot)
        tap(pastFasting)
        XCTAssertFalse(pastFasting.isSelected)
        XCTAssertFalse(pastIncomplete.isSelected)
        tap(app.buttons["overview.date.today"])
        XCTAssertTrue(incomplete.isSelected)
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

    private func scrollToMacros(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.705))
        start.press(forDuration: 0.08, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.115)), withVelocity: .slow, thenHoldForDuration: 0.25)
    }

    func testOverviewGoalSummary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES"]
        app.launch()
        let edit = app.buttons["goal.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["weekly.open"].exists)
        XCTAssertEqual(edit.label, "Edit")
        let expected = Calendar.current.date(byAdding: .day, value: 175, to: Date())!
        let date = expected.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "en_GB")))
        let balance = app.staticTexts["goal.summary.balance"].label
        XCTAssertTrue(balance.contains("220") && balance.lowercased().contains("deficit"), balance)
        XCTAssertTrue(app.staticTexts["goal.summary.weight"].label.contains("75 kg"))
        XCTAssertTrue(app.staticTexts["goal.summary.date"].label.contains(date))
        reveal(app.staticTexts["goal.summary.date"], in: app)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Goal summary"
        shot.lifetime = .keepAlways
        add(shot)
        tap(edit)
        XCTAssertTrue(app.buttons["goal.save"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["goal.weight"].value as? String, "75")
    }

    func testOverviewReviewReminder() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES", "-testReviewDue", "YES"]
        app.launch()
        let review = app.buttons["weekly.open"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        XCTAssertTrue(review.isHittable)
        XCTAssertLessThan(review.frame.midY, app.segmentedControls["overview.mode"].frame.midY)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Review reminder"
        shot.lifetime = .keepAlways
        add(shot)
        tap(review)
        tap(app.buttons["weekly.keep"])
        XCTAssertTrue(app.buttons["goal.edit"].waitForExistence(timeout: 8))
        XCTAssertFalse(review.exists)
        XCTAssertTrue(app.staticTexts["goal.summary.weight"].label.contains("75 kg"))
    }

    func testRapidForecastReversals() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES"]
        app.launch()
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        let plot = app.descendants(matching: .any)["forecast.plot"]
        XCTAssertTrue(plot.waitForExistence(timeout: 5))
        let reading = app.staticTexts["forecast.reading"]
        let left = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.46))
        let right = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.56))
        left.tap()
        let start = reading.label
        right.tap()
        let end = reading.label
        XCTAssertNotEqual(start, end)
        for _ in 0..<2 {
            right.press(forDuration: 0.03, thenDragTo: left, withVelocity: .fast, thenHoldForDuration: 0)
            XCTAssertEqual(reading.label, start)
            left.press(forDuration: 0.03, thenDragTo: right, withVelocity: .fast, thenHoldForDuration: 0)
            XCTAssertEqual(reading.label, end)
        }
        let before = plot.frame.minY
        plot.swipeUp()
        XCTAssertLessThan(plot.frame.minY, before - 40)
        XCTAssertEqual(reading.label, end)
    }

    func testForecastScrubbingAndWeeklyIntake() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES"]
        app.launch()
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        let plot = app.descendants(matching: .any)["forecast.plot"]
        XCTAssertTrue(plot.waitForExistence(timeout: 5))
        let reading = app.staticTexts["forecast.reading"]
        func scrub() {
            plot.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
                .press(forDuration: 0.15, thenDragTo: plot.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.5)))
        }
        scrub()
        XCTAssertTrue(reading.waitForExistence(timeout: 3))
        XCTAssertTrue(reading.label.contains("2280 kcal"), reading.label)
        XCTAssertTrue(reading.label.contains("kg"))
        let original = reading.label
        tap(app.buttons["forecast.plan"])
        XCTAssertFalse(reading.exists)
        scrub()
        XCTAssertTrue(reading.waitForExistence(timeout: 3))
        XCTAssertNotEqual(reading.label, original)
        XCTAssertFalse(reading.label.contains("2280 kcal"), reading.label)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Weekly calorie steps"
        shot.lifetime = .keepAlways
        add(shot)
        tap(app.buttons["forecast.summary"])
        XCTAssertFalse(reading.exists)
        plot.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).tap()
        XCTAssertTrue(reading.label.contains("80.0 kg"), reading.label)
        XCTAssertTrue(reading.label.contains("2280 kcal"))
        let fixed = XCTAttachment(screenshot: app.screenshot())
        fixed.name = "Fixed calorie line"
        fixed.lifetime = .keepAlways
        add(fixed)
    }

    func testCalorieEquationLink() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES"]
        app.launch()
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        let energy = app.sliders["targets.energySlider"]
        let plan = app.buttons["forecast.plan"]
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        let original = plan.label
        let rate = app.textFields["goal.pace"]
        let weeks = app.textFields["goal.weeks"]
        let calories = app.textFields["goal.calories"]
        energy.adjust(toNormalizedSliderPosition: 0.60)
        energy.adjust(toNormalizedSliderPosition: 0.20)
        let intake = Double(calories.value as? String ?? "") ?? 0
        XCTAssertNotEqual(intake, 2280)
        let grams = (2500 - intake) * 7 / 7.7
        XCTAssertEqual(Double(rate.value as? String ?? "") ?? -1, grams, accuracy: 0.01)
        XCTAssertEqual(Double(weeks.value as? String ?? "") ?? -1, 5000 / grams, accuracy: 0.01)
        // XCUI slider positions are approximate and can cross the 15% plan limit.
        if (2125...2390).contains(intake) {
            XCTAssertNotEqual(plan.label, original)
        } else {
            XCTAssertFalse(plan.exists)
        }
        func edit(_ field: XCUIElement, _ value: String) {
            let before = rate.value as? String
            tap(field)
            XCTAssertEqual(rate.value as? String, before, "Focusing a rounded value must not change the pace")
            tap(app.buttons["weekly.clearValue"])
            field.typeText(value)
            tap(app.buttons["goal.keyboard.done"])
        }
        edit(calories, "2170")
        XCTAssertNotEqual(plan.label, original)
        XCTAssertEqual(rate.value as? String, "300")
        edit(weeks, "20")
        XCTAssertEqual(rate.value as? String, "250")
        XCTAssertEqual(calories.value as? String, "2230")
        edit(calories, "2500")
        XCTAssertEqual(rate.value as? String, "0")
        XCTAssertFalse(plan.exists)
        edit(rate, "200")
        XCTAssertEqual(calories.value as? String, "2280")
        XCTAssertEqual(weeks.value as? String, "25")
        edit(calories, "2170")
        XCTAssertEqual(rate.value as? String, "300")
        tap(app.buttons["goal.save"])
        tap(app.buttons["goal.edit"])
        XCTAssertTrue(rate.waitForExistence(timeout: 5))
        XCTAssertEqual(rate.value as? String, "300")
        XCTAssertEqual(weeks.value as? String, "16.67")
    }

    func testEditableWeightEquation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES"]
        app.launch()
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        func input(_ name: String) -> XCUIElement { app.textFields["goal." + name] }
        func change(_ name: String, _ value: String) {
            tap(input(name))
            tap(app.buttons["weekly.clearValue"])
            input(name).typeText(value)
            XCTAssertLessThan(input(name).frame.maxY, app.buttons["weekly.clearValue"].frame.minY)
            tap(app.buttons["goal.keyboard.done"])
        }
        XCTAssertTrue(input("start").waitForExistence(timeout: 5))
        XCTAssertEqual(input("weeks").value as? String, "25")
        change("start", "77")
        XCTAssertEqual(input("weeks").value as? String, "10")
        change("weight", "72")
        XCTAssertEqual(input("weeks").value as? String, "25")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Weight equation"
        shot.lifetime = .keepAlways
        add(shot)
        change("weeks", "20")
        XCTAssertEqual(input("pace").value as? String, "250")
        XCTAssertEqual(input("weight").value as? String, "72")
        change("pace", "125")
        XCTAssertEqual(input("weeks").value as? String, "40")
        tap(app.buttons["goal.save"])
        tap(app.buttons["goal.edit"])
        XCTAssertTrue(input("start").waitForExistence(timeout: 5))
        XCTAssertEqual(input("start").value as? String, "77")
        XCTAssertEqual(input("pace").value as? String, "125")
        XCTAssertEqual(input("weeks").value as? String, "40")
    }

    func testInlineGoalWeightChangesForecastAndPersists() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES"]
        app.launch()
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        let goal = app.textFields["goal.weight"]
        XCTAssertTrue(goal.waitForExistence(timeout: 4))
        XCTAssertTrue(goal.isHittable)
        let summary = app.descendants(matching: .any)["forecast.summary"]
        let original = summary.label
        let plan = app.descendants(matching: .any)["forecast.plan"]
        XCTAssertEqual(app.textFields["goal.weeks"].value as? String, "25")
        let originalDate = plan.label
        tap(goal)
        tap(app.buttons["weekly.clearValue"])
        goal.typeText("77.5")
        XCTAssertTrue(summary.label.contains("Fixed intake"))
        XCTAssertNotEqual(summary.label, original)
        XCTAssertEqual(app.textFields["goal.weeks"].value as? String, "12.5")
        XCTAssertNotEqual(plan.label, originalDate)
        tap(app.buttons["goal.keyboard.done"])
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Editable goal"
        shot.lifetime = .keepAlways
        add(shot)
        tap(app.buttons["goal.save"])
        tap(app.buttons["goal.edit"])
        XCTAssertTrue(goal.waitForExistence(timeout: 5))
        XCTAssertEqual(goal.value as? String, "77.5")
        XCTAssertEqual(app.textFields["goal.fiber"].value as? String, "30")
    }

    func testNutrientGuidesFollowCaloriesAndWeight() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES", "-testReviewDue", "YES"]
        app.launch()
        reveal(app.buttons["weekly.open"], in: app)
        tap(app.buttons["weekly.open"])
        func guide(_ field: String) -> XCUIElement {
            app.descendants(matching: .any)["weekly." + field + ".guide"]
        }
        XCTAssertTrue(guide("protein").waitForExistence(timeout: 4))
        XCTAssertTrue(guide("protein").label.contains("64 g"))
        XCTAssertTrue(guide("protein").label.contains("128 g"))
        XCTAssertTrue(guide("fat").label.contains("51–89 g"))
        XCTAssertTrue(guide("carbs").label.contains("257–371 g"))
        XCTAssertTrue(guide("fiber").label.contains("30 g"))
        XCTAssertEqual(app.textFields["weekly.fiber"].value as? String, "30")
        app.sliders["targets.energySlider"].adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(guide("fat").label.contains("111–194 g"))
        XCTAssertTrue(guide("carbs").label.contains("563–813 g"))
        XCTAssertTrue(guide("protein").label.contains("128 g"))
        tap(app.buttons["targets.suggested"])
        scrollToMacros(app)
        func shot(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        shot("Nutrition guides")
        app.swipeUp()
        shot("Fibre guide")
        app.sliders["weekly.fiber.slider"].adjust(toNormalizedSliderPosition: 0.75)
        let grams = Double(app.textFields["weekly.fiber"].value as? String ?? "") ?? 0
        XCTAssertGreaterThan(grams, 35, "Reference marks must never constrain the thumb")
        XCTAssertEqual(app.textFields["weekly.protein"].value as? String, "128")
    }

    func testMacroLocksAndExtremeIntake() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES", "-testReviewDue", "YES"]
        app.launch()
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        reveal(app.buttons["weekly.open"], in: app)
        tap(app.buttons["weekly.open"])
        let protein = app.textFields["weekly.protein"]
        XCTAssertTrue(protein.waitForExistence(timeout: 4))
        XCTAssertEqual(protein.value as? String, "128")
        let energy = app.sliders["targets.energySlider"]
        energy.adjust(toNormalizedSliderPosition: 1)
        XCTAssertEqual(app.textFields["weekly.calories"].value as? String, "5000")
        XCTAssertEqual(app.descendants(matching: .any)["forecast.summary"].label, "7-day scenario")
        XCTAssertTrue(app.staticTexts["forecast.warning"].exists)
        capture("Extreme intake")
        tap(app.buttons["targets.suggested"])
        for preset in ["highProtein", "highCarb", "useMacros"] {
            tap(app.buttons["weekly." + preset])
            XCTAssertTrue(protein.exists)
            XCTAssertTrue(app.staticTexts["weekly.protein.reference"].label.contains("g/kg"))
        }
        scrollToMacros(app)
        let lock = app.buttons["weekly.protein.lock"]
        tap(lock)
        XCTAssertFalse(app.sliders["weekly.protein.slider"].isEnabled)
        let carbs = app.textFields["weekly.carbs"]
        let old = carbs.value as? String
        app.sliders["weekly.fat.slider"].adjust(toNormalizedSliderPosition: 0.55)
        XCTAssertEqual(protein.value as? String, "128")
        XCTAssertNotEqual(carbs.value as? String, old)
        capture("Locked protein")
        tap(app.buttons["weekly.carbs.lock"])
        XCTAssertFalse(app.sliders["weekly.fat.slider"].isEnabled)
        tap(lock)
        XCTAssertTrue(app.sliders["weekly.fat.slider"].isEnabled)
        let fixed = carbs.value as? String
        app.sliders["weekly.fat.slider"].adjust(toNormalizedSliderPosition: 0.25)
        XCTAssertEqual(carbs.value as? String, fixed)
        XCTAssertNotEqual(protein.value as? String, "128")
        let previousProtein = protein.value as? String
        let fat = app.textFields["weekly.fat"]
        tap(fat)
        tap(app.buttons["weekly.clearValue"])
        fat.typeText("70")
        tap(app.buttons["weekly.keyboard.done"])
        XCTAssertEqual(carbs.value as? String, fixed)
        XCTAssertNotEqual(protein.value as? String, previousProtein)
        let calculated = 412.5 - (Double(fixed ?? "") ?? 0)
        XCTAssertEqual(Double(protein.value as? String ?? "") ?? -1, calculated, accuracy: 0.5)
    }

    func testInteractiveTargetsForecastPresetsAndFibre() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES", "-testReviewDue", "YES"]
        app.launch()
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        reveal(app.buttons["weekly.open"], in: app)
        tap(app.buttons["weekly.open"])
        let summary = app.descendants(matching: .any)["forecast.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 6))
        capture("Forecast")
        let plan = app.descendants(matching: .any)["forecast.plan"]
        let planDate = plan.label
        XCTAssertEqual(app.textFields["goal.weeks"].value as? String, "25")
        XCTAssertTrue(summary.label.contains("Fixed intake"), summary.label)
        let original = summary.label
        let energy = app.sliders["targets.energySlider"]
        energy.adjust(toNormalizedSliderPosition: 0.40)
        XCTAssertTrue(summary.label.contains("Moving away"), summary.label)
        XCTAssertFalse(plan.exists)
        XCTAssertEqual(app.textFields["goal.weight"].value as? String, "75")
        XCTAssertNotEqual(app.textFields["goal.pace"].value as? String, "200")
        tap(app.buttons["targets.suggested"])
        XCTAssertEqual(summary.label, original)
        XCTAssertEqual(plan.label, planDate)
        let carb = app.buttons["weekly.highCarb"]
        reveal(carb, in: app)
        tap(carb)
        XCTAssertTrue(app.staticTexts["weekly.carbs.reference"].label.contains("60%"))
        tap(app.buttons["weekly.highProtein"])
        let slider = app.sliders["weekly.protein.slider"]
        scrollToMacros(app)
        reveal(slider, in: app)
        capture("Macro sliders")
        let protein = app.staticTexts["weekly.protein.reference"]
        let previous = protein.label
        slider.adjust(toNormalizedSliderPosition: 0.23)
        XCTAssertNotEqual(protein.label, previous)
        let fibre = app.sliders["weekly.fiber.slider"]
        reveal(fibre, in: app)
        fibre.adjust(toNormalizedSliderPosition: 0.5)
        capture("Custom sliders")
        let grams = app.textFields["weekly.fiber"].value as? String
        XCTAssertNotNil(Double(grams ?? ""))
        tap(app.buttons["weekly.apply"])
        XCTAssertTrue(app.buttons["goal.edit"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["weekly.open"].exists)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        XCTAssertTrue(app.textFields["goal.fiber"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["goal.fiber"].value as? String, grams)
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
        let longRange = app.segmentedControls["weight.range"].buttons["90 days"]
        reveal(longRange, in: app)
        tap(longRange)
        XCTAssertTrue(longRange.isSelected)
        XCTAssertTrue(average.label.contains("81"))
        XCTAssertTrue(chart.label.contains("The vertical line marks today"))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Weight chart with Today marker"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        returnToTop(app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["Lose"])
        enter("2200", into: app.textFields["goal.baseline"])
        tap(app.buttons["goal.save"])
        let target = app.staticTexts["goal.target"]
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        XCTAssertEqual(target.label, "1980 kcal")
    }

    func testSetProteinPerKiloFromOverview() {
        let app = launch()
        tap(app.buttons["overview.weight.log"])
        enter("80", into: app.textFields["weight.value"])
        tap(app.buttons["weight.save"])
        reveal(app.buttons["overview.setMacroTargets"], in: app)
        tap(app.buttons["overview.setMacroTargets"])
        tap(app.buttons["weekly.protein.unit"])
        tap(app.buttons["weekly.protein.kg"])
        enter("1.8", into: app.textFields["weekly.protein.rate"])
        if app.buttons["weekly.keyboard.done"].exists { tap(app.buttons["weekly.keyboard.done"]) }
        let basis = app.descendants(matching: .any)["weekly.protein.reference"]
        XCTAssertTrue(basis.label.contains("80 kg"))
        XCTAssertTrue(basis.label.contains("144 g/day"))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Protein per kilo"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        tap(app.buttons["weekly.apply"])
        app.terminate()
        app.launch()
        let protein = app.descendants(matching: .any)["overview.today.protein"]
        XCTAssertTrue(protein.waitForExistence(timeout: 8))
        XCTAssertTrue(protein.label.contains("of 144 g"))
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        XCTAssertEqual(app.textFields["goal.protein"].value as? String, "144")
        XCTAssertTrue(app.staticTexts["goal.protein.reference"].label.contains("1.80 g/kg"))
    }

    func testDailyMacroTargetsPersistWithoutBackfillingEarlierDates() {
        let app = launch()
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        for (field, value) in [("protein", "160"), ("fat", "60,5"), ("carbs", "220")] {
            let input = app.textFields["goal." + field]
            reveal(input, in: app)
            enter(value, into: input)
        }
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["goal.save"])
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["overview.date.calendar"].waitForExistence(timeout: 8))
        for (field, value) in [("protein", "160"), ("fat", "61"), ("carbs", "220"), ("fiber", "30")] {
            let nutrient = app.descendants(matching: .any)["overview.today." + field]
            XCTAssertTrue(nutrient.label.contains("of " + value + " g"))
            XCTAssertTrue(nutrient.label.contains("0 of "), "An empty day starts at zero")
        }
        tap(app.buttons["overview.date.previous"])
        XCTAssertFalse(app.descendants(matching: .any)["overview.today.protein"].exists)
        tap(app.buttons["overview.date.today"])
        XCTAssertTrue(app.descendants(matching: .any)["overview.today.protein"].label.contains("of 160 g"))
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        let protein = app.textFields["goal.protein"]
        reveal(protein, in: app)
        XCTAssertEqual(protein.value as? String, "160")
        XCTAssertEqual(app.textFields["goal.fat"].value as? String, "61")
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

    func testWeeklyReviewAppliesTargetsAndKeepPreservesThem() {
        let app = launch()
        func startReviewDay() {
            app.terminate()
            let original = app.launchArguments
            app.launchArguments = original + ["-testReviewDue", "YES"]
            app.launch()
            app.launchArguments = original
            XCTAssertTrue(app.buttons["weekly.open"].waitForExistence(timeout: 8))
        }
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        enter("2200", into: app.textFields["goal.baseline"])
        tap(app.buttons["goal.save"])
        XCTAssertTrue(app.staticTexts["goal.target"].waitForExistence(timeout: 8))
        startReviewDay()
        tap(app.buttons["weekly.open"])
        XCTAssertEqual(app.textFields["weekly.calories"].value as? String, "2200")
        tap(app.textFields["weekly.calories"])
        tap(app.buttons["weekly.clearValue"])
        app.textFields["weekly.calories"].typeText("2400")
        for (field, value) in [("protein", "160"), ("fat", "80"), ("carbs", "260"), ("fiber", "30")] {
            let input = app.textFields["weekly." + field]
            tap(app.buttons["weekly.nextField"])
            tap(app.buttons["weekly.clearValue"])
            input.typeText(value)
        }
        tap(app.buttons["weekly.keyboard.done"])
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Weekly review current and proposed targets"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertTrue(app.buttons["weekly.apply"].isEnabled)
        tap(app.buttons["weekly.apply"])
        XCTAssertTrue(app.staticTexts["goal.target"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["goal.target"].label, "2400 kcal")
        XCTAssertFalse(app.buttons["weekly.open"].exists)

        manualEntry(in: app)
        enter("Budget lunch", into: app.textFields["food.name"])
        reveal(app.textFields["food.kcal"], in: app)
        enter("800", into: app.textFields["food.kcal"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        XCTAssertTrue(app.descendants(matching: .any)["food.budget"].label.contains("1,600"))
        tap(app.buttons["food.save"])
        tab("Overview", in: app)
        returnToTop(app)
        let mode = app.segmentedControls["overview.mode"]
        tap(mode.buttons["Remaining"])
        let remaining = app.descendants(matching: .any)["overview.remaining.energy"]
        XCTAssertTrue(remaining.waitForExistence(timeout: 8))
        XCTAssertTrue(remaining.label.contains("1,600"))
        tap(mode.buttons["Consumed"])
        startReviewDay()
        let openedAt = Date()
        tap(app.buttons["weekly.open"])
        XCTAssertEqual(app.textFields["weekly.calories"].value as? String, "2400")
        replace("2000", in: app.textFields["weekly.calories"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["weekly.keep"])
        if !Calendar.current.isDateInToday(openedAt), app.staticTexts["weekly.error"].exists {
            // A review opened before midnight can require fresh confirmation.
            tap(app.buttons["Close"])
            startReviewDay()
            tap(app.buttons["weekly.open"])
            XCTAssertEqual(app.textFields["weekly.calories"].value as? String, "2400")
            tap(app.buttons["weekly.keep"])
        }
        XCTAssertTrue(app.buttons["goal.edit"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["weekly.open"].exists)
        XCTAssertFalse(app.buttons["weekly.keep"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["goal.target"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["goal.target"].label, "2400 kcal")
        XCTAssertFalse(app.buttons["weekly.open"].exists)
        returnToTop(app)
        XCTAssertTrue(app.descendants(matching: .any)["overview.today.protein"].label.contains("of 160 g"))
    }

    func testRecentFoodRepeatsWithIndependentPortionWithoutSigningIn() {
        let app = launch()
        manualEntry(in: app)
        enter("Reusable toast", into: app.textFields["food.name"])
        reveal(app.textFields["food.kcal"], in: app)
        enter("400", into: app.textFields["food.kcal"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["food.save"])
        tab("Add", in: app)
        tap(app.buttons["scan.recent"])
        enter("toast", into: app.textFields["recent.search"])
        tap(app.buttons["recent.favourite"].firstMatch)
        tap(app.buttons["recent.food"].firstMatch)
        tap(app.buttons["food.half"])
        tap(app.buttons["food.save"])
        let entries = app.buttons.matching(identifier: "diary.food")
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(entries.count, 2)
        let labels = entries.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains { $0.contains("400") })
        XCTAssertTrue(labels.contains { $0.contains("200") })
        app.terminate()
        app.launch()
        tab("Diary", in: app)
        XCTAssertEqual(entries.count, 2)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Original food and independent half portion"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        tab("Add", in: app)
        tap(app.buttons["scan.favourite"].firstMatch)
        XCTAssertEqual(app.textFields["food.name"].value as? String, "Reusable toast")
        XCTAssertTrue(app.buttons["food.save"].label.contains("400"))
    }

    func testResumePhotoDraftForOriginalDayAndChangeDateBeforeLogging() {
        let app = launch()
        tap(app.buttons["overview.date.previous"])
        tap(app.buttons["overview.food"])
        let original = app.buttons["scan.day"].label
        #if targetEnvironment(simulator)
        reveal(app.buttons["scan.sample"], in: app)
        tap(app.buttons["scan.sample"])
        #endif
        for _ in 0..<5 where !app.textFields["scan.note"].isHittable { app.swipeDown() }
        enter("Half the order", into: app.textFields["scan.note"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        app.terminate()
        app.launch()
        tab("Add", in: app)
        tap(app.buttons["scan.resume"])
        XCTAssertEqual(app.buttons["scan.day"].label, original)
        XCTAssertEqual(app.textFields["scan.note"].value as? String, "Half the order")
        #if targetEnvironment(simulator)
        XCTAssertTrue(app.buttons["scan.removePhoto"].exists)
        tap(app.buttons["scan.previewPhoto"])
        XCTAssertTrue(app.images["scan.preview"].waitForExistence(timeout: 8))
        tap(app.buttons["scan.previewClose"])
        #endif
        tap(app.buttons["scan.day"])
        tap(app.buttons["scan.picker.today"])
        XCTAssertNotEqual(app.buttons["scan.day"].label, original)
        tab("Diary", in: app)
        XCTAssertFalse(app.buttons["diary.food"].exists)
    }

    func testMoveHistoricalFoodAndEditPortionWithoutDuplicatingIt() {
        let app = launch()
        tab("Add", in: app)
        enter("Unfinished dinner", into: app.textFields["scan.note"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tab("Diary", in: app)
        tap(app.buttons["diary.date.previous"])
        let yesterday = app.buttons["diary.calendar"].value as? String
        manualEntry(in: app)
        enter("Lunch", into: app.textFields["food.name"])
        enter("600", into: app.textFields["food.kcal"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["food.save"])
        tap(app.buttons["diary.food"])
        tap(app.buttons["scan.day"])
        tap(app.buttons["scan.picker.today"])
        tap(app.buttons["food.half"])
        XCTAssertTrue(app.buttons["food.save"].label.contains("Move to"))
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["diary.food"].label.contains("300"))
        XCTAssertEqual(app.buttons["diary.calendar"].value as? String, dayKey(Date()))
        tap(app.buttons["diary.date.previous"])
        XCTAssertEqual(app.buttons["diary.calendar"].value as? String, yesterday)
        XCTAssertFalse(app.buttons["diary.food"].exists)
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

extension RitmUITests {
    func testIngredientCorrectionFlow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testCorrection", "YES"]
        app.launch()
        let save = app.buttons["food.save"]
        let ingredient = app.descendants(matching: .any)["food.ingredient.0"]

        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }

        func checkIngredient(_ name: String, kcal: Int) {
            if !ingredient.exists {
                let disclosure = app.buttons["food.ingredients"]
                reveal(disclosure, in: app)
                tap(disclosure)
            }
            reveal(ingredient, in: app)
            XCTAssertTrue(ingredient.label.contains(name), ingredient.label)
            XCTAssertTrue(ingredient.label.contains("\(kcal) kcal"), ingredient.label)
        }

        tab("Add", in: app)
        tap(app.buttons["scan.resume"])
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertEqual(app.textFields["food.name"].value as? String, "Ham and cheese wrap")
        XCTAssertTrue(save.label.contains("730 kcal"), save.label)
        tap(app.buttons["food.half"])
        XCTAssertTrue(save.label.contains("365 kcal"), save.label)
        checkIngredient("Flour tortilla", kcal: 180)
        capture("Ingredient breakdown")

        let correct = app.buttons["food.correct"]
        reveal(correct, in: app)
        tap(correct)
        enter("It was a high-protein tortilla", into: app.descendants(matching: .any)["correction.comment"])
        capture("Correction sheet")
        tap(app.buttons["correction.submit"])
        let corrected = app.buttons.matching(identifier: "food.save")
            .matching(NSPredicate(format: "label CONTAINS %@", "345 kcal")).firstMatch
        XCTAssertTrue(corrected.waitForExistence(timeout: 8))
        checkIngredient("High-protein tortilla", kcal: 160)
        capture("Corrected wrap")

        app.terminate()
        app.launch()
        tab("Add", in: app)
        tap(app.buttons["scan.resume"])
        XCTAssertTrue(corrected.waitForExistence(timeout: 8))
        checkIngredient("High-protein tortilla", kcal: 160)
    }

    func testPartOfShareboxWithoutDips() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testOrder", "YES", "-testBox", "YES"]
        app.launch()
        tab("Add", in: app)
        tap(app.buttons["scan.resume"])
        tap(app.buttons.matching(identifier: "food.include").firstMatch)
        tap(app.buttons.matching(identifier: "food.details").firstMatch)
        let pieces = app.buttons["food.unit.piece"]
        reveal(pieces, in: app)
        tap(pieces)
        let quantity = app.textFields["food.quantity"]
        XCTAssertEqual(quantity.value as? String, "20")
        tap(quantity)
        tap(app.buttons["food.quantity.clear"])
        quantity.typeText("6")
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.label.contains("1 of 3") && save.label.contains("261 kcal"))
        tap(app.buttons["food.unit.serving"])
        XCTAssertEqual(quantity.value as? String, "0.3")
        tap(pieces)
        let snapshot = XCTAttachment(screenshot: app.screenshot())
        snapshot.name = "Six of twenty pieces"
        snapshot.lifetime = .keepAlways
        add(snapshot)
        tap(save)
        let food = app.buttons["diary.food"]
        XCTAssertTrue(food.waitForExistence(timeout: 8))
        XCTAssertTrue(food.label.contains("6 pieces"))
        XCTAssertTrue(app.buttons["diary.day." + dayKey(Date())].isHittable)
    }

    func testSharedOrderSelectionAndPortionPersistWithoutLoggingUnselectedItems() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testOrder", "YES"]
        app.launch()
        tab("Add", in: app)
        tap(app.buttons["scan.resume"])
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(save.label.contains("0 of 3"))
        let all = app.buttons["food.selectAll"]
        tap(all)
        XCTAssertTrue(save.label.contains("3 of 3"))
        XCTAssertFalse(save.isEnabled, "The dip has no calorie data")
        XCTAssertTrue(app.buttons["food.fixSelected"].exists)
        tap(all)
        XCTAssertTrue(save.label.contains("0 of 3"))
        tap(all)

        let selections = app.buttons.matching(identifier: "food.include")
        let dip = selections.matching(NSPredicate(format: "label CONTAINS[c] %@", "Dip")).firstMatch
        reveal(dip, in: app)
        tap(dip)
        XCTAssertTrue(save.isEnabled, "An excluded food must not block the rest of the order")
        XCTAssertTrue(save.label.contains("2 of 3"))
        let details = app.buttons.matching(identifier: "food.details").firstMatch
        reveal(details, in: app)
        tap(details)
        let quantity = app.textFields["food.quantity"]
        reveal(quantity, in: app)
        XCTAssertEqual(quantity.value as? String, "2")
        tap(quantity)
        tap(app.buttons["food.quantity.clear"])
        quantity.typeText("1")
        XCTAssertEqual(quantity.value as? String, "1")
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        XCTAssertTrue(save.label.contains("800 kcal"))
        tab("Diary", in: app)
        XCTAssertFalse(app.buttons["diary.food"].exists)
        app.terminate()
        app.launch()
        tab("Add", in: app)
        tap(app.buttons["scan.resume"])
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertTrue(save.label.contains("2 of 3"))
        XCTAssertTrue(save.label.contains("800 kcal"))
        XCTAssertFalse(dip.isSelected)
        let order = XCTAttachment(screenshot: app.screenshot())
        order.name = "Shared order with two foods selected"
        order.lifetime = .keepAlways
        add(order)
        tap(save)
        let entries = app.buttons.matching(identifier: "diary.food")
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(entries.count, 2)
        let labels = entries.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains { $0.contains("Burger") && $0.contains("480") })
        XCTAssertTrue(labels.contains { $0.contains("Fries") && $0.contains("320") })
        tab("Overview", in: app)
        reveal(app.buttons["overview.moreNutrition"], in: app)
        tap(app.buttons["overview.moreNutrition"])
        let sodium = app.descendants(matching: .any)["overview.today.sodium"]
        XCTAssertTrue(sodium.waitForExistence(timeout: 8))
        XCTAssertTrue(sodium.label.contains("600 mg"))
        XCTAssertTrue(sodium.label.contains("1 of 2"))
        app.terminate()
        app.launch()
        tab("Add", in: app)
        XCTAssertTrue(app.buttons["scan.manual"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["scan.resume"].exists)
    }

    func testManualExtraNutrientsScaleAndShowSaltEquivalent() {
        let app = launch()
        manualEntry(in: app)
        enter("Tomato soup", into: app.textFields["food.name"])
        reveal(app.textFields["food.kcal"], in: app)
        enter("240", into: app.textFields["food.kcal"])
        reveal(app.buttons["food.moreEditor"], in: app)
        tap(app.buttons["food.moreEditor"])
        for (id, value) in [("saturatedFat", "0"), ("sugars", "6"), ("salt", "2")] {
            let field = app.textFields["food." + id]
            reveal(field, in: app)
            enter(value, into: field)
        }
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        XCTAssertEqual(app.textFields["food.sodium"].value as? String, "800")
        let carbs = app.textFields["food.carbs"]
        reveal(carbs, in: app)
        enter("1", into: carbs)
        let warning = app.descendants(matching: .any)["food.nutrientWarning"]
        XCTAssertTrue(warning.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["food.save"].isEnabled)
        carbs.typeText("0")
        XCTAssertFalse(warning.exists)
        reveal(app.buttons["food.half"], in: app)
        tap(app.buttons["food.half"])
        reveal(app.buttons["food.moreNutrition"], in: app)
        tap(app.buttons["food.moreNutrition"])
        let scaled = app.descendants(matching: .any)["food.consumed.sodium"]
        XCTAssertTrue(scaled.waitForExistence(timeout: 8))
        XCTAssertTrue(scaled.label.contains("400 mg"))
        XCTAssertTrue(scaled.label.contains("1 g salt"))
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        tab("Overview", in: app)
        reveal(app.buttons["overview.moreNutrition"], in: app)
        tap(app.buttons["overview.moreNutrition"])
        for (id, value) in [("saturatedFat", "0 g"), ("sugars", "3 g"), ("sodium", "400 mg")] {
            let row = app.descendants(matching: .any)["overview.today." + id]
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            XCTAssertTrue(row.label.contains(value), row.label)
        }
        reveal(app.descendants(matching: .any)["overview.today.sodium"], in: app)
        let daily = XCTAttachment(screenshot: app.screenshot())
        daily.name = "Optional nutrient totals and salt equivalent"
        daily.lifetime = .keepAlways
        add(daily)
    }
}

extension RitmUITests {
    func testStartWithZeroAndUseWeeklySuggestion() {
        let app = launch()
        let energy = app.staticTexts["overview.today.energy"]
        XCTAssertTrue(energy.waitForExistence(timeout: 8))
        XCTAssertEqual(energy.label, "0 kcal")
        let protein = app.descendants(matching: .any)["overview.today.protein"]
        XCTAssertTrue(protein.label.contains("0 g"))
        tap(app.buttons["overview.weight.log"])
        enter("80", into: app.textFields["weight.value"])
        tap(app.buttons["weight.save"])
        reveal(app.buttons["overview.setMacroTargets"], in: app)
        tap(app.buttons["overview.setMacroTargets"])
        enter("2200", into: app.textFields["weekly.calories"])
        tap(app.buttons["weekly.keyboard.done"])
        let use = app.buttons["weekly.useMacros"]
        reveal(use, in: app)
        tap(use)
        XCTAssertEqual(app.textFields["weekly.protein"].value as? String, "128")
        XCTAssertTrue(app.staticTexts["weekly.protein.reference"].label.contains("1.60 g/kg"))
        XCTAssertEqual(app.textFields["weekly.fat"].value as? String, "73")
        let carbs = app.textFields["weekly.carbs"]
        if !carbs.exists { reveal(carbs, in: app) }
        XCTAssertEqual(carbs.value as? String, "257")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Suggested macros"
        shot.lifetime = .keepAlways
        add(shot)
        tap(app.buttons["weekly.apply"])
        XCTAssertTrue(energy.waitForExistence(timeout: 8))
        XCTAssertTrue(protein.label.contains("0 of 128 g"))
        XCTAssertTrue(app.descendants(matching: .any)["overview.today.fat"].label.contains("0 of 73 g"))
        XCTAssertTrue(app.descendants(matching: .any)["overview.today.carbs"].label.contains("0 of 257 g"))
        let zero = XCTAttachment(screenshot: app.screenshot())
        zero.name = "Zero today"
        zero.lifetime = .keepAlways
        add(zero)
        app.terminate()
        app.launch()
        XCTAssertTrue(protein.waitForExistence(timeout: 8))
        XCTAssertTrue(protein.label.contains("0 of 128 g"))
    }

    func testGoalSuggestionUsesCalorieGoalWithNoWeight() {
        let app = launch()
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["Lose"])
        enter("2200", into: app.textFields["goal.baseline"])
        tap(app.buttons["goal.keyboard.done"])
        let use = app.buttons["goal.useMacros"]
        reveal(use, in: app)
        tap(use)
        XCTAssertEqual(app.textFields["goal.protein"].value as? String, "99")
        XCTAssertEqual(app.textFields["goal.fat"].value as? String, "66")
        let carbs = app.textFields["goal.carbs"]
        reveal(carbs, in: app)
        XCTAssertEqual(carbs.value as? String, "248")
        tap(app.buttons["goal.save"])
        let protein = app.descendants(matching: .any)["overview.today.protein"]
        XCTAssertTrue(protein.waitForExistence(timeout: 8))
        XCTAssertTrue(protein.label.contains("0 of 99 g"))
    }
}
