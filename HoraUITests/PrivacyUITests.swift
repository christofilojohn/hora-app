import XCTest

/// Settings → Privacy Policy. With `TEST_RUNNER_HORA_SHOTS=<dir>` it saves b8-*.png there.
final class PrivacyUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func shot(_ name: String, _ app: XCUIApplication) {
        let screenshot = app.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["HORA_SHOTS"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("b8-\(name).png"))
        }
    }

    func testSettingsRowOpensThePolicy() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-tab", "settings"]
        app.launch()
        let row = app.buttons["settings.privacyPolicy"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        shot("settings-row", app)
        row.tap()
        XCTAssertTrue(app.staticTexts["Hora Privacy Policy"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["What we collect"].exists)
        shot("policy-light", app)  // b8-policy-dark.png: same screen with the simulator in dark mode
    }
}
