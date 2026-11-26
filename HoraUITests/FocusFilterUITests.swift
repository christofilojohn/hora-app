import XCTest

/// The Hora Focus filter, simulated with `-focusFilter` (the real one is set up in iOS
/// Settings → Focus). With `TEST_RUNNER_HORA_SHOTS=<dir>` the pictures are also written
/// there (b7-*.png).
@MainActor
final class FocusFilterUITests: XCTestCase {
    private let filter = ["-focusFilter", "alarm=off,suggestions=off,private=on,category=Work"]

    override func setUp() {
        continueAfterFailure = false
    }

    private func shot(_ name: String, app: XCUIApplication) {
        let screenshot = app.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["HORA_SHOTS"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("b7-\(name).png"))
        }
    }

    func testSettingsShowWhatTheFocusDecides() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-tab", "settings"] + filter
        app.launch()
        XCTAssertTrue(app.buttons["settings.learn"].waitForExistence(timeout: 5))
        app.swipeUp(velocity: .slow) // the Sessions rows

        let suggestions = app.switches["settings.suggestions"]
        XCTAssertTrue(suggestions.waitForExistence(timeout: 5))
        XCTAssertFalse(suggestions.isEnabled, "the Focus decides, so the toggle is locked")
        XCTAssertTrue(suggestions.label.contains("Set by Focus"), suggestions.label)
        XCTAssertEqual(suggestions.value as? String, "0")

        let alarm = app.switches["settings.alarm"]
        if alarm.exists { // hidden where AlarmKit isn't available
            XCTAssertFalse(alarm.isEnabled)
            XCTAssertTrue(alarm.label.contains("Set by Focus"), alarm.label)
        }

        let newTimers = app.descendants(matching: .any)["settings.focusNewTimers"]
        XCTAssertTrue(newTimers.exists)
        XCTAssertTrue(newTimers.label.contains("New timers"), newTimers.label)
        shot("settings", app: app)
    }

    func testWithoutAFocusTheTogglesAreTheirOwn() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-tab", "settings"]
        app.launch()
        let suggestions = app.switches["settings.suggestions"]
        XCTAssertTrue(suggestions.waitForExistence(timeout: 5))
        XCTAssertTrue(suggestions.isEnabled)
        XCTAssertFalse(suggestions.label.contains("Focus"))
        XCTAssertFalse(app.descendants(matching: .any)["settings.focusNewTimers"].exists)
    }

    func testNewTimerStartsWithTheFocusDefaults() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-newTimer", "Plan the week"] + filter
        app.launch()
        let privateToggle = app.switches["newTimer.private"]
        XCTAssertTrue(privateToggle.waitForExistence(timeout: 5))
        XCTAssertEqual(privateToggle.value as? String, "1", "private by default under this Focus")
        XCTAssertTrue(app.buttons["category.Work"].isSelected, "Work preselected")
        shot("new-timer", app: app)
    }

    func testTheExplainerIsInLearn() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-showExplainer", "focusFilter"]
        app.launch()
        let title = app.staticTexts["explainer.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Different rules per Focus")
        shot("explainer", app: app)
        app.buttons["explainer.primary"].tap()

        let learn = XCUIApplication()
        learn.launchArguments = ["-skipIntro", "-hideFocus", "-openLearn"]
        learn.launch()
        let row = learn.buttons["learn.focusFilter"]
        for _ in 0..<6 where !row.exists { learn.swipeUp() }
        XCTAssertTrue(row.exists, "listed in Settings → Learn")
    }
}
