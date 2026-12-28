import XCTest

/// Pictures go to the folder in TEST_RUNNER_SHOTS, one PNG per screen.
@MainActor
class TourCase: XCTestCase {
    var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = true }

    func launch(minute: Int = 765, demo: Bool = true) {
        app = XCUIApplication()
        app.launchArguments = (demo ? ["-demo", "-demoMinute", "\(minute)"] : []) + ["-notifications.noticeHidden", "YES"]
        app.launch()
    }

    func open(_ screen: String, _ more: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-demoMinute", "765", "-demoScreen", screen] + more
        app.launch()
    }

    func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appending(path: name + ".png"))
    }

    @discardableResult
    func tap(_ label: String, wait: Double = 4) -> Bool {
        let b = app.buttons[label].firstMatch
        guard b.waitForExistence(timeout: wait) else { XCTFail("No button \(label)"); return false }
        b.tap()
        return true
    }

    func tapStarting(_ prefix: String) {
        let b = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        guard b.waitForExistence(timeout: 4) else { return XCTFail("No button starting \(prefix)") }
        b.tap()
    }

    func tab(_ name: String) { app.tabBars.buttons[name].firstMatch.tap() }

    func closeSheet() {
        for label in ["Cancel", "Done", "Close"] where app.navigationBars.buttons[label].firstMatch.exists {
            app.navigationBars.buttons[label].firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.6)
            return
        }
        app.swipeDown(velocity: .fast)
        Thread.sleep(forTimeInterval: 0.6)
    }
}

final class Tour: TourCase {
    func testTabs() {
        launch()
        shot("today"); app.swipeUp(); shot("today-2")
        tab("Week"); shot("week")
        tab("Meals"); shot("meals"); app.swipeUp(); shot("meals-2")
        tab("Progress"); shot("progress"); app.swipeUp(); shot("progress-2"); app.swipeUp(); shot("progress-3")
        tab("Trends"); shot("trends"); app.swipeUp(); shot("trends-2")
    }

    func testTodaySheets() {
        launch()
        tapStarting("Dinner"); shot("meal-sheet"); closeSheet()
        tap("Settings"); shot("settings"); closeSheet()
        tap("Add extra"); shot("extras"); closeSheet()
        tap("History"); shot("history")
        launch(minute: 1290)
        shot("today-evening")
        if app.buttons["Close out today"].waitForExistence(timeout: 2) { tap("Close out today"); shot("close-out") }
    }

    func testWeekSheets() {
        launch()
        tab("Week")
        tap("Saved workouts"); shot("workouts"); closeSheet()
        tap("Shopping list"); shot("shopping"); closeSheet()
        tap("Your usuals"); shot("usuals")
    }

    func testMeasurements() {
        launch()
        tab("Progress")
        tap("Add measurements"); shot("measure"); closeSheet()
    }

    func testWelcome() {
        launch(demo: false)
        shot("welcome")
    }

    func testHours() {
        launch(minute: 450); shot("today-morning")
        launch(minute: 1100); shot("today-6pm")
    }

    func testMoreScreens() {
        for name in ["settings-targets", "settings-connections", "settings-notifications", "settings-times", "settings-backups", "settings-ai", "settings-about",
                     "recovery-key", "restore", "sign-in", "sign-in-nuven", "history-day", "summary", "share", "plan", "add-food", "food-form", "amount",
                     "weight", "nuven", "day-meals", "meal-fit", "meals-empty", "workout-editor", "creator", "tonal-browse", "build", "photo", "week-done", "cannot-open", "loading", "loading-list"] {
            open(name)
            shot(name)
            XCTAssertFalse(app.staticTexts["No screen called \(name)"].exists)
        }
        open("summary"); app.swipeUp(); shot("summary-2")
        open("history-day"); app.swipeUp(); shot("history-day-2")
        open("workout-editor"); app.swipeUp(); shot("workout-editor-2")
    }

    func testSetup() {
        for step in 1...7 {
            open("setup", ["-demoStep", "\(step)"])
            shot("setup-\(step)")
        }
    }
}

/// Flows that take more than one screen.
final class Flows: TourCase {
    /// Searches first, so the food is on screen at any text size.
    func search(_ text: String) {
        let field = app.searchFields.firstMatch
        XCTAssert(field.waitForExistence(timeout: 4))
        field.tap()
        let clear = field.buttons["Clear text"]
        if clear.exists { clear.tap() }
        field.typeText(text)
    }

    func testPickingFoodsTicksThemWithAnAmount() {
        open("add-food")
        search("Banana")
        tap("Banana")
        XCTAssert(app.buttons["Add 1 and fit amounts"].waitForExistence(timeout: 4), "One tap ticks it")
        XCTAssert(app.buttons["Add as they are"].exists)
        tapStarting("Change amount of Banana")
        // With the Mac's keyboard attached the simulator shows none, so focus is what counts.
        let field = app.textFields.firstMatch
        XCTAssert(field.waitForExistence(timeout: 4))
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 2) || (field.value(forKey: "hasKeyboardFocus") as? Bool ?? false), "The amount should be ready to type")
        shot("amount-page")
        XCTAssert(app.buttons["Use this amount"].firstMatch.isHittable, "The button should stay above the keyboard")
        app.buttons["Use this amount"].firstMatch.doubleTap()
        XCTAssert(app.buttons["Add 1 and fit amounts"].waitForExistence(timeout: 4), "Back on the list, still ticked")
        search("Apple")
        tap("Apple")
        XCTAssert(app.buttons["Add 2 and fit amounts"].waitForExistence(timeout: 4))
        shot("add-food-picked")
        search("Banana")
        tap("Banana")
        XCTAssert(app.buttons["Add 1 and fit amounts"].waitForExistence(timeout: 4), "A second tap unticks it")
    }

    func testFitAmountsThenUndo() {
        open("meal-fit")
        shot("meal-fit-before")
        tap("Fit amounts", wait: 6)
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Fits lunch'")).firstMatch.waitForExistence(timeout: 3))
        shot("meal-fitted")
        tapStarting("Undo, Fits lunch")
        XCTAssert(app.buttons["Fit amounts"].waitForExistence(timeout: 3), "Undo should bring the old amounts back")
    }

    func testPlanTheEmptyMealsThenUndo() {
        open("meals-empty")
        tap("Plan the empty meals", wait: 6)
        XCTAssert(app.staticTexts["Meals planned"].waitForExistence(timeout: 3))
        shot("meals-planned")
        // Undo lasts 10 seconds, and a slow simulator can spend that on scrolling, so undo first.
        tap("Undo, Meals planned")
        XCTAssert(app.buttons["Plan the empty meals"].waitForExistence(timeout: 3), "Undo should empty them again")
    }

    func testShoppingTicksStay() {
        launch()
        tab("Week")
        tap("Shopping list")
        let row = app.buttons.matching(NSPredicate(format: "value == 'Needed' OR value == 'Have it'")).firstMatch
        XCTAssert(row.waitForExistence(timeout: 4))
        let before = row.value as? String
        row.tap()
        let after = row.value as? String
        XCTAssertNotEqual(before, after)
        closeSheet()
        tap("Shopping list")
        XCTAssert(row.waitForExistence(timeout: 4))
        XCTAssertEqual(row.value as? String, after, "The tick should still be there")
        shot("shopping-ticked")
    }
}

/// Taps that could lose something already logged.
final class LoseNothing: TourCase {
    func testDoubleTapLogsOnlyTheMealAndUndoBringsItBack() {
        launch()
        let ate = app.buttons["Ate all of it"]
        XCTAssert(ate.waitForExistence(timeout: 5))
        ate.doubleTap()
        XCTAssert(app.staticTexts["Lunch logged"].waitForExistence(timeout: 2))
        shot("undo")
        XCTAssertFalse(app.staticTexts["Run done"].exists, "The second tap logged the run too")
        XCTAssert(app.buttons["Done"].firstMatch.exists, "The run should still be waiting")
        tap("Undo, Lunch logged")
        XCTAssert(ate.waitForExistence(timeout: 3), "Undo should bring lunch back")
        // After the pause a real tap must work.
        Thread.sleep(forTimeInterval: 1)
        ate.tap()
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Done"].firstMatch.tap()
        XCTAssert(app.staticTexts["Run done"].waitForExistence(timeout: 2))
    }

    func testRemovingSomethingDoneAsksFirst() {
        launch()
        tab("Week")
        tapStarting(Date.now.formatted(.dateTime.weekday(.abbreviated)))
        let remove = app.buttons["Remove"].firstMatch
        XCTAssert(remove.waitForExistence(timeout: 4))
        if !remove.isHittable { app.swipeUp() }
        shot("edit-day")
        remove.tap()
        XCTAssert(app.staticTexts["What you logged is taken off this day."].waitForExistence(timeout: 3))
        shot("remove-asks")
    }
}
