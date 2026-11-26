import XCTest

/// iPad: Focus shows the parking lot inline. Tapping its field must keep keyboard focus and
/// stay above the software keyboard. In landscape it used to lose focus the moment the
/// keyboard came up (keyboard avoidance re-laid Focus out), so the keyboard flashed and
/// closed. Skipped on iPhone, where the parking lot is a sheet.
@MainActor
final class ParkingLotPadUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    func testInlineParkingLotKeepsFocusInLandscape() throws {
        try check(.landscapeLeft)
    }

    func testInlineParkingLotKeepsFocusInPortrait() throws {
        try check(.portrait)
    }

    private func check(_ orientation: UIDeviceOrientation) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "inline parking lot is an iPad layout")
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-demoSession"]
        app.launch()

        let field = app.textFields["parkingPanelField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "a full-screen iPad shows the parking lot inline")
        XCTAssertFalse(app.buttons["Parking lot, 1 notes"].exists, "no second, sheet-based way in while it's inline")
        field.tap()
        // Give the keyboard time to come up and the layout to settle.
        sleep(1)
        XCTAssertTrue(field.exists, "the field survives the keyboard")
        XCTAssertTrue((field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false, "the field keeps keyboard focus")
        if app.keyboards.count > 0 {
            // Software keyboard up: the field must sit above it.
            XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY + 1, "the field isn't hidden by the keyboard")
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "ipad-parking-focused-\(orientation.rawValue)"
        shot.lifetime = .keepAlways
        add(shot)
        field.typeText("Book the dentist\n")
        XCTAssertTrue(app.staticTexts["Book the dentist"].waitForExistence(timeout: 3))
    }
}
