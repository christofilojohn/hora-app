import XCTest

/// End-to-end flow through the real UI: start, pause with a reason, split, park a thought,
/// finish, see the summary; and restore of a running session after the app is killed.
@MainActor
final class FocusFlowUITests: XCTestCase {

    /// Accepts a system permission alert if one shows up.
    private func allowSystemAlertIfNeeded(timeout: TimeInterval = 2) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow'")).firstMatch
        if allow.waitForExistence(timeout: timeout) { allow.tap() }
    }

    private func finishViaUI(_ app: XCUIApplication) {
        app.buttons["control.Finish"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Finish' AND identifier != 'control.Finish'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
    }

    /// Manual "Save to Calendar" goes through the system event editor (no permission needed).
    func testSaveToCalendarThroughEventEditor() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-hideFocus", "-skipIntro"]
        app.launch()
        app.buttons["Start 15 minute timer"].tap()
        allowSystemAlertIfNeeded()
        XCTAssertTrue(app.buttons["control.Pause"].waitForExistence(timeout: 5))
        sleep(2)
        finishViaUI(app)

        let save = app.buttons["Save to Calendar"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        // The editor runs out of process, so its controls aren't in the app's accessibility
        // tree. Tap its confirm (checkmark) button by position, top-right of the sheet.
        sleep(3)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width - 39, dy: 110)).tap()
        allowSystemAlertIfNeeded(timeout: 2)
        XCTAssertTrue(app.staticTexts["Saved to Calendar"].waitForExistence(timeout: 5), "Session is marked saved")
    }

    /// Auto-save asks for write-only access once, then saves on finish.
    func testAutoSaveToCalendar() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-hideFocus", "-skipIntro", "-tab", "settings"]
        app.launch()
        let toggle = app.switches.matching(NSPredicate(format: "label CONTAINS 'Auto-save'")).firstMatch
        if !toggle.waitForExistence(timeout: 5) { app.tabBars.buttons["Settings"].tap() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if (toggle.value as? String) != "1" { toggle.switches.firstMatch.tap() }
        allowSystemAlertIfNeeded(timeout: 4)

        app.tabBars.buttons["Timers"].tap()
        app.buttons["Start 5 minute timer"].tap()
        allowSystemAlertIfNeeded()
        XCTAssertTrue(app.buttons["control.Pause"].waitForExistence(timeout: 5))
        sleep(2)
        finishViaUI(app)
        XCTAssertTrue(app.staticTexts["Saved to Calendar"].waitForExistence(timeout: 8), "Auto-saved session shows as saved")
    }

    func testFullSessionFlow() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-hideFocus", "-skipIntro"]
        app.launch()

        app.buttons["Just 5 minutes. Start a five minute timer."].tap()
        allowSystemAlertIfNeeded()

        let pause = app.buttons["control.Pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 5), "Focus view should open with a Pause control")
        pause.tap()

        let distracted = app.buttons["reason.distracted"]
        XCTAssertTrue(distracted.waitForExistence(timeout: 3), "Pause reasons should be offered")
        distracted.tap()
        XCTAssertFalse(distracted.waitForExistence(timeout: 1), "Reason bar goes away once picked")

        app.buttons["control.Resume"].tap()
        XCTAssertTrue(app.buttons["control.Pause"].waitForExistence(timeout: 3))

        app.buttons["control.Split"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Part 2'")).firstMatch.waitForExistence(timeout: 3), "Split should add a second subtask")

        app.buttons["Parking lot, 0 notes"].tap()
        let field = app.descendants(matching: .any)["parkingField"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("Call the dentist")
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["Call the dentist"].waitForExistence(timeout: 3))
        app.navigationBars["Parking lot"].buttons["Done"].tap()

        app.buttons["control.Finish"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Finish' AND identifier != 'control.Finish'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()

        XCTAssertTrue(app.staticTexts["Session complete"].waitForExistence(timeout: 5), "Summary should appear")
        XCTAssertTrue(app.staticTexts["Call the dentist"].exists, "Parking lot note is shown on the summary")
        XCTAssertTrue(app.buttons["Distracted"].exists || app.staticTexts["Distracted"].exists, "Pause reason is shown")
        XCTAssertTrue(app.buttons["Save to Calendar"].exists)

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "summary"
        shot.lifetime = .keepAlways
        add(shot)

        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Recent"].waitForExistence(timeout: 3), "Finished session appears in Recent")
    }

    func testRunningSessionSurvivesRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-hideFocus", "-skipIntro"]
        app.launch()
        app.buttons["Start 25 minute timer"].tap()
        allowSystemAlertIfNeeded()
        XCTAssertTrue(app.buttons["control.Pause"].waitForExistence(timeout: 5))
        sleep(3)
        app.terminate()

        let relaunched = XCUIApplication()
        relaunched.launchArguments = ["-skipIntro"]
        relaunched.launch()
        XCTAssertTrue(relaunched.buttons["control.Pause"].waitForExistence(timeout: 5), "Running session reopens on launch")
        XCTAssertTrue(relaunched.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Ends at'")).firstMatch.exists)

        // Clean up so other runs start fresh.
        relaunched.buttons["control.Finish"].tap()
        relaunched.buttons.matching(NSPredicate(format: "label == 'Finish' AND identifier != 'control.Finish'")).firstMatch.tap()
        XCTAssertTrue(relaunched.staticTexts["Session complete"].waitForExistence(timeout: 5))
    }
}

/// Auto-save into a chosen, non-default calendar. Needs a simulator where Hora already has
/// full calendar access and a writable calendar titled "Work log" exists (both set up by
/// hand, see README); skipped otherwise, since a UI test can't create calendars itself.
@MainActor
final class CalendarChoiceUITests: XCTestCase {
    func testAutoSaveGoesToTheChosenCalendar() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-autoSave", "-calendarDefault", "Work log", "-tab", "settings"]
        app.launch()
        let row = app.buttons["calendarRow.Calendar"]
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        guard row.label.contains("Work log") else {
            throw XCTSkip("No full calendar access or no \"Work log\" calendar on this simulator")
        }
        app.tabBars.buttons["Timers"].tap()
        app.buttons["Start 5 minute timer"].tap()
        XCTAssertTrue(app.buttons["control.Pause"].waitForExistence(timeout: 5))
        sleep(2)
        app.buttons["control.Finish"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Finish' AND identifier != 'control.Finish'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Saved to Work log"].waitForExistence(timeout: 8), "Summary names the chosen calendar")
    }
}
