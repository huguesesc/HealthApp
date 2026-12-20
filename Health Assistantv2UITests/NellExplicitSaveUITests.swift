#if DEBUG
import XCTest

/// The demo launch argument selects a synthetic, in-memory store.
final class NellExplicitSaveUITests: XCTestCase {
    @MainActor
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-nell-screenshot-demo", "-nell.onboarding.completed", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["shell.tab.train"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func tap(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 {
            if element.waitForExistence(timeout: 1), element.isHittable,
               element.frame.midY < app.frame.maxY - 110 { break }
            let containers = [app.scrollViews.firstMatch, app.collectionViews.firstMatch, app.tables.firstMatch]
            (containers.first { $0.exists && $0.isHittable } ?? app).swipeUp()
        }
        XCTAssertTrue(element.isHittable)
        element.tap()
    }

    @MainActor
    private func discard(_ app: XCUIApplication) {
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Discard changes"].waitForExistence(timeout: 3))
        app.buttons["Discard changes"].tap()
    }

    @MainActor
    func testProfileBackBackgroundCancelAndSaveReopenFromFreshReader() {
        let app = launch()
        tap(app.descendants(matching: .any)["settings.logo"], in: app)
        tap(app.descendants(matching: .any)["settings.profile"], in: app)
        let link = app.buttons["Edit coaching profile"]
        tap(link, in: app)
        let bar = app.navigationBars["Profile & coaching"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertFalse(bar.buttons["Save"].isEnabled)
        bar.buttons.firstMatch.tap()
        tap(link, in: app)

        let notes = app.descendants(matching: .any)["profile.coaching.notes"]
        tap(notes, in: app)
        notes.typeText("Unsaved")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        bar.buttons["Cancel"].tap()
        app.buttons["Keep editing"].tap()
        XCTAssertTrue((notes.value as? String)?.contains("Unsaved") == true)
        discard(app)
        tap(link, in: app)
        tap(notes, in: app)
        XCTAssertFalse((notes.value as? String)?.contains("Unsaved") == true)
        notes.typeText("Stored")
        bar.buttons["Save"].tap()
        tap(link, in: app)
        tap(notes, in: app)
        XCTAssertTrue((notes.value as? String)?.contains("Stored") == true)
    }

    @MainActor
    func testLocationSheetDismissAndAppliedEquipmentStillRequireParentSave() {
        let app = launch()
        tap(app.descendants(matching: .any)["settings.logo"], in: app)
        tap(app.buttons["Equipment and locations"], in: app)
        tap(app.buttons["Add location"], in: app)
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Studio")
        let bar = app.navigationBars["Add location"]
        bar.swipeDown()
        XCTAssertTrue(app.buttons["Keep editing"].waitForExistence(timeout: 5))
        app.buttons["Keep editing"].tap()
        tap(app.buttons["Add equipment"], in: app)
        let equipmentBar = app.navigationBars["Add equipment"]
        XCTAssertTrue(equipmentBar.waitForExistence(timeout: 5))
        let equipmentName = app.textFields["location.equipment.name"]
        equipmentName.tap()
        equipmentName.typeText("Synthetic bench")
        equipmentBar.buttons["Apply"].tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        discard(app)
        XCTAssertTrue(app.navigationBars["Workout locations"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Studio")).firstMatch.exists)
    }

    @MainActor
    func testProgrammeEditDiscardAndSave() {
        let app = launch()
        app.buttons["shell.tab.train"].tap()
        tap(app.buttons["See all plans"], in: app)
        tap(app.navigationBars.buttons["Manage"], in: app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Full-body reset")).firstMatch
        tap(row, in: app)
        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText(" Draft")
        discard(app)
        tap(row, in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Full-body reset")
        title.tap()
        title.typeText(" Saved")
        app.navigationBars.buttons["Save"].tap()
        let renamed = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Saved")).firstMatch
        tap(renamed, in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue((title.value as? String)?.contains("Saved") == true)
    }
}
#endif
