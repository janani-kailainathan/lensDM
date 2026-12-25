import XCTest

/// Drives the app against a real `dev` server (`make run` in backend/).
/// Skipped when none is running. Another address: TEST_RUNNER_LD_API=http://….
final class LiveAccountTests: XCTestCase {
    private let api = ProcessInfo.processInfo.environment["LD_API"] ?? "http://localhost:8080"

    override func setUp() async throws {
        continueAfterFailure = false
        let url = URL(string: api + "/healthz")!
        guard let (_, response) = try? await URLSession.shared.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200
        else { throw XCTSkip("no server at \(api)") }
    }

    @MainActor
    private func launch(api: String? = nil, signedOut: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ldAPI", api ?? self.api] + (signedOut ? ["-ldSignedOut", "YES"] : [])
        app.launch()
        return app
    }

    @MainActor
    private func signIn(_ app: XCUIApplication, _ name: String) {
        XCTAssertTrue(app.buttons["Test sign-in"].waitForExistence(timeout: 10))
        app.buttons["Test sign-in"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(name)
        app.alerts.buttons["Sign in"].tap()
    }

    @MainActor
    private func replace(_ field: XCUIElement, with text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 0..<4 { // the page may still be moving for the keyboard
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
            let e = XCTNSPredicateExpectation(predicate: focused, object: field)
            if XCTWaiter().wait(for: [e], timeout: 2) == .completed { break }
        }
        var old = field.value as? String ?? ""
        if old == field.placeholderValue { old = "" }
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + text)
    }

    @MainActor
    private func setBirthYear(_ app: XCUIApplication, _ year: String) {
        app.datePickers.firstMatch.buttons.firstMatch.tap()
        let month = app.buttons["Show year picker"].firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: 5), app.debugDescription)
        month.tap()
        let wheel = app.pickerWheels.element(boundBy: 1)
        XCTAssertTrue(wheel.waitForExistence(timeout: 5))
        wheel.adjust(toPickerWheelValue: year)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap() // closes it
    }

    @MainActor
    func testAccountFromSignUpToDeletion() {
        let name = "uitest\(Int(Date().timeIntervalSince1970))"
        var app = launch(signedOut: true)
        signIn(app, name)

        // Sign-up
        XCTAssertTrue(app.staticTexts["Choose your language"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        let next = app.buttons["Continue"]
        XCTAssertTrue(app.textFields["First name"].waitForExistence(timeout: 5))
        setBirthYear(app, "1998")
        replace(app.textFields["First name"], with: "Amaya")
        app.typeText("\n") // Next: goes to the last name
        app.typeText("Perera\n\n") // and past an empty username
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled, "went on without a username")
        replace(app.textFields["Username"], with: name + "\n")
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        snap(app, "about-you")
        next.tap()
        XCTAssertTrue(app.tabBars.buttons["Me"].waitForExistence(timeout: 10), "sign-up did not finish")

        // The session survives a restart.
        app.terminate()
        app = launch()
        XCTAssertTrue(app.tabBars.buttons["Me"].waitForExistence(timeout: 10), "signed out after a restart")
        app.tabBars.buttons["Me"].tap()
        XCTAssertTrue(app.staticTexts["Amaya Perera"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["@" + name].exists)

        // A photo, and changes to the profile
        app.buttons["Edit profile"].tap()
        XCTAssertTrue(app.buttons["Add photo"].waitForExistence(timeout: 5))
        app.buttons["Add photo"].tap()
        let photo = app.scrollViews.images.matching(NSPredicate(format: "label CONTAINS 'Photo'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15), app.debugDescription)
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Main photo"].waitForExistence(timeout: 20), "the photo was not added")
        app.swipeUp()
        replace(app.textFields["Height"], with: "168 cm")
        replace(app.textFields["Profession"], with: "Teacher")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Teacher'")).firstMatch.waitForExistence(timeout: 10))
        snap(app, "me")

        // Leaving without Done keeps the saved profile.
        app.buttons["Edit profile"].tap()
        replace(app.textFields["First name"], with: "Nobody")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Amaya Perera"].waitForExistence(timeout: 5))

        // Settings are on the server too.
        app.buttons["Settings"].tap()
        snap(app, "settings")
        let pause = app.switches["Pause my profile"]
        for _ in 0..<6 where !pause.isHittable { app.swipeUp() }
        pause.switches.firstMatch.tap()
        sleep(2)
        app.terminate()
        app = launch()
        app.tabBars.buttons["Me"].tap()
        app.buttons["Settings"].tap()
        for _ in 0..<6 where !pause.isHittable { app.swipeUp() }
        XCTAssertEqual(pause.value as? String, "1", "the setting was lost")

        // Deleting
        let delete = app.buttons["Delete account"]
        for _ in 0..<6 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        app.alerts.buttons["Delete account"].tap()
        XCTAssertTrue(app.buttons["Test sign-in"].waitForExistence(timeout: 10))
        signIn(app, name)
        XCTAssertTrue(app.staticTexts["Choose your language"].waitForExistence(timeout: 10), "the old account still exists")
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Test sign-in"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testServerOutOfReach() {
        let app = launch(api: "http://localhost:9", signedOut: true)
        signIn(app, "nobody")
        XCTAssertTrue(app.staticTexts["Can't reach LensDM. Check your connection."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Test sign-in"].exists)
    }
}
