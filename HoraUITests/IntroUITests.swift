import XCTest

/// The first-run introduction: six pages (the alarm one only where AlarmKit exists), nothing
/// requested without a tap, skippable, and
/// it doesn't come back once finished.
@MainActor
final class IntroUITests: XCTestCase {
    private var timersHome: (XCUIApplication) -> XCUIElement = { $0.buttons["Just 5 minutes. Start a five minute timer."] }

    func testIntroductionWalkthrough() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-showIntro"]
        app.launch()

        let titles = ["Welcome to Hora", "See time shrink", "Running over is fine", "It learns your real durations", "Ring like an alarm?", "Optional extras"]
        XCTAssertTrue(app.staticTexts[titles[0]].waitForExistence(timeout: 6), "Intro opens on the welcome page")
        XCTAssertTrue(app.buttons["intro.skip"].exists, "Skippable from the first page")
        for next in titles.dropFirst() {
            app.buttons["intro.next"].tap()
            // The alarm page is left out where AlarmKit doesn't exist.
            if next == "Ring like an alarm?" && app.staticTexts["Optional extras"].waitForExistence(timeout: 2) { break }
            XCTAssertTrue(app.staticTexts[next].waitForExistence(timeout: 3), "Shows \(next)")
        }
        XCTAssertTrue(app.buttons["Allow: Notifications"].exists)
        XCTAssertTrue(app.buttons["Turn on: iCloud sync"].exists)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 1), "Nothing is requested without a tap")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "intro-extras"
        shot.lifetime = .keepAlways
        add(shot)

        app.buttons["intro.done"].tap()
        XCTAssertTrue(timersHome(app).waitForExistence(timeout: 3), "Lands on Timers")
        app.terminate()

        // Seen once: a normal launch goes straight to the app.
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(timersHome(app).waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Welcome to Hora"].exists)
        app.terminate()

        // Skip works from the first page.
        app.launchArguments = ["-showIntro"]
        app.launch()
        XCTAssertTrue(app.buttons["intro.skip"].waitForExistence(timeout: 6))
        app.buttons["intro.skip"].tap()
        XCTAssertTrue(timersHome(app).waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Welcome to Hora"].exists)
    }

    /// Settings → Learn lists every explainer; any can be replayed.
    func testLearnReplaysAnExplainer() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-tab", "settings"]
        app.launch()
        let learn = app.buttons["settings.learn"]
        XCTAssertTrue(learn.waitForExistence(timeout: 6))
        learn.tap()
        let card = app.buttons["learn.subtasks"]
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["learn.intro"].exists)
        card.tap()
        let title = app.staticTexts["explainer.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.label, "Split into parts")
        app.buttons["explainer.primary"].tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: title)
        wait(for: [gone], timeout: 4)
        XCTAssertTrue(card.waitForExistence(timeout: 3), "Back on Learn")
    }
}

