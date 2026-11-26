import XCTest

/// "Alarm when time's up": the toggle goes through its card, which asks for AlarmKit
/// permission (the system prompt is answered with Allow when it appears).
///
/// `testAlarmRingsAtZero` waits for a real AlarmKit alarm (about 40 s), so it only runs with
/// `TEST_RUNNER_HORA_ALARM_DEMO=1`. With `TEST_RUNNER_HORA_SHOTS=<dir>` both tests also
/// write their screenshots there (b5-*.png).
@MainActor
final class AlarmUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
    }

    private func shot(_ name: String, app: XCUIApplication? = nil) {
        let screenshot = app?.screenshot() ?? XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["HORA_SHOTS"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("b5-\(name).png"))
        }
    }

    /// Answers the system's alarm permission prompt, if it's showing.
    private func allowIfAsked() {
        let allow = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow'")).firstMatch
        if allow.waitForExistence(timeout: 4) {
            shot("permission")
            allow.tap()
        }
    }

    func testTurningItOnShowsTheCardAndAsks() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-tab", "settings"]
        app.launch()
        let toggle = app.switches["settings.alarm"]
        guard toggle.waitForExistence(timeout: 5) else {
            // AlarmKit isn't available here: the toggle is hidden.
            throw XCTSkip("No AlarmKit on this device")
        }
        XCTAssertEqual(toggle.value as? String, "0", "off by default")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let turnOn = app.buttons["Turn on the alarm"]
        XCTAssertTrue(turnOn.waitForExistence(timeout: 3), "the card comes first")
        shot("card", app: app)
        turnOn.tap()
        allowIfAsked()
        XCTAssertTrue(app.staticTexts["Alarm when time's up"].waitForExistence(timeout: 3))
        let on = NSPredicate(format: "value == '1'")
        expectation(for: on, evaluatedWith: toggle)
        waitForExpectations(timeout: 5)
        shot("settings-on", app: app)
    }

    func testAlarmRingsAtZero() throws {
        guard ProcessInfo.processInfo.environment["HORA_ALARM_DEMO"] == "1" else {
            throw XCTSkip("Set TEST_RUNNER_HORA_ALARM_DEMO=1 to wait for a real alarm")
        }
        let app = XCUIApplication()
        // 30 s left on a running countdown, alarm on.
        app.launchArguments = ["-resetData", "-skipIntro", "-alarmOn", "-demoNearZero"]
        app.launch()
        allowIfAsked()
        XCTAssertTrue(app.buttons["Finish"].waitForExistence(timeout: 5))
        shot("focus-before", app: app)
        XCUIDevice.shared.press(.home)
        // The alarm: a system alert with the session's title and Stop / Finish.
        let title = springboard.staticTexts["Write thesis chapter"]
        let rang = title.waitForExistence(timeout: 45)
        sleep(2) // let the alert settle before the picture
        shot("ringing")
        XCTAssertTrue(rang, "the alarm rang")
        let stop = springboard.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Stop'")).firstMatch
        if stop.exists {
            stop.tap()
            app.activate()
            XCTAssertTrue(app.buttons["Finish"].waitForExistence(timeout: 5), "Stop leaves the session running")
            sleep(1)
            shot("after-stop", app: app)
        }
    }
}
