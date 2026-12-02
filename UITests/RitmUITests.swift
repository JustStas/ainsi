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

    func testManualEntry() {
        let app = launch()
        tap(app.buttons["diary.manual"])
        enter("Toast", into: app.textFields["food.name"])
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
        XCTAssertTrue(app.buttons["diary.manual"].waitForExistence(timeout: 8))
    }

    func testWeightAndGoal() {
        let app = launch()
        tap(app.buttons["tab.progress"])
        tap(app.buttons["weight.add"])
        enter("81", into: app.textFields["weight.value"])
        tap(app.buttons["weight.save"])
        XCTAssertTrue(app.staticTexts["81,0 кг"].firstMatch.waitForExistence(timeout: 8))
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
        tap(app.buttons["diary.scan"])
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
        tap(app.buttons["diary.scan"])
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
            let calories = app.textFields.matching(identifier: "food.kcal").element(boundBy: n)
            XCTAssertGreaterThan(try XCTUnwrap(Double((calories.value as? String ?? "").replacingOccurrences(of: ",", with: "."))), 0)
        }
        tap(save)
        XCTAssertTrue(app.buttons["diary.food"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.food").count, 2)
    }
}
