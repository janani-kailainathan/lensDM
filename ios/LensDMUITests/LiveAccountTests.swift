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
    private func launch(api: String? = nil, signedOut: Bool = false, library: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ldAPI", api ?? self.api] + (signedOut ? ["-ldSignedOut", "YES"] : [])
            + (library ? ["-ldLibrary", "YES"] : [])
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

    /// The first two steps: language and "About you".
    @MainActor
    private func signUp(_ app: XCUIApplication, username: String) {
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
        replace(app.textFields["Username"], with: username + "\n")
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        snap(app, "about-you")
        next.tap()
    }

    /// The camera itself.
    @MainActor
    func testCameraForIDCheck() {
        let name = "uitest\(Int(Date().timeIntervalSince1970))c"
        let app = launch(signedOut: true)
        signIn(app, name)
        signUp(app, username: name)
        for title in ["Add your photos", "Your horoscope"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
            app.buttons["Add later"].tap()
        }
        XCTAssertTrue(app.staticTexts["Get verified"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Add photo"].exists, "nobody can be verified without a profile photo")
        let alerts = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts
        let send = app.buttons["Send for review"]
        let open = { (label: String) in
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
            for _ in 0..<4 where !row.isHittable || row.frame.maxY > send.frame.minY { app.swipeUp() }
            row.tap()
            while alerts.firstMatch.waitForExistence(timeout: 3) { alerts.buttons["Allow"].firstMatch.tap() }
        }
        open("Front of NIC")
        XCTAssertTrue(app.buttons["PhotoCapture"].waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "camera")
        app.buttons["DismissImagePickerButton"].tap()

        // The simulator's camera takes no videos: the photo library opens.
        // Recording, with the code on the screen, needs a real iPhone.
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        open("Selfie video")
        XCTAssertTrue(app.scrollViews.images.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
    }

    /// Picks from the photo library.
    @MainActor
    private func choose(_ label: String, in app: XCUIApplication) {
        let item = app.scrollViews.images.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 15), app.debugDescription)
        sleep(1) // the sheet is still moving
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    @MainActor
    func testHoroscopeAndIDCheck() {
        let name = "uitest\(Int(Date().timeIntervalSince1970))h"
        let app = launch(signedOut: true, library: true)
        signIn(app, name)
        signUp(app, username: name)

        XCTAssertTrue(app.buttons["Add photo"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Continue"].isEnabled, "went on without a photo")
        app.buttons["Add photo"].tap()
        choose("Photo", in: app)
        XCTAssertTrue(app.buttons["Main photo"].waitForExistence(timeout: 20), "the photo was not added")
        app.buttons["Continue"].tap()

        XCTAssertTrue(app.staticTexts["Your horoscope"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Porondam"].exists, "porondam comes after launch")
        XCTAssertFalse(app.buttons["Continue"].isEnabled, "went on without birth details")
        app.swipeUp()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Time of birth'")).firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Place of birth'")).firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Negombo")
        let town = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Negombo'")).firstMatch
        XCTAssertTrue(town.waitForExistence(timeout: 15), app.debugDescription)
        snap(app, "place")
        town.tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 15), "the place was not found")
        snap(app, "birth")
        app.buttons["Continue"].tap()

        // The ID check
        XCTAssertTrue(app.staticTexts["Get verified"].waitForExistence(timeout: 10), app.debugDescription)
        let send = app.buttons["Send for review"]
        replace(app.textFields["NIC number"], with: "12345\n")
        for (row, kind) in [("Front of NIC", "Photo"), ("Back of NIC", "Photo"), ("Selfie video", "Video")] {
            let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", row)).firstMatch
            for _ in 0..<4 where !button.isHittable || button.frame.maxY > send.frame.minY { app.swipeUp() }
            XCTAssertFalse(send.isEnabled)
            button.tap()
            choose(kind, in: app)
            let added = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS 'Added'", row)).firstMatch
            XCTAssertTrue(added.waitForExistence(timeout: 30), "\(row) was not added")
        }
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        send.tap()
        XCTAssertTrue(app.staticTexts["An NIC number has 12 digits, or 9 digits and V or X."].waitForExistence(timeout: 5))
        app.swipeDown()
        app.swipeDown()
        replace(app.textFields["NIC number"], with: "199836012345\n")
        snap(app, "idcheck")
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        send.tap()
        XCTAssertTrue(app.tabBars.buttons["Me"].waitForExistence(timeout: 30), "the request was not sent")

        // My chart
        app.tabBars.buttons["Horoscope"].tap()
        app.buttons["My chart"].tap()
        XCTAssertTrue(app.staticTexts["Vakya · Tamil"].waitForExistence(timeout: 5))
        snap(app, "chart1")
        app.swipeUp()
        snap(app, "chart2")
        app.swipeUp()
        app.swipeUp()
        snap(app, "chart3")

        app.tabBars.buttons["Me"].tap()
        let row = { (status: String) in
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Verification' AND label CONTAINS %@", status)).firstMatch
        }
        XCTAssertTrue(row("In review").waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "review")

        // Someone turns it down while the app is away. Needs a script that does
        // so in the database (TEST_RUNNER_LD_REVIEWER=1).
        guard ProcessInfo.processInfo.environment["LD_REVIEWER"] != nil else { return }
        var rejected = false
        for _ in 0..<15 where !rejected {
            XCUIDevice.shared.press(.home)
            sleep(2)
            app.activate()
            rejected = row("Try again").waitForExistence(timeout: 3)
        }
        XCTAssertTrue(rejected)
        row("Try again").tap()
        XCTAssertTrue(app.staticTexts["The code in the video was not the right one."].waitForExistence(timeout: 5))
        snap(app, "rejected")
    }

    @MainActor
    func testAccountFromSignUpToDeletion() {
        let name = "uitest\(Int(Date().timeIntervalSince1970))"
        var app = launch(signedOut: true)
        signIn(app, name)

        signUp(app, username: name)
        for title in ["Add your photos", "Your horoscope"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
            app.buttons["Add later"].tap()
        }
        XCTAssertTrue(app.staticTexts["Get verified"].waitForExistence(timeout: 5))
        app.buttons["Do this later"].tap()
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
