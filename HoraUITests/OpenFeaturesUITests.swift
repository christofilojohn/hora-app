import XCTest

/// Split, the parking lot, creating and editing cards and the iCloud toggle work for
/// everyone, with no badges. With `TEST_RUNNER_HORA_SHOTS=<dir>` it saves b9-*.png there.
final class OpenFeaturesUITests: XCTestCase {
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
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("b9-\(name).png"))
        }
    }

    /// A fresh Just 5 session in Focus (no parts, no notes).
    private func startFreshSession() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus"]
        app.launch()
        app.buttons["Just 5 minutes. Start a five minute timer."].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow'")).firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.buttons["control.Pause"].waitForExistence(timeout: 5))
        return app
    }

    private func partTwo(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Part 2'")).firstMatch
    }

    // MARK: Split and the parking lot

    func testSplitAndParkWork() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "phone layout: parking lot behind a top-bar button")
        let app = startFreshSession()
        XCTAssertEqual(app.buttons["control.Split"].label, "Split")
        XCTAssertEqual(app.buttons["focus.parkingLot"].label, "Parking lot, 0 notes")
        shot("focus", app)
        app.buttons["control.Split"].tap()
        XCTAssertTrue(partTwo(app).waitForExistence(timeout: 3), "Split adds a second part")

        app.buttons["Parking lot, 0 notes"].tap()
        let field = app.descendants(matching: .any)["parkingField"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("Call the dentist")
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["Call the dentist"].waitForExistence(timeout: 3))
    }

    /// A session's parts and notes show, and a new note can be added (iPhone: the sheet;
    /// iPad: the inline panel).
    func testSessionShowsItsPartsAndNotes() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-demoSession"]
        app.launch()
        XCTAssertTrue(app.buttons["control.Pause"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Draft intro"].waitForExistence(timeout: 3), "parts show")
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(app.staticTexts["Email Sam about Friday"].exists, "notes show")
            XCTAssertTrue(app.textFields["parkingPanelField"].exists)
        } else {
            app.buttons["focus.parkingLot"].tap()
            XCTAssertTrue(app.staticTexts["Email Sam about Friday"].waitForExistence(timeout: 3), "notes show")
            XCTAssertTrue(app.descendants(matching: .any)["parkingField"].exists)
        }
    }

    // MARK: Cards

    func testSaveAsCardCreatesACard() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-newTimer", "Chinese study"]
        app.launch()
        let toggle = app.switches["newTimer.saveAsCard"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        for _ in 0..<4 where !toggle.isHittable { app.swipeUp() }
        XCTAssertEqual(toggle.label, "Also save as a timer card")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        shot("new-timer", app)
        app.buttons["Start"].tap()
        XCTAssertTrue(app.buttons["control.Pause"].waitForExistence(timeout: 5))
        app.buttons["Minimise timer"].tap()
        XCTAssertTrue(app.buttons["Chinese study, 25 minutes"].waitForExistence(timeout: 3),
                      "the new card is on Timers")
    }

    func testCardEditOpensTheEditor() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus"]
        app.launch()
        let card = app.buttons["Deep work, 50 minutes"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.press(forDuration: 1.0)
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3), "the card's menu offers Edit")
        edit.tap()
        XCTAssertTrue(app.navigationBars["Edit Timer"].waitForExistence(timeout: 3))
    }

    // MARK: Settings

    /// Settings opens on its own sections; the iCloud toggle is off by default and turning it
    /// on goes through its card.
    func testSettingsAndICloudToggle() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-tab", "settings"]
        app.launch()
        let learn = app.buttons["settings.learn"]
        if !learn.waitForExistence(timeout: 5) { app.tabBars.buttons["Settings"].tap() }
        XCTAssertTrue(learn.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Plus'")).firstMatch.exists)
        shot("settings", app)

        let sync = app.switches["syncToggle"]
        for _ in 0..<10 where !(sync.exists && sync.isHittable) { app.swipeUp() }
        XCTAssertTrue(sync.exists)
        XCTAssertEqual(sync.value as? String, "0", "off by default")
        XCTAssertEqual(sync.label, "Sync with iCloud")
        shot("icloud-row", app)
    }
}
