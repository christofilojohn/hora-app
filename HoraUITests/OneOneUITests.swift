import XCTest

/// 1.1: the alarm per timer (New/Edit Timer, the bell in Focus, the intro page) and the one
/// compact question when a timer is started while another runs.
///
/// With `TEST_RUNNER_HORA_SHOTS=<dir>` the pictures are written there as b10-*.png.
@MainActor
final class OneOneUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func shot(_ name: String, _ app: XCUIApplication) {
        let screenshot = app.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["HORA_SHOTS"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("b10-\(name).png"))
        }
    }

    private func allowIfAsked(timeout: TimeInterval = 3) {
        let allow = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow'")).firstMatch
        if allow.waitForExistence(timeout: timeout) { allow.tap() }
    }

    /// Taps once it can be tapped (the launch splash covers the screen for a moment).
    private func tapWhenHittable(_ e: XCUIElement, timeout: TimeInterval = 6) {
        expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: e)
        waitForExpectations(timeout: timeout)
        e.tap()
    }

    private func button(_ app: XCUIApplication, startingWith prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// A card tapped while a session runs: one question titled with the running timer, then
    /// "Finish and start" opens the new timer's Focus directly (no summary), and "Discard
    /// and start" (offered while the running one is short) logs nothing.
    func testReplaceFromACardFinishAndDiscard() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-demoSession", "-hideFocus"]
        app.launch()

        let reading = button(app, startingWith: "Reading, 25 minutes")
        tapWhenHittable(reading)
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Write thesis chapter · '")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3), "titled with the running timer and its time")
        let finish = app.buttons["Finish and start"]
        XCTAssertTrue(finish.exists)
        XCTAssertFalse(app.buttons["Discard and start"].exists, "24 minutes in: no discard")
        sleep(1)
        shot(isPad ? "ipad-replace-dialog" : "replace-dialog", app)
        finish.tap()

        XCTAssertTrue(app.buttons["control.Pause"].waitForExistence(timeout: 4), "the new timer's Focus opens directly")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Label: Reading'")).firstMatch.exists)
        XCTAssertFalse(app.buttons["Save to Calendar"].exists, "no summary on the way")

        // Reading is now a few seconds old: wait past a mis-tap, then replace it again.
        sleep(6)
        app.buttons["Minimise timer"].tap()
        let inbox = button(app, startingWith: "Inbox zero, 15 minutes")
        tapWhenHittable(inbox)
        let discard = app.buttons["Discard and start"]
        XCTAssertTrue(discard.waitForExistence(timeout: 3), "short: discard is offered")
        discard.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Label: Inbox zero'")).firstMatch.waitForExistence(timeout: 4))

        app.buttons["Minimise timer"].tap()
        XCTAssertTrue(app.staticTexts["Write thesis chapter"].waitForExistence(timeout: 4), "the finished one is in Recents")
        XCTAssertFalse(app.buttons["Start Reading again"].exists, "the discarded one isn't")

        // Cancel leaves everything as it was.
        sleep(6)
        let deep = button(app, startingWith: "Deep work, 50 minutes")
        tapWhenHittable(deep)
        let again = app.buttons["Finish and start"]
        XCTAssertTrue(again.waitForExistence(timeout: 3))
        // Cancel: the button (action sheet) or a tap outside (popover).
        if app.buttons["Cancel"].exists {
            app.buttons["Cancel"].tap()
        } else if app.otherElements["PopoverDismissRegion"].exists {
            app.otherElements["PopoverDismissRegion"].tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.11)).tap()
        }
        XCTAssertFalse(again.waitForExistence(timeout: 1))
        XCTAssertFalse(app.buttons["control.Pause"].exists, "still on Timers")
        XCTAssertTrue(app.staticTexts["Inbox zero"].exists, "the running timer is untouched")
    }

    /// New Timer: the Alarm control, and Start while a session runs asks first.
    func testNewTimerHasAlarmAndAsksBeforeReplacing() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-demoSession", "-hideFocus", "-newTimer", "Reading notes"]
        app.launch()
        let alarm = app.segmentedControls["newTimer.alarm"]
        XCTAssertTrue(app.buttons["newTimer.start"].waitForExistence(timeout: 6))
        for _ in 0..<4 where !alarm.isHittable { app.swipeUp() }
        XCTAssertTrue(alarm.exists, "Alarm: Default / On / Off")
        XCTAssertTrue(alarm.buttons["Default"].isSelected, "Default unless chosen")
        alarm.buttons["Off"].tap()
        XCTAssertTrue(alarm.buttons["Off"].isSelected)
        sleep(1)
        shot("new-timer-alarm", app)

        app.buttons["newTimer.start"].tap()
        let finish = app.buttons["Finish and start"]
        XCTAssertTrue(finish.waitForExistence(timeout: 3), "asks before replacing")
        sleep(1)
        shot("new-timer-replace", app)
        finish.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Label: Reading notes'")).firstMatch.waitForExistence(timeout: 4))
    }

    /// Edit Timer: the card keeps its alarm choice.
    func testEditTimerKeepsTheAlarmChoice() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-editTimer", "Deep work"]
        app.launch()
        let alarm = app.segmentedControls["newTimer.alarm"]
        XCTAssertTrue(app.navigationBars["Edit Timer"].waitForExistence(timeout: 6))
        for _ in 0..<4 where !alarm.isHittable { app.swipeUp() }
        alarm.buttons["Off"].tap()
        sleep(1)
        shot("edit-timer-alarm", app)
        app.buttons["Save"].tap()

        let card = button(app, startingWith: "Deep work, 50 minutes")
        expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: card)
        waitForExpectations(timeout: 6)
        card.press(forDuration: 1)
        app.buttons["Edit"].tap()
        for _ in 0..<4 where !alarm.isHittable { app.swipeUp() }
        XCTAssertTrue(alarm.buttons["Off"].isSelected, "saved on the card")
    }

    /// Focus: the bell shows and flips this session's alarm.
    func testFocusBellFlipsTheSessionsAlarm() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-alarmOn", "-demoSession", "-sessionAlarm", "on"]
        app.launch()
        allowIfAsked(timeout: 4)
        let bell = app.buttons["focus.alarm"]
        guard bell.waitForExistence(timeout: 6) else { throw XCTSkip("No AlarmKit on this device") }
        let on = NSPredicate(format: "label == 'Alarm at zero, on'")
        expectation(for: on, evaluatedWith: bell)
        waitForExpectations(timeout: 5)
        sleep(1)
        shot("focus-bell-on", app)
        bell.tap()
        let off = NSPredicate(format: "label == 'Alarm at zero, off'")
        expectation(for: off, evaluatedWith: bell)
        waitForExpectations(timeout: 3)
        sleep(1)
        shot("focus-bell-off", app)
    }

    /// The introduction's alarm page.
    func testIntroAlarmPage() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-showIntro", "-introPage", "4"]
        app.launch()
        guard app.staticTexts["Ring like an alarm?"].waitForExistence(timeout: 6) else { throw XCTSkip("No AlarmKit on this device") }
        XCTAssertTrue(app.buttons["intro.alarm.on"].exists)
        XCTAssertTrue(app.buttons["intro.alarm.off"].exists)
        sleep(1)
        shot("intro-alarm", app)
        app.buttons["intro.alarm.off"].tap()
        XCTAssertTrue(app.staticTexts["Optional extras"].waitForExistence(timeout: 3), "a choice moves on")
    }
}
