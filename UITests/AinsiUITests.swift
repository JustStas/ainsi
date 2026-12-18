import XCTest

final class AinsiUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString]
        app.launch()
        return app
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: 8), file: file, line: line)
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

    private func replaceNutrient(_ value: String, in element: XCUIElement) {
        tap(element)
        // Select the entire value regardless of text alignment or initial caret position.
        element.typeKey("a", modifierFlags: .command)
        element.typeText(value)
        XCTAssertEqual(element.value as? String, value)
    }

    private func returnToTop(_ app: XCUIApplication) {
        for _ in 0..<8 where !app.collectionViews["date.days"].isHittable { app.swipeDown() }
    }

    private func tab(_ label: String, in app: XCUIApplication) {
        tap(app.buttons[label])
        if label == "Add" { tap(app.buttons["add.food"]) }
    }

    // Opening through the system preserves the running process and unsaved editor.
    // XCUIApplication.open is used separately below to test a cold start.
    func testWidgetLinksUseTodayAndKeepTheCurrentEditor() {
        let app = launch()
        selectDay(-1, in: app)
        XCUIDevice.shared.system.open(URL(string: "ainsi://widget/water")!)
        let amount = app.textFields["water.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        let today = Date().formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Locale(identifier: "en_GB")))
        XCTAssertEqual(app.buttons["water.date"].label, "Logging for " + today)
        replace("325", in: amount)
        XCUIDevice.shared.system.open(URL(string: "ainsi://widget/weight")!)
        XCTAssertEqual(amount.value as? String, "325")
        tap(app.buttons["Cancel"])
        let date = app.buttons["weight.date"]
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        XCTAssertEqual(date.value as? String, dayKey(Date()))
        tap(app.buttons["Cancel"])
        XCTAssertTrue(dayButton(0, in: app).wait(for: \.isSelected, toEqual: true, timeout: 4))
        XCTAssertFalse(app.buttons["diary.water.entry"].exists)

        XCUIDevice.shared.system.open(URL(string: "ainsi://widget/progress")!)
        XCTAssertTrue(app.buttons["Progress"].wait(for: \.isSelected, toEqual: true, timeout: 4))
        XCUIDevice.shared.system.open(URL(string: "ainsi://widget/today")!)
        XCTAssertTrue(app.buttons["Today"].wait(for: \.isSelected, toEqual: true, timeout: 4))
    }

    func testWidgetScannerKeepsYesterdayDraftAndStartsFreshToday() {
        let app = launch()
        selectDay(-1, in: app)
        tab("Add", in: app)
        let note = app.textViews["scan.note"]
        enter("Earlier breakfast", into: note)
        XCTAssertEqual(note.value as? String, "Earlier breakfast")
        let previous = app.buttons["scan.day"].label
        XCUIDevice.shared.system.open(URL(string: "ainsi://widget/scan")!)
        XCTAssertTrue(app.textFields["barcode.input"].waitForExistence(timeout: 5))
        tap(app.buttons["barcode.cancel"])
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertNotEqual(app.buttons["scan.day"].label, previous)
        XCTAssertNotEqual(note.value as? String, "Earlier breakfast")
        openDraft(in: app, dayOffset: -1)
        XCTAssertEqual(note.value as? String, "Earlier breakfast")
        XCTAssertEqual(app.buttons["scan.day"].label, previous)
    }

    #if targetEnvironment(simulator)
    func testWidgetPhotoOpensTodayAndCancelsWithoutSaving() {
        let app = launch()
        selectDay(-1, in: app)
        XCUIDevice.shared.system.open(URL(string: "ainsi://widget/photo")!)
        // Dismiss the native camera without capturing an image. The iOS 26
        // simulator presents an icon-only close button instead of Cancel.
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permission.waitForExistence(timeout: 1), permission.label.localizedCaseInsensitiveContains("camera") {
            permission.buttons.firstMatch.tap()
        }
        let cancel = app.buttons["Cancel"].firstMatch
        let close = app.buttons["Close"].firstMatch
        if cancel.waitForExistence(timeout: 2) {
            cancel.tap()
        } else if close.exists && close.isHittable {
            close.tap()
        } else if !app.buttons["scan.photos"].isHittable {
            snapshot(app, "Camera opened from widget")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.145, dy: 0.935)).tap()
        }
        let date = app.buttons["scan.day"]
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        let today = Date().formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB")))
        XCTAssertEqual(date.label, "Logging for " + today)
        XCTAssertTrue(app.buttons["scan.photos"].isEnabled)
        XCTAssertTrue(app.buttons["scan.photos"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        tap(app.buttons["scan.close"])
        XCTAssertTrue(dayButton(0, in: app).wait(for: \.isSelected, toEqual: true, timeout: 4))
        XCTAssertFalse(app.buttons["diary.draft"].exists)
    }
    #endif

    func testWidgetLinkWaitsForFirstLaunchSetup() {
        let app = firstLaunchApp()
        app.open(URL(string: "ainsi://widget/weight")!)
        XCTAssertFalse(app.textFields["weight.value"].exists)
        acceptNotices(app)
        tap(app.buttons["onboarding.logOnly"])
        XCTAssertTrue(app.textFields["weight.value"].waitForExistence(timeout: 5))
    }

    func testAddFanClosesAndReopensOnTheSameTab() {
        let app = launch()
        tab("Today", in: app)
        let add = app.buttons["Add"]
        let close = app.buttons["Close"]
        let food = app.buttons["add.food"]
        let water = app.buttons["add.water"]
        let weight = app.buttons["add.weight"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        let original = add.frame
        XCTAssertFalse(original.isEmpty)
        let point = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: original.midX, dy: original.midY))
        snapshot(app, "Closed Add tab")
        point.tap()
        XCTAssertTrue(water.waitForExistence(timeout: 4))
        XCTAssertTrue(food.exists)
        XCTAssertTrue(weight.isHittable)
        snapshot(app, "Expanded Add tab")
        XCTAssertTrue(close.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(add.exists)
        // A side rail can expose individual buttons without a TabBar ancestor.
        for label in ["Today", "Progress", "Score", "Close"] {
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", label)).count, 1)
        }
        XCTAssertEqual(close.frame.midX, original.midX, accuracy: 1, "Add \(original), Close \(close.frame)")
        XCTAssertEqual(close.frame.midY, original.midY, accuracy: 1, "Add \(original), Close \(close.frame)")
        XCTAssertFalse(food.frame.intersects(close.frame))
        XCTAssertFalse(water.frame.intersects(close.frame))
        XCTAssertFalse(weight.frame.intersects(close.frame))
        XCTAssertEqual(weight.frame.maxX, food.frame.maxX, accuracy: 1)
        XCTAssertLessThanOrEqual(weight.frame.maxY, food.frame.minY)
        XCTAssertFalse(food.frame.intersects(water.frame))
        XCTAssertEqual(food.frame.maxX, water.frame.maxX, accuracy: 1)
        XCTAssertLessThanOrEqual(food.frame.maxY, water.frame.minY)
        point.tap()
        XCTAssertTrue(water.waitForNonExistence(timeout: 3))
        XCTAssertFalse(food.exists)
        XCTAssertFalse(weight.exists)
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Today"].isSelected)
        tap(add)
        XCTAssertTrue(water.waitForExistence(timeout: 4))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).tap()
        XCTAssertTrue(water.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Today"].isSelected)
    }

    func testAddFanRoutesAndDismissal() {
        let app = launch()
        let add = app.buttons["Add"]
        let water = app.buttons["add.water"]
        tap(add)
        tap(water)
        XCTAssertTrue(app.textFields["water.amount"].waitForExistence(timeout: 5))
        tap(app.buttons["Cancel"])
        XCTAssertTrue(app.buttons["Today"].isSelected)
        tab("Score", in: app)
        tap(add)
        XCTAssertTrue(water.waitForExistence(timeout: 4))
        tab("Today", in: app)
        XCTAssertTrue(water.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Today"].isSelected)
        tap(add)
        tap(app.buttons["add.food"])
        XCTAssertTrue(app.buttons["scan.manual"].waitForExistence(timeout: 5))
        XCTAssertFalse(water.exists)
        XCTAssertTrue(add.exists)
    }

    func testAddTabRetainsDraftWhenWaterIsCancelled() {
        let app = launch()
        tab("Add", in: app)
        let note = app.textViews["scan.note"]
        enter("Flat white", into: note)
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        if app.keyboards.firstMatch.exists { app.navigationBars.firstMatch.tap() }
        let add = app.buttons["Add"]
        XCTAssertTrue(add.isSelected)
        tap(add)
        tap(app.buttons["add.water"])
        XCTAssertTrue(app.textFields["water.amount"].waitForExistence(timeout: 4))
        tap(app.buttons["Cancel"])
        XCTAssertTrue(note.waitForExistence(timeout: 4))
        XCTAssertEqual(note.value as? String, "Flat white")
        XCTAssertTrue(add.isSelected)
    }

    func testTodayWaterSheetStaysOpenForCustomVolumeWithFoodInDiary() {
        continueAfterFailure = false
        let app = layoutApp(["testSummary"])
        let summary = app.buttons["hydration.summary"]
        tap(summary)
        replace("325", in: app.textFields["water.amount"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        tap(app.buttons["water.save"])
        XCTAssertTrue(summary.waitForExistence(timeout: 4))
        XCTAssertTrue(summary.label.contains("Water 325 mL"), summary.label)
    }

    func testIndividualWaterEntriesAreEditableAndDeletable() {
        let app = layoutApp([])
        tab("Today", in: app)
        let total = app.buttons["hydration.summary"]
        tap(total)
        replace("1000", in: app.textFields["water.amount"])
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        tap(app.buttons["water.save"])
        tap(total)
        tap(app.buttons["water.preset.250"])
        tap(app.buttons["water.save"])
        tab("Today", in: app)
        let rows = app.buttons.matching(identifier: "diary.water.entry")
        let litre = rows.matching(NSPredicate(format: "label CONTAINS '1000 mL'")).firstMatch
        XCTAssertTrue(litre.waitForExistence(timeout: 4))
        XCTAssertTrue(total.exists)
        XCTAssertEqual(rows.count, 2)
        snapshot(app, "Individual water entries")
        tap(litre)
        XCTAssertEqual(app.textFields["water.amount"].value as? String, "1000")
        tap(app.buttons["water.preset.500"])
        tap(app.buttons["water.save"])
        let half = rows.matching(NSPredicate(format: "label CONTAINS '500 mL'")).firstMatch
        XCTAssertTrue(half.waitForExistence(timeout: 4))
        XCTAssertEqual(rows.count, 2)
        snapshot(app, "Edited water entry")
        tab("Today", in: app)
        XCTAssertTrue(total.waitForExistence(timeout: 4))
        XCTAssertTrue(total.label.contains("750 mL"), total.label)
        tab("Today", in: app)
        XCTAssertTrue(half.waitForExistence(timeout: 4))
        half.swipeLeft()
        tap(app.buttons["diary.water.delete"])
        tap(app.alerts.buttons.matching(identifier: "diary.water.confirmDelete").firstMatch)
        XCTAssertTrue(half.waitForNonExistence(timeout: 4))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("250 mL"))
        tab("Today", in: app)
        XCTAssertTrue(total.waitForExistence(timeout: 4))
        XCTAssertTrue(total.label.contains("250 mL"), total.label)
    }

    func testWaterFanAndDiary() {
        let app = launch()
        tap(app.buttons["Add"])
        XCTAssertTrue(app.buttons["add.food"].waitForExistence(timeout: 3))
        tap(app.buttons["add.water"])
        let volume = app.textFields["water.amount"]
        let save = app.buttons["water.save"]
        replace("0", in: volume)
        XCTAssertFalse(save.isEnabled)
        volume.typeText(XCUIKeyboardKey.delete.rawValue + "400")
        XCTAssertEqual(volume.value as? String, "400")
        XCTAssertTrue(save.isEnabled && save.isHittable)
        snapshot(app, "Add water with custom volume")
        tap(app.buttons["water.preset.500"])
        tap(save)
        tab("Today", in: app)
        let row = app.buttons["hydration.summary"]
        XCTAssertTrue(app.buttons["diary.water.entry"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        XCTAssertTrue(row.label.contains("500 mL of 2000 mL"), row.label)
        XCTAssertTrue(row.label.contains("Water 500 mL"), row.label)
        XCTAssertTrue(row.label.contains("Other drinks 0 mL"), row.label)
        snapshot(app, "Overview fluid progress")
        tap(row)
        tap(app.buttons["water.entry"].firstMatch)
        tap(app.buttons["water.preset.200"])
        XCTAssertEqual(save.label, "Save changes")
        snapshot(app, "Edit water with preset")
        tap(save)
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        XCTAssertTrue(row.label.contains("200 mL"), row.label)
        tap(row)
        tap(app.buttons["water.entry"].firstMatch)
        tap(app.buttons["water.delete"])
        tap(app.buttons["Delete entry"])
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        XCTAssertTrue(row.label.contains("0 mL of 2000 mL"), row.label)
        XCTAssertTrue(row.label.contains("Water 0 mL"), row.label)
    }

    private func openDraft(in app: XCUIApplication, dayOffset: Int? = nil) {
        tab("Today", in: app)
        if let dayOffset { selectDay(dayOffset, in: app) }
        let draft = app.buttons.matching(identifier: "diary.draft").firstMatch
        reveal(draft, in: app)
        tap(draft)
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

    private func lookUpBarcode(_ code: String, in app: XCUIApplication) {
        tab("Add", in: app)
        let scanner = app.buttons["scan.barcode"]
        reveal(scanner, in: app)
        tap(scanner)
        #if targetEnvironment(simulator)
        XCTAssertTrue(app.textFields["barcode.input"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["barcode.torch"].exists)
        #endif
        enter(code, into: app.textFields["barcode.input"])
        tap(app.buttons["barcode.lookup"])
    }

    #if targetEnvironment(simulator)
    func testBarcodeTorchResetsWhenScanningStops() {
        continueAfterFailure = false
        let app = layoutApp(["testBarcodeTorch", "testBarcode"])
        tab("Add", in: app)
        let scanner = app.buttons["scan.barcode"]
        tap(scanner)
        let torch = app.buttons["barcode.torch"]
        func expectTorch(_ value: String, line: UInt = #line) {
            let state = NSPredicate(format: "exists == true AND value == %@", value)
            let match = XCTNSPredicateExpectation(predicate: state, object: torch)
            XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 5), .completed, line: line)
        }
        expectTorch("Off")
        tap(torch)
        expectTorch("On")
        snapshot(app, "Torch-on")
        tap(torch)
        expectTorch("Off")

        tap(torch)
        expectTorch("On")
        tap(app.textFields["barcode.input"])
        XCTAssertTrue(torch.waitForNonExistence(timeout: 4))
        tap(app.buttons["barcode.done"])
        expectTorch("Off")

        tap(torch)
        expectTorch("On")
        XCUIDevice.shared.press(.home)
        app.activate()
        expectTorch("Off")

        tap(torch)
        expectTorch("On")
        tap(app.buttons["barcode.cancel"])
        XCTAssertTrue(torch.waitForNonExistence(timeout: 4))
        tap(scanner)
        expectTorch("Off")
    }
    #endif

    func testBarcodeSkipAnalysisKeepsPortionAndRequiresSeparateSave() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testBarcode", "YES",
                               "-testBarcodeAnalysis", "YES", "-ainsiTestStop", "YES",
                               "-appearancePreferences", "{ mode = dark; background = neutral; }"]
        app.launch()
        lookUpBarcode("4006381333931", in: app)
        let skip = app.buttons["food.skipQuality"]
        let save = app.buttons["food.save"]
        XCTAssertTrue(skip.waitForExistence(timeout: 8))
        XCTAssertEqual(skip.label, "Skip analysis")
        XCTAssertTrue(skip.isHittable)
        XCTAssertTrue(app.staticTexts["food.qualityProgress"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["food.budget"].exists)
        XCTAssertFalse(save.exists)
        snapshot(app, "Barcode analysis")
        let half = app.buttons["food.half"]
        reveal(half, in: app)
        tap(half)
        XCTAssertFalse(save.exists)
        tap(skip)
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.label.contains("Add to diary") && save.label.contains("180 kcal"), save.label)
        XCTAssertFalse(skip.exists)
        XCTAssertFalse(app.staticTexts["food.qualityProgress"].exists)
        snapshot(app, "Barcode after skip")
        tap(save)
        let entries = app.buttons.matching(identifier: "diary.food")
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(entries.firstMatch.label.contains("180"))
    }

    func testBarcodeAnalysisFinishesBeforeOfferingSave() {
        continueAfterFailure = false
        let app = layoutApp(["testBarcode", "testBarcodeAnalysis"])
        lookUpBarcode("4006381333931", in: app)
        let skip = app.buttons["food.skipQuality"]
        let save = app.buttons["food.save"]
        XCTAssertTrue(skip.waitForExistence(timeout: 8))
        XCTAssertFalse(save.exists)
        XCTAssertTrue(save.waitForExistence(timeout: 12))
        XCTAssertFalse(skip.exists)
        XCTAssertFalse(app.buttons["food.estimateQuality"].exists)
        XCTAssertTrue(save.label.contains("Add to diary") && save.label.contains("360 kcal"), save.label)
        snapshot(app, "Barcode analysis complete")
    }

    func testBarcodeReviewSavesHalfAndRescansFullProductOffline() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let diary = ["-testDiary", UUID().uuidString]
        app.launchArguments = diary + ["-testBarcode", "YES"]
        app.launch()
        let code = "4006381333931"
        lookUpBarcode(code, in: app)
        let name = app.textFields["food.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertEqual(name.value as? String, "Test oats")
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.label.contains("360 kcal"))
        let half = app.buttons["food.half"]
        reveal(half, in: app)
        tap(half)
        XCTAssertTrue(save.label.contains("180 kcal"))
        tap(save)
        let entries = app.buttons.matching(identifier: "diary.food")
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(entries.firstMatch.label.contains("180"))

        app.terminate()
        app.launchArguments = diary + ["-testBarcodeOffline", "YES"]
        app.launch()
        lookUpBarcode(code, in: app)
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertEqual(name.value as? String, "Test oats")
        XCTAssertTrue(save.label.contains("360 kcal"))
        tap(save)
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(entries.count, 2, "The second scan must create a new entry.")
        let labels = entries.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains { $0.contains("180") })
        XCTAssertTrue(labels.contains { $0.contains("360") })
    }

    func testBarcodeMissingProductOffersLabelAndRemembersManualEntryOffline() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let diary = ["-testDiary", UUID().uuidString]
        app.launchArguments = diary + ["-testBarcode", "YES"]
        app.launch()
        let code = "5012345678900"
        lookUpBarcode(code, in: app)
        XCTAssertTrue(app.buttons["barcode.label"].waitForExistence(timeout: 8))
        let manual = app.buttons["barcode.manual"]
        reveal(manual, in: app)
        tap(manual)
        let name = app.textFields["food.name"]
        enter("Test crackers", into: name)
        let calories = app.textFields["food.kcal"]
        reveal(calories, in: app)
        enter("245", into: calories)
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["diary.food"].label.contains("Test crackers"))

        app.terminate()
        app.launchArguments = diary + ["-testBarcodeOffline", "YES"]
        app.launch()
        lookUpBarcode(code, in: app)
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertEqual(name.value as? String, "Test crackers")
        XCTAssertTrue(app.buttons["food.save"].label.contains("245 kcal"))
    }

    func testQualityPeriodAndMethod() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testQuality", "YES"]
        app.launch()
        tab("Score", in: app)
        let score = app.buttons["quality.score"]
        XCTAssertTrue(score.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(score.label.contains("7 of 7"))
        XCTAssertFalse(app.descendants(matching: .any)["quality.chart"].exists)
        snapshot(app, "Score dashboard")
        for (period, count) in [("4 weeks", 28), ("3 months", 90), ("1 year", 365)] {
            tap(app.segmentedControls["quality.period"].buttons[period])
            let updated = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                             "quality.score", "14 of \(count)")).firstMatch
            XCTAssertTrue(updated.waitForExistence(timeout: 5), app.debugDescription)
        }
        reveal(app.buttons["quality.info"], in: app)
        tap(app.buttons["quality.info"])
        tap(app.buttons["Done"])
        reveal(app.buttons["quality.more"], in: app)
        tap(app.buttons["quality.more"])
        tap(app.buttons["quality.fish"])
        XCTAssertTrue(app.navigationBars["Fish"].waitForExistence(timeout: 5))
        tap(app.buttons["Done"])
        tab("Today", in: app)
    }

    func testChangingScorePeriodClearsTheDayButKeepsTheChartOpen() {
        continueAfterFailure = false
        let app = layoutApp(["testQuality"])
        tab("Score", in: app)
        let periods = app.segmentedControls["quality.period"]
        tap(app.buttons["quality.score"])
        let chart = app.descendants(matching: .any)["quality.chart"]
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.45)).tap()
        XCTAssertTrue(app.buttons["quality.average"].waitForExistence(timeout: 4))
        tap(periods.buttons["7 days"])
        XCTAssertTrue(app.buttons["quality.average"].exists)
        tap(periods.buttons["1 year"])
        tap(periods.buttons["4 weeks"])
        let average = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                      "quality.score", "14 of 28")).firstMatch
        XCTAssertTrue(average.waitForExistence(timeout: 5))
        XCTAssertTrue(periods.buttons["4 weeks"].isSelected)
        XCTAssertEqual(chart.value as? String, "Period average")
        XCTAssertFalse(app.buttons["quality.average"].exists)
        tap(app.buttons["Add"])
        tap(app.buttons["add.water"])
        let today = Date().formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB")))
        XCTAssertTrue(app.buttons["water.date"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["water.date"].label.contains(today))
    }

    func testAnalyzeAppearsWhenTheMealHasInput() {
        let app = launch()
        tab("Add", in: app)
        let action = app.buttons["scan.analyze"]
        XCTAssertTrue(app.buttons["scan.manual"].waitForExistence(timeout: 8))
        XCTAssertFalse(action.exists)
        enter("Coffee", into: app.textViews["scan.note"])
        XCTAssertTrue(action.waitForExistence(timeout: 3))
        XCTAssertTrue(action.label.contains("Sign in to analyze") || action.label.contains("Analyze meal"))
        snapshot(app, "Meal analysis action")
    }

    #if DEBUG && targetEnvironment(simulator)
    func testMealConsentCancelThenAllowAndRevoke() {
        continueAfterFailure = false
        let app = layoutApp(["ainsiStreamFixture", "testMealConsent"])
        let analyze = app.buttons["scan.analyze"]
        let note = app.textViews["scan.note"]
        let allow = app.buttons["consent.allow"]
        let background = app.switches["consent.background"].firstMatch
        let stop = app.buttons["scan.stop"]
        let switchPoint = CGVector(dx: 0.94, dy: 0.5)

        tab("Add", in: app)
        enter("Lunch", into: note)
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        tap(analyze)
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        XCTAssertFalse(stop.exists)
        XCTAssertTrue(app.staticTexts["Send meal details to OpenAI?"].exists)
        XCTAssertEqual(background.value as? String, "0")
        snapshot(app, "Meal sharing permission")
        background.coordinate(withNormalizedOffset: switchPoint).tap()
        XCTAssertEqual(background.value as? String, "1")
        tap(app.buttons["consent.cancel"])
        XCTAssertTrue(allow.waitForNonExistence(timeout: 4))
        XCTAssertEqual(note.value as? String, "Lunch")
        XCTAssertFalse(stop.exists)

        tap(analyze)
        XCTAssertTrue(background.waitForExistence(timeout: 5))
        XCTAssertEqual(background.value as? String, "0")
        background.coordinate(withNormalizedOffset: switchPoint).tap()
        XCTAssertEqual(background.value as? String, "1")
        tap(allow)
        tap(stop)
        tap(analyze)
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        XCTAssertFalse(allow.exists)
        XCTAssertTrue(app.buttons["food.save"].waitForExistence(timeout: 14))
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons.matching(identifier: "diary.food").firstMatch.waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        tap(app.buttons["settings.open"])
        tapSetting("settings.account", in: app)
        let sharing = app.switches["settings.consent"].firstMatch
        let finish = app.switches["settings.background"].firstMatch
        reveal(finish, in: app)
        XCTAssertEqual(finish.value as? String, "1")
        finish.coordinate(withNormalizedOffset: switchPoint).tap()
        XCTAssertEqual(finish.value as? String, "0")
        finish.coordinate(withNormalizedOffset: switchPoint).tap()
        XCTAssertEqual(finish.value as? String, "1")
        reveal(sharing, in: app)
        XCTAssertEqual(sharing.value as? String, "1")
        sharing.coordinate(withNormalizedOffset: switchPoint).tap()
        XCTAssertEqual(sharing.value as? String, "0")
        XCTAssertEqual(finish.value as? String, "0")
        XCTAssertFalse(finish.isEnabled)
        backToSettings(from: "ChatGPT", in: app)
        tap(app.buttons["settings.close"])

        tab("Add", in: app)
        enter("Dinner", into: note)
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        tap(analyze)
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        XCTAssertFalse(stop.exists)
        XCTAssertEqual(background.value as? String, "0")
    }

    func testMealConsentForegroundOnlyStopsOnBackground() {
        continueAfterFailure = false
        let app = layoutApp(["ainsiTestStop", "testMealConsent"])
        tab("Add", in: app)
        let note = app.textViews["scan.note"]
        enter("Lunch", into: note)
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        tap(app.buttons["scan.analyze"])
        XCTAssertTrue(app.buttons["consent.allow"].waitForExistence(timeout: 5))
        snapshot(app, "Foreground-only permission")
        tap(app.buttons["consent.allow"])
        XCTAssertTrue(app.buttons["scan.stop"].waitForExistence(timeout: 5))
        // Home can leave the app in the foreground on Duo. Switch apps instead.
        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 6) || app.state == .runningBackgroundSuspended)
        app.activate()
        let interrupted = app.alerts["Analysis interrupted"]
        XCTAssertTrue(interrupted.waitForExistence(timeout: 8))
        tap(interrupted.buttons["Keep editing"])
        XCTAssertEqual(note.value as? String, "Lunch")
        XCTAssertFalse(app.buttons["food.save"].exists)
    }

    func testMealConsentBeforeCorrection() {
        continueAfterFailure = false
        let app = layoutApp(["testCorrection", "testMealConsent"])
        openDraft(in: app)
        let correct = app.buttons["food.correct"]
        reveal(correct, in: app)
        tap(correct)
        let comment = app.descendants(matching: .any)["correction.comment"]
        let submit = app.buttons["correction.submit"]
        let text = "High protein tortilla"
        enter(text, into: comment)
        tap(submit)
        tap(app.buttons["consent.cancel"])
        XCTAssertTrue(submit.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(comment.value as? String, text)
        tap(submit)
        tap(app.buttons["consent.allow"])
        XCTAssertTrue(app.buttons["food.undoCorrection"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["food.save"].label.contains("690 kcal"))
    }
    #endif

    // An empty canvas can still have a blinking caret and the right accessibility value.
    // Compare the light and dark ends of the image, excluding isolated pixels.
    private func hasVisibleLines(_ image: CGImage) -> Bool {
        var pixels = [UInt8](repeating: 0, count: 96 * 48)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 96, height: 48,
                                    bitsPerComponent: 8, bytesPerRow: 96,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: 96, height: 48))
        }
        pixels.sort()
        let trim = pixels.count / 50
        return pixels[pixels.count - 1 - trim] - pixels[trim] > 40
    }

    func testMealDescriptionStaysVisibleDuringTyping() throws {
        let app = launch()
        tab("Add", in: app)
        let note = app.textViews["scan.note"]
        tap(note)
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        var description = ""
        for chunk in ["Овсяная каша с ягодами и миндалём, яблоко и два кусочка хлеба с сыром",
                      "\n\n", "Кофе с молоком и корицей", "\nБанан\nВода\nЧай без сахара"] {
            note.typeText(chunk)
            description += chunk
            XCTAssertEqual(note.value as? String, description)
            XCTAssertTrue(keyboard.exists)
            let image = note.screenshot()
            let attachment = XCTAttachment(screenshot: image)
            attachment.name = "Meal description while typing"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertTrue(hasVisibleLines(try XCTUnwrap(image.image.cgImage)))
        }
        tap(app.buttons["Done"])
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4))
        XCTAssertEqual(note.value as? String, description)
    }

    func testFoodDescriptionUsesLibraryWithoutPaperclip() {
        let app = launch()
        tab("Add", in: app)
        let note = app.textViews["scan.note"]
        enter("Flat white", into: note)

        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Attach photos"].exists)
        snapshot(app, "Food description with keyboard")

        let library = app.buttons["scan.photos"]
        reveal(library, in: app)
        tap(library)
        tap(app.buttons["Cancel"])
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "Flat white")
    }

    func testQualityEmpty() {
        let app = launch()
        tab("Score", in: app)
        XCTAssertTrue(app.staticTexts["No score yet"].waitForExistence(timeout: 5))
    }

    func testDiaryOpensSeparateDraftsAndCountsOnlySavedMeals() {
        continueAfterFailure = false
        let app = layoutApp(["testCorrection"])
        let energy = app.staticTexts["overview.today.energy"]
        XCTAssertTrue(energy.waitForExistence(timeout: 8))
        XCTAssertEqual(energy.label, "0 kcal")

        let drafts = app.buttons.matching(identifier: "diary.draft")
        let wrap = drafts.matching(NSPredicate(format: "label CONTAINS[c] %@", "ham and cheese wrap")).firstMatch
        let breakfast = drafts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Oatmeal at breakfast")).firstMatch
        let saved = app.buttons.matching(identifier: "diary.food")
        tab("Today", in: app)
        XCTAssertTrue(wrap.waitForExistence(timeout: 8))
        XCTAssertTrue(wrap.label.contains("Draft"), wrap.label)
        XCTAssertTrue(app.staticTexts["No saved entries yet"].exists)
        XCTAssertEqual(saved.count, 0)

        tab("Add", in: app)
        let note = app.textViews["scan.note"]
        enter("Oatmeal at breakfast", into: note)
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        tab("Today", in: app)
        XCTAssertTrue(breakfast.waitForExistence(timeout: 8))
        XCTAssertTrue(wrap.exists)
        XCTAssertEqual(drafts.count, 2)
        snapshot(app, "Two drafts in Diary")

        app.terminate()
        app.launch()
        tab("Today", in: app)
        XCTAssertTrue(breakfast.waitForExistence(timeout: 8))
        XCTAssertEqual(drafts.count, 2)
        reveal(breakfast, in: app)
        tap(breakfast)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "Oatmeal at breakfast")
        tap(app.buttons["scan.options"])
        tap(app.buttons["scan.new"])
        XCTAssertNotEqual(note.value as? String, "Oatmeal at breakfast")
        tab("Today", in: app)
        reveal(breakfast, in: app)
        tap(breakfast)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "Oatmeal at breakfast")
        tab("Today", in: app)
        reveal(wrap, in: app)
        tap(wrap)
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["food.summaryButton"].label.contains("Ham and cheese wrap"))
        XCTAssertTrue(save.label.contains("730 kcal"), save.label)
        tap(save)

        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(saved.count, 1)
        XCTAssertTrue(saved.firstMatch.label.contains("730 kcal"))
        XCTAssertFalse(wrap.exists)
        XCTAssertTrue(breakfast.exists)
        tab("Today", in: app)
        XCTAssertTrue(energy.waitForExistence(timeout: 8))
        XCTAssertEqual(energy.label, "730 kcal")
    }

    func testThreeSectionsAndPortionConversionPreserveCalories() {
        let app = launch()
        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 8))
        for label in ["Today", "Progress", "Score", "Add"] {
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", label)).count, 1)
        }
        tab("Add", in: app)
        let manual = app.buttons["scan.manual"]
        reveal(manual, in: app)
        tap(manual)
        enter("Бургер", into: app.textFields["food.name"])
        let calories = app.textFields["food.kcal"]
        reveal(calories, in: app)
        enter("800", into: calories)
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["food.portionOptions"])
        let grams = app.textFields["food.servingGrams"]
        reveal(grams, in: app)
        if grams.frame.maxY + 8 >= app.buttons["food.save"].frame.minY {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertLessThan(grams.frame.maxY, app.buttons["food.save"].frame.minY)
        XCTAssertTrue(app.textFields["food.servingMillilitres"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["food.measurements"].exists)
        enter("320", into: grams)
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
        tab("Today", in: app)
        XCTAssertTrue(app.staticTexts["overview.today.energy"].waitForExistence(timeout: 8))
    }

    func testHistoricalDayAndDescriptionSurviveTabChanges() {
        let app = launch()
        tab("Today", in: app)
        tap(app.buttons["date.week.previous"])
        tab("Add", in: app)
        enter("Овсянка с бананом", into: app.textViews["scan.note"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        let selectedDay = app.buttons["scan.day"].label
        tab("Today", in: app)
        openDraft(in: app)
        XCTAssertEqual(app.textViews["scan.note"].value as? String, "Овсянка с бананом")
        XCTAssertEqual(app.buttons["scan.day"].label, selectedDay)
        let manual = app.buttons["scan.manual"]
        reveal(manual, in: app)
        tap(manual)
        replace("Historical meal", in: app.textFields["food.name"])
        let calories = app.textFields["food.kcal"]
        reveal(calories, in: app)
        enter("300", into: calories)
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["diary.food"].label.contains("Historical meal"))
        openDraft(in: app)
        XCTAssertEqual(app.textViews["scan.note"].value as? String, "Овсянка с бананом")
        tab("Today", in: app)
        XCTAssertTrue(app.staticTexts["overview.today.energy"].label.contains("300"))
        tab("Today", in: app)
        tap(app.buttons["date.week.next"])
        XCTAssertFalse(app.buttons["diary.food"].exists)
    }

    func testChangeDayWhileAddingAndRepeatingAndProtectUnsavedEdits() {
        let app = launch()
        selectDay(-1, in: app)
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
        selectDay(-1, in: app)
        XCTAssertFalse(app.buttons["diary.food"].exists)
        tab("Add", in: app)
        tap(app.buttons["scan.search"])
        tap(app.buttons["recent.food"].firstMatch)
        tap(app.buttons["recent.review"])
        XCTAssertEqual(app.buttons["food.day"].label, yesterday)
        tap(app.buttons["food.details"])
        tap(app.buttons["food.half"])
        tap(app.buttons["food.day"])
        tap(app.buttons["scan.picker.today"])
        tap(app.buttons["food.save"])
        let entries = app.buttons.matching(identifier: "diary.food")
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries.allElementsBoundByIndex.contains { $0.label.contains("200") })
        selectDay(-1, in: app)
        XCTAssertFalse(app.buttons["diary.food"].exists)
    }

    func testOpenSavedFoodsFromColdLaunchAndSwitchEntries() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testDashboard", "YES", "-foodLogSort", "newest"]
        app.launch()
        let rows = app.buttons.matching(identifier: "diary.food")
        for (name, protein) in [("Oat latte", "4"), ("Walnuts", "5")] {
            let row = rows.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            tap(row)
            let field = app.textFields["food.protein"]
            XCTAssertFalse(field.exists)
            tap(app.buttons["food.details"])
            openNutrition(in: app)
            XCTAssertTrue(field.waitForExistence(timeout: 6))
            XCTAssertEqual(field.value as? String, protein)
            for id in ["kcal", "fat", "carbs", "fiber"] {
                XCTAssertTrue(app.textFields["food." + id].exists)
            }
            tap(app.buttons["food.close"])
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        }
    }

    func testDiarySortsByTimeAndNutrients() {
        continueAfterFailure = false
        let app = layoutApp(["testDashboard"])
        let sort = app.buttons["diary.sort"]
        let rows = app.buttons.matching(identifier: "diary.food")

        func checkRow(_ index: Int, _ name: String, _ amount: String, line: UInt = #line) {
            let row = rows.element(boundBy: index)
            let match = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", name, amount)
            let settled = XCTNSPredicateExpectation(predicate: match, object: row)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 4), .completed, row.label, line: line)
        }

        func choose(_ option: String) {
            tap(sort)
            tap(app.buttons[option])
        }

        XCTAssertTrue(sort.waitForExistence(timeout: 6))
        checkRow(0, "Oat latte", "124 kcal")
        choose("Oldest first")
        checkRow(0, "Avocado toast", "348 kcal")
        choose("Calories")
        checkRow(0, "Chicken poke", "563 kcal")
        checkRow(1, "Avocado toast", "348 kcal")
        tap(sort)
        snapshot(app, "Food log sorting menu")
        tap(app.buttons["Protein"])
        checkRow(0, "Chicken poke", "48 g protein")
        checkRow(1, "Greek yogurt", "22 g protein")
        XCTAssertTrue(rows.firstMatch.label.contains("563 kcal"))
        XCTAssertTrue(rows.firstMatch.label.contains("420 g"))
        snapshot(app, "Food log sorted by protein")
        app.terminate()
        app.launch()
        XCTAssertTrue(sort.waitForExistence(timeout: 6))
        checkRow(1, "Greek yogurt", "22 g protein")
        choose("Newest first")
        checkRow(0, "Oat latte", "124 kcal")
    }

    func testDiarySwipeDeletesOnlySelectedFood() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testSummary", "YES", "-testSwipe", "YES"]
        app.launch()
        tab("Today", in: app)
        let rows = app.buttons.matching(identifier: "diary.food")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(rows.count, 2)
        let snack = rows.matching(NSPredicate(format: "label CONTAINS 'Snack'")).firstMatch
        XCTAssertTrue(snack.isHittable)
        snack.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Swipe to delete"
        attachment.lifetime = .keepAlways
        add(attachment)
        delete.tap()
        XCTAssertTrue(snack.waitForNonExistence(timeout: 4))
        XCTAssertTrue(rows.firstMatch.label.contains("Lunch"))
        XCTAssertTrue(app.staticTexts["1,300 kcal"].exists || app.staticTexts["1300 kcal"].exists)
        app.terminate()
        app.launch()
        tab("Today", in: app)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(rows.count, 1)
        rows.firstMatch.swipeLeft()
        tap(app.buttons["Delete"].firstMatch)
        XCTAssertTrue(rows.firstMatch.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Add"].exists)
    }

    func testDiarySwipeDeletesAndRestoresOnlySelectedDraft() {
        continueAfterFailure = false
        let app = layoutApp(["testCorrection"])
        tab("Add", in: app)
        let note = app.textViews["scan.note"]
        let description = "Oatmeal with berries"
        enter(description, into: note)
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        tab("Today", in: app)

        let drafts = app.buttons.matching(identifier: "diary.draft")
        let oatmeal = drafts.matching(NSPredicate(format: "label CONTAINS[c] %@", description)).firstMatch
        let wrap = drafts.matching(NSPredicate(format: "label CONTAINS[c] %@", "ham and cheese wrap")).firstMatch
        XCTAssertTrue(oatmeal.waitForExistence(timeout: 8))
        XCTAssertTrue(wrap.exists)
        reveal(oatmeal, in: app)
        oatmeal.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        tap(delete)
        XCTAssertTrue(oatmeal.waitForNonExistence(timeout: 4))
        XCTAssertTrue(wrap.exists)

        // Undo is available for ten seconds. Avoid two extra existence
        // polls on the way to the composer while that timer is running.
        app.buttons["Add"].tap()
        app.buttons["add.food"].tap()
        XCTAssertTrue(note.exists)
        XCTAssertNotEqual(note.value as? String, description)
        app.buttons["Today"].tap()
        XCTAssertFalse(oatmeal.exists)

        app.buttons["diary.undo"].tap()
        XCTAssertTrue(oatmeal.waitForExistence(timeout: 6))
        XCTAssertEqual(drafts.count, 2)
        reveal(oatmeal, in: app)
        tap(oatmeal)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, description)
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
        app.terminate()
        app.launch()
        tab("Today", in: app)
        tap(row)
        tap(app.buttons["food.details"])
        tap(app.buttons["food.half"])
        tap(app.buttons["food.save"])
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("160"))
    }

    private func dayButton(_ offset: Int, in app: XCUIApplication) -> XCUIElement {
        let day = Calendar(identifier: .gregorian).date(byAdding: .day, value: offset, to: Date())!
        return app.buttons["date.day." + dayKey(day)]
    }

    private func selectDay(_ offset: Int, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let day = dayButton(offset, in: app)
        tap(day, file: file, line: line)
        // The synchronized pager renders both summaries until the calendar settles.
        XCTAssertTrue(day.wait(for: \.isSelected, toEqual: true, timeout: 3), file: file, line: line)
    }

    private func dayKey(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    func testDiaryDaySwipesOnHeaderAndFreeSpace() {
        continueAfterFailure = false
        let app = layoutApp(["testFoodLayout"])
        tab("Today", in: app)
        let header = app.staticTexts["Food log"].firstMatch
        let rows = app.buttons.matching(identifier: "diary.food")
        let today = dayButton(0, in: app)
        let yesterday = dayButton(-1, in: app)
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertTrue(today.wait(for: \.isSelected, toEqual: true, timeout: 3))
        // List creates cells lazily. Its header counts every entry including the glass of water.
        XCTAssertEqual(app.staticTexts["diary.count"].label, "6 entries")

        let distance = app.frame.width * 0.55
        func drag(from start: XCUICoordinate, by dx: CGFloat) {
            let end = start.withOffset(CGVector(dx: dx, dy: 0))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        }

        let title = header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        drag(from: title, by: 18)
        XCTAssertTrue(today.isSelected, "A short drag should settle back on today")
        drag(from: title, by: distance)
        XCTAssertTrue(rows.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(yesterday.wait(for: \.isSelected, toEqual: true, timeout: 3))

        drag(from: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)), by: -distance)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(today.wait(for: \.isSelected, toEqual: true, timeout: 3))

        tap(app.buttons["overview.toggle"])
        let lastRow = rows.element(boundBy: 4)
        let tabTop = app.buttons["Today"].frame.minY
        XCTAssertLessThan(lastRow.frame.maxY, tabTop)
        let gapY = (lastRow.frame.maxY + tabTop) / 2
        let left = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.2, dy: gapY))
        drag(from: left.withOffset(CGVector(dx: distance, dy: 0)), by: -distance)
        XCTAssertTrue(today.isSelected, "A swipe cannot open a future day")
        drag(from: left, by: distance)
        XCTAssertTrue(rows.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(yesterday.wait(for: \.isSelected, toEqual: true, timeout: 3))
    }

    func testDiaryRowSwipesAndVerticalScrollingStayOnTheirDay() {
        continueAfterFailure = false
        let app = layoutApp(["testFoodLayout", "testFullYesterday"])
        tab("Today", in: app)
        let today = dayButton(0, in: app)
        let yesterday = dayButton(-1, in: app)
        let rows = app.buttons.matching(identifier: "diary.food")
        let water = app.buttons.matching(identifier: "diary.water.entry")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        rows.firstMatch.swipeRight()
        XCTAssertTrue(today.isSelected && today.isHittable)
        water.firstMatch.swipeRight()
        XCTAssertTrue(today.isSelected && today.isHittable)

        let title = app.staticTexts["Food log"].firstMatch
        title.swipeRight()
        XCTAssertTrue(yesterday.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertTrue(rows.firstMatch.label.contains("Wholegrain"))
        let lastWater = water.matching(NSPredicate(format: "label CONTAINS '330 mL'")).firstMatch
        XCTAssertFalse(lastWater.isHittable)
        app.swipeUp()
        XCTAssertTrue(lastWater.isHittable)
        XCTAssertTrue(yesterday.wait(for: \.isSelected, toEqual: true, timeout: 3))
        snapshot(app, "Diary scrolled below calendar")
        let log = app.collectionViews.containing(.button, identifier: "diary.food").firstMatch
        XCTAssertFalse(app.buttons["overview.today.protein"].exists)
        XCTAssertGreaterThanOrEqual(log.frame.minY - app.collectionViews["date.days"].frame.maxY, 96)
        XCTAssertLessThan(log.frame.minY - app.collectionViews["date.days"].frame.maxY, 130)
        lastWater.swipeLeft()
        XCTAssertTrue(app.buttons["diary.water.delete"].waitForExistence(timeout: 3))
        XCTAssertTrue(yesterday.wait(for: \.isSelected, toEqual: true, timeout: 3))
        lastWater.swipeRight()
        XCTAssertTrue(app.buttons["diary.water.delete"].waitForNonExistence(timeout: 3))

        // Even with the header scrolled away, the side gutter can turn the page.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -9, dy: 0))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -app.frame.width * 0.55, dy: 0)))
        XCTAssertTrue(today.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertEqual(app.staticTexts["diary.count"].label, "6 entries")
        XCTAssertTrue(title.isHittable)
    }

    func testDiaryCalendarAndFoodLogStayInSync() {
        continueAfterFailure = false
        let app = layoutApp(["testFoodLayout", "testFullYesterday"])
        tab("Today", in: app)
        let strip = app.collectionViews["date.days"]
        let header = app.staticTexts["Food log"].firstMatch
        let today = dayButton(0, in: app)
        let yesterday = dayButton(-1, in: app)
        let firstFood = app.buttons.matching(identifier: "diary.food").firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        let dayWidth = today.frame.midX - yesterday.frame.midX
        XCTAssertGreaterThan(dayWidth, 0)

        func check(_ day: XCUIElement, firstName: String, line: UInt = #line) {
            let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == YES"), object: day)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 3), .completed, line: line)
            XCTAssertEqual(day.frame.midX, strip.frame.midX, accuracy: 2, line: line)
            XCTAssertTrue(firstFood.label.contains(firstName), firstFood.label, line: line)
        }

        check(today, firstName: "Banana")
        for (source, distance) in [(strip, dayWidth), (header, app.frame.width * 0.55)] {
            let start = source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = start.withOffset(CGVector(dx: distance, dy: 0))
            start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.55)
            check(yesterday, firstName: "Wholegrain")
            today.tap()
            check(today, firstName: "Banana")
        }

        // Long jumps use lightweight placeholders while moving. A settled
        // empty day and the return to a full day must both show real data.
        app.buttons["date.week.previous"].tap()
        XCTAssertTrue(app.staticTexts["No entries yet"].waitForExistence(timeout: 4))
        XCTAssertTrue(dayButton(-7, in: app).wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertFalse(firstFood.exists)
        app.buttons["date.week.next"].tap()
        check(today, firstName: "Banana")
        XCTAssertEqual(app.staticTexts["diary.count"].label, "6 entries")
    }

    func testDiaryDistantTapAndPickerRestoreTodaysLog() {
        continueAfterFailure = false
        let app = layoutApp(["testFoodLayout"])
        tab("Today", in: app)
        let rows = app.buttons.matching(identifier: "diary.food")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        let past = dayButton(-2, in: app)
        tap(past)
        let empty = app.staticTexts["No entries yet"]
        XCTAssertTrue(empty.waitForExistence(timeout: 4))
        XCTAssertTrue(past.wait(for: \.isSelected, toEqual: true, timeout: 3))
        tap(app.buttons["diary.date.picker"])
        tap(app.buttons["diary.picker.today"])
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(dayButton(0, in: app).wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertEqual(app.staticTexts["diary.count"].label, "6 entries")
        XCTAssertFalse(empty.exists)
    }

    func testDateArrowsCalendarSwipesAndToday() {
        let app = launch()
        let strip = app.collectionViews["date.days"]
        let today = dayButton(0, in: app)
        let yesterday = dayButton(-1, in: app)
        XCTAssertTrue(strip.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["overview.date.today"].exists)
        XCTAssertFalse(app.buttons["overview.date.calendar"].exists)
        XCTAssertTrue(today.wait(for: \.isSelected, toEqual: true, timeout: 3))
        tap(yesterday)
        XCTAssertTrue(yesterday.wait(for: \.isSelected, toEqual: true, timeout: 3))

        tab("Today", in: app)
        XCTAssertTrue(strip.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["diary.calendar"].exists)
        XCTAssertFalse(app.buttons["diary.date.today"].exists)
        let panel = app.descendants(matching: .any)["date.week.strip"]
        // The accessibility container includes the rim's 2.5% optical overscan.
        XCTAssertEqual(strip.frame.height, panel.frame.height, accuracy: strip.frame.height * 0.03,
                       "The lens spans the full calendar panel")
        XCTAssertTrue(yesterday.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertEqual(yesterday.frame.midX, strip.frame.midX, accuracy: 2)
        XCTAssertEqual(app.buttons.matching(identifier: today.identifier).count, 1)
        tap(today)
        tap(app.buttons["date.week.previous"])
        XCTAssertTrue(dayButton(-7, in: app).wait(for: \.isSelected, toEqual: true, timeout: 3))
        tap(app.buttons["date.week.next"])
        XCTAssertTrue(today.wait(for: \.isSelected, toEqual: true, timeout: 3))
        strip.swipeLeft()
        XCTAssertTrue(today.isSelected, "The strip cannot select a future date")

        let spacing = today.frame.midX - yesterday.frame.midX
        let start = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: spacing, dy: 0))
        start.press(forDuration: 0.09, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.35)
        XCTAssertTrue(yesterday.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertEqual(yesterday.frame.midX, strip.frame.midX, accuracy: 2)
        tap(today)
        strip.swipeRight(velocity: .fast)
        let selected = strip.buttons.matching(NSPredicate(format: "selected == true")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        XCTAssertEqual(selected.frame.midX, strip.frame.midX, accuracy: 2)
        let past = selected.identifier
        let visibleDays = Int(ceil(strip.frame.width / spacing))
        let dragLimit = Calendar.current.date(byAdding: .day, value: -visibleDays, to: Date())!
        XCTAssertLessThan(past, "date.day." + dayKey(dragLimit), "A flick coasts farther than a full strip width")
        tab("Today", in: app)
        XCTAssertTrue(app.buttons[past].isSelected)
        XCTAssertEqual(app.buttons[past].frame.midX, strip.frame.midX, accuracy: 2)
    }

    func testTodayMacroContributors() {
        continueAfterFailure = false
        let app = layoutApp(["testSummary", "testSwipe"])
        for (id, title, amount) in [("protein", "Protein", "40 g"), ("fat", "Fat", "90 g"),
                                    ("carbs", "Carbs", "40 g"), ("fiber", "Fibre", "5 g")] {
            let card = app.buttons["overview.today." + id]
            reveal(card, in: app)
            tap(card)
            XCTAssertTrue(card.isSelected)
            tap(app.buttons["overview.sources." + id])
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            let meals = app.collectionViews["quality.meals.list"].buttons
            let lunch = meals.matching(NSPredicate(format: "label CONTAINS 'Lunch'")).firstMatch
            XCTAssertTrue(lunch.waitForExistence(timeout: 4))
            XCTAssertTrue(lunch.label.contains(amount), lunch.label)
            XCTAssertFalse(meals.matching(NSPredicate(format: "label CONTAINS 'Snack'")).firstMatch.exists)
            if id == "protein" { snapshot(app, "Protein sources") }
            tap(app.buttons["Done"])
        }
    }

    func testTodayOpensSelectedDaysMealsForEditing() {
        continueAfterFailure = false
        let app = layoutApp(["testRecordedYesterday"])
        selectDay(-1, in: app)
        let protein = app.buttons["overview.today.protein"]
        reveal(protein, in: app)
        tap(protein)
        tap(app.buttons["overview.sources.protein"])
        let meal = app.collectionViews["quality.meals.list"].buttons.matching(NSPredicate(format: "label CONTAINS 'Yesterday’s meals'")).firstMatch
        XCTAssertTrue(meal.waitForExistence(timeout: 5))
        XCTAssertTrue(meal.label.contains("128 g"), meal.label)
        tap(meal)
        let summary = app.buttons["food.summaryButton"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("Yesterday’s meals"), summary.label)
    }

    func testQualityContributionsByDate() {
        continueAfterFailure = false
        let app = layoutApp(["testQuality"])
        tab("Score", in: app)
        let metric = app.buttons["quality.freeSugar"]
        reveal(metric, in: app)
        tap(metric)
        XCTAssertTrue(app.navigationBars["Free sugars"].waitForExistence(timeout: 5))
        let dates = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'contributions.day.'"))
        XCTAssertTrue(dates.firstMatch.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(dates.count, 2)
        XCTAssertGreaterThan(dates.element(boundBy: 0).identifier, dates.element(boundBy: 1).identifier)
        snapshot(app, "Free sugars by date")
    }

    func testTodaySummaryTracksListTravelAndReverses() {
        continueAfterFailure = false
        let app = layoutApp(["testDashboard"])
        let header = app.staticTexts["Food log"]
        let toggle = app.buttons["overview.toggle"]
        let balance = app.staticTexts["overview.remaining.energy"]
        XCTAssertTrue(header.waitForExistence(timeout: 6))
        let start = header.frame.minY
        let initial = balance.frame.height
        let point = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        func drag(_ distance: CGFloat) {
            point.press(forDuration: 0.1, thenDragTo: point.withOffset(CGVector(dx: 0, dy: distance)),
                        withVelocity: XCUIGestureVelocity(rawValue: 125), thenHoldForDuration: 0.4)
        }
        snapshot(app, "Today before scrolling")
        drag(-58)
        snapshot(app, "Today partial scroll")
        XCTAssertGreaterThan(start - header.frame.minY, 20)
        XCTAssertLessThan(start - header.frame.minY, 80)
        XCTAssertLessThan(balance.frame.height, initial)
        XCTAssertGreaterThan(balance.frame.height, initial * 0.7)
        drag(-150)
        snapshot(app, "Today scrolled")
        XCTAssertFalse(app.buttons["overview.today.protein"].exists)
        XCTAssertFalse(app.buttons["overview.weight.log"].exists)
        XCTAssertTrue(toggle.isHittable)
        tap(toggle)
        XCTAssertTrue(app.buttons["overview.today.protein"].isHittable)
        XCTAssertTrue(app.buttons["overview.weight.log"].isHittable)
        XCTAssertEqual(balance.frame.height, initial, accuracy: 1)
        tap(toggle)
        XCTAssertFalse(app.buttons["overview.today.protein"].exists)
        drag(250)
        snapshot(app, "Today restored")
        XCTAssertEqual(header.frame.minY, start, accuracy: 2)
        XCTAssertEqual(balance.frame.height, initial, accuracy: 1)
        XCTAssertTrue(app.buttons["overview.today.protein"].isHittable)
    }

    func testTodayTargetsAndSummaryFold() {
        continueAfterFailure = false
        let app = layoutApp(["testSummary"])
        let eaten = app.staticTexts["overview.today.energy"]
        let remaining = app.staticTexts["overview.remaining.energy"]
        let protein = app.buttons["overview.today.protein"]
        let toggle = app.buttons["overview.toggle"]
        let log = app.staticTexts["Food log"]
        XCTAssertTrue(eaten.waitForExistence(timeout: 8))
        XCTAssertEqual(eaten.label, "1,300 kcal")
        XCTAssertEqual(remaining.label, "1,100 kcal left")
        XCTAssertTrue(protein.label.contains("40 of 160 g"), protein.label)
        XCTAssertEqual(protein.value as? String, "120 g left")
        XCTAssertEqual(app.buttons["overview.today.fat"].value as? String, "10 g over")
        XCTAssertTrue(app.buttons["diary.food"].isHittable)
        let start = log.frame.minY
        snapshot(app, "Today with targets")
        let tileWidth = protein.frame.width
        let fat = app.buttons["overview.today.fat"]
        tap(protein)
        XCTAssertGreaterThan(protein.frame.width, tileWidth * 1.6)
        XCTAssertLessThan(fat.frame.width, tileWidth)
        XCTAssertEqual(log.frame.minY, start, accuracy: 1)
        snapshot(app, "Protein expanded")
        tap(fat)
        XCTAssertTrue(fat.isSelected)
        XCTAssertFalse(protein.isSelected)
        snapshot(app, "Fat expanded")
        tap(fat)
        XCTAssertEqual(protein.frame.width, tileWidth, accuracy: 1)
        XCTAssertFalse(app.buttons["overview.sources.fat"].exists)
        tap(protein)
        tap(app.buttons["overview.sources.protein"])
        XCTAssertTrue(app.navigationBars["Protein"].waitForExistence(timeout: 4))
        tap(app.buttons["Done"])
        XCTAssertEqual(log.frame.minY, start, accuracy: 1)
        tap(toggle)
        XCTAssertTrue(protein.waitForNonExistence(timeout: 4))
        XCTAssertEqual(remaining.label, "1,100 kcal left")
        XCTAssertEqual(eaten.label, "1,300 kcal")
        XCTAssertLessThan(log.frame.minY, start - 100)
        snapshot(app, "Today folded")
        tap(toggle)
        XCTAssertTrue(protein.waitForExistence(timeout: 4))
        XCTAssertEqual(log.frame.minY, start, accuracy: 1)
        selectDay(-1, in: app)
        XCTAssertTrue(remaining.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["No entries yet"].waitForExistence(timeout: 4))
        selectDay(0, in: app)
        XCTAssertTrue(remaining.waitForExistence(timeout: 3))
        XCTAssertEqual(remaining.label, "1,100 kcal left")
    }

    func testProgressChartsForecastAndGoalDetails() {
        continueAfterFailure = false
        let app = layoutApp(["testProgress"])
        tab("Progress", in: app)
        let period = app.segmentedControls["weight.range"]
        let forecast = app.buttons["progress.forecast"]
        let weight = app.descendants(matching: .any)["weight.chart"]
        let energy = app.descendants(matching: .any)["progress.energy.chart"]
        let review = app.buttons["progress.week"]
        XCTAssertTrue(energy.waitForExistence(timeout: 8))
        XCTAssertTrue(energy.isHittable)
        XCTAssertTrue(period.buttons["4 weeks"].isSelected)
        let week = review.value as? String
        XCTAssertTrue(week?.contains("weigh-in") == true)
        snapshot(app, "Progress overview")
        tap(forecast)
        XCTAssertTrue(weight.label.contains("plan"))
        XCTAssertTrue((app.buttons["goal.edit"].value as? String)?.contains("By ") == true)
        snapshot(app, "Progress forecast")
        weight.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["weight.chart.clear"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["weight.add"].exists)
        tap(forecast)
        XCTAssertFalse(app.buttons["weight.chart.clear"].exists)
        energy.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["progress.energy.clear"].waitForExistence(timeout: 4))
        snapshot(app, "Progress energy inspection")
        tap(period.buttons["All time"])
        XCTAssertTrue(weight.label.contains("All time"))
        XCTAssertTrue(energy.label.contains("All time"))
        XCTAssertFalse(app.buttons["progress.energy.clear"].exists)
        XCTAssertEqual(week, review.value as? String)
        tap(period.buttons["4 weeks"])
        tap(app.buttons["progress.energy.info"])
        let jump = app.buttons["progress.energy.targets"]
        XCTAssertTrue(app.navigationBars["Energy balance"].waitForExistence(timeout: 4))
        if !jump.exists || !jump.isHittable { app.swipeUp() }
        snapshot(app, "Progress energy method")
        tap(jump)
        let protein = app.buttons["progress.goals.protein"]
        XCTAssertTrue(protein.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue((protein.value as? String)?.contains("150 g") == true)
        snapshot(app, "Progress details")
        tap(protein)
        XCTAssertTrue(app.navigationBars["Protein"].waitForExistence(timeout: 4))
        snapshot(app, "Progress protein")
        tap(app.buttons["Done"])
        let threeMonths = app.buttons["progress.changes.90"]
        reveal(threeMonths, in: app)
        tap(threeMonths)
        XCTAssertTrue(period.buttons["3 months"].isSelected)
        XCTAssertTrue(weight.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(week, review.value as? String)
        snapshot(app, "Progress quarter")
        energy.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["progress.energy.clear"].waitForExistence(timeout: 4))
        let firstDate = Calendar.current.date(byAdding: .day, value: -90, to: Date())!
            .formatted(.dateTime.day().locale(Locale(identifier: "en_GB")))
        XCTAssertTrue((energy.value as? String)?.hasPrefix(firstDate) == true, energy.description)
        tap(period.buttons["7 days"])
        XCTAssertFalse(app.buttons["progress.energy.clear"].exists)
        snapshot(app, "Progress seven days")
    }

    func testProgressWithChangesFirstAndRecentWeighIns() {
        continueAfterFailure = false
        let app = layoutApp(["testProgress", "progressChangesFirst"])
        tab("Progress", in: app)
        let changes = app.buttons["progress.changes.7"]
        let energy = app.descendants(matching: .any)["progress.energy.chart"]
        XCTAssertTrue(changes.waitForExistence(timeout: 6))
        XCTAssertLessThan(changes.frame.midY, energy.frame.minY)
        snapshot(app, "Progress changes first")
        tap(app.buttons["progress.measurements"])
        XCTAssertTrue(app.navigationBars["Weigh-ins"].waitForExistence(timeout: 5))
        tap(app.buttons["Done"])
        let goal = app.buttons["progress.goal.details"]
        reveal(goal, in: app)
        tap(goal)
        XCTAssertTrue(app.navigationBars["Goal progress"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["goal.summary.date"].exists)
        snapshot(app, "Progress goal summary")
        tap(app.buttons["Done"])
    }

    func testDashboardNavigationAndPeriods() {
        continueAfterFailure = false
        let app = layoutApp(["testDashboard"])
        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Today"].isSelected)
        XCTAssertTrue(app.buttons["diary.food"].firstMatch.isHittable)
        snapshot(app, "Today")
        tap(app.buttons["overview.today.protein"])
        snapshot(app, "Protein target")
        tap(app.buttons["overview.sources.protein"])
        let meals = app.collectionViews["quality.meals.list"]
        XCTAssertTrue(meals.waitForExistence(timeout: 4))
        XCTAssertTrue(meals.buttons.matching(NSPredicate(format: "label CONTAINS 'Chicken poke' AND label CONTAINS '48 g'")).firstMatch.exists)
        snapshot(app, "Protein breakdown")
        tap(app.buttons["Done"])
        tap(app.buttons["Add"])
        XCTAssertTrue(app.buttons["add.water"].isHittable)
        snapshot(app, "Add menu")
        tap(app.buttons["Close"])
        tab("Progress", in: app)
        let weightPeriod = app.segmentedControls["weight.range"]
        XCTAssertTrue(weightPeriod.waitForExistence(timeout: 5))
        XCTAssertTrue(weightPeriod.buttons["4 weeks"].isSelected)
        XCTAssertTrue(app.buttons["weight.add"].exists)
        snapshot(app, "Progress")
        for period in ["7 days", "3 months", "1 year"] {
            let selector = weightPeriod.buttons[period]
            tap(selector)
            XCTAssertTrue(selector.isSelected)
        }
        tab("Score", in: app)
        XCTAssertTrue(app.segmentedControls["quality.period"].buttons["7 days"].isSelected)
        XCTAssertTrue(app.buttons["quality.score"].waitForExistence(timeout: 4))
        snapshot(app, "Score")
        tab("Progress", in: app)
        XCTAssertTrue(weightPeriod.buttons["1 year"].isSelected)
        let year = weightPeriod.buttons["1 year"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let week = weightPeriod.buttons["7 days"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        year.press(forDuration: 0.2, thenDragTo: week, withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertTrue(weightPeriod.buttons["7 days"].isSelected)
        XCTAssertTrue(app.descendants(matching: .any)["weight.chart"].label.contains("7 days"))
        tab("Today", in: app)
        XCTAssertTrue(app.buttons["overview.today.protein"].isHittable)
    }

    private func dayReviewApp(_ fixture: String, hour: Int = 4, diary: UUID = UUID()) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", diary.uuidString, "-testDayLogReview", fixture,
                               "-testDayLogReviewHour", String(hour)]
        app.launch()
        return app
    }

    private func dayReview(in app: XCUIApplication) -> XCUIElement {
        app.alerts["Review yesterday’s diary"]
    }

    private func selectDayStatus(_ status: String, in app: XCUIApplication) {
        tap(app.buttons["overview.dayStatus"])
        tap(app.buttons[status])
    }

    func testDayReviewStartsAtFourAndKeepsConfirmedCalories() {
        let diary = UUID()
        let earlyApp = dayReviewApp("full", hour: 3, diary: diary)
        XCTAssertTrue(dayButton(0, in: earlyApp).waitForExistence(timeout: 8))
        XCTAssertFalse(dayReview(in: earlyApp).waitForExistence(timeout: 1))
        earlyApp.terminate()

        let app = dayReviewApp("full", diary: diary)
        let review = dayReview(in: app)
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        snapshot(app, "Yesterday’s diary review")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(review.waitForExistence(timeout: 8), "An unanswered review is still available after returning")
        tap(review.buttons["Everything is logged"])
        XCTAssertTrue(review.waitForNonExistence(timeout: 5))
        selectDay(-1, in: app)
        XCTAssertEqual(app.staticTexts["overview.today.energy"].label, "400 kcal")
        XCTAssertFalse(app.staticTexts["Mark day as"].exists)
        XCTAssertFalse(app.buttons["Incomplete"].exists)
        XCTAssertFalse(app.buttons["Fasting"].exists)
        XCTAssertTrue(app.buttons["overview.dayStatus"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(dayButton(0, in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(review.waitForExistence(timeout: 1))
        selectDay(-1, in: app)
        XCTAssertEqual(app.staticTexts["overview.today.energy"].label, "400 kcal")
    }

    func testDayReviewDoesNotAppearAtExactlyHalf() {
        let app = dayReviewApp("threshold")
        XCTAssertTrue(dayButton(0, in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(dayReview(in: app).waitForExistence(timeout: 1))
        selectDay(-1, in: app)
        XCTAssertEqual(app.staticTexts["overview.today.energy"].label, "1,000 kcal")
    }

    func testDayReviewMarksYesterdayIncompleteAndKeepsEditsPartial() {
        let app = dayReviewApp("full")
        let review = dayReview(in: app)
        tap(review.buttons["Mark as incomplete"])
        XCTAssertTrue(review.waitForNonExistence(timeout: 5))
        selectDay(-1, in: app)
        let energy = app.staticTexts["overview.today.energy"]
        XCTAssertEqual(energy.label, "≥ 400 kcal")
        app.terminate()
        app.launch()
        XCTAssertTrue(dayButton(0, in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(review.waitForExistence(timeout: 1))
        selectDay(-1, in: app)
        tab("Today", in: app)
        tap(app.buttons["diary.food"])
        tap(app.buttons["food.details"])
        tap(app.buttons["food.half"])
        tap(app.buttons["food.save"])
        tab("Today", in: app)
        XCTAssertEqual(energy.label, "≥ 200 kcal")
        selectDayStatus("As usual", in: app)
        XCTAssertEqual(energy.label, "200 kcal")
    }

    func testDayReviewMarksEmptyYesterdayIncompleteWithoutCountingZero() {
        let app = dayReviewApp("empty")
        let review = dayReview(in: app)
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        XCTAssertFalse(review.buttons["Everything is logged"].exists)
        tap(review.buttons["Mark as incomplete"])
        XCTAssertTrue(review.waitForNonExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(dayButton(0, in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(review.waitForExistence(timeout: 1))
        selectDay(-1, in: app)
        XCTAssertEqual(app.staticTexts["overview.today.energy"].label, "No calorie data")
        tab("Today", in: app)
        XCTAssertTrue(app.staticTexts["Incomplete"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["diary.food"].exists)
    }

    func testDayReviewFastingPreservesSavedFoodAndCountsZero() {
        let app = dayReviewApp("full")
        let review = dayReview(in: app)
        tap(review.buttons["Mark as fasting"])
        XCTAssertTrue(review.waitForNonExistence(timeout: 5))
        selectDay(-1, in: app)
        XCTAssertEqual(app.staticTexts["overview.today.energy"].label, "0 kcal")
        app.terminate()
        app.launch()
        XCTAssertTrue(dayButton(0, in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(review.waitForExistence(timeout: 1))
        selectDay(-1, in: app)
        XCTAssertEqual(app.staticTexts["overview.today.energy"].label, "0 kcal")
        tab("Today", in: app)
        let food = app.buttons["diary.food"]
        XCTAssertTrue(food.waitForExistence(timeout: 5))
        XCTAssertTrue(food.label.contains("400"), food.label)
        let status = app.staticTexts["diary.status.summary"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("Fasting"), status.label)
        tab("Today", in: app)
        selectDayStatus("As usual", in: app)
        XCTAssertEqual(app.staticTexts["overview.today.energy"].label, "400 kcal")
    }

    func testOverviewDayStatusMenuChangesOnlySelectedDayAndConfirmsFasting() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testRecordedYesterday", "YES"]
        app.launch()
        selectDay(-1, in: app)

        let energy = app.staticTexts["overview.today.energy"]
        let menu = app.buttons["overview.dayStatus"]
        XCTAssertEqual(energy.label, "3,338 kcal")
        XCTAssertTrue(menu.isHittable)
        XCTAssertGreaterThan(menu.frame.midX, energy.frame.midX)
        tap(menu)
        snapshot(app, "Overview day status menu")
        tap(app.buttons["Incomplete"])
        XCTAssertEqual(energy.label, "≥ 3,338 kcal")
        selectDay(0, in: app)
        XCTAssertEqual(energy.label, "0 kcal")
        XCTAssertTrue(menu.isHittable)
        selectDay(-1, in: app)
        XCTAssertEqual(energy.label, "≥ 3,338 kcal")

        let confirmation = app.alerts["Count this day as 0 kcal?"]
        selectDayStatus("Fasting", in: app)
        tap(confirmation.buttons["Cancel"])
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        XCTAssertEqual(energy.label, "≥ 3,338 kcal")
        selectDayStatus("Fasting", in: app)
        tap(confirmation.buttons["Count as fasting"])
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        XCTAssertEqual(energy.label, "0 kcal")

        tab("Today", in: app)
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 5))
        tab("Today", in: app)
        selectDayStatus("As usual", in: app)
        XCTAssertEqual(energy.label, "3,338 kcal")
    }

    private func firstLaunchApp(_ options: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testOnboarding", "YES",
                               "-testThemeDefaults", UUID().uuidString] + options
        app.launch()
        XCTAssertTrue(app.buttons["onboarding.continue"].waitForExistence(timeout: 8))
        return app
    }

    private func showAndTap(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        // On a short display even a single pixel above the pinned footer can
        // make a row "hittable" while its centre remains underneath the button.
        for _ in 0..<3 {
            let finish = app.buttons["onboarding.finish"]
            let boundary = finish.exists ? finish.frame.minY : app.frame.maxY
            if element.isHittable && element.frame.midY < boundary { break }
            app.swipeUp()
        }
        tap(element)
    }

    private func acceptNotices(_ app: XCUIApplication) {
        let next = app.buttons["onboarding.continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 6))
        XCTAssertFalse(next.isEnabled)
        showAndTap(app.buttons["onboarding.check.privacy"], in: app)
        XCTAssertFalse(next.isEnabled)
        showAndTap(app.buttons["onboarding.check.estimates"], in: app)
        XCTAssertTrue(next.isEnabled)
        tap(next)
    }

    func testFirstLaunchRequiresBothAcknowledgmentsAndOffersOfflineDocuments() {
        let app = firstLaunchApp()
        let next = app.buttons["onboarding.continue"]
        XCTAssertFalse(next.isEnabled)
        XCTAssertFalse(app.buttons["Today"].exists)
        XCTAssertFalse(app.buttons["onboarding.logOnly"].exists)
        snapshot(app, "onboarding-notices")
        for (id, heading) in [("privacyPolicy", "Where is my diary?"), ("calculations", "Where your data goes")] {
            showAndTap(app.buttons["onboarding." + id], in: app)
            XCTAssertTrue(app.staticTexts[heading].waitForExistence(timeout: 5))
            XCTAssertTrue(app.descendants(matching: .any)["onboarding.github"].firstMatch.exists)
            snapshot(app, "onboarding-" + id)
            tap(app.buttons["onboarding.closeDocument"])
        }
        let estimates = app.buttons["onboarding.check.estimates"]
        XCTAssertTrue(estimates.label.contains("all calculations in Ainsi"))
        showAndTap(estimates, in: app)
        XCTAssertFalse(next.isEnabled)
        showAndTap(app.buttons["onboarding.check.privacy"], in: app)
        XCTAssertTrue(next.isEnabled)
        tap(estimates)
        XCTAssertFalse(next.isEnabled)
        app.terminate()
        app.launch()
        acceptNotices(app)
        XCTAssertTrue(app.buttons["onboarding.calculate"].waitForExistence(timeout: 5))
        snapshot(app, "onboarding-welcome")
        tap(app.buttons["onboarding.logOnly"])
        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["tour.next"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 8))
        XCTAssertFalse(next.exists)
    }

    func testFirstLaunchCalculateExplainAndTour() {
        let app = firstLaunchApp()
        acceptNotices(app)
        tap(app.buttons["onboarding.calculate"])
        let goal = app.buttons["onboarding.goal"]
        XCTAssertTrue(goal.waitForExistence(timeout: 5))
        XCTAssertFalse(goal.isEnabled)
        for (id, value) in [("age", "30"), ("height", "180"), ("weight", "77")] {
            enter(value, into: app.textFields["onboarding." + id])
        }
        if app.buttons["Done"].firstMatch.isHittable { tap(app.buttons["Done"].firstMatch) }
        showAndTap(app.buttons["onboarding.sex"], in: app)
        tap(app.buttons["Male"])
        showAndTap(app.buttons["onboarding.activity"], in: app)
        tap(app.buttons["Lightly active"])
        XCTAssertTrue(goal.isEnabled)
        snapshot(app, "onboarding-profile")
        showAndTap(goal, in: app)
        let directions = app.segmentedControls["onboarding.direction"]
        XCTAssertTrue(directions.waitForExistence(timeout: 5))
        XCTAssertTrue(directions.buttons["Maintain"].isSelected)
        tap(directions.buttons["Lose"])
        enter("75", into: app.textFields["onboarding.goalWeight"])
        if app.buttons["Done"].firstMatch.isHittable { tap(app.buttons["Done"].firstMatch) }
        snapshot(app, "onboarding-weight")
        showAndTap(app.buttons["onboarding.preview"], in: app)
        let daily = app.staticTexts["onboarding.daily"]
        XCTAssertTrue(daily.waitForExistence(timeout: 5))
        XCTAssertTrue(daily.label.contains("2,580"), daily.label)
        snapshot(app, "onboarding-plan")
        tap(app.buttons["onboarding.why"])
        XCTAssertTrue(app.buttons["onboarding.backToPlan"].waitForExistence(timeout: 5))
        snapshot(app, "onboarding-explanation")
        showAndTap(app.buttons["onboarding.backToPlan"], in: app)
        showAndTap(app.buttons["onboarding.start"], in: app)
        tap(app.buttons["onboarding.tour"])
        for index in 1...3 {
            XCTAssertTrue(app.staticTexts["tour.tip.\(index)"].waitForExistence(timeout: 5))
            snapshot(app, "onboarding-tour-\(index)")
            if index < 3 { tap(app.buttons["tour.next"]) }
        }
        tap(app.buttons["tour.back"])
        tap(app.buttons["tour.next"])
        tap(app.buttons["tour.addFood"])
        XCTAssertTrue(app.textViews["scan.note"].waitForExistence(timeout: 6))
    }

    func testQuickTourInLightAndDark() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for mode in ["light", "dark"] {
            app.launchArguments = ["-testDiary", UUID().uuidString,
                                   "-testThemeDefaults", UUID().uuidString,
                                   "-appearancePreferences", "{ mode = \(mode); background = neutral; }"]
            app.launch()
            tap(app.buttons["settings.open"])
            showAndTap(app.buttons["settings.tour"], in: app)
            for index in 1...3 {
                XCTAssertTrue(app.staticTexts["tour.tip.\(index)"].waitForExistence(timeout: 8))
                XCTAssertTrue(app.buttons["tour.end"].isHittable)
                XCTAssertTrue(app.buttons[index < 3 ? "tour.next" : "tour.addFood"].isHittable)
                snapshot(app, "quick-tour-\(mode)-\(index)")
                if index < 3 { tap(app.buttons["tour.next"]) }
            }
            tap(app.buttons["tour.end"])
            XCTAssertTrue(app.buttons["tour.end"].waitForNonExistence(timeout: 4))
            XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["settings.open"].isHittable)
            app.terminate()
        }
    }

    func testFirstLaunchManualPlanAndReplay() {
        let app = firstLaunchApp()
        acceptNotices(app)
        tap(app.buttons["onboarding.manual"])
        enter("2300", into: app.textFields["onboarding.calories"])
        if app.buttons["Done"].firstMatch.isHittable { tap(app.buttons["Done"].firstMatch) }
        snapshot(app, "onboarding-manual")
        showAndTap(app.buttons["onboarding.preview"], in: app)
        showAndTap(app.buttons["onboarding.start"], in: app)
        tap(app.buttons["onboarding.finish"])
        tap(app.buttons["settings.open"])
        showAndTap(app.buttons["settings.tour"], in: app)
        tap(app.buttons["tour.end"])
        XCTAssertTrue(app.buttons["tour.next"].waitForNonExistence(timeout: 4))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["tour.next"].exists)
    }

    func testPrivacyLinkOnFirstChatGPTConnection() {
        let app = firstLaunchApp()
        acceptNotices(app)
        showAndTap(app.buttons["onboarding.setup"], in: app)
        let chat = app.buttons["onboarding.chatgpt"]
        XCTAssertTrue(chat.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["mac-login"].exists)
        XCTAssertFalse(app.navigationBars["Account"].exists)
        let policy = app.descendants(matching: .any)["chatgpt.privacyPolicy"].firstMatch
        XCTAssertTrue(policy.waitForExistence(timeout: 5))
        for _ in 0..<3 where !policy.isHittable { app.swipeUp() }
        XCTAssertTrue(policy.isHittable)
        XCTAssertTrue(policy.label.contains("Privacy Policy"))
        snapshot(app, "ChatGPT privacy notice before sign-in")
        tap(policy)
        XCTAssertTrue(app.staticTexts["Where is my diary?"].waitForExistence(timeout: 6))
        tap(app.buttons["onboarding.closeDocument"])
        XCTAssertTrue(chat.waitForExistence(timeout: 5))
    }

    func testOnboardingCloudStatusTracksSuccessfulRetry() {
        let app = firstLaunchApp(["-testCloudRetry", "YES"])
        acceptNotices(app)
        showAndTap(app.buttons["onboarding.setup"], in: app)
        let cloud = app.buttons["onboarding.icloud"]
        XCTAssertTrue(cloud.waitForExistence(timeout: 6))
        showAndTap(cloud, in: app)
        let sync = app.buttons["settings.icloud.sync"]
        XCTAssertTrue(sync.waitForExistence(timeout: 6))
        tap(sync)
        let ready = NSPredicate(format: "label IN %@", ["Diary up to date", "Ready to sync"])
        XCTAssertTrue(app.staticTexts.matching(ready).firstMatch.waitForExistence(timeout: 6))
        snapshot(app, "onboarding-icloud-details")
        tap(app.buttons["onboarding.closeCloud"])
        XCTAssertTrue(cloud.waitForExistence(timeout: 5))
        XCTAssertTrue(cloud.label.contains("Diary up to date") || cloud.label.contains("Ready to sync"), cloud.label)
        XCTAssertTrue(cloud.isSelected)
        snapshot(app, "onboarding-icloud-ready")
        tap(app.buttons["onboarding.finish"])
        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 5))
    }

    func testFirstLaunchSetupIsOptionalAndStaysDismissed() {
        let app = firstLaunchApp()
        let next = app.buttons["onboarding.continue"]
        acceptNotices(app)
        showAndTap(app.buttons["onboarding.setup"], in: app)
        XCTAssertTrue(app.buttons["onboarding.finish"].waitForExistence(timeout: 8))
        snapshot(app, "onboarding-connections")
        XCTAssertTrue(app.buttons["onboarding.chatgpt"].isHittable)
        XCTAssertTrue(app.buttons["onboarding.icloud"].exists)
        showAndTap(app.buttons["onboarding.health"], in: app)
        XCTAssertTrue(app.switches["health.readWeight"].waitForExistence(timeout: 8))
        tap(app.buttons["health.close"])

        app.terminate()
        // A connection can create a local diary before setup is finished.
        app.launchArguments += ["-testSummary", "YES"]
        app.launch()
        let finish = app.buttons["onboarding.finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 8))

        app.terminate()
        app.launch()
        tap(finish)
        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 8))

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 8))
        XCTAssertFalse(finish.exists)
        XCTAssertFalse(next.exists)
        tap(app.buttons["settings.open"])
        XCTAssertTrue(app.buttons["settings.account"].exists)
        XCTAssertTrue(app.buttons["settings.health"].exists)
    }

    func testFirstLaunchThemePersistsThroughSetupAndSettings() {
        let app = firstLaunchApp()
        acceptNotices(app)
        showAndTap(app.buttons["onboarding.setup"], in: app)
        showAndTap(app.buttons["onboarding.appearance"], in: app)
        let next = app.buttons["settings.theme.apply"]
        let blue = app.buttons["settings.theme.background.blue"]
        let dark = app.segmentedControls["settings.theme.mode"].buttons["Dark"]
        showAndTap(blue, in: app)
        if !dark.isHittable { app.swipeDown() }
        tap(dark)
        XCTAssertTrue(dark.isSelected)
        XCTAssertTrue(next.isHittable)
        if !appIconChoice("classic", in: app).isHittable { app.swipeUp() }
        for (name, _) in Self.appIconChoices {
            XCTAssertTrue(appIconChoice(name, in: app).exists)
        }
        snapshot(app, "onboarding-theme-midnight")
        tap(next)
        XCTAssertTrue(app.buttons["onboarding.finish"].waitForExistence(timeout: 8))
        snapshot(app, "onboarding-connections-midnight")

        app.terminate()
        app.launch()
        showAndTap(app.buttons["onboarding.appearance"], in: app)
        XCTAssertTrue(blue.waitForExistence(timeout: 8))
        XCTAssertEqual(blue.value as? String, "Selected")
        XCTAssertTrue(dark.isSelected)
        tap(app.buttons["Cancel"])
        tap(app.buttons["onboarding.finish"])
        openThemeEditor(in: app)
        XCTAssertEqual(blue.value as? String, "Selected")
        XCTAssertTrue(dark.isSelected)
        XCTAssertFalse(app.buttons["settings.theme.apply"].isEnabled)
    }

    func testExistingDiaryOpensDirectlyAfterNotices() {
        let app = launch()
        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 8))

        app.terminate()
        app.launchArguments += ["-testOnboarding", "YES", "-testThemeDefaults", UUID().uuidString]
        app.launch()
        XCTAssertFalse(app.buttons["Today"].exists)
        acceptNotices(app)

        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["onboarding.continue"].exists)
        XCTAssertFalse(app.buttons["onboarding.finish"].exists)
    }

    private func tapSetting(_ identifier: String, in app: XCUIApplication) {
        let row = app.buttons[identifier]
        for _ in 0..<3 where !row.isHittable { app.swipeUp() }
        tap(row)
    }

    private func backToSettings(from title: String, in app: XCUIApplication) {
        tap(app.navigationBars[title].buttons.firstMatch)
        XCTAssertTrue(app.buttons["settings.close"].waitForExistence(timeout: 5))
    }

    private func requireSignedOutSettings(in app: XCUIApplication) throws {
        tap(app.buttons["settings.open"])
        let account = app.buttons["settings.account"]
        XCTAssertTrue(account.waitForExistence(timeout: 5))
        let status = account.label + " " + (account.value as? String ?? "")
        try XCTSkipUnless(status.contains("Sign in"), "Use a signed-out simulator to avoid loading the live model catalog.")
    }

    func testSettingsGroupsAndCloudStatus() throws {
        continueAfterFailure = false
        let app = layoutApp(["testSummary", "testCloudRetry"])
        tap(app.buttons["settings.open"])
        let cloud = app.buttons["settings.icloud"]
        XCTAssertTrue(cloud.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(cloud.frame.height, 44)
        XCTAssertLessThan(cloud.frame.midY, app.buttons["settings.health"].frame.midY)
        XCTAssertLessThan(app.buttons["settings.health"].frame.midY, app.buttons["settings.account"].frame.midY)
        XCTAssertFalse(app.switches["barcode.autoFill"].exists)
        snapshot(app, "settings-groups")
        tap(cloud)
        let lastSync = app.descendants(matching: .any)["settings.icloud.lastSync"].firstMatch
        XCTAssertTrue(lastSync.waitForExistence(timeout: 5))
        XCTAssertTrue(lastSync.label.contains("Last successful sync"), lastSync.label)
        XCTAssertEqual(lastSync.value as? String, "No sync recorded")
        let sync = app.buttons["settings.icloud.sync"]
        XCTAssertEqual(sync.label, "Try again")
        snapshot(app, "settings-icloud-offline")
        tap(sync)
        XCTAssertTrue(app.staticTexts["Diary up to date"].waitForExistence(timeout: 5))
        XCTAssertEqual(sync.label, "Sync now")
        let timestamp = try XCTUnwrap(lastSync.value as? String)
        XCTAssertFalse(timestamp.isEmpty)
        XCTAssertNotEqual(timestamp, "No sync recorded")
        snapshot(app, "settings-icloud")
        backToSettings(from: "Sync via iCloud", in: app)
        XCTAssertTrue(cloud.label.contains("Synced just now") || cloud.value as? String == "Synced just now")
        snapshot(app, "settings-synced")
    }

    func testSettingsProgressLayout() {
        continueAfterFailure = false
        let app = layoutApp(["testProgress"])
        tap(app.buttons["settings.open"])
        tapSetting("settings.progress.order", in: app)
        let preview = app.descendants(matching: .any)["settings.progress.preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let energyFirst = "Weight, Energy balance, Weight changes"
        let changesFirst = "Weight, Weight changes, Energy balance"
        let original = preview.value as? String
        XCTAssertTrue(original == energyFirst || original == changesFirst)
        let showChanges = original == energyFirst
        let alternate = showChanges ? changesFirst : energyFirst

        func select(_ title: String) {
            tap(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch)
        }

        select(showChanges ? "Weight changes" : "Energy balance")
        XCTAssertEqual(preview.value as? String, alternate)
        snapshot(app, "settings-progress-layout")
        backToSettings(from: "Progress layout", in: app)
        tap(app.buttons["settings.close"])
        tab("Progress", in: app)
        let changes = app.buttons["progress.changes.7"]
        let energy = app.descendants(matching: .any)["progress.energy.chart"]
        XCTAssertTrue(changes.waitForExistence(timeout: 6))
        XCTAssertTrue(energy.exists)
        XCTAssertEqual(changes.frame.midY < energy.frame.midY, showChanges)

        tap(app.buttons["settings.open"])
        tapSetting("settings.progress.order", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.value as? String, alternate)
        select(showChanges ? "Energy balance" : "Weight changes")
        XCTAssertEqual(preview.value as? String, original)
    }

    func testSettingsBarcodePreference() {
        // Set the preference only for this launch. Never change consent on the test device.
        let app = layoutApp(["barcodeAutoFill"])
        tap(app.buttons["settings.open"])
        tapSetting("settings.barcode", in: app)
        let preference = app.switches["barcode.autoFill"].firstMatch
        XCTAssertTrue(preference.waitForExistence(timeout: 5))
        XCTAssertEqual(preference.value as? String, "1")
        let disclosure = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "ingredients", "OpenAI"
        )).firstMatch
        XCTAssertTrue(disclosure.exists)
        snapshot(app, "settings-barcode")
        backToSettings(from: "Barcode scans", in: app)
    }

    func testSettingsHealthNutritionSource() {
        continueAfterFailure = false
        let app = layoutApp(["testHealthSources"])
        let health = app.buttons["settings.health"]
        func needsSource() -> Bool {
            health.label.contains("Choose source") || health.value as? String == "Choose source"
        }
        XCTAssertTrue(app.buttons["health.chooseSource"].waitForExistence(timeout: 5))
        tap(app.buttons["settings.open"])
        XCTAssertTrue(health.waitForExistence(timeout: 5))
        XCTAssertTrue(needsSource())
        snapshot(app, "settings-source-required")
        tap(health)
        let source = app.buttons.matching(NSPredicate(format: "label == %@", "Other tracker")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "health.source").count, 2)
        XCTAssertFalse(source.isSelected)
        XCTAssertFalse(app.buttons["health.apply"].isEnabled)
        snapshot(app, "settings-health-sources")
        // This fixture already has an import. Changing only its local source needs no Health permission.
        tap(source)
        XCTAssertTrue(source.isSelected)
        snapshot(app, "settings-health-selected")
        tap(app.buttons["health.apply"])
        XCTAssertTrue(health.waitForExistence(timeout: 5))
        XCTAssertFalse(needsSource())
        app.terminate()
        app.launch()
        let total = app.staticTexts["overview.today.energy"]
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(total.label, "1,450 kcal")
        XCTAssertFalse(app.buttons["health.chooseSource"].exists)
    }

    func testFoodModelSettingsOpensAndRetainsInstructions() throws {
        let app = launch()
        try requireSignedOutSettings(in: app)
        tapSetting("settings.model", in: app)
        let instructions = app.textViews["modelSettings.instructions"]
        for _ in 0..<3 where !instructions.isHittable { app.swipeUp() }
        XCTAssertTrue(instructions.waitForExistence(timeout: 5))
        instructions.tap()
        instructions.typeText("My usual coffee uses oat milk.")
        backToSettings(from: "Model & instructions", in: app)
        tapSetting("settings.model", in: app)
        for _ in 0..<3 where !instructions.isHittable { app.swipeUp() }
        XCTAssertTrue(instructions.waitForExistence(timeout: 5))
        XCTAssertTrue((instructions.value as? String)?.contains("My usual coffee uses oat milk.") == true)
    }

    func testConnectionCheckRequiresSignIn() throws {
        let app = launch()
        try requireSignedOutSettings(in: app)
        tapSetting("settings.model", in: app)
        XCTAssertTrue(app.buttons["modelSettings.signIn"].waitForExistence(timeout: 5))
        snapshot(app, "settings-model-signed-out")
        backToSettings(from: "Model & instructions", in: app)
        tapSetting("settings.account", in: app)
        let check = app.buttons["modelSettings.testConnection"]
        for _ in 0..<3 where !check.isHittable { app.swipeUp() }
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertEqual(check.label, "Test connection")
        XCTAssertFalse(check.isEnabled)
        snapshot(app, "Connection test while signed out")
        backToSettings(from: "ChatGPT", in: app)
    }

    func testLiveModelConnectionFromSettings() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AINSI_LIVE_CONNECTION_UI"] == "1",
                          "Requires simulator sign-in and uses the ChatGPT plan.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-foodAnalysisModel", "gpt-6.1-terra",
                               "-foodAnalysisInstructions", ""]
        app.launch()
        tap(app.buttons["settings.open"])
        tapSetting("settings.account", in: app)
        let button = app.buttons["modelSettings.testConnection"]
        for _ in 0..<3 where !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertTrue(button.isEnabled)
        tap(button)
        let reply = app.staticTexts["modelSettings.connectionResult"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 65))
        XCTAssertTrue(reply.label.contains("Terra") && reply.label.contains("OK"), reply.label)
        XCTAssertTrue(button.isEnabled)
        snapshot(app, "Model connection result")
    }

    private func assertShareSheet(named title: String, in app: XCUIApplication) {
        // The system share sheet can omit the extension in the file preview.
        let file = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS[c] %@", title
        )).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 8), app.debugDescription)
        let activities = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'ActivityListView' OR label == 'Save to Files'"
        )).firstMatch
        XCTAssertTrue(activities.waitForExistence(timeout: 5), app.debugDescription)
    }

    func testSettingsSharesDiagnosticsFile() {
        let app = launch()
        tap(app.buttons["settings.open"])
        tapSetting("settings.feedback", in: app)
        let share = app.buttons["settings.diagnostics"]
        for _ in 0..<3 where !share.isHittable { app.swipeUp() }
        XCTAssertEqual(share.label, "Share diagnostics")
        XCTAssertGreaterThanOrEqual(share.frame.height, 44)
        snapshot(app, "Share diagnostics in Settings")
        tap(share)
        assertShareSheet(named: "Ainsi Diagnostics", in: app)
        snapshot(app, "Diagnostics file")
    }

    func testInterruptedMealSharesDiagnostics() {
        continueAfterFailure = false
        let app = layoutApp(["ainsiTestStop"])
        tab("Add", in: app)
        let sample = app.buttons["scan.sample"]
        reveal(sample, in: app)
        tap(sample)
        tap(app.buttons["scan.analyze"])
        XCTAssertTrue(app.buttons["scan.stop"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        openDraft(in: app)
        let alert = app.alerts["Analysis interrupted"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["Try again"].exists)
        XCTAssertTrue(alert.buttons["Keep editing"].exists)
        tap(alert.buttons["Share diagnostics"])
        assertShareSheet(named: "Ainsi Diagnostics", in: app)
    }

    func testSettingsShowsTelegramFeedbackLink() {
        continueAfterFailure = false
        let app = layoutApp([])
        tap(app.buttons["settings.open"])
        tapSetting("settings.feedback", in: app)
        let link = app.descendants(matching: .any)["settings.telegram"].firstMatch
        for _ in 0..<3 where !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.isHittable)
        XCTAssertEqual(link.label, "Join Ainsi Beta on Telegram")
        XCTAssertGreaterThanOrEqual(link.frame.height, 44)
        snapshot(app, "telegram-feedback")
    }

    func testSettingsShowsAppVersionAndBuild() {
        let app = launch()
        tap(app.buttons["settings.open"])
        tapSetting("settings.about", in: app)
        let version = app.staticTexts["settings.version"]
        for _ in 0..<3 where !version.isHittable { app.swipeUp() }
        XCTAssertTrue(version.isHittable)
        XCTAssertNotNil(version.label.range(of: #"^Ainsi [0-9]+(\.[0-9]+)+ \([0-9]+\)$"#,
                                            options: .regularExpression))
        snapshot(app, "settings-version")
    }

    func testSettingsShowsPrivacyPolicyAndGitHubLinks() {
        let app = layoutApp([])
        tap(app.buttons["settings.open"])
        tapSetting("settings.about", in: app)
        for (identifier, title) in [("settings.github", "GitHub"), ("settings.privacyPolicy", "Privacy Policy")] {
            let link = app.descendants(matching: .any)[identifier].firstMatch
            for _ in 0..<3 where !link.isHittable { app.swipeUp() }
            XCTAssertTrue(link.isHittable)
            XCTAssertEqual(link.label, title)
        }
    }

    func testHealthSettingsAreOptIn() {
        let app = launch()
        tap(app.buttons["settings.open"])
        tap(app.buttons["settings.health"])
        XCTAssertTrue(app.switches["health.readWeight"].waitForExistence(timeout: 8))
        snapshot(app, "health-import-and-share")
        let backupNotice = app.staticTexts["health.backupNotice"]
        for _ in 0..<4 where !backupNotice.exists { app.swipeUp() }
        XCTAssertTrue(backupNotice.waitForExistence(timeout: 8))
        XCTAssertTrue(backupNotice.label.contains("entire diary"))
        XCTAssertTrue(backupNotice.label.contains("turn off sync"))
        let connect = app.buttons["health.connect"]
        for _ in 0..<4 where !connect.isHittable { app.swipeUp() }
        XCTAssertTrue(connect.isHittable)
        snapshot(app, "health-before-connect")
        tap(connect)
        XCTAssertTrue(app.buttons["health.confirm"].waitForExistence(timeout: 5))
        snapshot(app, "health-confirm-sharing")
        tap(app.navigationBars["Confirm sharing"].buttons.firstMatch)
        for _ in 0..<4 where !app.switches["health.writeNutrition"].exists { app.swipeDown() }
        XCTAssertTrue(app.switches["health.writeNutrition"].exists)
        XCTAssertFalse(app.buttons["health.sync"].exists)
        backToSettings(from: "Apple Health", in: app)
        tap(app.buttons["settings.close"])
        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 8))
    }

    private static let appIconChoices = [("classic", "Classic"), ("garden", "Garden"),
                                         ("coast", "Coast"), ("bloom", "Bloom")]

    private func appIconChoice(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["settings.appIcon." + name]
    }

    private func themeApp() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testThemeDefaults", UUID().uuidString]
        if let category = ProcessInfo.processInfo.environment["AINSI_TEXT_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", category]
        }
        app.launch()
        return app
    }

    private func openThemeEditor(in app: XCUIApplication) {
        tap(app.buttons["settings.open"])
        tapSetting("settings.theme", in: app)
        XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 8))
    }

    private func leaveThemeEditor(in app: XCUIApplication) {
        let back = app.navigationBars["Appearance"].buttons.matching(
            NSPredicate(format: "identifier != %@", "settings.theme.apply")
        ).firstMatch
        tap(back)
        XCTAssertTrue(app.buttons["settings.theme"].waitForExistence(timeout: 8))
    }

    private func applyTheme(in app: XCUIApplication) {
        let apply = app.buttons["settings.theme.apply"]
        XCTAssertTrue(apply.isEnabled)
        tap(apply)
        let applied = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == NO"), object: apply)
        XCTAssertEqual(XCTWaiter.wait(for: [applied], timeout: 8), .completed)
    }

    func testAppIconGalleryShowsAllChoices() {
        let app = themeApp()
        openThemeEditor(in: app)
        snapshot(app, "settings-theme-editor")
        var selectedNames: [String] = []
        for (name, title) in Self.appIconChoices {
            let option = appIconChoice(name, in: app)
            reveal(option, in: app)
            XCTAssertTrue(option.label.contains(title), option.label)
            XCTAssertGreaterThanOrEqual(option.frame.height, 44)
            if option.value as? String == "Selected" { selectedNames.append(name) }
        }
        XCTAssertEqual(selectedNames.count, 1)
        guard let selected = selectedNames.first else { return }
        snapshot(app, "settings-theme-accents")
        let alternative = appIconChoice(selected == "bloom" ? "garden" : "bloom", in: app)
        reveal(alternative, in: app)
        tap(alternative)
        XCTAssertEqual(alternative.value as? String, "Selected")
        XCTAssertTrue(app.buttons["settings.theme.apply"].isEnabled)
        leaveThemeEditor(in: app)
        tap(app.buttons["settings.theme"])
        let original = appIconChoice(selected, in: app)
        reveal(original, in: app)
        XCTAssertEqual(original.value as? String, "Selected")
        XCTAssertFalse(app.buttons["settings.theme.apply"].isEnabled)
    }

    func testAppIconSelectionSurvivesRelaunchAndCanRestoreClassic() throws {
        let app = themeApp()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func expectSelected(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
            let selection = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Selected"),
                                                       object: appIconChoice(name, in: app))
            XCTAssertEqual(XCTWaiter.wait(for: [selection], timeout: 8), .completed,
                           "Expected the \(name) icon to be selected.", file: file, line: line)
            for (other, _) in Self.appIconChoices where other != name {
                XCTAssertNotEqual(appIconChoice(other, in: app).value as? String, "Selected", file: file, line: line)
            }
        }

        func select(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
            let option = appIconChoice(name, in: app)
            let failure = app.alerts["Couldn’t change the app icon"]
            let busyMessage = "iOS is busy changing the icon. Try again in a moment."
            let maxAttempts = 3
            for attempt in 1...maxAttempts {
                reveal(option, in: app)
                if option.value as? String == "Selected" {
                    expectSelected(name, file: file, line: line)
                    return
                }
                tap(option, file: file, line: line)
                expectSelected(name, file: file, line: line)
                let apply = app.buttons["settings.theme.apply"]
                XCTAssertTrue(apply.isEnabled, file: file, line: line)
                tap(apply, file: file, line: line)
                let confirmation = app.alerts.buttons["OK"].firstMatch
                if confirmation.waitForExistence(timeout: 2) {
                    if !failure.exists { confirmation.tap() }
                } else {
                    let systemConfirmation = springboard.alerts.buttons["OK"].firstMatch
                    if systemConfirmation.waitForExistence(timeout: 2) { systemConfirmation.tap() }
                }

                guard failure.exists else {
                    expectSelected(name, file: file, line: line)
                    XCTAssertFalse(apply.isEnabled, file: file, line: line)
                    return
                }
                let busy = failure.staticTexts[busyMessage].exists
                let message = failure.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
                tap(failure.buttons["OK"], file: file, line: line)
                guard busy else {
                    XCTFail("iOS rejected the \(name) icon. \(message)", file: file, line: line)
                    return
                }
                if option.value as? String == "Selected" {
                    expectSelected(name, file: file, line: line)
                    return
                }
                guard attempt < maxAttempts else {
                    #if targetEnvironment(simulator)
                    let version = ProcessInfo.processInfo.operatingSystemVersion
                    if version.majorVersion == 26 && version.minorVersion == 2 {
                        throw XCTSkip("The iOS 26.2 simulator kept the LaunchServices icon alert token busy.")
                    }
                    #endif
                    XCTFail("iOS stayed busy changing to the \(name) icon after \(maxAttempts) attempts.",
                            file: file, line: line)
                    return
                }
                // LaunchServices can briefly hold the previous icon alert token.
                Thread.sleep(forTimeInterval: 2)
            }
        }

        openThemeEditor(in: app)
        try select("classic")
        expectSelected("classic")
        try select("garden")
        try select("coast")
        try select("bloom")
        snapshot(app, "settings-app-icon-bloom")

        app.terminate()
        app.launch()
        openThemeEditor(in: app)
        expectSelected("bloom")
        try select("classic")
        snapshot(app, "settings-app-icon-classic")
    }

    func testThemeGalleryAppliesOnlyConfirmedSelectionAndSurvivesRelaunch() {
        let app = themeApp()
        let row = app.buttons["settings.theme"]
        let apply = app.buttons["settings.theme.apply"]
        let neutral = app.buttons["settings.theme.background.neutral"]
        let blue = app.buttons["settings.theme.background.blue"]
        let mode = app.segmentedControls["settings.theme.mode"]

        func expectMode(_ name: String) {
            XCTAssertTrue(mode.waitForExistence(timeout: 8))
            XCTAssertTrue(mode.buttons[name].isSelected, "Expected appearance mode " + name)
        }

        func selectMode(_ name: String) {
            let choice = mode.buttons[name]
            reveal(choice, in: app)
            tap(choice)
            expectMode(name)
        }

        openThemeEditor(in: app)
        XCTAssertTrue(neutral.waitForExistence(timeout: 8))
        XCTAssertEqual(neutral.value as? String, "Selected")
        XCTAssertFalse(apply.isEnabled)
        expectMode("System")
        reveal(blue, in: app)
        tap(blue)
        XCTAssertEqual(blue.value as? String, "Selected")
        selectMode("Light")
        XCTAssertTrue(apply.isEnabled)
        snapshot(app, "theme-blue-light-preview")
        leaveThemeEditor(in: app)

        tap(row)
        XCTAssertEqual(neutral.value as? String, "Selected")
        expectMode("System")
        XCTAssertFalse(apply.isEnabled)
        reveal(blue, in: app)
        tap(blue)
        selectMode("Dark")
        applyTheme(in: app)
        expectMode("Dark")
        leaveThemeEditor(in: app)
        XCTAssertTrue(row.label.contains("Midnight") || row.value as? String == "Midnight" || row.staticTexts["Midnight"].exists)

        app.terminate()
        app.launch()
        tab("Today", in: app)
        snapshot(app, "diary-midnight")
        openThemeEditor(in: app)
        XCTAssertEqual(blue.value as? String, "Selected")
        expectMode("Dark")
        XCTAssertFalse(apply.isEnabled)
        selectMode("System")
        applyTheme(in: app)
        leaveThemeEditor(in: app)
        tap(row)
        XCTAssertEqual(blue.value as? String, "Selected")
        expectMode("System")
        leaveThemeEditor(in: app)
        tap(app.buttons["settings.close"])
        let diary = app.buttons["Today"]
        XCTAssertTrue(diary.waitForExistence(timeout: 8))
        XCTAssertTrue(diary.isSelected)
        XCTAssertTrue(app.navigationBars["Today"].exists)
    }

    private func scrollToMacros(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.705))
        start.press(forDuration: 0.08, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.115)), withVelocity: .slow, thenHoldForDuration: 0.25)
    }

    private func reviewApp(_ value: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testPlanReview", value]
        app.launch()
        return app
    }

    private func assertVisibleTargetGuidance(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        // On Duo the underlying Today reminder remains in the accessibility tree.
        let notes = app.staticTexts.matching(identifier: "targets.guidance")
        XCTAssertTrue(notes.firstMatch.waitForExistence(timeout: 5), file: file, line: line)
        guard let note = notes.allElementsBoundByIndex.last(where: { $0.isHittable }) else {
            return XCTFail("No visible guidance in the active sheet", file: file, line: line)
        }
        XCTAssertTrue(note.label.contains("medical advice"), file: file, line: line)
        XCTAssertFalse(note.frame.isEmpty, file: file, line: line)
        XCTAssertTrue(app.frame.contains(note.frame), file: file, line: line)
    }

    func testGoalSetupMaintainsFixedRange() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES"]
        app.launch()
        tab("Progress", in: app)
        tap(app.buttons["goal.edit"])
        XCTAssertTrue(app.buttons["goal.preview"].waitForExistence(timeout: 6))
        snapshot(app, "Goals - calculate")
        tap(app.buttons["Maintain"])
        let automatic = app.switches["goal.automatic"].firstMatch
        XCTAssertTrue(automatic.waitForExistence(timeout: 5))
        app.swipeUp()
        snapshot(app, "Goals - maintain")
        XCTAssertEqual(automatic.value as? String, "0")
        automatic.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        tap(app.buttons["goal.preview"])
        XCTAssertTrue(app.buttons["goal.start"].waitForExistence(timeout: 6))
        snapshot(app, "Goals - preview")
        assertVisibleTargetGuidance(in: app)
        tap(app.buttons["goal.start"])
        XCTAssertTrue(app.buttons["goal.start"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["progress.range.status"].waitForExistence(timeout: 8))
        snapshot(app, "Goals - saved range")
        tap(app.buttons["goal.edit"])
        XCTAssertTrue(automatic.waitForExistence(timeout: 5))
        XCTAssertEqual(automatic.value as? String, "1")
    }

    func testSetDeadlineAndManualTargets() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES"]
        app.launch()
        tab("Progress", in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["By date"])
        XCTAssertTrue(app.datePickers["goal.deadline"].waitForExistence(timeout: 4))
        app.swipeUp()
        snapshot(app, "Goals - by date")
        tap(app.buttons["goal.preview"])
        tap(app.buttons["goal.start"])
        XCTAssertTrue(app.buttons["goal.start"].waitForNonExistence(timeout: 5))
        tap(app.buttons["goal.edit"])
        XCTAssertTrue(app.datePickers["goal.deadline"].waitForExistence(timeout: 6))
        tap(app.buttons["Enter manually"])
        XCTAssertTrue(app.textFields["setup.calories"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["targets.guidance"].exists)
        snapshot(app, "Goals - manual")
        let calories = app.textFields["setup.calories"]
        tap(calories)
        tap(app.buttons["goal.clear"])
        calories.typeText("2280")
        tap(app.buttons["goal.keyboard.done"])
        tap(app.buttons["goal.preview"])
        tap(app.buttons["goal.start"])
        XCTAssertTrue(app.buttons["goal.start"].waitForNonExistence(timeout: 5))
        tap(app.buttons["goal.edit"])
        XCTAssertTrue(app.textFields["setup.calories"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["setup.calories"].value as? String, "2280")
        XCTAssertFalse(app.switches["goal.automatic"].exists)
    }

    func testWeeklyChangeFromToday() {
        let app = reviewApp("loss")
        tap(app.buttons["today.review"])
        XCTAssertTrue(app.buttons["weekly.apply"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["weekly.apply"].label.contains("2,310"))
        snapshot(app, "Review - proposed")
        assertVisibleTargetGuidance(in: app)
        tap(app.buttons["weekly.details"])
        snapshot(app, "Review - evidence")
        // Duo puts Back in the side toolbar, outside the navigation bar.
        let back = app.navigationBars["Review details"].buttons.firstMatch
        tap(back.exists ? back : app.buttons["BackButton"].firstMatch)
        tap(app.buttons["weekly.apply"])
        XCTAssertTrue(app.buttons["today.review"].waitForNonExistence(timeout: 6))
    }

    func testOutsideRangeAndMonitorFromToday() {
        let app = reviewApp("outside")
        tap(app.buttons["today.review"])
        XCTAssertTrue(app.buttons["weekly.return"].waitForExistence(timeout: 6))
        snapshot(app, "Review - outside")
        tap(app.buttons["weekly.monitor"])
        XCTAssertTrue(app.buttons["today.review"].waitForNonExistence(timeout: 6))
        tab("Progress", in: app)
        snapshot(app, "Review - range")
        let link = app.buttons["progress.checkin"]
        reveal(link, in: app)
        tap(link)
        XCTAssertTrue(app.buttons["weekly.keep"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["weekly.return"].exists)
    }

    func testTemporaryReturnStopsWithoutChangingTheRegularPlan() {
        let app = reviewApp("outside")
        tap(app.buttons["today.review"])
        tap(app.buttons["weekly.return"])
        XCTAssertTrue(app.buttons["today.review"].waitForNonExistence(timeout: 6))
        tab("Progress", in: app)
        let link = app.buttons["progress.checkin"]
        reveal(link, in: app)
        tap(link)
        XCTAssertTrue(app.buttons["weekly.endReturn"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["weekly.customise"].exists)
        snapshot(app, "Review - returning")
        tap(app.buttons["weekly.endReturn"])
        XCTAssertTrue(app.buttons["weekly.endReturn"].waitForNonExistence(timeout: 6))
        tab("Today", in: app)
        XCTAssertTrue(app.staticTexts["goal.target"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["goal.target"].value as? String, "2400 kcal")
    }

    func testUndoAutomaticUpdateFromToday() {
        let app = reviewApp("auto")
        tap(app.buttons["today.review"])
        XCTAssertTrue(app.buttons["weekly.undo"].waitForExistence(timeout: 6))
        snapshot(app, "Review - automatic")
        tap(app.buttons["weekly.undo"])
        XCTAssertTrue(app.buttons["today.review"].waitForNonExistence(timeout: 6))
    }

    func testOverviewGoalSummary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES"]
        app.launch()
        tab("Progress", in: app)
        let edit = app.buttons["goal.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["weekly.open"].exists)
        XCTAssertEqual(edit.label, "Edit goal")
        XCTAssertTrue((edit.value as? String)?.contains("75 kg") == true)
        XCTAssertTrue((app.buttons["progress.goals.calories"].value as? String)?.contains("2,280") == true)
        let week = app.buttons["progress.week"]
        reveal(week, in: app)
        tap(week)
        XCTAssertTrue(app.staticTexts["goal.summary.balance"].waitForExistence(timeout: 5))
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
        tap(app.buttons["goal.advanced"])
        XCTAssertTrue(app.buttons["goal.save"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["goal.weight"].value as? String, "75")
    }

    func testOverviewReviewReminder() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES", "-testReviewDue", "YES"]
        app.launch()
        tab("Progress", in: app)
        let review = app.buttons["weekly.open"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        XCTAssertTrue(review.isHittable)
        XCTAssertEqual(app.buttons["Progress"].value as? String, "Weekly review due")
        XCTAssertLessThan(review.frame.midY, app.buttons["weight.add"].frame.midY)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Review reminder"
        shot.lifetime = .keepAlways
        add(shot)
        tap(review)
        let summary = app.staticTexts["weekly.change"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("starting maintenance"), summary.label)
        XCTAssertFalse(app.buttons["weekly.apply"].exists)
        XCTAssertTrue(app.buttons["weekly.details"].exists)
        tap(app.buttons["weekly.keep"])
        XCTAssertTrue(app.buttons["goal.edit"].waitForExistence(timeout: 8))
        XCTAssertFalse(review.exists)
        XCTAssertTrue((app.buttons["goal.edit"].value as? String)?.contains("75 kg") == true)
    }

    func testRapidForecastReversals() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES"]
        app.launch()
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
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
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
        let plot = app.descendants(matching: .any)["forecast.plot"]
        XCTAssertTrue(plot.waitForExistence(timeout: 5))
        let reading = app.staticTexts["forecast.reading"]
        func scrub() {
            plot.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
                .press(forDuration: 0.15, thenDragTo: plot.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.5)))
        }
        XCTAssertTrue(app.buttons["forecast.plan"].isSelected)
        XCTAssertFalse(app.buttons["forecast.summary"].isSelected)
        tap(app.buttons["forecast.summary"])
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
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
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
        tap(app.buttons["goal.advanced"])
        XCTAssertTrue(rate.waitForExistence(timeout: 5))
        XCTAssertEqual(rate.value as? String, "300")
        XCTAssertEqual(weeks.value as? String, "16.67")
    }

    func testEditableWeightEquation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES"]
        app.launch()
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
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
        tap(app.buttons["goal.advanced"])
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
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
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
        tap(app.buttons["goal.advanced"])
        XCTAssertTrue(goal.waitForExistence(timeout: 5))
        XCTAssertEqual(goal.value as? String, "77.5")
        XCTAssertEqual(app.textFields["goal.fiber"].value as? String, "30")
    }

    func testNutrientGuidesFollowCaloriesAndWeight() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES", "-testReviewDue", "YES"]
        app.launch()
        tab("Progress", in: app)
        reveal(app.buttons["weekly.open"], in: app)
        tap(app.buttons["weekly.open"])
        tap(app.buttons["weekly.customise"])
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
        tab("Progress", in: app)
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        reveal(app.buttons["weekly.open"], in: app)
        tap(app.buttons["weekly.open"])
        tap(app.buttons["weekly.customise"])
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
        tab("Progress", in: app)
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        reveal(app.buttons["weekly.open"], in: app)
        tap(app.buttons["weekly.open"])
        tap(app.buttons["weekly.customise"])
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
        tap(app.buttons["targets.apply"])
        XCTAssertTrue(app.buttons["goal.edit"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["weekly.open"].exists)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
        XCTAssertTrue(app.textFields["goal.fiber"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["goal.fiber"].value as? String, grams)
    }

    func testTodayWeightReminderWithFoodAndAddMenu() {
        continueAfterFailure = false
        let app = layoutApp(["testSummary"])
        let reminder = app.buttons["overview.weight.log"]
        let log = app.staticTexts["Food log"]
        let value = app.textFields["weight.value"]
        let date = app.buttons["weight.date"]
        XCTAssertTrue(log.waitForExistence(timeout: 6))
        XCTAssertTrue(reminder.isHittable)
        XCTAssertLessThanOrEqual(reminder.frame.maxY, log.frame.minY)
        snapshot(app, "Today weight reminder with lunch")
        tap(reminder)
        XCTAssertEqual(date.value as? String, dayKey(Date()))
        enter("81", into: value)
        tap(app.buttons["weight.save"])
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 3))

        tap(app.buttons["Add"])
        tap(app.buttons["add.weight"])
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        XCTAssertEqual(value.value as? String, "81.0")
        tap(app.buttons["Cancel"])
        selectDay(-1, in: app)
        tap(app.buttons["Add"])
        tap(app.buttons["add.weight"])
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        XCTAssertEqual(date.value as? String, dayKey(yesterday))
        tap(app.buttons["Cancel"])
        XCTAssertTrue(dayButton(-1, in: app).isSelected)
    }

    func testWeightAndGoal() {
        let app = launch()
        let reminder = app.buttons["overview.weight.log"]
        let food = app.buttons["overview.food"]
        XCTAssertTrue(food.waitForExistence(timeout: 8))
        reveal(reminder, in: app)
        XCTAssertGreaterThanOrEqual(reminder.frame.height, 44)
        snapshot(app, "overview-weight-actions")
        selectDay(-1, in: app)
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 3), "Past days must not prompt for weight")
        selectDay(0, in: app)
        XCTAssertTrue(reminder.waitForExistence(timeout: 4))
        reveal(reminder, in: app)
        tap(reminder)
        XCTAssertEqual(app.buttons["weight.date"].value as? String, dayKey(Date()))
        enter("81", into: app.textFields["weight.value"])
        tap(app.buttons["weight.save"])
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 5), "Saving today's weight should dismiss the reminder")
        XCTAssertTrue(food.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.collectionViews["date.days"].waitForExistence(timeout: 8))
        XCTAssertFalse(reminder.exists, "A saved weigh-in must suppress the reminder after relaunch")
        tab("Progress", in: app)
        let weight = app.buttons["weight.add"]
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        XCTAssertEqual(weight.label, "Edit weight")
        XCTAssertTrue((weight.value as? String)?.contains("81.0 kg") == true)
        let average = app.descendants(matching: .any)["weight.average"]
        XCTAssertTrue(average.waitForExistence(timeout: 8))
        XCTAssertTrue(average.label.contains("81"))
        XCTAssertFalse(app.staticTexts["Dashes mark days without a weigh-in."].exists)
        let chart = app.descendants(matching: .any)["weight.chart"]
        XCTAssertTrue(chart.label.contains("4 weeks"))
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["weight.chart.clear"].waitForExistence(timeout: 4))
        for name in ["3 months", "1 year", "7 days"] {
            let range = app.segmentedControls["weight.range"].buttons[name]
            tap(range)
            XCTAssertTrue(range.isSelected)
            XCTAssertFalse(app.buttons["weight.chart.clear"].exists)
            XCTAssertEqual(weight.label, "Edit weight")
            XCTAssertTrue(average.label.contains("81"))
            XCTAssertTrue(chart.label.contains(name))
        }
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
        let clear = app.buttons["weight.chart.clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        XCTAssertEqual(weight.label, "Log weight")
        tap(weight)
        let earlier = Calendar.current.date(byAdding: .day, value: -7, to: Date())!
        XCTAssertEqual(app.buttons["weight.date"].value as? String, dayKey(earlier))
        enter("82", into: app.textFields["weight.value"])
        tap(app.buttons["weight.save"])
        tap(clear)
        XCTAssertTrue(average.label.contains("81.0"))
        XCTAssertTrue(app.staticTexts["weight.change"].label.contains("1.0 kg"))
        XCTAssertEqual(weight.label, "Edit weight")
        snapshot(app, "Weight chart with selected period")
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
        tap(app.buttons["Lose"])
        enter("2200", into: app.textFields["goal.baseline"])
        tap(app.buttons["goal.save"])
        tab("Today", in: app)
        let target = app.staticTexts["goal.target"]
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        XCTAssertEqual(target.label, "Calorie target")
        XCTAssertEqual(target.value as? String, "1980 kcal")
    }

    func testSetProteinPerKiloFromOverview() {
        let app = launch()
        reveal(app.buttons["overview.weight.log"], in: app)
        tap(app.buttons["overview.weight.log"])
        enter("80", into: app.textFields["weight.value"])
        tap(app.buttons["weight.save"])
        reveal(app.buttons["overview.setMacroTargets"], in: app)
        tap(app.buttons["overview.setMacroTargets"])
        reveal(app.buttons["weekly.protein.unit"], in: app)
        tap(app.buttons["weekly.protein.unit"])
        tap(app.buttons["weekly.protein.kg"])
        enter("1.8", into: app.textFields["goal.protein.rate"])
        if app.buttons["goal.keyboard.done"].exists { tap(app.buttons["goal.keyboard.done"]) }
        let basis = app.descendants(matching: .any)["goal.protein.reference"]
        XCTAssertTrue(basis.label.contains("80 kg"))
        XCTAssertTrue(basis.label.contains("144 g/day"))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Protein per kilo"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        tap(app.buttons["goal.save"])
        app.terminate()
        app.launch()
        let protein = app.descendants(matching: .any)["overview.today.protein"]
        XCTAssertTrue(protein.waitForExistence(timeout: 8))
        XCTAssertTrue(protein.label.contains("of 144 g"))
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
        XCTAssertEqual(app.textFields["goal.protein"].value as? String, "144")
        XCTAssertTrue(app.staticTexts["goal.protein.reference"].label.contains("1.80 g/kg"))
    }

    func testDailyMacroTargetsPersistWithoutBackfillingEarlierDates() {
        let app = launch()
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
        for (field, value) in [("protein", "160"), ("fat", "60,5"), ("carbs", "220")] {
            let input = app.textFields["goal." + field]
            reveal(input, in: app)
            enter(value, into: input)
        }
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["goal.save"])
        app.terminate()
        app.launch()
        XCTAssertTrue(app.collectionViews["date.days"].waitForExistence(timeout: 8))
        for (field, value) in [("protein", "160"), ("fat", "61"), ("carbs", "220"), ("fiber", "30")] {
            let nutrient = app.descendants(matching: .any)["overview.today." + field]
            XCTAssertTrue(nutrient.label.contains("of " + value + " g"))
            XCTAssertTrue(nutrient.label.contains("0 of "), "An empty day starts at zero")
        }
        selectDay(-1, in: app)
        XCTAssertFalse(app.descendants(matching: .any)["overview.today.protein"].exists)
        selectDay(0, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["overview.today.protein"].label.contains("of 160 g"))
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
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
        XCTAssertTrue(app.collectionViews["date.days"].waitForExistence(timeout: 8))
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
            tab("Progress", in: app)
            XCTAssertTrue(app.buttons["weekly.open"].waitForExistence(timeout: 8))
        }
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
        enter("2200", into: app.textFields["goal.baseline"])
        tap(app.buttons["goal.save"])
        tab("Today", in: app)
        XCTAssertTrue(app.staticTexts["goal.target"].waitForExistence(timeout: 8))
        startReviewDay()
        tap(app.buttons["weekly.open"])
        tap(app.buttons["weekly.customise"])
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
        XCTAssertTrue(app.buttons["targets.apply"].isEnabled)
        tap(app.buttons["targets.apply"])
        XCTAssertTrue(app.buttons["weekly.open"].waitForNonExistence(timeout: 8))
        tab("Today", in: app)
        XCTAssertTrue(app.staticTexts["goal.target"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["goal.target"].value as? String, "2400 kcal")

        manualEntry(in: app)
        enter("Budget lunch", into: app.textFields["food.name"])
        reveal(app.textFields["food.kcal"], in: app)
        enter("800", into: app.textFields["food.kcal"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        XCTAssertTrue(app.descendants(matching: .any)["food.budget"].label.contains("1,600"))
        tap(app.buttons["food.save"])
        tab("Today", in: app)
        returnToTop(app)
        let remaining = app.descendants(matching: .any)["overview.remaining.energy"]
        XCTAssertTrue(remaining.waitForExistence(timeout: 8))
        XCTAssertTrue(remaining.label.contains("1,600"))
        XCTAssertTrue(app.staticTexts["overview.today.energy"].label.contains("800"))
        startReviewDay()
        let openedAt = Date()
        tap(app.buttons["weekly.open"])
        tap(app.buttons["weekly.customise"])
        XCTAssertEqual(app.textFields["weekly.calories"].value as? String, "2400")
        replace("2000", in: app.textFields["weekly.calories"])
        tap(app.buttons["weekly.keyboard.done"])
        tap(app.buttons["targets.keep"])
        if !Calendar.current.isDateInToday(openedAt), app.staticTexts["weekly.error"].exists {
            // A review opened before midnight can require fresh confirmation.
            tap(app.buttons["Close"])
            startReviewDay()
            tap(app.buttons["weekly.open"])
            tap(app.buttons["weekly.customise"])
            XCTAssertEqual(app.textFields["weekly.calories"].value as? String, "2400")
            tap(app.buttons["targets.keep"])
        }
        XCTAssertTrue(app.buttons["goal.edit"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["weekly.open"].exists)
        XCTAssertFalse(app.buttons["targets.keep"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["goal.target"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["goal.target"].value as? String, "2400 kcal")
        XCTAssertNotEqual(app.buttons["Progress"].value as? String, "Weekly review due")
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
        tap(app.buttons["scan.search"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.textFields["recent.search"].typeText("toast")
        tap(app.buttons["recent.favourite"].firstMatch)
        tap(app.buttons["recent.food"].firstMatch)
        tap(app.buttons["recent.review"])
        tap(app.buttons["food.details"])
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
        tab("Today", in: app)
        XCTAssertEqual(entries.count, 2)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Original food and independent half portion"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        tab("Add", in: app)
        let favorites = app.segmentedControls["scan.history"].buttons["Favorites"]
        reveal(favorites, in: app)
        tap(favorites)
        tap(app.buttons["scan.search"])
        let saved = app.buttons.matching(identifier: "recent.food")
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(saved.count, 1, "Only the original portion was saved as a favorite.")
        tap(saved.firstMatch)
        let add = app.buttons["recent.add"]
        XCTAssertTrue(add.label.contains("Add 1 food"), add.label)
        XCTAssertTrue(add.label.contains("400 kcal"), add.label)
        tap(add)
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 8))
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.allElementsBoundByIndex.filter { $0.label.contains("400 kcal") }.count, 2)
    }

    func testFavoriteFromEditorSurvivesDiaryDeletionAndRelaunch() {
        continueAfterFailure = false
        let app = layoutApp(["testCorrection"])
        openDraft(in: app)
        tap(app.buttons["food.details"])
        let heart = app.buttons["editor.favorite"]
        reveal(heart, in: app)
        tap(heart)
        tap(app.buttons["food.save"])
        let row = app.buttons["diary.food"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.swipeLeft()
        tap(app.buttons["Delete"].firstMatch)
        XCTAssertTrue(row.waitForNonExistence(timeout: 4))
        app.terminate()
        app.launch()
        tab("Add", in: app)
        let favorites = app.segmentedControls["scan.history"].buttons["Favorites"]
        reveal(favorites, in: app)
        snapshot(app, "add-food-options")
        tap(favorites)
        tap(app.buttons["scan.search"])
        let favorite = app.buttons["recent.food"].firstMatch
        XCTAssertTrue(favorite.waitForExistence(timeout: 8))
        XCTAssertTrue(favorite.label.contains("Ham and cheese wrap"), favorite.label)
        snapshot(app, "favorites-after-deletion")
        tap(favorite)
        let add = app.buttons["recent.add"]
        XCTAssertTrue(add.label.contains("730 kcal"), add.label)
        snapshot(app, "favorites-ready-to-add")
        tap(add)
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("Ham and cheese wrap"), row.label)
        XCTAssertTrue(row.label.contains("730 kcal"), row.label)
        tap(row)
        tap(app.buttons["food.details"])
        XCTAssertTrue(app.buttons["food.summaryButton"].label.contains("Ham and cheese wrap"))
        tap(app.buttons["food.half"])
        tap(app.buttons["food.save"])
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("365 kcal"), row.label)
    }

    private func addSamplePhoto(in app: XCUIApplication) {
        tab("Add", in: app)
        let sample = app.buttons["scan.sample"]
        reveal(sample, in: app)
        tap(sample)
        XCTAssertTrue(app.buttons["scan.previewPhoto"].waitForExistence(timeout: 5))
    }

    func testDeleteAndUndoSinglePhotoDraftFromToday() throws {
        let app = launch()
        addSamplePhoto(in: app)

        func previewImage() throws -> Data {
            let photo = app.buttons["scan.previewPhoto"]
            reveal(photo, in: app)
            tap(photo)
            let preview = app.images["scan.preview"]
            XCTAssertTrue(preview.waitForExistence(timeout: 8))
            let image = try XCTUnwrap(preview.screenshot().image.pngData())
            tap(app.buttons["scan.previewClose"])
            XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
            return image
        }
        let original = try previewImage()
        tab("Today", in: app)
        let draft = app.buttons["diary.draft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertTrue(draft.label.contains("Photo draft"), draft.label)
        func deleteBySwipe() {
            reveal(draft, in: app)
            XCTAssertFalse(app.buttons["diary.deleteDraft"].exists)
            draft.swipeLeft()
            tap(app.buttons["Delete"].firstMatch)
            XCTAssertTrue(draft.waitForNonExistence(timeout: 4))
        }
        snapshot(app, "Delete photo draft")
        deleteBySwipe()
        tap(app.buttons["diary.undo"])

        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        tap(draft)
        XCTAssertEqual(try previewImage(), original)
        tab("Today", in: app)
        deleteBySwipe()

        tab("Add", in: app)
        XCTAssertTrue(app.textViews["scan.note"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["scan.previewPhoto"].exists)
        tab("Today", in: app)
        XCTAssertTrue(app.buttons["overview.food"].waitForExistence(timeout: 5))
        XCTAssertFalse(draft.exists)
    }

    #if targetEnvironment(simulator)
    func testDiscardPhotoDraftFromReviewRemovesItFromToday() {
        continueAfterFailure = false
        let app = layoutApp(["ainsiStreamFixture"])
        addSamplePhoto(in: app)

        // Show the photo-only row before analysis so Today has already displayed the draft.
        tab("Today", in: app)
        let drafts = app.buttons.matching(identifier: "diary.draft")
        let draft = drafts.firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertTrue(draft.label.contains("Photo draft"), draft.label)
        tap(draft)
        tap(app.buttons["scan.analyze"])
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        XCTAssertTrue(save.label.contains("540 kcal"), save.label)

        tap(app.buttons["scan.options"])
        tap(app.buttons["scan.clear"])
        tap(app.buttons["Discard draft"])
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))

        func assertEmptyToday() {
            tab("Today", in: app)
            XCTAssertTrue(app.buttons["overview.food"].waitForExistence(timeout: 5))
            XCTAssertEqual(drafts.count, 0)
            XCTAssertFalse(app.buttons["diary.food"].exists)
        }
        assertEmptyToday()
        app.terminate()
        app.launch()
        assertEmptyToday()
    }
    #endif

    func testResumePhotoDraftForOriginalDayAndChangeDateBeforeLogging() {
        let app = launch()
        selectDay(-1, in: app)
        tap(app.buttons["overview.food"])
        let original = app.buttons["scan.day"].label
        #if targetEnvironment(simulator)
        reveal(app.buttons["scan.sample"], in: app)
        tap(app.buttons["scan.sample"])
        #endif
        for _ in 0..<5 where !app.textViews["scan.note"].isHittable { app.swipeDown() }
        enter("Half the order", into: app.textViews["scan.note"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        app.terminate()
        app.launch()
        openDraft(in: app, dayOffset: -1)
        XCTAssertEqual(app.buttons["scan.day"].label, original)
        XCTAssertEqual(app.textViews["scan.note"].value as? String, "Half the order")
        #if targetEnvironment(simulator)
        XCTAssertTrue(app.buttons["scan.removePhoto"].exists)
        tap(app.buttons["scan.previewPhoto"])
        XCTAssertTrue(app.images["scan.preview"].waitForExistence(timeout: 8))
        tap(app.buttons["scan.previewClose"])
        #endif
        tap(app.buttons["scan.day"])
        tap(app.buttons["scan.picker.today"])
        XCTAssertNotEqual(app.buttons["scan.day"].label, original)
        tab("Today", in: app)
        XCTAssertFalse(app.buttons["diary.food"].exists)
    }

    func testMoveHistoricalFoodAndEditPortionWithoutDuplicatingIt() {
        let app = launch()
        tab("Add", in: app)
        enter("Unfinished dinner", into: app.textViews["scan.note"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tab("Today", in: app)
        selectDay(-1, in: app)
        manualEntry(in: app)
        enter("Lunch", into: app.textFields["food.name"])
        enter("600", into: app.textFields["food.kcal"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["food.save"])
        tap(app.buttons["diary.food"])
        tap(app.buttons["scan.day"])
        tap(app.buttons["scan.picker.today"])
        tap(app.buttons["food.details"])
        tap(app.buttons["food.half"])
        XCTAssertTrue(app.buttons["food.save"].label.contains("Move to"))
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["diary.food"].label.contains("300"))
        XCTAssertTrue(dayButton(0, in: app).wait(for: \.isSelected, toEqual: true, timeout: 3))
        selectDay(-1, in: app)
        XCTAssertFalse(app.buttons["diary.food"].exists)
    }

    func testNearbySearchAndSelection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testNearbyList", "YES", "-foodRegion", "US"]
        app.launch()
        tab("Add", in: app)
        tap(app.buttons["scan.options"])
        tap(app.buttons["scan.place"])
        tap(app.buttons["scan.nearby"])
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("cafe")
        let picks = app.buttons.matching(identifier: "nearby.pick")
        XCTAssertEqual(picks.count, 1)
        XCTAssertTrue(picks.firstMatch.label.contains("Café"))
        field.typeText(" west")
        let empty = app.staticTexts["No matching restaurants"]
        XCTAssertTrue(empty.waitForExistence(timeout: 3))
        tap(empty)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertTrue(empty.exists)
        tap(field)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5))
        tap(picks.firstMatch)
        let restaurant = app.textFields["scan.restaurant"]
        XCTAssertTrue(restaurant.waitForExistence(timeout: 5))
        XCTAssertEqual(restaurant.value as? String, "Riverside Café")
        XCTAssertTrue(app.buttons["scan.country"].label.contains("United Kingdom"))
        tab("Today", in: app)
        tap(app.buttons["settings.open"])
        XCTAssertTrue(app.buttons["settings.country"].waitForExistence(timeout: 4))
        let preference = app.buttons["settings.country"]
        XCTAssertTrue(preference.label.contains("United States") || (preference.value as? String) == "United States" ||
                      preference.staticTexts["United States"].exists)
    }

    func testNearby() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE"] == "1",
                          "Requires location permission and a simulated location in London.")
        let app = launch()
        tab("Add", in: app)
        tap(app.buttons["scan.options"])
        tap(app.buttons["scan.place"])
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

}

extension AinsiUITests {
    private func openNutrition(in app: XCUIApplication) {
        let nutrition = app.buttons["food.nutritionDetails"]
        reveal(nutrition, in: app)
        tap(nutrition)
    }

    func testHalfCrumbleDefaultsToVisiblePortionAndCanDiscardFromBack() {
        continueAfterFailure = false
        let app = layoutApp(["testCrumble"])
        openDraft(in: app)
        let summary = app.buttons["food.summaryButton"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("½ crumble · ≈160 g, 339 kcal"), summary.label)
        tap(app.buttons["food.details"])
        XCTAssertEqual(app.textFields["food.quantity"].value as? String, "0.5")
        XCTAssertEqual(app.textFields["food.selectedWeight"].value as? String, "160")
        let half = app.buttons["food.half"], whole = app.buttons["food.full"]
        XCTAssertTrue(half.label.contains("½ crumble"), half.label)
        XCTAssertTrue(half.isSelected)
        XCTAssertTrue(whole.label.contains("1 crumble"), whole.label)
        XCTAssertFalse(whole.isSelected)
        snapshot(app, "Half crumble")
        tap(whole)
        XCTAssertTrue(summary.label.contains("1 crumble · ≈320 g, 678 kcal"), summary.label)
        XCTAssertTrue(whole.isSelected)
        tap(half)
        XCTAssertTrue(summary.label.contains("½ crumble · ≈160 g, 339 kcal"), summary.label)
        tap(app.buttons["scan.back"])
        tap(app.buttons["scan.discardEntire"].firstMatch)
        XCTAssertTrue(summary.waitForNonExistence(timeout: 5))
        tab("Today", in: app)
        XCTAssertTrue(app.buttons["diary.water.entry"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["diary.draft"].exists)
    }

    func testKeepPhotoThenSwipeDraftBesideWater() {
        continueAfterFailure = false
        let app = layoutApp(["testCrumble"])
        openDraft(in: app)
        tap(app.buttons["scan.back"])
        tap(app.buttons["scan.keepInput"].firstMatch)
        XCTAssertTrue(app.buttons["scan.previewPhoto"].waitForExistence(timeout: 6))
        tap(app.buttons["scan.close"])
        let draft = app.buttons["diary.draft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 6))
        XCTAssertTrue(draft.label.contains("Photo draft"), draft.label)
        snapshot(app, "Photo draft and water")
        draft.swipeLeft()
        tap(app.buttons["Delete"].firstMatch)
        XCTAssertTrue(draft.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["diary.undo"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let water = app.buttons["diary.water.entry"]
        XCTAssertTrue(water.label.contains("1000 mL"), water.label)
        snapshot(app, "Water after deleting photo draft")
        tab("Add", in: app)
        XCTAssertTrue(app.textViews["scan.note"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["scan.previewPhoto"].exists)
        tab("Today", in: app)
        XCTAssertTrue(water.waitForExistence(timeout: 5))
        XCTAssertFalse(draft.exists)
    }

    func testCompactFoodReviewShowsCountWeightAndFourMacros() {
        continueAfterFailure = false
        let app = layoutApp(["testCorrection"])
        openDraft(in: app)
        let summary = app.buttons["food.summaryButton"]
        let details = app.buttons["food.details"]
        let correct = app.buttons["food.correct"]
        let quantity = app.textFields["food.quantity"]
        let weight = app.textFields["food.selectedWeight"]
        let nutrition = app.buttons["food.nutritionDetails"]
        let calories = app.textFields["food.kcal"]
        func checkSummary(_ parts: [String]) {
            XCTAssertTrue(summary.waitForExistence(timeout: 6))
            let label = summary.label
            for part in parts { XCTAssertTrue(label.contains(part), label) }
            XCTAssertFalse(label.contains("1 serving"), label)
            XCTAssertFalse(quantity.exists)
            XCTAssertFalse(nutrition.exists)
            XCTAssertFalse(calories.exists)
            XCTAssertTrue(correct.wait(for: \.isHittable, toEqual: true, timeout: 4))
            XCTAssertTrue(details.isHittable)
            XCTAssertFalse(details.frame.intersects(correct.frame))
        }

        checkSummary(["Ham and cheese wrap", "1 wrap", "≈280 g", "730 kcal",
                      "Protein 44 g", "Fat 32 g", "Carbs 64 g", "Fibre 4 g"])
        snapshot(app, "Compact review")
        tap(correct)
        XCTAssertTrue(app.descendants(matching: .any)["correction.comment"].waitForExistence(timeout: 4))
        tap(app.buttons["Cancel"])
        XCTAssertTrue(summary.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(quantity.exists)

        tap(summary)
        XCTAssertTrue(quantity.waitForExistence(timeout: 5))
        XCTAssertEqual(quantity.value as? String, "1")
        XCTAssertEqual(weight.value as? String, "280")
        XCTAssertFalse(calories.exists)
        XCTAssertFalse(nutrition.label.contains("Fibre"), nutrition.label)
        XCTAssertFalse(app.textFields["food.servingGrams"].exists)
        snapshot(app, "Expanded review")
        tap(app.buttons["food.half"])
        XCTAssertEqual(quantity.value as? String, "0.5")
        XCTAssertEqual(weight.value as? String, "140")
        tap(details)
        XCTAssertTrue(quantity.waitForNonExistence(timeout: 5))
        checkSummary(["½ wrap", "≈140 g", "365 kcal",
                      "Protein 22 g", "Fat 16 g", "Carbs 32 g", "Fibre 2 g"])
        snapshot(app, "Compact half portion")

        tap(details)
        openNutrition(in: app)
        let fibre = app.textFields["food.fiber"]
        reveal(fibre, in: app)
        XCTAssertEqual(fibre.value as? String, "2")
        XCTAssertEqual(calories.value as? String, "365")
        snapshot(app, "Nutrition for half a wrap")
        tap(app.buttons["food.save"])
        tap(app.buttons["diary.food"])
        checkSummary(["½ wrap", "≈140 g", "365 kcal", "Fibre 2 g"])
        snapshot(app, "Compact saved food")
    }

    func testCompactWeightEditRecalculatesCountAndRestoresFullAmount() {
        continueAfterFailure = false
        let app = layoutApp(["testCorrection"])
        openDraft(in: app)
        tap(app.buttons["food.details"])
        let quantity = app.textFields["food.quantity"]
        let weight = app.textFields["food.selectedWeight"]
        let summary = app.buttons["food.summaryButton"]
        let save = app.buttons["food.save"]
        tap(weight)
        tap(app.buttons["food.selectedWeight.clear"])
        XCTAssertFalse(save.isEnabled)
        weight.typeText("70")
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        XCTAssertEqual(quantity.value as? String, "0.25")
        XCTAssertTrue(summary.label.contains("¼ wrap"), summary.label)
        XCTAssertTrue(summary.label.contains("183 kcal"), summary.label)
        XCTAssertTrue(save.label.contains("183 kcal"), save.label)
        tap(app.buttons["food.full"])
        XCTAssertEqual(quantity.value as? String, "1")
        XCTAssertEqual(weight.value as? String, "280")
        XCTAssertTrue(summary.label.contains("1 wrap"), summary.label)
        XCTAssertTrue(save.label.contains("730 kcal"), save.label)
    }

    func testEditNutritionForSelectedPortionFromReviewCard() {
        continueAfterFailure = false
        let app = layoutApp(["testCorrection"])
        openDraft(in: app)
        tap(app.buttons["food.details"])
        let half = app.buttons["food.half"]
        reveal(half, in: app)
        tap(half)

        openNutrition(in: app)
        let calories = app.textFields["food.kcal"]
        XCTAssertTrue(calories.waitForExistence(timeout: 5))
        XCTAssertEqual(calories.value as? String, "365")
        for id in ["protein", "fat", "carbs", "fiber"] {
            XCTAssertTrue(app.textFields["food." + id].exists)
        }
        XCTAssertFalse(app.descendants(matching: .any)["food.nutritionEditor"].exists)
        XCTAssertTrue(app.buttons["food.moreEditor"].exists)
        let ingredients = app.buttons["food.ingredients"]
        XCTAssertTrue(ingredients.exists)
        XCTAssertFalse(app.descendants(matching: .any)["food.removeIngredients"].exists)
        reveal(calories, in: app)
        replaceNutrient("300", in: calories)
        XCTAssertTrue(ingredients.waitForNonExistence(timeout: 5))

        let protein = app.textFields["food.protein"]
        reveal(protein, in: app)
        replaceNutrient("12", in: protein)
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.label.contains("300 kcal"), save.label)
        snapshot(app, "Editing nutrition for a half portion")
        tap(save)

        let entry = app.buttons["diary.food"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertTrue(entry.label.contains("300 kcal"), entry.label)
        tap(entry)
        tap(app.buttons["food.details"])
        openNutrition(in: app)
        XCTAssertTrue(calories.waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["food.quantity"].value as? String, "0.5")
        XCTAssertEqual(calories.value as? String, "300")
        XCTAssertEqual(protein.value as? String, "12")
    }

    private func startSlowCorrection(saved: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = layoutApp(["testCorrection", "testSlowCorrection"])
        openDraft(in: app)
        if saved {
            tap(app.buttons["food.save"])
            tap(app.buttons["diary.food"])
        }
        let correct = app.buttons["food.correct"]
        reveal(correct, in: app)
        tap(correct)
        enter("High-protein tortilla", into: app.descendants(matching: .any)["correction.comment"])
        tap(app.buttons["correction.submit"])

        return app
    }

    func testSavedFoodCorrectionCanMinimizeAndResumeBeforeSaving() {
        let app = startSlowCorrection(saved: true)
        let save = app.buttons["food.save"]
        let entry = app.buttons["diary.food"]
        let minimize = app.buttons["correction.minimize"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 4))
        XCTAssertTrue(app.descendants(matching: .any)["correction.comment"].waitForNonExistence(timeout: 2))
        snapshot(app, "Saved food correction in progress")
        minimize.tap()
        let resume = app.buttons["correction.resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        tab("Today", in: app)
        tab("Today", in: app)
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertTrue(entry.label.contains("730 kcal"), entry.label)
        snapshot(app, "Minimized correction in Diary")
        tap(resume)
        XCTAssertTrue(app.buttons["food.undoCorrection"].waitForExistence(timeout: 10))
        XCTAssertTrue(save.label.contains("690 kcal"), save.label)
        snapshot(app, "Saved food correction ready to review")
        tap(save)

        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertTrue(entry.label.contains("690 kcal"), entry.label)
        XCTAssertEqual(app.buttons.matching(identifier: "diary.food").count, 1)
        XCTAssertFalse(resume.exists)
    }

    func testMinimizedCorrectionCannotRecreateDeletedEntry() {
        let app = startSlowCorrection(saved: true)
        tap(app.buttons["correction.minimize"])
        let entry = app.buttons["diary.food"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.swipeLeft()
        tap(app.buttons["Delete"].firstMatch)
        XCTAssertTrue(entry.waitForNonExistence(timeout: 4))
        tap(app.buttons["correction.resume"])
        XCTAssertTrue(app.buttons["food.undoCorrection"].waitForExistence(timeout: 15))
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.alerts["Unable to continue"].waitForExistence(timeout: 4))
        tap(app.alerts.buttons["Close"])
        tap(app.buttons["food.close"])
        tap(app.buttons["Discard changes"])
        XCTAssertTrue(app.staticTexts["No entries yet"].waitForExistence(timeout: 5))
        XCTAssertFalse(entry.exists)
    }

    func testMinimizedCorrectionFollowsDraftAcrossNewMeal() {
        let app = startSlowCorrection(saved: false)
        tap(app.buttons["correction.minimize"])
        tab("Add", in: app)
        let note = app.textViews["scan.note"]
        enter("Oatmeal", into: note)
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        tab("Today", in: app)
        let drafts = app.buttons.matching(identifier: "diary.draft")
        let wrap = drafts.matching(NSPredicate(format: "label CONTAINS[c] %@", "ham and cheese wrap")).firstMatch
        XCTAssertTrue(drafts.matching(NSPredicate(format: "label CONTAINS %@", "Oatmeal")).firstMatch.waitForExistence(timeout: 5))
        tap(wrap)
        let corrected = app.buttons.matching(identifier: "food.save")
            .matching(NSPredicate(format: "label CONTAINS %@", "690 kcal")).firstMatch
        XCTAssertTrue(corrected.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["diary.food"].exists)
    }

    func testStopDraftCorrectionRestoresCommentAndAllowsRetry() {
        continueAfterFailure = false
        let app = layoutApp(["testCorrection", "testSlowCorrection"])
        openDraft(in: app)
        let correct = app.buttons["food.correct"]
        reveal(correct, in: app)
        tap(correct)
        let comment = app.descendants(matching: .any)["correction.comment"]
        let submit = app.buttons["correction.submit"]
        let text = "High protein tortilla"
        enter(text, into: comment)
        tap(submit)
        XCTAssertTrue(comment.waitForNonExistence(timeout: 3))
        tap(app.buttons["correction.stop"])
        XCTAssertTrue(comment.waitForExistence(timeout: 5))
        XCTAssertEqual(comment.value as? String, text)
        tap(submit)

        let undo = app.buttons["food.undoCorrection"]
        XCTAssertTrue(undo.waitForExistence(timeout: 15))
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.label.contains("690 kcal"), save.label)
        reveal(undo, in: app)
        tap(undo)
        XCTAssertTrue(save.label.contains("730 kcal"), save.label)
    }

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
                if !disclosure.exists { tap(app.buttons["food.details"]) }
                reveal(disclosure, in: app)
                tap(disclosure)
            }
            reveal(ingredient, in: app)
            XCTAssertTrue(ingredient.label.contains(name), ingredient.label)
            XCTAssertTrue(ingredient.label.contains("\(kcal) kcal"), ingredient.label)
        }

        openDraft(in: app)
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["food.summaryButton"].label.contains("Ham and cheese wrap"))
        XCTAssertTrue(save.label.contains("730 kcal"), save.label)
        XCTAssertFalse(save.label.contains("≈"))
        tap(app.buttons["food.details"])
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
        openDraft(in: app)
        XCTAssertTrue(corrected.waitForExistence(timeout: 8))
        checkIngredient("High-protein tortilla", kcal: 160)
    }

    func testTapOutsideQuantityDismissesKeyboardWithoutChangingPortion() {
        let app = layoutApp(["testCorrection"])
        openDraft(in: app)
        tap(app.buttons["food.details"])
        let quantity = app.textFields["food.quantity"]
        reveal(quantity, in: app)
        tap(quantity)
        let clear = app.buttons["food.quantity.clear"]
        tap(clear)
        quantity.typeText("2")
        XCTAssertTrue(clear.exists)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: 6, dy: quantity.frame.midY - app.frame.minY)).tap()
        XCTAssertTrue(clear.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertEqual(quantity.value as? String, "2")
        tap(quantity)
        XCTAssertTrue(clear.waitForExistence(timeout: 3))
    }

    func testPartOfShareboxWithoutDips() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testOrder", "YES", "-testBox", "YES"]
        app.launch()
        openDraft(in: app)
        let initialSave = app.buttons["food.save"]
        XCTAssertTrue(initialSave.waitForExistence(timeout: 8))
        XCTAssertTrue(initialSave.isEnabled)
        XCTAssertTrue(initialSave.label.contains("3 of 3") && initialSave.label.contains("989 kcal"))
        tap(app.buttons["food.selectAll"])
        tap(app.buttons.matching(identifier: "food.include").firstMatch)
        tap(app.buttons.matching(identifier: "food.details").firstMatch)
        let options = app.buttons["food.portionOptions"]
        reveal(options, in: app)
        tap(options)
        let pieces = app.buttons["food.unit.piece"]
        reveal(pieces, in: app)
        tap(pieces)
        let quantity = app.textFields["food.quantity"]
        XCTAssertEqual(quantity.value as? String, "20")
        tap(quantity)
        quantity.typeText("6")
        XCTAssertEqual(quantity.value as? String, "6")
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
        XCTAssertTrue(dayButton(0, in: app).isHittable)
    }

    func testSharedOrderSelectionAndPortionPersistWithoutLoggingUnselectedItems() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testOrder", "YES"]
        app.launch()
        openDraft(in: app)
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        let all = app.buttons["food.selectAll"]
        XCTAssertEqual(all.label, "Deselect all")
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
        tab("Today", in: app)
        XCTAssertFalse(app.buttons["diary.food"].exists)
        app.terminate()
        app.launch()
        openDraft(in: app)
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
        tab("Today", in: app)
        tap(app.buttons["overview.dayStatus"])
        tap(app.buttons["overview.moreNutrition"])
        let sodium = app.descendants(matching: .any)["overview.today.sodium"]
        XCTAssertTrue(sodium.waitForExistence(timeout: 8))
        XCTAssertTrue(sodium.label.contains("600 mg"))
        XCTAssertTrue(sodium.label.contains("≥"))
        XCTAssertFalse(sodium.label.contains("Partial"))
        XCTAssertFalse(sodium.label.contains("1 of 2"))
        app.terminate()
        app.launch()
        tab("Today", in: app)
        XCTAssertTrue(app.buttons.matching(identifier: "diary.food").firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons.matching(identifier: "diary.draft").firstMatch.exists)
    }

    func testEstimatedNutrientsInOverviewAndEditor() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testQuality", "YES"]
        app.launch()
        tab("Today", in: app)
        let more = app.buttons["overview.moreNutrition"]
        tap(app.buttons["overview.dayStatus"])
        tap(more)
        let fat = app.descendants(matching: .any)["overview.today.saturatedFat"]
        XCTAssertTrue(fat.waitForExistence(timeout: 5))
        XCTAssertTrue(fat.label.contains("24 g"))
        XCTAssertFalse(fat.label.contains("Estimated"))
        let sugars = app.descendants(matching: .any)["overview.today.sugars"]
        XCTAssertTrue(sugars.label.contains("≥ 48 g"), sugars.label)
        XCTAssertFalse(sugars.label.contains("Partial"))
        tap(app.buttons["Done"])
        tab("Today", in: app)
        tap(app.buttons.matching(identifier: "diary.food").firstMatch)
        tap(app.buttons["food.details"])
        openNutrition(in: app)
        let editor = app.buttons["food.moreEditor"]
        reveal(editor, in: app)
        tap(editor)
        let field = app.textFields["food.saturatedFat"]
        reveal(field, in: app)
        XCTAssertEqual(field.value as? String, "24")
        XCTAssertFalse(app.buttons["food.quality"].exists)
        XCTAssertFalse(app.staticTexts["Estimated"].exists)
        let total = app.textFields["food.sugars"]
        XCTAssertEqual(total.placeholderValue, "≥ 48")
        snapshot(app, "Unified nutrients")
        field.doubleTap()
        field.typeText("0")
        XCTAssertEqual(field.value as? String, "0")
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        tap(app.buttons["food.save"])
        tab("Today", in: app)
        if !fat.exists { reveal(more, in: app); tap(more) }
        XCTAssertTrue(fat.waitForExistence(timeout: 5))
        XCTAssertTrue(fat.label.contains("0 g"))
        XCTAssertFalse(fat.label.contains("Estimated"))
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
        XCTAssertFalse(app.segmentedControls.buttons["Sodium"].exists)
        XCTAssertEqual(app.textFields["food.salt"].value as? String, "2")
        XCTAssertEqual(app.textFields["food.sodium"].value as? String, "800")
        app.swipeDown()
        let carbs = app.textFields["food.carbs"]
        reveal(carbs, in: app)
        enter("1", into: carbs)
        let warning = app.descendants(matching: .any)["food.nutrientWarning"]
        XCTAssertTrue(warning.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["food.save"].isEnabled)
        carbs.typeText("0")
        XCTAssertFalse(warning.exists)
        reveal(app.buttons["food.portionOptions"], in: app)
        tap(app.buttons["food.portionOptions"])
        reveal(app.buttons["food.half"], in: app)
        tap(app.buttons["food.half"])
        let scaled = app.textFields["food.sodium"]
        reveal(scaled, in: app)
        XCTAssertEqual(scaled.value as? String, "400")
        XCTAssertEqual(app.textFields["food.salt"].value as? String, "1")
        snapshot(app, "Salt and sodium for half a serving")
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        tab("Today", in: app)
        tap(app.buttons["overview.dayStatus"])
        tap(app.buttons["overview.moreNutrition"])
        for (id, value) in [("saturatedFat", "0 g"), ("sugars", "3 g"), ("sodium", "400 mg")] {
            let row = app.descendants(matching: .any)["overview.today." + id]
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            XCTAssertTrue(row.label.contains(value), row.label)
        }
        XCTAssertTrue(app.descendants(matching: .any)["overview.today.sodium"].exists)
        let daily = XCTAttachment(screenshot: app.screenshot())
        daily.name = "Optional nutrient totals and salt equivalent"
        daily.lifetime = .keepAlways
        add(daily)
    }
}

extension AinsiUITests {
    func testStartWithZeroAndUseWeeklySuggestion() {
        let app = launch()
        let energy = app.staticTexts["overview.today.energy"]
        XCTAssertTrue(energy.waitForExistence(timeout: 8))
        XCTAssertEqual(energy.label, "0 kcal")
        let protein = app.descendants(matching: .any)["overview.today.protein"]
        XCTAssertFalse(protein.exists)
        XCTAssertTrue(app.buttons["overview.setMacroTargets"].exists)
        reveal(app.buttons["overview.weight.log"], in: app)
        tap(app.buttons["overview.weight.log"])
        enter("80", into: app.textFields["weight.value"])
        tap(app.buttons["weight.save"])
        reveal(app.buttons["overview.setMacroTargets"], in: app)
        tap(app.buttons["overview.setMacroTargets"])
        reveal(app.textFields["goal.calories"], in: app)
        enter("2200", into: app.textFields["goal.calories"])
        tap(app.buttons["goal.keyboard.done"])
        let use = app.buttons["goal.useMacros"]
        reveal(use, in: app)
        tap(use)
        XCTAssertEqual(app.textFields["goal.protein"].value as? String, "128")
        XCTAssertTrue(app.staticTexts["goal.protein.reference"].label.contains("1.60 g/kg"))
        XCTAssertEqual(app.textFields["goal.fat"].value as? String, "73")
        let carbs = app.textFields["goal.carbs"]
        if !carbs.exists { reveal(carbs, in: app) }
        XCTAssertEqual(carbs.value as? String, "257")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Suggested macros"
        shot.lifetime = .keepAlways
        add(shot)
        tap(app.buttons["goal.save"])
        XCTAssertTrue(energy.waitForExistence(timeout: 8))
        XCTAssertTrue(protein.waitForExistence(timeout: 5))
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

    func testEstimateMaintenanceWithoutDiaryHistory() {
        let app = launch()
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
        let estimate = app.buttons["goal.estimate"]
        reveal(estimate, in: app)
        tap(estimate)
        tap(app.buttons["maintenance.sex"])
        tap(app.buttons["Male"])
        enter("30", into: app.textFields["maintenance.age"])
        enter("180", into: app.textFields["maintenance.height"])
        enter("77", into: app.textFields["maintenance.weight"])
        snapshot(app, "maintenance-preview")
        assertVisibleTargetGuidance(in: app)
        let use = app.buttons["maintenance.use"]
        reveal(use, in: app)
        tap(use)
        let baseline = app.textFields["goal.baseline"]
        XCTAssertTrue(baseline.waitForExistence(timeout: 5))
        XCTAssertEqual(baseline.value as? String, "2800")
        XCTAssertEqual(app.textFields["goal.calories"].value as? String, "2800")
        tap(app.buttons["goal.save"])
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
        XCTAssertTrue(baseline.waitForExistence(timeout: 5))
        XCTAssertEqual(baseline.value as? String, "2800")
    }

    func testGoalSuggestionUsesCalorieGoalWithNoWeight() {
        let app = launch()
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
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
        tab("Today", in: app)
        let protein = app.descendants(matching: .any)["overview.today.protein"]
        XCTAssertTrue(protein.waitForExistence(timeout: 8))
        XCTAssertTrue(protein.label.contains("0 of 99 g"))
    }
}

extension AinsiUITests {
    // Use disposable diaries, including on the small-screen simulator.
    private func layoutApp(_ flags: [String], large: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString] + flags.flatMap { ["-" + $0, "YES"] }
        if let category = ProcessInfo.processInfo.environment["AINSI_TEXT_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", category]
        } else if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        }
        app.launch()
        return app
    }

    private func snapshot(_ app: XCUIApplication, _ name: String) {
        // iOS 18 can report the destination as hittable during the tab crossfade.
        // Delay only the visual capture, never an interaction or an assertion.
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testDiaryLayoutAndMargins() {
        for large in [false, true] {
            let app = layoutApp(["testSummary", "testSwipe"], large: large)
            let suffix = large ? "large" : "default"
            snapshot(app, "overview-" + suffix)
            let days = app.collectionViews["date.days"]
            let overview = days.frame
            func checkFrame(_ frame: CGRect, against expected: CGRect) {
                XCTAssertEqual(frame.minX, expected.minX, accuracy: 1, suffix)
                XCTAssertEqual(frame.maxX, expected.maxX, accuracy: 1, suffix)
                XCTAssertEqual(frame.minY, expected.minY, accuracy: 1, suffix)
                XCTAssertEqual(frame.maxY, expected.maxY, accuracy: 1, suffix)
            }
            tab("Today", in: app)
            let title = app.staticTexts["Food log"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            snapshot(app, "diary-" + suffix)
            checkFrame(days.frame, against: overview)
            XCTAssertGreaterThanOrEqual(title.frame.minX, 30)
            XCTAssertFalse(app.buttons["Incomplete"].exists)
            XCTAssertFalse(app.buttons["Fasting"].exists)
            selectDay(-1, in: app)
            snapshot(app, "empty-" + suffix)
            checkFrame(days.frame, against: overview)
            XCTAssertTrue(dayButton(-1, in: app).wait(for: \.isSelected, toEqual: true, timeout: 3))
            XCTAssertFalse(app.buttons["Add entry"].exists)
            XCTAssertFalse(app.buttons["Incomplete"].exists)
            XCTAssertFalse(app.buttons["Fasting"].exists)
            tab("Score", in: app)
            snapshot(app, "quality-" + suffix)
            let period = app.descendants(matching: .any)["quality.period"]
            XCTAssertEqual(period.frame.minX, 16, accuracy: 1)
            XCTAssertEqual(period.frame.maxX, app.frame.maxX - 16, accuracy: 1)
            XCTAssertGreaterThanOrEqual(period.frame.height, 44)
            tab("Today", in: app)
            XCTAssertTrue(dayButton(-1, in: app).wait(for: \.isSelected, toEqual: true, timeout: 3))
            checkFrame(days.frame, against: overview)
            snapshot(app, "calendar-" + suffix)
            app.terminate()
        }
    }

    func testLayoutTour() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AINSI_LAYOUT"] == "1")
        let large = ProcessInfo.processInfo.environment["AINSI_LARGE"] == "1"
        let app = layoutApp(["testQuality"], large: large)
        tap(app.buttons["settings.open"])
        snapshot(app,"settings")
        tap(app.buttons["settings.health"])
        snapshot(app,"health")
        backToSettings(from: "Apple Health", in: app)
        tap(app.buttons["settings.account"])
        snapshot(app,"account")
        backToSettings(from: "ChatGPT", in: app)
        tap(app.buttons["settings.close"])
        tab("Score", in: app)
        snapshot(app,"quality")
        app.swipeUp()
        snapshot(app,"quality-details")
        tab("Add", in: app)
        snapshot(app,"add")
        reveal(app.buttons["scan.barcode"], in: app)
        tap(app.buttons["scan.barcode"])
        snapshot(app,"barcode")
        app.terminate()

        let meal = layoutApp(["testCorrection"], large: large)
        openDraft(in: meal)
        snapshot(meal,"meal")
        tap(meal.buttons["food.details"])
        snapshot(meal,"portion")
        reveal(meal.buttons["food.correct"], in: meal)
        tap(meal.buttons["food.correct"])
        snapshot(meal,"correction")
        meal.terminate()

        let plan = layoutApp(["testForecast"], large: large)
        tab("Progress", in: plan)
        for _ in 0..<5 where !plan.buttons["goal.edit"].isHittable { scrollToMacros(plan) }
        snapshot(plan,"history")
        tap(plan.buttons["goal.edit"])
        tap(plan.buttons["goal.advanced"])
        snapshot(plan,"targets")
        plan.swipeUp()
        snapshot(plan,"macros")
        plan.swipeUp()
        snapshot(plan,"fibre")
    }
}

extension AinsiUITests {
    private func assertKeyboardClearance(_ action: XCUIElement, in app: XCUIApplication) {
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        let keyboard = app.keyboards.firstMatch
        let boundary = keyboard.exists ? keyboard.frame.minY : app.frame.height
        // Long names and large text can put the footer many viewports away.
        // Stop at the end of the scroll range and still require full clearance.
        var previousY: CGFloat?
        for _ in 0..<16 {
            let y = action.frame.maxY
            if action.isHittable && y <= boundary + 1 { break }
            if let previousY, abs(previousY - y) < 1 { break }
            previousY = y
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 18, dy: boundary * 0.8))
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -boundary * 0.5)))
        }
        XCTAssertTrue(action.isHittable, "Unreachable action \(action.identifier)")
        if done.isHittable {
            XCTAssertFalse(action.frame.intersects(done.frame), "Keyboard toolbar overlaps \(action.identifier)")
        }
        if keyboard.exists { XCTAssertLessThanOrEqual(action.frame.maxY, keyboard.frame.minY + 1) }
    }

    func testCompactAndAccessibleLayout() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AINSI_LAYOUT"] == "1")
        continueAfterFailure = false
        let app = layoutApp(["testLongMeal"])
        let strip = app.collectionViews["date.days"]
        XCTAssertTrue(strip.waitForExistence(timeout: 8))
        snapshot(app, "long-overview")
        let today = dayButton(0, in: app)
        XCTAssertTrue(today.isHittable)
        XCTAssertGreaterThanOrEqual(today.frame.width, 44)
        XCTAssertEqual(today.frame.midX, strip.frame.midX, accuracy: 2)
        XCTAssertLessThanOrEqual(strip.frame.maxX, app.frame.maxX - 14)
        tab("Today", in: app)
        snapshot(app, "long-diary")
        let entry = app.buttons.matching(identifier: "diary.food").firstMatch
        for _ in 0..<6 {
            if entry.exists, entry.frame.minY < app.frame.height * 0.52 { break }
            scrollToMacros(app)
        }
        XCTAssertTrue(entry.isHittable)
        XCTAssertTrue(entry.label.contains("roasted vegetables"))
        XCTAssertGreaterThanOrEqual(entry.frame.minX, 12)
        XCTAssertLessThanOrEqual(entry.frame.maxX, app.frame.maxX - 12)
        snapshot(app, "long-entry")
        let point = max(app.frame.height * 0.2, entry.frame.minY + 24)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: point / app.frame.height)).tap()
        tap(app.buttons["food.details"])
        let rename = app.buttons["food.rename"]
        reveal(rename, in: app)
        tap(rename)
        let name = app.textFields["food.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        snapshot(app, "long-editor")
        tap(name)
        snapshot(app, "name-keyboard")
        // At accessibility sizes, reaching Save scrolls the name off screen.
        let keyboard = app.keyboards.firstMatch
        let top = app.navigationBars.firstMatch.frame.maxY
        let bottom = keyboard.exists ? keyboard.frame.minY : app.frame.maxY
        XCTAssertGreaterThan(min(name.frame.maxY, bottom) - max(name.frame.minY, top), 35)
        assertKeyboardClearance(app.buttons["food.save"], in: app)
        app.terminate()

        let add = layoutApp([])
        tab("Add", in: add)
        snapshot(add, "empty-add")
        let note = add.textViews["scan.note"]
        for _ in 0..<4 where !note.isHittable { scrollToMacros(add) }
        tap(note)
        snapshot(add, "add-keyboard")
        assertKeyboardClearance(add.buttons["scan.analyze"], in: add)
        XCTAssertTrue(add.buttons["scan.analyze"].exists)
        add.terminate()

        let quality = layoutApp(["testQuality"])
        tab("Score", in: quality)
        snapshot(quality, "score")
        for _ in 0..<3 where !quality.staticTexts["Daily balance"].isHittable {
            let start = quality.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.74))
            start.press(forDuration: 0.08, thenDragTo: quality.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.18)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        snapshot(quality, "metrics")
    }
}

extension AinsiUITests {
    func testMacroEditKeepsWeeklyReviewDue() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testForecast", "YES", "-testReviewDue", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Progress"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["Progress"].value as? String, "Weekly review due")
        let target = app.staticTexts["goal.target"]
        let initial = target.value as? String
        let open = app.buttons["overview.setMacroTargets"]
        reveal(open, in: app)
        tap(open)
        XCTAssertFalse(app.buttons["weekly.keep"].exists)
        let balanced = app.buttons["weekly.useMacros"]
        reveal(balanced, in: app)
        tap(balanced)
        tap(app.buttons["goal.save"])
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.value as? String, initial)
        tab("Progress", in: app)
        XCTAssertTrue(app.buttons["weekly.open"].waitForExistence(timeout: 5))
        tap(app.buttons["weekly.open"])
        XCTAssertTrue(app.buttons["weekly.keep"].waitForExistence(timeout: 5))
        tap(app.buttons["weekly.keep"])
        XCTAssertTrue(app.buttons["weekly.open"].waitForNonExistence(timeout: 6))
    }

    func testDeleteFoodAndUndo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testLongMeal", "YES"]
        app.launch()
        tab("Today", in: app)
        let food = app.buttons["diary.food"].firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 5))
        let original = food.label
        food.swipeLeft()
        tap(app.buttons["Delete"].firstMatch)
        XCTAssertTrue(food.waitForNonExistence(timeout: 4))
        tap(app.buttons["diary.undo"])
        XCTAssertTrue(food.waitForExistence(timeout: 6))
        XCTAssertEqual(food.label, original)
        XCTAssertEqual(app.buttons.matching(identifier: "diary.food").count, 1)
    }
}
extension AinsiUITests {
    func testResumingMealKeepsItsCountryAndThePreferredCountry() {
        let app = launch()
        let preferredCountry = app.buttons["settings.country"]
        let note = app.textViews["scan.note"]
        let draftCountry = app.buttons["scan.country"]

        func chooseCountry(_ name: String, code: String) {
            for _ in 0..<4 where !preferredCountry.isHittable { app.swipeUp() }
            tap(preferredCountry)
            let search = app.searchFields.firstMatch
            if !search.isHittable { app.swipeDown() }
            enter(name, into: search)
            let country = app.buttons.matching(NSPredicate(
                format: "label == %@ OR (label BEGINSWITH %@ AND label ENDSWITH %@)", name, name, code
            )).firstMatch
            tap(country)
        }

        func expectCountry(_ name: String, in row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(row.waitForExistence(timeout: 8), file: file, line: line)
            XCTAssertTrue(row.label.contains(name) || (row.value as? String) == name || row.staticTexts[name].exists,
                          "Expected \(name) in \(row.identifier).", file: file, line: line)
        }

        tap(app.buttons["settings.open"])
        chooseCountry("United Kingdom", code: "GB")
        tap(app.buttons["settings.close"])
        tab("Add", in: app)
        enter("Pending breakfast", into: note)
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        app.terminate()
        app.launch()

        tap(app.buttons["settings.open"])
        chooseCountry("United States", code: "US")
        expectCountry("United States", in: preferredCountry)
        tap(app.buttons["settings.close"])
        openDraft(in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        XCTAssertEqual(note.value as? String, "Pending breakfast")
        let restaurant = app.buttons["scan.restaurantOptions"]
        reveal(restaurant, in: app)
        tap(restaurant)
        reveal(draftCountry, in: app)
        expectCountry("United Kingdom", in: draftCountry)

        tab("Today", in: app)
        tap(app.buttons["settings.open"])
        expectCountry("United States", in: preferredCountry)
        chooseCountry("United Kingdom", code: "GB")
    }

    func testDraftDateUnifiesBarcodeManualAndReturn() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testBarcode", "YES"]
        app.launch()
        selectDay(-1, in: app)
        tab("Add", in: app)
        let old = app.buttons["scan.day"].label
        enter("Pending breakfast", into: app.textViews["scan.note"])
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        tab("Today", in: app)
        let draft = app.buttons.matching(identifier: "diary.draft").firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        selectDay(0, in: app)
        XCTAssertTrue(draft.waitForNonExistence(timeout: 5))
        tab("Add", in: app)
        let today = app.buttons["scan.day"].label
        XCTAssertNotEqual(old,today)
        let manual = app.buttons["scan.manual"]
        reveal(manual,in:app)
        tap(manual)
        XCTAssertEqual(app.buttons["food.day"].label,today)
        tap(app.buttons["food.close"])
        lookUpBarcode("4006381333931", in:app)
        XCTAssertTrue(app.textFields["food.name"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["food.day"].label,today)
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        openDraft(in: app, dayOffset: -1)
        XCTAssertEqual(app.textViews["scan.note"].value as? String,"Pending breakfast")
        XCTAssertEqual(app.buttons["scan.day"].label,old)
    }
}
extension AinsiUITests {
    func testLabelCloseProtectsPhotoAndOffersDiscard() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testBarcode", "YES"]
        app.launch()
        lookUpBarcode("5012345678900", in:app)
        tap(app.buttons["barcode.label"])
        reveal(app.buttons["barcode.sample"],in:app)
        tap(app.buttons["barcode.sample"])
        tap(app.buttons["food.close"])
        XCTAssertTrue(app.alerts.buttons["Keep editing"].waitForExistence(timeout: 5))
        tap(app.alerts.buttons["Keep editing"])
        XCTAssertTrue(app.buttons["scan.previewPhoto"].exists)
        tap(app.buttons["food.close"])
        tap(app.alerts.buttons["Discard changes"])
        XCTAssertTrue(app.buttons["scan.note"].exists || app.textViews["scan.note"].waitForExistence(timeout: 5))
    }
}
extension AinsiUITests {
    func testRepeatBreakfastTogetherAndAddFavoritesToYesterday() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testOrder", "YES", "-testBox", "YES"]
        app.launch()
        openDraft(in: app)
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].firstMatch.waitForExistence(timeout: 8))
        tab("Add", in: app)
        let selectMultiple = app.buttons["scan.selectMultiple"]
        reveal(selectMultiple, in: app)
        tap(selectMultiple)
        let options = app.buttons.matching(identifier: "recent.select")
        let hearts = app.buttons.matching(identifier: "recent.favourite")
        for name in ["BBQ Dip", "Hot Honey Dip"] {
            let heart = hearts.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            reveal(heart, in: app)
            tap(heart)
        }
        for i in 0..<3 {
            let item = options.element(boundBy:i)
            reveal(item, in:app)
            tap(item)
        }
        tap(app.buttons["recent.review"])
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertTrue(save.label.contains("3 of 3") && save.label.contains("989 kcal"), save.label)
        tap(save)
        // The compact diary only exposes the rows currently on screen.
        let count = app.staticTexts["diary.count"]
        XCTAssertTrue(count.wait(for: \.label, toEqual: "6 entries", timeout: 8))

        let yesterday = dayButton(-1, in: app)
        tap(yesterday)
        tab("Add", in: app)
        let favorites = app.segmentedControls["scan.history"].buttons["Favorites"]
        reveal(favorites, in: app)
        tap(favorites)
        snapshot(app, "Favorites-before-selection")
        XCTAssertEqual(selectMultiple.frame.midY, app.buttons["scan.search"].frame.midY, accuracy: 2)
        XCTAssertEqual(selectMultiple.frame.midY, favorites.frame.midY, accuracy: 3)
        tap(selectMultiple)
        XCTAssertTrue(options.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        tap(options.element(boundBy: 0))
        tap(options.element(boundBy: 1))
        let add = app.buttons["recent.add"]
        XCTAssertTrue(add.label.contains("Add 2 foods"), add.label)
        XCTAssertTrue(add.label.contains("120 kcal"), add.label)
        tap(add)
        XCTAssertTrue(count.wait(for: \.label, toEqual: "2 entries", timeout: 8))
        XCTAssertTrue(yesterday.wait(for: \.isSelected, toEqual: true, timeout: 3))
        let entries = app.buttons.matching(identifier: "diary.food")
        XCTAssertTrue(entries.allElementsBoundByIndex.contains { $0.label.contains("BBQ Dip") })
        XCTAssertTrue(entries.allElementsBoundByIndex.contains { $0.label.contains("Hot Honey Dip") })
        selectDay(0, in: app)
        XCTAssertTrue(count.wait(for: \.label, toEqual: "6 entries", timeout: 5))
    }

    func testUndoCorrectionWithoutChangingThePortion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testCorrection", "YES"]
        app.launch()
        openDraft(in: app)
        tap(app.buttons["food.details"])
        let half = app.buttons["food.half"]
        reveal(half,in:app)
        tap(half)
        let correct = app.buttons["food.correct"]
        reveal(correct,in:app)
        tap(correct)
        enter("High protein", into: app.descendants(matching: .any)["correction.comment"])
        tap(app.buttons["correction.submit"])
        let undo = app.buttons["food.undoCorrection"]
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        reveal(undo,in:app)
        tap(undo)
        XCTAssertTrue(app.buttons["food.save"].label.contains("365 kcal"))
    }
}

extension AinsiUITests {
    func testFirstQualityRepair() {
        let app = launch()
        tab("Score", in: app)
        tap(app.buttons["quality.add"])
        tap(app.buttons["scan.manual"])
        enter("Toast", into: app.textFields["food.name"])
        reveal(app.textFields["food.kcal"], in: app)
        enter("400", into: app.textFields["food.kcal"])
        if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        tap(app.buttons["food.save"])
        tab("Score", in: app)
        snapshot(app, "missing")
        tap(app.buttons["quality.review"])
        let summary = app.buttons["food.summaryButton"]
        XCTAssertTrue(summary.waitForExistence(timeout: 8))
        XCTAssertTrue(summary.label.contains("Toast"), summary.label)
    }

    func testQualityScopeAndSources() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-testDiary", UUID().uuidString, "-testQuality", "YES"]
        app.launch()
        tab("Score", in: app)
        tap(app.segmentedControls["quality.period"].buttons["4 weeks"])
        tap(app.buttons["quality.score"])
        let chart = app.descendants(matching: .any)["quality.chart"]
        XCTAssertTrue(chart.waitForExistence(timeout: 6), app.debugDescription)
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.45)).tap()
        XCTAssertTrue(app.buttons["quality.average"].waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Today so far"].exists)
        snapshot(app, "focused")
        tap(app.buttons["quality.meals"])
        XCTAssertTrue(app.staticTexts["Test meals"].exists || app.buttons.matching(NSPredicate(format: "label CONTAINS 'Test meals'")).firstMatch.exists)
        tap(app.buttons["Done"])
        tap(app.buttons["quality.average"])
        XCTAssertTrue(app.buttons["quality.score"].label.contains("14 of 28"))
        tap(app.buttons["quality.score"])
        tap(app.buttons["quality.priority"])
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        snapshot(app, "quality-contributions")
        tap(app.buttons["Done"])
        let metric = app.buttons["quality.freeSugar"]
        reveal(metric, in: app)
        tap(metric)
        XCTAssertTrue(app.navigationBars["Free sugars"].waitForExistence(timeout: 5))
        snapshot(app, "sources")
    }
}

extension AinsiUITests {
    func testCopyYesterdayToToday() {
        continueAfterFailure = false
        let app = layoutApp(["testRecordedYesterday"])
        selectDay(-1, in: app)
        tab("Today", in: app)
        let row = app.buttons["diary.food"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let original = row.label
        row.press(forDuration: 1)
        tap(app.buttons["Copy to…"].firstMatch)
        snapshot(app, "copy-destination")
        tap(app.buttons["copy.next"])
        tap(app.buttons["food.details"])
        let half = app.buttons["food.half"]
        reveal(half, in: app)
        tap(half)
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["food.save"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(dayButton(0, in: app).wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.food").count, 1)
        XCTAssertTrue(row.label.replacingOccurrences(of: ",", with: "").contains("1669"), row.label)
        selectDay(-1, in: app)
        XCTAssertEqual(row.label, original)
    }

    func testAccessibilityReview() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AINSI_LAYOUT"] == "1")
        let app = layoutApp(["testForecast", "testReviewDue"])
        func audit(_ screen: String) throws {
            snapshot(app, "audit-" + screen)
            try app.performAccessibilityAudit(for: [.hitRegion, .contrast, .textClipped, .sufficientElementDescription]) { issue in
                print("Accessibility", screen, issue.compactDescription, issue.element?.identifier ?? "", issue.element?.label ?? "")
                // Contrast and clipping need visual review for offscreen and disabled elements.
                return issue.auditType == .contrast || issue.auditType == .textClipped
            }
        }
        try audit("overview")
        tab("Today", in: app)
        try audit("diary")
        tab("Add", in: app)
        try audit("add")
        tab("Today", in: app)
        let macros = app.buttons["overview.setMacroTargets"]
        reveal(macros, in: app)
        tap(macros)
        XCTAssertTrue(app.buttons["goal.save"].waitForExistence(timeout: 6))
        try audit("macros")
    }
}

extension AinsiUITests {
    func testEmptyDayAndBarcodeLayout() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AINSI_LAYOUT"] == "1")
        continueAfterFailure = false
        let app = layoutApp(["testBarcode"])
        let add = app.buttons["overview.food"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        snapshot(app, "empty-overview")
        XCTAssertGreaterThanOrEqual(add.frame.height, 44)
        XCTAssertGreaterThanOrEqual(add.frame.width, 44)
        tab("Today", in: app)
        snapshot(app, "empty-day")
        XCTAssertFalse(app.buttons["Add entry"].exists)
        tab("Add", in: app)
        let scan = app.buttons["scan.barcode"]
        reveal(scan, in: app)
        tap(scan)
        let field = app.textFields["barcode.input"]
        reveal(field, in: app)
        enter("5012345678900", into: field)
        if app.keyboards.firstMatch.exists { tap(app.buttons["barcode.done"]) }
        reveal(app.buttons["barcode.lookup"], in: app)
        tap(app.buttons["barcode.lookup"])
        let manual = app.buttons["barcode.manual"]
        XCTAssertTrue(manual.waitForExistence(timeout: 6))
        snapshot(app, "barcode-not-found")
        reveal(manual, in: app)
        snapshot(app, "barcode-manual")
        tap(manual)
        XCTAssertTrue(app.textFields["food.name"].waitForExistence(timeout: 6))
    }
}

extension AinsiUITests {
    func testRecentManualBasket() {
        continueAfterFailure = false
        let app = layoutApp(["testSummary", "testSwipe"])
        tab("Add", in: app)
        let recent = app.buttons["scan.search"]
        reveal(recent, in: app)
        tap(recent)
        let options = app.buttons.matching(identifier: "recent.select")
        for index in 0..<2 {
            let item = options.element(boundBy: index)
            reveal(item, in: app)
            tap(item)
        }
        enter("Kiwi", into: app.textFields["recent.search"])
        let manual = app.buttons["recent.manual"]
        XCTAssertTrue(manual.waitForExistence(timeout: 4))
        snapshot(app, "basket-search")
        tap(manual)
        let name = app.textFields["food.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        XCTAssertEqual(name.value as? String, "Kiwi")
        let kcal = app.textFields["food.kcal"]
        reveal(kcal, in: app)
        enter("60", into: kcal)
        tap(app.buttons["food.save"])
        let review = app.buttons["recent.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 6))
        XCTAssertTrue(review.label.contains("3 foods"), review.label)
        snapshot(app, "basket-review")
        tap(review)
        tap(app.buttons["food.save"])
        let list = app.buttons.matching(identifier: "diary.food")
        XCTAssertTrue(list.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(list.count, 5)
    }

    func testQualityStartsNewMealTodayAndKeepsEarlierDraft() {
        let app = launch()
        tab("Add", in: app)
        let day = app.buttons["scan.day"]
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        let today = day.label
        tab("Today", in: app)
        selectDay(-1, in: app)
        tab("Add", in: app)
        let note = app.textViews["scan.note"]
        enter("Lunch", into: note)
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        let prior = day.label
        XCTAssertNotEqual(today, prior)
        tab("Score", in: app)
        tap(app.buttons["quality.add"])
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        XCTAssertEqual(day.label, today)
        XCTAssertNotEqual(note.value as? String, "Lunch")
        openDraft(in: app, dayOffset: -1)
        XCTAssertEqual(day.label, prior)
        XCTAssertEqual(note.value as? String, "Lunch")
    }

    func testForecastClosePreservesUnsavedChanges() {
        continueAfterFailure = false
        let app = layoutApp(["testForecast", "testReviewDue"])
        tab("Progress", in: app)
        reveal(app.buttons["weekly.open"], in: app)
        tap(app.buttons["weekly.open"])
        tap(app.buttons["weekly.customise"])
        let slider = app.sliders["targets.energySlider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["forecast.weightEndpoints"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["forecast.energyEndpoints"].exists)
        slider.adjust(toNormalizedSliderPosition: 0.42)
        let changed = slider.value as? String
        tap(app.buttons["targets.close"])
        tap(app.alerts.buttons["Keep editing"])
        XCTAssertEqual(slider.value as? String, changed)
        tap(app.buttons["targets.close"])
        tap(app.alerts.buttons["Discard changes"])
        XCTAssertTrue(app.buttons["weekly.customise"].waitForExistence(timeout: 5))
        tap(app.buttons["Close"])
        XCTAssertTrue(app.buttons["weekly.open"].waitForExistence(timeout: 5))
    }

    func testLiveAnalysisInBackground() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AINSI_LIVE_BACKGROUND"] == "1",
                          "Requires simulator sign-in and uses the ChatGPT plan.")
        continueAfterFailure = false
        let app = layoutApp([])
        tab("Add", in: app)
        enter("One plain croissant and one black coffee at Pret A Manger, London", into: app.textViews["scan.note"])
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        let sample = app.buttons["scan.sample"]
        reveal(sample, in: app)
        tap(sample)
        tap(app.buttons["scan.analyze"])
        XCTAssertTrue(app.buttons["scan.stop"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        sleep(8)
        let activity = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        activity.name = "Background progress"
        activity.lifetime = .keepAlways
        add(activity)
        let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        spring.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.001))
            .press(forDuration: 0.1, thenDragTo: spring.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.85)))
        sleep(2)
        let lock = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        lock.name = "Notification Center progress"
        lock.lifetime = .keepAlways
        add(lock)
        XCUIDevice.shared.press(.home)
        sleep(34)
        app.activate()
        snapshot(app, "Returning to analysis")
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 140))
        XCTAssertTrue(save.isEnabled, save.label)
        XCTAssertTrue(save.label.contains("kcal"), save.label)
    }

    func testRecoveredFoodWarnsBeforeSaving() {
        continueAfterFailure = false
        let app = layoutApp(["ainsiStreamFixture", "ainsiPartialResult"])
        tab("Add", in: app)
        enter("Lunch", into: app.textViews["scan.note"])
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        tap(app.buttons["scan.analyze"])
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertTrue(save.label.contains("300 kcal"))
        XCTAssertTrue(app.descendants(matching: .any)["food.partialAnalysis"].firstMatch.exists)
        XCTAssertFalse(app.alerts["Analysis interrupted"].exists)
    }

    func testExpiredBackgroundGrantKeepsOriginalAnalysis() {
        continueAfterFailure = false
        let app = layoutApp(["ainsiStreamFixture", "ainsiExpireOnBackground"])
        tab("Add", in: app)
        let sample = app.buttons["scan.sample"]
        reveal(sample, in: app)
        tap(sample)
        tap(app.buttons["scan.analyze"])
        XCTAssertTrue(app.staticTexts["Toast"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertFalse(app.alerts["Analysis interrupted"].exists)
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 12))
        XCTAssertTrue(save.label.contains("540 kcal"))
        XCTAssertFalse(app.buttons["scan.analyze"].exists)
    }

    func testProgressiveFoodReviewSurvivesBackground() {
        continueAfterFailure = false
        let app = layoutApp(["ainsiStreamFixture"])
        tab("Add", in: app)
        enter("Lunch", into: app.textViews["scan.note"])
        if app.buttons["Done"].isHittable { tap(app.buttons["Done"]) }
        tap(app.buttons["scan.analyze"])
        XCTAssertTrue(app.buttons["scan.stop"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["food.save"].exists)
        XCTAssertTrue(app.staticTexts["Toast"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Coffee"].exists)
        XCTAssertTrue(app.staticTexts["Fruit"].exists)
        snapshot(app, "Streaming meal preview")
        XCUIDevice.shared.press(.home)
        sleep(5)
        app.activate()
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertTrue(save.label.contains("3 of 3"))
        XCTAssertTrue(save.label.contains("540 kcal"))
        XCTAssertFalse(app.buttons["scan.stop"].exists)
        XCTAssertFalse(app.staticTexts["scan.stage"].exists)
        XCTAssertTrue(app.buttons.matching(identifier: "food.details").firstMatch.label.contains("Sourdough"))
        snapshot(app, "Analysis-review")
    }

    func testStopEdgesAndPhotoOrder() {
        continueAfterFailure = false
        let app = layoutApp(["ainsiTestStop"])
        tab("Add", in: app)
        let sample = app.buttons["scan.sample"]
        for _ in 0..<3 { reveal(sample, in: app); tap(sample) }
        let photos = app.buttons.matching(identifier: "scan.removePhoto")
        let middle = photos.element(boundBy: 1)
        XCTAssertEqual(middle.label, "Remove photo 2 of 3")
        tap(middle)
        XCTAssertEqual(middle.label, "Remove photo 2 of 2")
        tap(app.buttons["scan.undoRemovePhoto"])
        XCTAssertEqual(photos.count, 3)
        for edge in [CGVector(dx: 0.05, dy: 0.5), CGVector(dx: 0.95, dy: 0.5),
                     CGVector(dx: 0.5, dy: 0.05), CGVector(dx: 0.5, dy: 0.95)] {
            tap(app.buttons["scan.analyze"])
            let stop = app.buttons["scan.stop"]
            XCTAssertTrue(stop.waitForExistence(timeout: 5))
            if edge.dx == 0.05 {
                snapshot(app, "Analysis placeholder")
            }
            XCTAssertGreaterThanOrEqual(stop.frame.width, 44)
            XCTAssertGreaterThanOrEqual(stop.frame.height, 44)
            stop.coordinate(withNormalizedOffset: edge).tap()
            XCTAssertTrue(stop.waitForNonExistence(timeout: 4))
        }
    }
}

extension AinsiUITests {
    func testReplacePortionAndSaveWhileKeyboardIsOpen() {
        continueAfterFailure = false
        let app = layoutApp(["testCorrection"])
        openDraft(in: app)
        tap(app.buttons["food.details"])
        let quantity = app.textFields["food.quantity"]
        reveal(quantity, in: app)
        let label = app.staticTexts["Quantity"]
        XCTAssertTrue(label.isHittable)
        label.tap()
        XCTAssertTrue(app.buttons["food.quantity.clear"].waitForExistence(timeout: 3))
        quantity.typeText("0,4")
        XCTAssertEqual(quantity.value as? String, "0,4")
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.label.contains("292 kcal"), save.label)
        snapshot(app, "quantity-before-save")
        tap(save)
        let rows = app.buttons.matching(identifier: "diary.food")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("292 kcal"), rows.firstMatch.label)
        XCTAssertTrue(rows.firstMatch.label.contains("0.4 servings"), rows.firstMatch.label)
        XCTAssertFalse(app.buttons.matching(identifier: "diary.draft").firstMatch.exists)
        tab("Add", in: app)
        XCTAssertTrue(app.textViews["scan.note"].waitForExistence(timeout: 5))
    }
}

extension AinsiUITests {
    func testDiaryHeartAddsAndRemovesFavorite() {
        continueAfterFailure = false
        let app = layoutApp(["testLongMeal"])
        tab("Today", in: app)
        let heart = app.buttons["diary.favourite"].firstMatch
        reveal(heart, in: app)
        tap(heart)
        XCTAssertTrue(heart.label.contains("Remove from favorites"), heart.label)
        snapshot(app, "diary-with-heart")
        tab("Add", in: app)
        let favorites = app.segmentedControls["scan.history"].buttons["Favorites"]
        reveal(favorites, in: app)
        snapshot(app, "add-grid")
        tap(favorites)
        tap(app.buttons["scan.search"])
        let food = app.buttons["recent.food"].firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 5))
        XCTAssertTrue(food.label.contains("roasted vegetables"), food.label)
        tap(app.buttons["recent.favourite"].firstMatch)
        XCTAssertTrue(food.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["No favorites yet"].exists)
        tap(app.buttons["Close"])
        tab("Today", in: app)
        reveal(heart, in: app)
        XCTAssertTrue(heart.label.contains("Add to favorites"), heart.label)
        XCTAssertTrue(app.buttons["diary.food"].exists)
    }
}

extension AinsiUITests {
    func testFoodNoteContinuesIntoManualDrinkWithoutExtraDraft() {
        let app = launch()
        tab("Add", in: app)
        enter("Tea", into: app.textViews["scan.note"])
        reveal(app.buttons["scan.manual"], in: app)
        tap(app.buttons["scan.manual"])
        let name = app.textFields["food.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        XCTAssertEqual(name.value as? String, "Tea")
        enter("0", into: app.textFields["food.kcal"])
        reveal(app.buttons["food.amountUnit"], in: app)
        tap(app.buttons["food.amountUnit"])
        tap(app.buttons["food.unit.millilitres"])
        enter("250", into: app.textFields["food.quantity"])
        let drink = app.descendants(matching: .any)["food.countAsDrink"].firstMatch
        reveal(drink, in: app)
        drink.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["diary.draft"].exists)
        tab("Today", in: app)
        XCTAssertTrue(app.buttons["hydration.summary"].label.contains("Other drinks 250 mL"))
    }

    func testKeepAnalysisWhenStartingANewMeal() {
        let app = layoutApp(["ainsiStreamFixture"])
        tab("Add", in: app)
        enter("Lunch", into: app.textViews["scan.note"])
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        tap(app.buttons["scan.analyze"])
        tap(app.buttons["scan.options"])
        tap(app.buttons["scan.new"])
        tap(app.buttons.matching(identifier: "scan.keepAnalysis").firstMatch)
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 14))
        XCTAssertTrue(save.label.contains("540 kcal"))
        tap(save)
        XCTAssertTrue(app.buttons.matching(identifier: "diary.food").firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.food").count, 3)
    }

    func testReviewCanOpenYesterdayWithoutDecidingFirst() {
        let app = dayReviewApp("full")
        tap(dayReview(in: app).buttons["Open yesterday"])
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 5))
        XCTAssertTrue(dayButton(-1, in: app).wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertTrue(app.buttons["diary.food"].label.contains("400"))
    }

    func testManualSaveAsksBeforeRestoringFastingCalories() {
        let app = dayReviewApp("full")
        tap(dayReview(in: app).buttons["Mark as fasting"])
        selectDay(-1, in: app)
        manualEntry(in: app)
        enter("Snack", into: app.textFields["food.name"])
        reveal(app.textFields["food.kcal"], in: app)
        enter("100", into: app.textFields["food.kcal"])
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        tap(app.buttons["food.save"])
        let alert = app.alerts["End fasting for this day?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS '0 kcal to 500 kcal'")).firstMatch.exists)
        tap(alert.buttons["Cancel"])
        XCTAssertEqual(app.textFields["food.kcal"].value as? String, "100")
        tap(app.buttons["food.save"])
        tap(alert.buttons.matching(identifier: "food.confirmSave").firstMatch)
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.food").count, 2)
        tab("Today", in: app)
        XCTAssertEqual(app.staticTexts["overview.today.energy"].label, "500 kcal")
    }

    func testFavoriteConfirmsReplacementOfImportedTotal() {
        continueAfterFailure = false
        let app = layoutApp(["testImportedTotal"])
        tab("Add", in: app)
        let favorites = app.segmentedControls["scan.history"].buttons["Favorites"]
        reveal(favorites, in: app)
        tap(favorites)
        tap(app.buttons["scan.search"])
        tap(app.buttons["recent.food"].firstMatch)
        let add = app.buttons["recent.add"]
        tap(add)
        let alert = app.alerts["Replace Apple Health total?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS '1,800 kcal' AND label CONTAINS '80 kcal'")).firstMatch.exists)
        tap(alert.buttons["Cancel"])
        tap(add)
        tap(alert.buttons.matching(identifier: "food.confirmSave").firstMatch)
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.food").count, 1)
        tab("Today", in: app)
        XCTAssertEqual(app.staticTexts["overview.today.energy"].label, "80 kcal")
    }

    func testQualityChartDayCarriesIntoFoodAndWater() {
        continueAfterFailure = false
        let app = layoutApp(["testQuality"])
        tab("Score", in: app)
        tap(app.buttons["quality.score"])
        let chart = app.descendants(matching: .any)["quality.chart"]
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.33, dy: 0.45)).tap()
        XCTAssertTrue(app.buttons["quality.average"].waitForExistence(timeout: 4))
        let locale = Locale(identifier: "en_GB")
        let dates = (1...6).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) }
        let selected = dates.first { (chart.value as? String ?? "").hasPrefix($0.formatted(.dateTime.day().month(.abbreviated).locale(locale)) + ",") }
        guard let selected else { return XCTFail("Expected an earlier day in the chart") }
        let expected = selected.formatted(.dateTime.day().month(.wide).year().locale(locale))
        tap(app.buttons["Add"])
        tap(app.buttons["add.weight"])
        XCTAssertTrue(app.buttons["weight.date"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons["weight.date"].value as? String, dayKey(selected))
        tap(app.buttons["Cancel"])
        tap(app.buttons["Add"])
        tap(app.buttons["add.water"])
        XCTAssertTrue(app.buttons["water.date"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["water.date"].label.contains(expected))
        tap(app.buttons["water.preset.250"])
        tap(app.buttons["water.save"])
        tab("Add", in: app)
        XCTAssertTrue(app.buttons["scan.day"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons["scan.day"].label, "Logging for " + expected)
        tab("Today", in: app)
        XCTAssertTrue(app.buttons["diary.water.entry"].waitForExistence(timeout: 4))
    }

    func testNewCalorieTargetSetsMacrosFromKeyboard() {
        let app = launch()
        tab("Progress", in: app)
        reveal(app.buttons["goal.edit"], in: app)
        tap(app.buttons["goal.edit"])
        tap(app.buttons["goal.advanced"])
        enter("2200", into: app.textFields["goal.calories"])
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        for (field, value) in [("protein", "110"), ("fat", "73"), ("carbs", "275")] {
            let row = app.textFields["goal." + field]
            reveal(row, in: app)
            XCTAssertEqual(row.value as? String, value)
        }
    }
}

extension AinsiUITests {
    func testLongFoodTitlesAndQuickRepeat() {
        continueAfterFailure = false
        let app = layoutApp(["testFoodLayout"])
        tab("Today", in: app)
        let rows = app.buttons.matching(identifier: "diary.food")
        let russian = rows.matching(NSPredicate(format: "label CONTAINS 'соусом из кунжута'")).firstMatch
        let english = rows.matching(NSPredicate(format: "label CONTAINS 'coriander dressing'")).firstMatch
        XCTAssertTrue(english.waitForExistence(timeout: 5))
        tap(app.buttons["overview.toggle"])
        XCTAssertTrue(russian.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 5)
        XCTAssertLessThanOrEqual(russian.frame.height, 100)
        XCTAssertLessThanOrEqual(english.frame.height, 100)
        XCTAssertTrue(russian.label.contains("450 kcal"))
        let glass = app.buttons["diary.water.entry"].firstMatch
        XCTAssertTrue(glass.exists)
        let yogurt = rows.matching(NSPredicate(format: "label CONTAINS 'Greek yogurt'")).firstMatch
        let banana = rows.matching(NSPredicate(format: "label CONTAINS 'Banana'")).firstMatch
        XCTAssertLessThan(banana.frame.midY, glass.frame.midY)
        XCTAssertLessThan(glass.frame.midY, yogurt.frame.midY)
        snapshot(app, "Diary-long")
        tap(russian)
        tap(app.buttons["food.details"])
        let rename = app.buttons["food.rename"]
        reveal(rename, in: app)
        tap(rename)
        let name = app.textFields["food.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue((name.value as? String)?.hasSuffix("соусом из кунжута") == true)
        tap(name)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        snapshot(app, "Editor-long")
        tap(app.buttons["Done"])
        tap(app.buttons["food.close"])
        tab("Add", in: app)
        let shortcuts = app.buttons.matching(identifier: "shortcut.food")
        XCTAssertTrue(shortcuts.firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(shortcuts.firstMatch.label.contains("coriander dressing"))
        XCTAssertLessThanOrEqual(shortcuts.firstMatch.frame.height, 100)
        snapshot(app, "Add-long")
        tap(app.segmentedControls["scan.history"].buttons["Favorites"])
        let chosen = shortcuts.matching(NSPredicate(format: "label CONTAINS 'соусом из кунжута'")).firstMatch
        XCTAssertTrue(chosen.waitForExistence(timeout: 4))
        XCTAssertLessThanOrEqual(chosen.frame.height, 100)
        snapshot(app, "Favorites-long")
        tap(app.buttons.matching(identifier: "shortcut.add").matching(NSPredicate(format: "label CONTAINS 'соусом из кунжута'")).firstMatch)
        let undo = app.buttons["diary.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["diary.count"].label, "7 entries")
        tap(undo)
        XCTAssertTrue(undo.waitForNonExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["diary.count"].label, "6 entries")
        XCTAssertTrue(russian.exists)
    }

    func testFavoriteQuickAddBeyondFirstSix() {
        continueAfterFailure = false
        let app = layoutApp(["testFoodLayout", "testManyFavorites"])
        tab("Add", in: app)
        let favorites = app.segmentedControls["scan.history"].buttons["Favorites"]
        reveal(favorites, in: app)
        tap(favorites)
        let latte = NSPredicate(format: "label CONTAINS 'Oat latte'")
        let add = app.buttons.matching(identifier: "shortcut.add").matching(latte).firstMatch
        snapshot(app, "Favorites-start")
        app.swipeUp()
        reveal(add, in: app)
        XCTAssertTrue(app.buttons["scan.selectMultiple"].isHittable)
        snapshot(app, "Favorites-end")
        tap(add)
        XCTAssertTrue(app.buttons["diary.undo"].waitForExistence(timeout: 5))
        let saved = app.buttons.matching(identifier: "diary.food").matching(latte).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(saved.label.contains("124 kcal"), saved.label)
        XCTAssertEqual(app.staticTexts["diary.count"].label, "7 entries")
    }

    func testQuickAddConfirmsAndUndoesReplacementOfImportedTotal() {
        continueAfterFailure = false
        let app = layoutApp(["testImportedTotal"])
        tab("Add", in: app)
        tap(app.segmentedControls["scan.history"].buttons["Favorites"])
        let add = app.buttons["shortcut.add"].firstMatch
        tap(add)
        let alert = app.alerts["Replace Apple Health total?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        tap(alert.buttons["Cancel"])
        tap(add)
        tap(alert.buttons.matching(identifier: "food.confirmSave").firstMatch)
        XCTAssertTrue(app.buttons["diary.food"].waitForExistence(timeout: 5))
        tap(app.buttons["diary.undo"])
        XCTAssertTrue(app.buttons["diary.food"].waitForNonExistence(timeout: 5))
        tab("Today", in: app)
        XCTAssertEqual(app.staticTexts["overview.today.energy"].label, "1,800 kcal")
    }

    func testReviewLongFoodTitlesAndSelectedTotals() {
        continueAfterFailure = false
        let app = layoutApp(["testFoodLayout"])
        tab("Add", in: app)
        tap(app.buttons["scan.selectMultiple"])
        let options = app.buttons.matching(identifier: "recent.select")
        XCTAssertTrue(options.firstMatch.waitForExistence(timeout: 4))
        for term in ["coriander dressing", "соусом из кунжута", "Banana"] {
            let row = options.matching(NSPredicate(format: "label CONTAINS %@", term)).firstMatch
            // The sticky selection button can obscure part of the last row.
            if row.frame.maxY > app.frame.maxY - 145 { app.swipeUp() }
            reveal(row, in: app)
            tap(row)
        }
        snapshot(app, "Search-long")
        tap(app.buttons["recent.review"])
        let details = app.buttons.matching(identifier: "food.details")
        XCTAssertTrue(details.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(details.count, 3)
        let summaries = app.buttons.matching(identifier: "food.summaryButton")
        XCTAssertEqual(summaries.count, 3)
        for row in summaries.allElementsBoundByIndex { XCTAssertLessThanOrEqual(row.frame.height, 140) }
        XCTAssertFalse(app.textFields["food.quantity"].exists)
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.label.contains("895 kcal"), save.label)
        snapshot(app, "Review-long")
        tap(app.buttons.matching(identifier: "food.include").firstMatch)
        XCTAssertTrue(save.label.contains("555 kcal"), save.label)
        tap(save)
        XCTAssertTrue(app.buttons["diary.food"].firstMatch.waitForExistence(timeout: 6))
        // The list only exposes visible rows on Duo. Its header counts all
        // five original foods, the water entry and the two selected additions.
        let count = app.staticTexts["diary.count"]
        XCTAssertTrue(count.wait(for: \.label, toEqual: "8 entries", timeout: 5), count.label)
        snapshot(app, "Saved selected foods")
    }

    func testMealShortcutsChangePortionAndManualEntry() {
        continueAfterFailure = false
        let app = layoutApp(["testFoodLayout"])
        tab("Add", in: app)
        let banana = app.buttons.matching(identifier: "shortcut.food").matching(NSPredicate(format: "label CONTAINS 'Banana'")).firstMatch
        tap(banana)
        tap(app.buttons["food.details"])
        tap(app.buttons["food.half"])
        XCTAssertTrue(app.buttons["food.save"].label.contains("53 kcal"), app.buttons["food.save"].label)
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.food").count, 6)
        tab("Add", in: app)
        enter("Flat white", into: app.textViews["scan.note"])
        snapshot(app, "Description-keyboard")
        tap(app.buttons["scan.manual"])
        XCTAssertTrue(app.textFields["food.name"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.textFields["food.name"].value as? String, "Flat white")
        tap(app.buttons["food.amountUnit"])
        tap(app.buttons["food.unit.millilitres"])
        enter("200", into: app.textFields["food.quantity"])
        enter("110", into: app.textFields["food.kcal"])
        if app.buttons["Done"].exists { tap(app.buttons["Done"]) }
        app.swipeDown()
        snapshot(app, "Manual-drink")
        tap(app.buttons["food.save"])
        XCTAssertTrue(app.buttons["diary.food"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons.matching(identifier: "diary.food").count, 7)
        XCTAssertFalse(app.buttons["diary.draft"].exists)
    }
}

extension AinsiUITests {
    func testShareFoodFromDiaryShowsOneNamedAttachment() {
        continueAfterFailure = false
        let app = layoutApp(["testSummary"])
        tap(app.buttons["diary.food"])
        let share = app.buttons["food.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        XCTAssertEqual(share.label, "Share food")
        snapshot(app, "Food details")
        tap(share)
        assertShareSheet(named: "Lunch", in: app)
        snapshot(app, "Food file")
    }

    func testOpenSharedFoodReviewsBeforeSavingANewEntry() throws {
        let app = firstLaunchApp()
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".ainsifood")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = """
        {"version":1,"food":{"name":"Avocado toast","portion":"2 slices","kcal":480,"protein":20,
        "fat":24,"carbs":46,"fiber":6,"sourceType":"manual","note":"Sourdough","multiplier":0.5,
        "restaurant":"","gramsPerServing":200,"portionUnit":"grams","ingredients":[]}}
        """
        try Data(file.utf8).write(to: url)
        app.open(url)
        XCTAssertFalse(app.textFields["food.name"].exists)
        acceptNotices(app)
        tap(app.buttons["onboarding.logOnly"])
        let name = app.textFields["food.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(name.value as? String, "Avocado toast")
        XCTAssertEqual(app.textFields["food.quantity"].value as? String, "100")
        XCTAssertEqual(app.textFields["food.protein"].value as? String, "10")
        let save = app.buttons["food.save"]
        XCTAssertTrue(save.label.contains("Add to diary") && save.label.contains("240 kcal"))
        XCTAssertEqual(app.buttons["food.day"].value as? String, "Shared food")
        XCTAssertLessThan(app.textFields["food.protein"].frame.maxY, save.frame.minY)
        snapshot(app, "Review shared food")
        tap(app.buttons["food.close"])
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        let rows = app.buttons.matching(identifier: "diary.food")
        XCTAssertEqual(rows.count, 0)

        XCUIDevice.shared.system.open(url)
        tap(save)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(rows.firstMatch.label.contains("240 kcal"))
        tap(rows.firstMatch)
        XCUIDevice.shared.system.open(url)
        XCTAssertTrue(save.label.hasPrefix("Save"))
        tap(app.buttons["food.close"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'food.save' AND label BEGINSWITH 'Add to diary'"))
            .firstMatch.waitForExistence(timeout: 6))
        tap(app.buttons["food.portionOptions"])
        let full = app.buttons["food.full"]
        reveal(full, in: app)
        tap(full)
        XCTAssertTrue(save.label.contains("480 kcal"))
        tap(save)
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.matching(NSPredicate(format: "label CONTAINS '240 kcal'")).firstMatch.exists)
        XCTAssertTrue(rows.matching(NSPredicate(format: "label CONTAINS '480 kcal'")).firstMatch.exists)

        try Data("bad file".utf8).write(to: url)
        XCUIDevice.shared.system.open(url)
        tap(app.alerts["Couldn’t open food"].buttons["OK"])
        XCTAssertEqual(rows.count, 2)
    }
}
