import XCTest

/// Settings → Places with a scripted location (`-simulateLocation`; Core Location isn't
/// touched, so no system prompt): add where you are, see "You're at …", and the states
/// when location can't be used.
@MainActor
final class PlacesUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-skipIntro", "-hideFocus", "-openPlaces"] + args
        app.launch()
        return app
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Before any session and before location was asked: Add this place asks, reads, and
    /// prompts for a name; afterwards the screen says where you are.
    func testAddThisPlaceBeforeAnySession() {
        let app = launch(["-simulateLocation", "notDetermined"])
        let add = app.buttons["places.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        attach(app, "places-empty")
        add.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "asks for a name")
        field.typeText("Library")
        attach(app, "places-naming")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["You're at Library"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Library"].exists, "listed under its name")
        XCTAssertTrue(app.staticTexts["0 sessions"].exists)
        attach(app, "places-added")

        // Rename from the "you're here" row.
        app.buttons["places.renameHere"].tap()
        let rename = app.alerts.textFields.firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 3))
        rename.clearAndType("City library")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["You're at City library"].waitForExistence(timeout: 3))
    }

    func testDeniedShowsOpenSettings() {
        let app = launch(["-simulateLocation", "denied"])
        XCTAssertTrue(app.buttons["places.add"].waitForExistence(timeout: 5))
        app.buttons["places.add"].tap()
        XCTAssertTrue(app.staticTexts["Location is off for Hora."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["places.openSettings"].exists)
        attach(app, "places-denied")
    }

    func testNoReadingOffersRetry() {
        // Already allowed: Places looks once by itself on opening.
        let app = launch(["-simulateLocation", "unavailable"])
        XCTAssertTrue(app.staticTexts["Couldn't find where you are."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["places.retry"].exists)
        attach(app, "places-unavailable")
    }
}

extension XCUIElement {
    func clearAndType(_ text: String) {
        tap()
        if let current = value as? String, !current.isEmpty {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        typeText(text)
    }
}
