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
        if app.keyboards.firstMatch.exists, app.buttons["Готово"].isHittable {
            app.buttons["Готово"].tap()
        }
        for _ in 0..<8 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }

    private func manualEntry(in app: XCUIApplication) {
        tab("Добавить", in: app)
        let manual = app.buttons["scan.manual"]
        reveal(manual, in: app)
        tap(manual)
    }

    func testThreePagesAndPortionConversionPreserveCalories() {
        let app = launch()
        XCTAssertTrue(app.tabBars.buttons["Обзор"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.tabBars.buttons.count, 3)
        tab("Добавить", in: app)
        let manual = app.buttons["scan.manual"]
        reveal(manual, in: app)
        tap(manual)
        enter("Бургер", into: app.textFields["food.name"])
        let calories = app.textFields["food.kcal"]
        reveal(calories, in: app)
        enter("800", into: calories)
        if app.buttons["Готово"].exists { app.buttons["Готово"].tap() }
        app.swipeDown()
        tap(app.buttons["food.measurements"])
        enter("320", into: app.textFields["food.servingGrams"])
        if app.buttons["Готово"].exists { app.buttons["Готово"].tap() }
        tap(app.buttons["food.half"])
        tap(app.buttons["food.unit.grams"])
        XCTAssertEqual(app.textFields["food.quantity"].value as? String, "160")
        tap(app.buttons["food.unit.hundredGrams"])
        XCTAssertEqual(app.textFields["food.quantity"].value as? String, "1,6")
        tap(app.buttons["food.unit.serving"])
        XCTAssertEqual(app.textFields["food.quantity"].value as? String, "0,5")
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["diary.food"].label.contains("400"))
        tab("Обзор", in: app)
        XCTAssertTrue(app.staticTexts["overview.today.energy"].waitForExistence(timeout: 8))
    }

    func testHistoricalDayAndDescriptionSurviveTabChanges() {
        let app = launch()
        tab("Дневник", in: app)
        tap(app.buttons["diary.week.previous"])
        tab("Добавить", in: app)
        enter("Овсянка с бананом", into: app.textFields["scan.note"])
        if app.buttons["Готово"].exists { app.buttons["Готово"].tap() }
        let selectedDay = app.staticTexts["scan.day"].label
        tab("Обзор", in: app)
        tab("Добавить", in: app)
        XCTAssertEqual(app.textFields["scan.note"].value as? String, "Овсянка с бананом")
        XCTAssertEqual(app.staticTexts["scan.day"].label, selectedDay)
        let manual = app.buttons["scan.manual"]
        reveal(manual, in: app)
        tap(manual)
        enter("Historical meal", into: app.textFields["food.name"])
        let calories = app.textFields["food.kcal"]
        reveal(calories, in: app)
        enter("300", into: calories)
        if app.buttons["Готово"].exists { app.buttons["Готово"].tap() }
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["diary.food"].label.contains("Historical meal"))
        tab("Добавить", in: app)
        XCTAssertEqual(app.textFields["scan.note"].value as? String, "Овсянка с бананом")
        tab("Обзор", in: app)
        XCTAssertTrue(app.staticTexts["overview.today.energy"].label.contains("300"))
        tab("Дневник", in: app)
        tap(app.buttons["diary.week.next"])
        XCTAssertFalse(app.buttons["diary.food"].exists)
    }

    func testManualEntry() {
        let app = launch()
        manualEntry(in: app)
        enter("Toast", into: app.textFields["food.name"])
        reveal(app.textFields["food.kcal"], in: app)
        enter("320", into: app.textFields["food.kcal"])
        if app.buttons["Готово"].exists { app.buttons["Готово"].tap() }
        tap(app.buttons["food.save"])
        let row = app.buttons["diary.food"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("320"))
        let complete = app.buttons["diary.complete"]
        tap(complete)
        XCTAssertTrue(complete.label.contains("полностью"))
        app.terminate()
        app.launch()
        tab("Дневник", in: app)
        tap(row)
        tap(app.buttons["food.half"])
        tap(app.buttons["food.save"])
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("160"))
        XCTAssertFalse(complete.label.contains("полностью"))
    }

    func testHealthSettingsAreOptIn() {
        let app = launch()
        tap(app.buttons["diary.health"])
        let backupNotice = app.staticTexts["health.backupNotice"]
        XCTAssertTrue(backupNotice.waitForExistence(timeout: 8))
        XCTAssertTrue(backupNotice.label.contains("весь дневник"))
        XCTAssertTrue(backupNotice.label.contains("после отключения"))
        XCTAssertTrue(app.switches["health.readWeight"].exists)
        let connect = app.buttons["health.connect"]
        for _ in 0..<4 where !connect.isHittable { app.swipeUp() }
        XCTAssertTrue(connect.isHittable)
        XCTAssertTrue(app.switches["health.writeNutrition"].exists)
        XCTAssertFalse(app.buttons["health.sync"].exists)
        tap(app.buttons["health.close"])
        XCTAssertTrue(app.tabBars.buttons["Обзор"].waitForExistence(timeout: 8))
    }

    func testWeightAndGoal() {
        let app = launch()
        reveal(app.buttons["weight.add"], in: app)
        tap(app.buttons["weight.add"])
        enter("81", into: app.textFields["weight.value"])
        tap(app.buttons["weight.save"])
        XCTAssertTrue(app.staticTexts["81,0 кг"].firstMatch.waitForExistence(timeout: 8))
        let average = app.staticTexts["weight.average"]
        XCTAssertTrue(average.waitForExistence(timeout: 8))
        XCTAssertTrue(average.label.contains("81"))
        XCTAssertTrue(app.staticTexts["weight.chart.legend"].exists)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["Снизить"])
        enter("2200", into: app.textFields["goal.baseline"])
        tap(app.buttons["goal.save"])
        let target = app.staticTexts["goal.target"]
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        XCTAssertEqual(target.label, "1980 ккал")
    }

    func testNearby() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE"] == "1",
                          "Requires location permission and a simulated location in London.")
        let app = launch()
        tab("Добавить", in: app)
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
        XCTAssertTrue(app.buttons["scan.country"].label.contains("Великобритания"))
    }

    func testLiveOrder() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_AI"] == "1",
                          "Requires prior sign-in with ChatGPT and consumes plan usage.")
        let app = launch()
        tab("Добавить", in: app)
        reveal(app.buttons["scan.sample"], in: app)
        tap(app.buttons["scan.sample"])
        tap(app.buttons["scan.analyze"])
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 240))
        let searched = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Веб-поиск выполнен.")).firstMatch
        XCTAssertTrue(searched.exists, "A branded order must invoke live web search")
        let snapshot = XCTAttachment(screenshot: app.screenshot())
        snapshot.name = "Проверка заказа McDonald’s UK"
        snapshot.lifetime = .keepAlways
        add(snapshot)
        let sources = app.descendants(matching: .any).matching(identifier: "food.source")
        XCTAssertEqual(sources.count, 2)
        for n in 0..<2 {
            XCTAssertTrue(sources.element(boundBy: n).label.contains("Сверено с сайтом"))
            let calories = app.staticTexts.matching(identifier: "food.consumedCalories").element(boundBy: n)
            let numeric = calories.label.components(separatedBy: " ").first ?? ""
            XCTAssertGreaterThan(try XCTUnwrap(Double(numeric.replacingOccurrences(of: ",", with: "."))), 0)
        }
        tap(save)
        XCTAssertTrue(app.buttons["diary.food"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.food").count, 2)
    }
}
