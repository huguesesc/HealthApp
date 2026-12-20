import XCTest

/// The DEBUG demo store makes these captures deterministic and local-only.
/// Every capture is guarded by a specific destination assertion.
final class ScreenshotCaptureUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(cycle: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-nell-screenshot-demo",
            "-nell.onboarding.completed", "YES",
        ]
        if cycle { app.launchArguments.append("-nell-cycle-demo") }
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func tapVisible(_ target: XCUIElement, in app: XCUIApplication, scroll: Bool = false, avoidBottomOverlay: Bool = false) {
        if scroll {
            for _ in 0..<8 {
                // XCTest may report a partially visible card as hittable even
                // when its centre lies behind Nell's custom bottom navigation.
                if target.exists && target.isHittable &&
                    (!avoidBottomOverlay || target.frame.midY < app.frame.maxY - 145) { break }
                // SwiftUI Form may be backed by a collection view or table,
                // rather than an XCUI scrollView. Keep real visibility checks.
                let containers = [app.scrollViews.firstMatch, app.collectionViews.firstMatch, app.tables.firstMatch]
                if let content = containers.first(where: { $0.exists && $0.isHittable }) {
                    content.swipeUp()
                } else {
                    app.swipeUp()
                }
            }
        }
        XCTAssertTrue(target.waitForExistence(timeout: 10), "Missing element: \(target)")
        XCTAssertTrue(target.isHittable, "Element not visible: \(target)")
        if avoidBottomOverlay {
            XCTAssertLessThan(target.frame.midY, app.frame.maxY - 145, "Target is covered by bottom navigation")
        }
        target.tap()
    }

    private func selectTab(_ app: XCUIApplication, identifier: String) {
        tapVisible(element(app, identifier), in: app)
    }

    func testCaptureRepresentativeStatesInDemoData() throws {
        let app = launchApp()

        XCTAssertTrue(element(app, "today.resume").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "today.cycle").exists)
        capture("01-today-populated")

        selectTab(app, identifier: "shell.tab.nell")
        XCTAssertTrue(element(app, "coach.offline.status").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "coach.composer").exists)
        let message = app.staticTexts["I had two eggs and toast"]
        for _ in 0..<4 {
            if message.exists && message.isHittable { break }
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(message.isHittable)
        capture("02-nell-conversation")

        selectTab(app, identifier: "shell.tab.nutrition")
        XCTAssertTrue(app.staticTexts["Today's Summary"].waitForExistence(timeout: 10))
        capture("03-nutrition")

        selectTab(app, identifier: "shell.tab.train")
        let catalogueLink = element(app, "train.catalogue")
        XCTAssertTrue(catalogueLink.waitForExistence(timeout: 10))
        capture("04-train-home")

        tapVisible(catalogueLink, in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Exercise Catalogue"].waitForExistence(timeout: 10))
        capture("05-exercise-catalogue")
        let exercise = element(app, "catalogue.exercise.barbell.deadlift")

        tapVisible(exercise, in: app, scroll: true)
        XCTAssertTrue(element(app, "catalogue.detail.title").waitForExistence(timeout: 10))
        capture("06-exercise-detail")

        // Relaunch between independent navigation paths rather than guess at
        // a back button or accidentally tap a tab through the scroll content.
        app.terminate()
        app.launch()
        tapVisible(element(app, "today.resume"), in: app)
        XCTAssertTrue(element(app, "active.progress").waitForExistence(timeout: 10))
        capture("07-active-workout")

        app.terminate()
        app.launch()
        tapVisible(element(app, "settings.logo"), in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        capture("08-settings")

        app.terminate()
        app.launch()
        selectTab(app, identifier: "shell.tab.log")
        XCTAssertTrue(app.staticTexts["What would you like to log?"].waitForExistence(timeout: 10))
        capture("09-log")
    }

    @MainActor
    func testCaptureOfflineNellAndLocalDestinations() {
        let app = XCUIApplication()
        app.launchArguments = ["-nell-screenshot-demo", "-nell-empty-chat", "-nell.onboarding.completed", "YES"]
        let destinations = [
            ("meal", "Meal", "32-nell-manual-meal"),
            ("workout", "New Workout", "33-nell-manual-workout"),
            ("sleep", "Sleep", "34-nell-sleep"),
            ("checkIn", "Check-in", "35-nell-check-in"),
            ("progress", "Progress", "36-nell-progress")
        ]
        for (action, title, name) in destinations {
            app.launch()
            selectTab(app, identifier: "shell.tab.nell")
            XCTAssertTrue(element(app, "coach.offline.status").waitForExistence(timeout: 10))
            XCTAssertFalse(element(app, "coach.send").exists)
            if action == "meal" { capture("31-nell-empty-offline") }
            tapVisible(element(app, "coach.local.\(action)"), in: app, scroll: true, avoidBottomOverlay: true)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
            capture(name)
            app.terminate()
        }
    }

    func testCapturePersonalHealthAndNutrition() throws {
        let app = launchApp(cycle: true)

        tapVisible(element(app, "today.cycle"), in: app, scroll: true, avoidBottomOverlay: true)
        XCTAssertTrue(app.navigationBars["Cycle"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Your cycle"].waitForExistence(timeout: 10))
        capture("10-cycle-tracking")

        tapVisible(element(app, "cycle.record"), in: app, scroll: true)
        XCTAssertTrue(element(app, "cycle.flow").waitForExistence(timeout: 10))
        capture("11-cycle-day-editor")

        app.terminate()
        app.launch()
        selectTab(app, identifier: "shell.tab.nutrition")
        XCTAssertTrue(app.staticTexts["Today's Summary"].waitForExistence(timeout: 10))
        capture("12-nutrition-targets")
        tapVisible(element(app, "nutrition.week"), in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Nutrition trends"].waitForExistence(timeout: 10))
        capture("13-nutrition-week")
    }

    func testCaptureIntegratedTrainingAndProfile() throws {
        let app = launchApp(cycle: true)

        tapVisible(element(app, "today.resume"), in: app)
        let previous = element(app, "active.previous.set")
        XCTAssertTrue(previous.waitForExistence(timeout: 10))
        capture("14-workout-previous-performance")
        tapVisible(element(app, "active.exercise.history"), in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Exercise history"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Session history"].waitForExistence(timeout: 10))
        capture("15-exercise-performance-chart")

        app.terminate()
        app.launch()
        tapVisible(element(app, "today.resume"), in: app)
        tapVisible(element(app, "active.music"), in: app)
        XCTAssertTrue(app.navigationBars["Music"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "music.spotify.open").waitForExistence(timeout: 10))
        capture("16-workout-music")

        app.terminate()
        app.launch()
        tapVisible(element(app, "today.resume"), in: app)
        tapVisible(element(app, "active.liveActivity"), in: app)
        XCTAssertTrue(app.navigationBars["Live Activities"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "liveActivity.preview").waitForExistence(timeout: 10))
        capture("17-live-activity-preview")

        app.terminate()
        app.launch()
        tapVisible(element(app, "settings.logo"), in: app)
        tapVisible(element(app, "settings.profile"), in: app)
        tapVisible(element(app, "settings.personalHealth"), in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Personal health"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "profile.birthday").waitForExistence(timeout: 10))
        capture("18-personal-health-birthday")

        app.terminate()
        app.launch()
        selectTab(app, identifier: "shell.tab.nutrition")
        tapVisible(element(app, "nutrition.logMeal"), in: app)
        XCTAssertTrue(app.navigationBars["Meal"].waitForExistence(timeout: 10))
        tapVisible(element(app, "meal.portion.guide"), in: app, scroll: true)
        capture("19-meal-portion-guide")
    }

    func testCaptureRestTimer() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-nell-screenshot-demo", "-nell-rest-demo", "-nell.onboarding.completed", "YES"]
        app.launch()
        tapVisible(element(app, "today.resume"), in: app)
        XCTAssertTrue(element(app, "active.rest").waitForExistence(timeout: 10))
        capture("20-rest-countdown")
    }

    func testCaptureAIConnectionGuideAndBudget() throws {
        let app = launchApp()
        tapVisible(element(app, "settings.logo"), in: app)
        tapVisible(element(app, "settings.ai.connection"), in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["AI connection"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "ai.provider").waitForExistence(timeout: 10))
        capture("21-ai-connection")

        tapVisible(element(app, "ai.guide"), in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["AI setup guide"].waitForExistence(timeout: 10))
        capture("22-ai-setup-guide")

        app.terminate()
        app.launch()
        tapVisible(element(app, "settings.logo"), in: app)
        tapVisible(element(app, "settings.ai.usage"), in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["AI usage and budget"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "ai.budget").waitForExistence(timeout: 10))
        capture("23-ai-usage-budget")
    }

    func testCapturePrivacyAndLockedLaunch() throws {
        let app = launchApp()
        tapVisible(element(app, "settings.logo"), in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        let privacy = element(app, "settings.privacy")
        tapVisible(privacy, in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Privacy and Safety"].waitForExistence(timeout: 10))
        tapVisible(element(app, "privacy.device"), in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["App lock and privacy"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "privacy.appLock").waitForExistence(timeout: 10))
        capture("24-app-lock-settings")

        app.terminate()
        app.launchArguments = ["-nell-screenshot-demo", "-nell.onboarding.completed", "YES", "-nell.privacy.appLock", "YES"]
        app.launch()
        XCTAssertTrue(element(app, "privacy.unlock").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "today.resume").isHittable)
        capture("25-locked-launch")
    }

    func testCaptureDataInventoryAndSelection() throws {
        let app = launchApp(cycle: true)
        tapVisible(element(app, "settings.logo"), in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        tapVisible(element(app, "settings.privacy"), in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Privacy and Safety"].waitForExistence(timeout: 10))
        tapVisible(element(app, "privacy.data"), in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Your data"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "privacy.data.total").waitForExistence(timeout: 10))
        capture("26-data-inventory")
        tapVisible(element(app, "privacy.export.nutrition"), in: app, scroll: true)
        tapVisible(element(app, "privacy.export.prepare"), in: app, scroll: true)
        XCTAssertTrue(app.buttons["Choose export location"].waitForExistence(timeout: 10))
        capture("27-data-export-confirmation")
        app.buttons["Cancel"].tap()
    }

    func testCaptureResetReviewAndCancel() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-nell-screenshot-demo", "-nell-no-active-workout-demo", "-nell.onboarding.completed", "YES"]
        app.launch()
        tapVisible(element(app, "settings.logo"), in: app)
        tapVisible(element(app, "settings.privacy"), in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Privacy and Safety"].waitForExistence(timeout: 10))
        tapVisible(element(app, "privacy.reset"), in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Local reset"].waitForExistence(timeout: 10))
        let confirmation = app.textFields["privacy.reset.confirmation"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "privacy.reset.erase").isEnabled)
        capture("28-local-reset-review")
        tapVisible(confirmation, in: app, scroll: true, avoidBottomOverlay: true)
        XCTAssertTrue(confirmation.waitForExistence(timeout: 10))
        confirmation.typeText("ERASE")
        XCTAssertEqual(confirmation.value as? String, "ERASE")
        XCTAssertTrue(element(app, "privacy.reset.erase").isEnabled)
        // Do not invoke device authentication or delete records in screenshot CI.
        app.terminate()
    }

    func testCapturePDFReportSetupAndPreview() throws {
        let app = launchApp(cycle: true)
        selectTab(app, identifier: "shell.tab.nutrition")
        tapVisible(element(app, "nutrition.report"), in: app, scroll: true, avoidBottomOverlay: true)
        XCTAssertTrue(app.navigationBars["PDF reports"].waitForExistence(timeout: 10))
        capture("29-pdf-report-options")
        tapVisible(element(app, "report.prepare"), in: app, scroll: true, avoidBottomOverlay: true)
        XCTAssertTrue(app.navigationBars["Report preview"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "report.pdf.preview").waitForExistence(timeout: 10))
        capture("30-nutrition-pdf-preview")
    }
}
