#if DEBUG
import XCTest

/// Uses only the DEBUG in-memory store and disabled demo provider.
final class NellOfflineFlowUITests: XCTestCase {
    @MainActor
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-nell-screenshot-demo", "-nell-empty-chat", "-nell.onboarding.completed", "YES"]
        app.launch()
        let nell = app.buttons["shell.tab.nell"]
        XCTAssertTrue(nell.waitForExistence(timeout: 10))
        nell.tap()
        assertOffline(app)
        return app
    }

    @MainActor
    private func assertOffline(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["coach.offline.status"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["shell.tab.nell"].isSelected)
        XCTAssertFalse(app.descendants(matching: .any)["coach.composer"].exists)
        XCTAssertFalse(app.buttons["coach.send"].exists)
        XCTAssertFalse(app.buttons["I had two eggs and toast"].exists)
    }

    @MainActor
    private func multilineField(_ label: String, in app: XCUIApplication) -> XCUIElement {
        let field = app.textFields[label]
        return field.exists ? field : app.textViews.firstMatch
    }

    @MainActor
    private func tap(_ button: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 {
            if button.exists && button.isHittable && button.frame.midY < app.frame.maxY - 110 { break }
            let content = [app.scrollViews.firstMatch, app.collectionViews.firstMatch, app.tables.firstMatch]
            (content.first { $0.exists && $0.isHittable } ?? app).swipeUp()
        }
        XCTAssertTrue(button.isHittable)
        button.tap()
    }

    @MainActor
    private func open(_ action: String, title: String, in app: XCUIApplication) {
        let button = app.buttons["coach.local.\(action)"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        tap(button, in: app)
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
    }

    @MainActor
    private func back(_ app: XCUIApplication) {
        app.navigationBars.buttons.firstMatch.tap()
        assertOffline(app)
    }

    @MainActor
    func testManualDestinationsCancelAndReturnToNell() {
        let app = launch()
        open("meal", title: "Meal", in: app)
        XCTAssertFalse(app.buttons["Estimate with AI"].exists)
        XCTAssertFalse(app.buttons["Open connection settings"].exists)
        let meal = multilineField("What did you have?", in: app)
        meal.tap()
        meal.typeText("Unsaved toast")
        app.navigationBars.buttons["Cancel"].tap()
        app.buttons["Keep editing"].tap()
        XCTAssertTrue((meal.value as? String)?.contains("Unsaved toast") == true)
        app.navigationBars.buttons["Cancel"].tap()
        app.buttons["Discard changes"].tap()
        assertOffline(app)
        open("meal", title: "Meal", in: app)
        XCTAssertFalse(app.staticTexts["Unsaved toast"].exists)
        XCTAssertFalse(app.buttons["Save meal"].isEnabled)
        let freshMeal = multilineField("What did you have?", in: app)
        freshMeal.tap()
        freshMeal.typeText("Synthetic toast")
        tap(app.buttons["Save meal"], in: app)
        let confirmation = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Meal logged")).firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save meal"].isEnabled)
        let meals = app.staticTexts.matching(identifier: "Synthetic toast")
        XCTAssertEqual(meals.count, 1)
        back(app)

        open("workout", title: "New Workout", in: app)
        XCTAssertFalse(app.buttons["Fill in with AI"].exists)
        let type = app.textFields["Type, e.g. Push / Run"]
        type.tap()
        type.typeText("Unsaved walk")
        app.buttons["Cancel"].tap()
        app.buttons["Discard changes"].tap()
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Unsaved walk"].exists)
        back(app)

        for (action, title) in [("sleep", "Sleep"), ("checkIn", "Check-in"), ("progress", "Progress")] {
            open(action, title: title, in: app)
            back(app)
        }
        app.buttons["shell.tab.today"].tap()
        app.buttons["shell.tab.nell"].tap()
        assertOffline(app)
    }

    @MainActor
    func testExplicitCheckInAndSleepSaveOnlyOnce() {
        let app = launch()
        open("checkIn", title: "Check-in", in: app)
        XCTAssertFalse(app.buttons["Save check-in"].isEnabled)
        let note = multilineField("Anything worth remembering", in: app)
        note.tap()
        note.typeText("Synthetic check-in")
        tap(app.buttons["Save check-in"], in: app)
        XCTAssertTrue(app.buttons["Add another check-in"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save check-in"].exists)
        back(app)
        open("checkIn", title: "Check-in", in: app)
        let notes = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Synthetic check-in"))
        XCTAssertTrue(notes.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(notes.count, 1)
        back(app)

        open("sleep", title: "Sleep", in: app)
        let entries = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "naps 17 min"))
        XCTAssertEqual(entries.count, 0)
        XCTAssertFalse(app.buttons["Save sleep"].isEnabled)
        let naps = app.textFields["Nap minutes (optional)"]
        naps.tap()
        naps.typeText("17")
        tap(app.buttons["Save sleep"], in: app)
        XCTAssertTrue(app.buttons["Log another sleep entry"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save sleep"].exists)
        back(app)
        open("sleep", title: "Sleep", in: app)
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(entries.count, 1)
        back(app)
    }

    @MainActor
    func testSavedWorkoutAppearsOnceInHistoryAndProgress() {
        let app = launch()
        open("workout", title: "New Workout", in: app)
        let type = app.textFields["Type, e.g. Push / Run"]
        type.tap()
        type.typeText("Synthetic walk")
        app.navigationBars["New Workout"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Synthetic walk"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(identifier: "Synthetic walk").count, 1)
        back(app)
        open("progress", title: "Progress", in: app)
        let session = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Synthetic walk")).firstMatch
        for _ in 0..<5 {
            if session.exists { break }
            app.swipeUp()
        }
        XCTAssertTrue(session.exists)
        back(app)
    }
}
#endif
