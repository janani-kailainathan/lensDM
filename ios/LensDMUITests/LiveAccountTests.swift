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
    func launch(api: String? = nil, signedOut: Bool = false, library: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-chosenLanguage", "en", "-ldAPI", api ?? self.api] + (signedOut ? ["-ldSignedOut", "YES", "-accountLanguage", "none"] : [])
            + (library ? ["-ldLibrary", "YES"] : [])
        app.launch()
        return app
    }

    @MainActor
    func signIn(_ app: XCUIApplication, _ name: String) {
        XCTAssertTrue(app.buttons["Test sign-in"].waitForExistence(timeout: 10))
        app.buttons["Test sign-in"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(name)
        app.alerts.buttons["Sign in"].tap()
    }

    @MainActor
    func replace(_ field: XCUIElement, with text: String) {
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

    /// Opens a row's menu and picks from it.
    @MainActor
    func choose(_ option: String, for title: String, in app: XCUIApplication) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        for _ in 0..<3 where !row.isHittable { app.swipeDown() }
        XCTAssertTrue(row.exists, app.debugDescription)
        row.tap()
        XCTAssertTrue(app.buttons[option].waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "choose")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == %@ AND selected == YES", option)).firstMatch.exists, "chosen already")
        app.buttons[option].tap()
    }

    /// Opens a row's list, searches it and picks from it.
    @MainActor
    func pick(_ option: String, for title: String, typing text: String, in app: XCUIApplication) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        let search = app.searchFields.firstMatch
        if !search.exists { // not open yet
            for _ in 0..<4 where !row.isInClear { app.swipeUp(velocity: .slow) }
            row.tap()
        }
        XCTAssertTrue(search.waitForExistence(timeout: 5), app.debugDescription)
        search.tap()
        search.typeText(text)
        XCTAssertTrue(app.buttons[option].waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "pick-" + text)
        app.buttons[option].tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func setBirthYear(_ app: XCUIApplication, _ year: String) {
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
    private func signUp(_ app: XCUIApplication, username: String, bride: Bool = false) {
        XCTAssertTrue(app.staticTexts["Your language"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        let next = app.buttons["Continue"]
        XCTAssertTrue(app.textFields["First name"].waitForExistence(timeout: 5))
        setBirthYear(app, "1998")
        replace(app.textFields["First name"], with: "Amaya")
        app.typeText("\n") // Next: goes to the last name
        app.typeText("Perera\n") // then to the username
        let atUsername = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: app.textFields["Username"])
        XCTAssertEqual(XCTWaiter().wait(for: [atUsername], timeout: 5), .completed)
        let suggested = app.textFields["Username"]
        let ending = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value MATCHES 'amaya[0-9]*'"), object: suggested)
        XCTAssertEqual(XCTWaiter().wait(for: [ending], timeout: 5), .completed, "no username was suggested")
        sleep(1)
        app.typeText("Nila K") // instead of the suggestion
        XCTAssertEqual(suggested.value as? String, "nila.k")
        XCTAssertTrue(app.staticTexts[".lens"].exists)
        snap(app, "username")
        app.staticTexts["About you"].tap() // outside the field
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "a tap outside left the keyboard open")
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        app.textFields["Last name"].tap() // from one field to another it stays
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.textFields["First name"].tap()
        sleep(1)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard closed between two fields")
        app.staticTexts[".lens"].tap() // the cursor goes to the end of the name
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + username)
        XCTAssertEqual(suggested.value as? String, username)
        app.typeText("\n")
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled, "went on without choosing bride or groom")
        choose(bride ? "Bride" : "Groom", for: "I am a", in: app)
        XCTAssertTrue(next.isEnabled)
        snap(app, "about-you")
        next.tap()
    }

    /// The camera itself.
    @MainActor
    func testCameraForIDCheck() {
        let name = "uitest\(Int(Date().timeIntervalSince1970))c"
        var app = launch(signedOut: true)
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

        // After a no to the camera, the app leads to Settings.
        app.terminate()
        app.resetAuthorizationStatus(for: .camera)
        app = launch()
        XCTAssertTrue(app.tabBars.buttons["Me"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Me"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Verification'")).firstMatch.tap()
        choose("Passport", for: "ID type", in: app)
        XCTAssertTrue(app.staticTexts["Country"].waitForExistence(timeout: 5), app.debugDescription)
        // Says why it can't be sent: this account has no profile photo.
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Still needed'")).firstMatch.exists)
        snap(app, "passport")
        for _ in 0..<3 where app.textFields["Passport number"].frame.maxY > send.frame.minY - 20 { app.swipeUp(velocity: .slow) }
        replace(app.textFields["Passport number"], with: "N1234567\n")
        let needed = app.staticTexts["Still needed: Profile photo, Passport photo page, Selfie video"]
        XCTAssertTrue(needed.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(send.isEnabled)
        snap(app, "needed")
        let page = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Passport photo page'")).firstMatch
        for _ in 0..<4 where !page.isHittable || page.frame.maxY > send.frame.minY { app.swipeUp() }
        page.tap()
        XCTAssertTrue(alerts.firstMatch.waitForExistence(timeout: 5))
        alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch.tap()
        let off = app.alerts["The camera is off for LensDM"]
        XCTAssertTrue(off.waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "camera-off")
        off.buttons["Open Settings"].tap()
        XCTAssertTrue(XCUIApplication(bundleIdentifier: "com.apple.Preferences").wait(for: .runningForeground, timeout: 10))
        app.terminate() // as iOS does when the camera is switched on
        app = launch()
        XCTAssertTrue(app.staticTexts["Get verified"].waitForExistence(timeout: 15), "the ID check did not open again")
        app.terminate()
        app = launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Get verified"].waitForExistence(timeout: 3), "it opens every time")
        app.terminate()
        app.resetAuthorizationStatus(for: .camera) // for the other tests
    }

    // MARK: Feed

    /// Talks to the server as someone else.
    struct Other {
        let api: String
        let name: String // for signing in
        var token = ""
        var handle: String { name + ".lens" }

        @discardableResult
        func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
            var r = URLRequest(url: URL(string: api + "/v1/" + path)!)
            r.httpMethod = method
            if !token.isEmpty { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            if let body {
                r.httpBody = try JSONSerialization.data(withJSONObject: body)
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (data, response) = try await URLSession.shared.data(for: r)
            let status = (response as! HTTPURLResponse).statusCode
            guard (200..<300).contains(status) else { throw NSError(domain: "\(path): " + String(decoding: data, as: UTF8.self), code: status) }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        }

        static func signUp(_ api: String, _ name: String, firstName: String = "Kavin", gender: String = "male") async throws -> Other {
            var o = Other(api: api, name: name)
            o.token = try await o.call("POST", "auth/dev", ["name": name])["token"] as! String
            try await o.call("PUT", "me/profile", ["handle": o.handle, "first_name": firstName, "last_name": "Secret", "gender": gender,
                                                  "date_of_birth": "1996-02-03", "city": "Kandy", "job": "Doctor", "community": "Tamil Hindu"])
            return o
        }

        func addBirth() async throws {
            try await call("PUT", "me/horoscope", ["name_at_birth": "Test Person", "birth_time": "06:30", "birth_place": "Colombo",
                                                   "timezone": "Asia/Colombo", "latitude": 6.93, "longitude": 79.85, "visible_to": "matches"])
        }

        func id() async throws -> String { try await call("GET", "me/profile")["id"] as! String }

        func post(_ caption: String, photos: Int) async throws {
            var list: [[String: Any]] = []
            for i in 0..<photos {
                let size = CGSize(width: 600, height: 800)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { c in
                    UIColor(hue: CGFloat(abs(caption.hashValue) % 100) / 100, saturation: 0.6, brightness: 0.6, alpha: 1).setFill()
                    c.fill(CGRect(origin: .zero, size: size))
                    ("\(caption) / \(i + 1)" as NSString).draw(at: CGPoint(x: 60, y: 360), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 60), .foregroundColor: UIColor.white])
                }
                let link = try await call("POST", "uploads", ["purpose": "post_photo", "content_type": "image/jpeg", "size_bytes": jpeg.count])
                var r = URLRequest(url: URL(string: link["url"] as! String)!)
                r.httpMethod = "PUT"
                for (k, v) in link["headers"] as! [String: String] where k.lowercased() != "content-length" { r.setValue(v, forHTTPHeaderField: k) }
                let (_, response) = try await URLSession.shared.upload(for: r, from: jpeg)
                XCTAssertEqual((response as! HTTPURLResponse).statusCode, 200)
                list.append(["upload_id": link["id"]!, "width": 600, "height": 800])
            }
            try await call("POST", "posts", ["caption": caption, "photos": list])
        }
    }

    /// A new account, past the steps after sign-up.
    @MainActor
    private func newAccount(_ name: String, bride: Bool = false) -> XCUIApplication {
        let app = launch(signedOut: true)
        signIn(app, name)
        signUp(app, username: name, bride: bride)
        for title in ["Add your photos", "Your horoscope"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
            app.buttons["Add later"].tap()
        }
        app.buttons["Do this later"].tap()
        return app
    }

    /// Four people with three posts each: more than one page of the feed.
    @MainActor
    func testFeedPostsAndSafety() async throws {
        let base = "uitest\(Int(Date().timeIntervalSince1970))n1"
        for p in 0..<4 {
            let other = try await Other.signUp(api, base + "p\(p)")
            for n in 0..<3 { try await other.post("Post \(p)\(n)", photos: p == 3 && n == 2 ? 2 : 1) }
        }
        let name = base + "f"
        var app = newAccount(name)

        let handle = { (p: Int) in app.buttons["@\(base)p\(p).lens"].firstMatch }
        let top = { (label: String) in // the visible one; the feed keeps its neighbours too
            app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex.first { $0.isHittable }
        }
        XCTAssertTrue(handle(3).waitForExistence(timeout: 15), app.debugDescription)
        for hidden in ["Comments", "Share", "Match", "Blind date"] {
            XCTAssertFalse(app.buttons[hidden].exists, "\(hidden) is not on the server")
        }
        sleep(2)
        snap(app, "feed")
        handle(3).tap()
        XCTAssertTrue(app.staticTexts["Post 32"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["1/2"].exists || app.staticTexts["2/2"].exists)

        // Like and follow; both survive a restart.
        top("Like")!.tap()
        XCTAssertTrue(app.buttons["Reacted Love"].waitForExistence(timeout: 5))
        top("Follow")!.tap()
        sleep(2)
        app.terminate()
        app = launch()
        XCTAssertTrue(app.buttons["Reacted Love"].waitForExistence(timeout: 15), "the like was lost")
        XCTAssertEqual(app.buttons["Reacted Love"].firstMatch.value as? String, "1")
        XCTAssertTrue(app.buttons["Unfollow"].exists, "the follow was lost")

        // The profile
        app.buttons["Kavin's profile"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Tamil Hindu"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Not verified"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Secret'")).firstMatch.exists, "the last name is only for matches")
        XCTAssertTrue(app.buttons["Post 3"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Post 4"].exists)
        sleep(1)
        snap(app, "person")
        app.buttons["Post 1"].tap()
        XCTAssertTrue(app.staticTexts["Post 32"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Unlike"].exists)
        sleep(1)
        snap(app, "post")
        app.buttons["More"].tap()
        app.buttons["Report"].tap()
        app.buttons["Scam or asking for money"].tap()
        XCTAssertTrue(app.staticTexts["Thanks. We'll look at this report."].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["More options"].waitForExistence(timeout: 5))
        app.buttons["More options"].tap()
        app.buttons["Block"].tap()
        app.alerts.buttons["Block"].tap()

        // Their posts are gone. The others are all there, over two pages.
        XCTAssertTrue(handle(2).waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(handle(3).exists)
        for _ in 0..<8 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6))
                .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.15)))
            usleep(700_000)
        }
        app.buttons.matching(NSPredicate(format: "label == %@", "@\(base)p0.lens")).allElementsBoundByIndex.first { $0.isHittable }?.tap()
        XCTAssertTrue(app.staticTexts["Post 00"].waitForExistence(timeout: 5), "the second page is missing")

        // Unblocking
        app.tabBars.buttons["Me"].tap()
        app.buttons["Settings"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Blocked accounts'")).firstMatch
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        let unblock = app.buttons["Unblock @\(base)p3.lens"]
        XCTAssertTrue(unblock.waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "blocked")
        unblock.tap()
        XCTAssertTrue(app.staticTexts["You haven't blocked anyone."].waitForExistence(timeout: 5))
        app.tabBars.buttons["Home"].tap()
        sleep(3)
        // The feed was refreshed while out of sight, which must not break its photos.
        XCTAssertFalse(app.descendants(matching: .any)["This photo could not be loaded"].exists, app.debugDescription)
        // Tests running at the same time may have posted since.
        for _ in 0..<6 where !handle(3).exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6))
                .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.15)))
            usleep(700_000)
        }
        XCTAssertTrue(handle(3).exists, "their posts are not back")
    }

    @MainActor
    func testMoreSettings() async throws {
        let base = "uitest\(Int(Date().timeIntervalSince1970))n2"
        let (me, man, chat) = try await matched(base)
        try await man.call("POST", "conversations/\(chat)/messages", ["client_id": UUID().uuidString, "body": "Hello"])
        let other = try await Other.signUp(api, base + "z", firstName: "Lahiru")
        try await other.post("Easy money today", photos: 1)
        try await me.call("POST", "reports", ["profile_id": other.id(), "reason": "scam"])

        let app = launch(signedOut: true)
        signIn(app, me.name)
        let post = app.buttons["@\(other.handle)"].firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 15), app.debugDescription)

        // Who was active, in a chat
        var request = URLRequest(url: URL(string: api.replacingOccurrences(of: "http", with: "ws") + "/v1/live")!)
        request.setValue("Bearer " + man.token, forHTTPHeaderField: "Authorization")
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.resume()
        try await socket.send(.string("{}"))
        app.tabBars.buttons["Inbox"].tap()
        let thread = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Arun Secret'")).firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 10), app.debugDescription)
        thread.tap()
        let title = app.buttons["Arun Secret, profile"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        let active = expectation(for: NSPredicate(format: "value == 'Active now'"), evaluatedWith: title)
        await fulfillment(of: [active], timeout: 10)
        snap(app, "active")
        app.navigationBars.buttons.firstMatch.tap()

        func row(_ start: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
        }
        func open(_ title: String) {
            for _ in 0..<12 where !row(title).isInClear { app.swipeUp(velocity: .slow) }
            row(title).tap()
        }
        let back = { app.navigationBars.buttons.firstMatch.tap() }
        app.tabBars.buttons["Me"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(row("Match preferences").waitForExistence(timeout: 5))
        open("Who can send me interests")
        app.buttons["People who fit my preferences"].tap()
        snap(app, "contact")
        back()
        open("Activity status")
        app.switches["Show when I'm active"].switches.firstMatch.tap()
        snap(app, "activitystatus")
        back()
        open("Hidden words")
        let field = app.textFields["Word or phrase"]
        field.tap()
        field.typeText("Money")
        app.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Remove money"].waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "hiddenwords")
        back()
        for _ in 0..<12 where !app.switches["Quiet hours"].isInClear { app.swipeUp(velocity: .slow) }
        app.switches["Quiet hours"].switches.firstMatch.tap()
        snap(app, "settings2")
        try await Task.sleep(for: .seconds(3))
        let saved = try await me.call("GET", "me/settings")
        XCTAssertEqual(saved["contact_from"] as? String, "fits")
        XCTAssertEqual(saved["show_activity"] as? Bool, false)
        XCTAssertEqual(saved["hidden_words"] as? [String], ["money"])
        XCTAssertEqual(saved["quiet_hours"] as? Bool, true)
        open("Report history")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'looking at it' AND label CONTAINS %@", other.name)).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "reports")
        back()

        // The post is gone from the feed.
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(post.waitForNonExistence(timeout: 10), app.debugDescription)

        // A draft survives a restart, and is gone once posted.
        app.buttons["Create a post"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Add photos"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Drafts"].exists)
        app.buttons["Add photos"].tap()
        pickPhoto(app)
        XCTAssertTrue(app.buttons["Photo 1"].waitForExistence(timeout: 15), app.debugDescription)
        let caption = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Write something'")).firstMatch
        caption.tap()
        caption.typeText("For later")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Save draft"].tap()
        XCTAssertTrue(app.buttons["Photo 1"].waitForNonExistence(timeout: 5))
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-chosenLanguage", "en", "-ldAPI", api]
        app.launch()
        XCTAssertTrue(app.buttons["Create a post"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["Create a post"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Drafts"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Drafts"].tap()
        XCTAssertTrue(row("For later").waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "drafts")
        row("For later").tap()
        XCTAssertTrue(app.buttons["Photo 1"].waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "draftopen")
        app.buttons["Post"].tap()
        XCTAssertTrue(app.buttons["@" + me.handle].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        app.tabBars.buttons["Me"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(row("Match preferences").waitForExistence(timeout: 5))
        open("Drafts")
        XCTAssertTrue(app.staticTexts["You have no drafts."].waitForExistence(timeout: 5), app.debugDescription)
        socket.cancel()
    }

    @MainActor
    func testPostMenu() async throws {
        let name = "uitest\(Int(Date().timeIntervalSince1970))v"
        let man = try await Other.signUp(api, name + "man", firstName: "Kasun")
        try await man.post("Worth keeping", photos: 1)
        let app = newAccount(name, bride: true)
        let author = app.buttons["@" + name + "man.lens"].firstMatch
        let more = { app.buttons.matching(NSPredicate(format: "label == 'More'")).allElementsBoundByIndex.first { $0.isHittable } }
        XCTAssertTrue(author.waitForExistence(timeout: 15), app.debugDescription)
        sleep(1)
        more()!.tap()
        XCTAssertTrue(app.buttons["Save post"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["Not interested"].exists)
        snap(app, "postmenu")
        app.buttons["Save post"].tap()
        sleep(1)
        snap(app, "saved")
        XCTAssertFalse(app.images["Paused"].exists, "opening the menu paused the post")

        app.tabBars.buttons["Me"].tap()
        XCTAssertTrue(app.buttons["Saved posts"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Saved posts"].tap()
        XCTAssertTrue(app.buttons["Post 1"].waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "savedposts")
        app.buttons["Post 1"].tap()
        XCTAssertTrue(app.staticTexts["Worth keeping"].waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Remove from saved"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Remove from saved"].tap()
        sleep(1)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Posts you save will appear here. Only you can see them."].waitForExistence(timeout: 10), app.debugDescription)

        // Their posts leave the feed, and come back from the profile's menu.
        let me = try await Other(api: api, name: name, token: man.call("POST", "auth/dev", ["name": name])["token"] as! String)
        let inFeed = { try await (me.call("GET", "feed")["posts"] as! [[String: Any]]).contains { $0["caption"] as? String == "Worth keeping" } }
        let before = try await inFeed()
        XCTAssertTrue(before)
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(author.waitForExistence(timeout: 5))
        more()!.tap()
        app.buttons["Not interested"].tap()
        XCTAssertTrue(author.waitForNonExistence(timeout: 10), app.debugDescription)
        snap(app, "muted")
        let after = try await inFeed()
        XCTAssertFalse(after)
        // Opening a link may start the app again, which must not sign out.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-chosenLanguage", "en", "-ldAPI", api, "-ldKeepAPI", "YES"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Me"].waitForExistence(timeout: 15))
        app.open(URL(string: "lensdm://u/\(try await man.id())")!)
        XCTAssertTrue(app.buttons["Send interest"].waitForExistence(timeout: 15), app.debugDescription)
        app.navigationBars.buttons["More options"].tap()
        XCTAssertTrue(app.buttons["Show their posts again"].waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "profilemenu")
        app.buttons["Show their posts again"].tap()
        sleep(2)
        let back = try await inFeed()
        XCTAssertTrue(back)
    }

    @MainActor
    func testLikedPosts() async throws {
        let name = "uitest\(Int(Date().timeIntervalSince1970))k", app = newAccount(name, bride: true)
        let man = try await Other.signUp(api, name + "man", firstName: "Janith")
        for n in 1...2 { try await man.post("Liked \(n)", photos: 1) }
        let list = try await man.call("GET", "profiles/\(man.id())/posts")["posts"] as! [[String: Any]]
        let ids = list.map { $0["id"] as! String } // newest first

        app.tabBars.buttons["Me"].tap()
        XCTAssertTrue(app.buttons["Likes"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Likes"].tap()
        XCTAssertTrue(app.staticTexts["Posts you like will appear here. Only you can see them."].waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "nolikes")

        // The older post is liked last, so it comes first.
        let me = try await Other(api: api, name: name, token: man.call("POST", "auth/dev", ["name": name])["token"] as! String)
        for id in ids { try await me.call("PUT", "posts/\(id)/reaction", ["reaction": "love"]) }
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-chosenLanguage", "en", "-ldAPI", api]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Me"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Me"].tap()
        XCTAssertTrue(app.buttons["Likes"].waitForExistence(timeout: 10))
        app.buttons["Likes"].tap()
        XCTAssertTrue(app.buttons["Post 2"].waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "likes")
        app.buttons["Post 1"].tap()
        XCTAssertTrue(app.staticTexts["Liked 1"].waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "likedpost")
        let author = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Janith'")).firstMatch
        author.tap()
        XCTAssertTrue(app.buttons["Send interest"].waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap()

        // Taking the like back removes it from the list.
        XCTAssertTrue(app.buttons["Unlike"].waitForExistence(timeout: 5))
        app.buttons["Unlike"].tap()
        XCTAssertTrue(app.buttons["Like"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Post 2"].waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Post 1"].exists)
        app.buttons["Photos"].tap()
        XCTAssertTrue(app.staticTexts["Your posts will appear here."].waitForExistence(timeout: 5), app.debugDescription)
    }

    @MainActor
    func testSharing() async throws {
        let name = "uitest\(Int(Date().timeIntervalSince1970))l", app = newAccount(name, bride: true)
        let man = try await Other.signUp(api, name + "man", firstName: "Isuru")
        try await man.post("Shared picture", photos: 1)
        let id = try await man.id()
        let post = (try await man.call("GET", "profiles/\(id)/posts")["posts"] as! [[String: Any]])[0]["id"] as! String

        // Links open the app, also when it isn't running.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-chosenLanguage", "en", "-ldAPI", api, "-ldKeepAPI", "YES"]
        app.launch() // a link may start it without these
        XCTAssertTrue(app.tabBars.buttons["Me"].waitForExistence(timeout: 15))
        app.open(URL(string: "lensdm://p/\(post)")!)
        XCTAssertTrue(app.staticTexts["Shared picture"].waitForExistence(timeout: 15), app.debugDescription)
        app.navigationBars.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "sharemenu")
        app.buttons["Share"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 15), app.debugDescription)
        snap(app, "sharesheet")
        app.terminate()
        app.open(URL(string: "lensdm://u/\(id)")!)
        XCTAssertTrue(app.buttons["Send interest"].waitForExistence(timeout: 20), app.debugDescription)
        snap(app, "sharedprofile")

        // Someone who can't be seen looks like a link that doesn't work.
        let myID = try await Other(api: api, name: name, token: man.call("POST", "auth/dev", ["name": name])["token"] as! String).id()
        try await man.call("PUT", "profiles/\(myID)/block")
        app.open(URL(string: "lensdm://p/\(post)")!)
        XCTAssertTrue(app.staticTexts["This link doesn't work any more, or you can't see what it shows."].waitForExistence(timeout: 10), app.debugDescription)
        app.tabBars.buttons["Me"].tap()
        XCTAssertTrue(app.buttons["Share profile"].waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "shareme")
    }

    @MainActor
    func testActivity() async throws {
        let name = "uitest\(Int(Date().timeIntervalSince1970))a", app = newAccount(name)
        var me = Other(api: api, name: name)
        me.token = try await me.call("POST", "auth/dev", ["name": name])["token"] as! String
        try await me.post("My picture", photos: 1)
        let myID = try await me.id()
        let post = (try await me.call("GET", "profiles/\(myID)/posts")["posts"] as! [[String: Any]])[0]["id"] as! String

        app.tabBars.buttons["Inbox"].tap()
        let row = { (text: String) in app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch }
        XCTAssertTrue(row("Activity").waitForExistence(timeout: 10), app.debugDescription)
        row("Activity").tap()
        XCTAssertTrue(app.staticTexts["When someone follows you or reacts to your posts, you'll see it here."].waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap()

        for man in ["Gihan", "Hasitha"] {
            let other = try await Other.signUp(api, name + man.lowercased(), firstName: man)
            try await other.call("PUT", "posts/\(post)/reaction", ["reaction": "wow"])
            if man == "Gihan" { try await other.call("PUT", "profiles/\(myID)/follow") }
        }
        app.tabBars.buttons["Home"].tap()
        app.tabBars.buttons["Inbox"].tap()
        let new = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Activity' AND label CONTAINS '2 new'")).firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "inboxactivity")
        new.tap()
        XCTAssertTrue(row("Hasitha").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(row("Hasitha").label.contains("And 1 more reacted to your post"), row("Hasitha").label)
        XCTAssertTrue(row("Gihan").label.contains("Started following you"), row("Gihan").label)
        snap(app, "activity")
        app.buttons["Follow back"].tap()
        XCTAssertTrue(app.buttons["Following"].waitForExistence(timeout: 5))
        row("Hasitha").tap()
        XCTAssertTrue(app.staticTexts["My picture"].waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row("Gihan").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Following"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row("Activity").waitForExistence(timeout: 5))
        XCTAssertFalse(new.exists, "still new after looking")
        let mine = try await me.call("GET", "activity")
        XCTAssertEqual(mine["new"] as? Int, 0)
        XCTAssertEqual(((mine["activity"] as! [[String: Any]]).last { $0["type"] as? String == "follow" }?["person"] as? [String: Any])?["followed"] as? Bool, true)

        // The lists behind the numbers on Me.
        app.tabBars.buttons["Me"].tap()
        XCTAssertTrue(app.buttons["1, Followers"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["1, Following"].tap()
        XCTAssertTrue(row("Gihan").waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Following"].tap()
        XCTAssertTrue(app.buttons["Follow"].waitForExistence(timeout: 5))
        XCTAssertTrue(row("Gihan").exists, "gone before it could be undone")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["0, Following"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["1, Followers"].tap()
        XCTAssertTrue(row("Gihan").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(row("Hasitha").exists)
        app.buttons["Follow back"].tap()
        XCTAssertTrue(app.buttons["Following"].waitForExistence(timeout: 5))
        snap(app, "followers")
        app.searchFields.firstMatch.tap()
        app.typeText("zz")
        XCTAssertTrue(app.staticTexts["Nobody found."].waitForExistence(timeout: 5), app.debugDescription)
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2) + "@" + name + "gih")
        XCTAssertTrue(row("Gihan").waitForExistence(timeout: 5), app.debugDescription)
        app.typeText("\n")
        row("Gihan").tap()
        // On someone else's profile the numbers open nothing.
        let theirs = app.buttons["1, Followers"]
        XCTAssertTrue(theirs.waitForExistence(timeout: 10), app.debugDescription)
        theirs.tap()
        sleep(1)
        XCTAssertFalse(app.navigationBars["Followers"].exists, "someone else's followers are private")
        let list = try await me.call("GET", "following")
        XCTAssertEqual((list["people"] as! [[String: Any]]).map { $0["first_name"] as? String }, ["Gihan"])
    }

    @MainActor
    func testSound() async throws {
        let name = "uitest\(Int(Date().timeIntervalSince1970))s"
        let app = newAccount(name)
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-chosenLanguage", "en", "-ldAPI", api,
                               "-ldLibrary", "YES", "-ldSilence", "YES"] // silence needs no microphone
        app.launch()
        XCTAssertTrue(app.buttons["Create a post"].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["Create a post"].firstMatch.tap()

        // A recording that isn't used, then one that is.
        app.buttons["Record a sound"].tap()
        XCTAssertTrue(app.buttons["Record"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Record"].tap()
        sleep(2)
        snap(app, "recording")
        app.buttons["Stop"].tap()
        XCTAssertTrue(app.buttons["Record again"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Record again"].tap()
        app.buttons["Record"].tap()
        sleep(2)
        app.buttons["Stop"].tap()
        XCTAssertTrue(app.buttons["Use sound"].waitForExistence(timeout: 5))
        snap(app, "recorded")
        app.buttons["Use sound"].tap()
        XCTAssertTrue(app.buttons["Remove sound"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Add photos"].tap()
        pickPhoto(app)
        XCTAssertTrue(app.buttons["Photo 1"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["Remove sound"].exists, "choosing a photo lost the sound")
        snap(app, "newpostsound")
        app.buttons["Post"].tap()

        // It plays in the feed until it is turned off, on every page.
        let playing = app.buttons["playing"], silent = app.buttons["silent"]
        XCTAssertTrue(playing.waitForExistence(timeout: 25), app.debugDescription)
        snap(app, "feedsound")
        playing.tap()
        XCTAssertTrue(silent.waitForExistence(timeout: 5))
        XCTAssertEqual(silent.label, "Turn sound on")
        app.tabBars.buttons["Me"].tap()
        XCTAssertTrue(app.buttons["Post 1"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Post 1"].tap()
        XCTAssertTrue(app.navigationBars["@" + name + ".lens"].waitForExistence(timeout: 5))
        let sound = app.buttons["Turn sound on"].firstMatch
        XCTAssertTrue(sound.waitForExistence(timeout: 5))
        sound.tap()
        XCTAssertTrue(playing.waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "postsound")
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(playing.waitForExistence(timeout: 10), "the feed stayed silent after coming back")
    }

    @MainActor
    func testDiscover() async throws {
        let time = Int(Date().timeIntervalSince1970), base = "uitest\(time)"
        var men: [String: Other] = [:]
        for name in ["Suresh", "Mahesh"] { // names no other test uses
            let man = try await Other.signUp(api, base + name.lowercased(), firstName: name)
            if name == "Suresh" { try await man.addBirth() }
            try await man.post("Lake #trip\(time)", photos: 1)
            men[name] = man
        }
        var app = newAccount(base + "m", bride: true)
        var me = Other(api: api, name: base + "m")
        me.token = try await me.call("POST", "auth/dev", ["name": me.name])["token"] as! String
        try await me.addBirth()
        app.terminate()
        app = launch()

        XCTAssertTrue(app.buttons["Discover"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["Discover"].tap()
        let found = { (text: String) in app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch }
        XCTAssertTrue(found("Mahesh").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Popular this week"].exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Suresh' AND label CONTAINS '/10'")).firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "discover")

        // Filters nobody fits together, and back.
        app.buttons["Age"].tap()
        app.buttons["35+"].tap()
        XCTAssertTrue(found("Mahesh").waitForNonExistence(timeout: 10), app.debugDescription)
        app.buttons["City"].tap()
        app.buttons["Kandy"].tap()
        XCTAssertTrue(app.buttons["Reset filters"].waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "discover-filter")
        app.buttons["Reset filters"].tap()
        XCTAssertTrue(found("Mahesh").waitForExistence(timeout: 10), app.debugDescription)

        // A tag finds posts, a name finds people.
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("#trip\(time)")
        let post = found("Post by @\(men["Mahesh"]!.handle)")
        XCTAssertTrue(post.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(found("Post by @\(men["Suresh"]!.handle)").exists)
        XCTAssertFalse(found("Mahesh").exists)
        snap(app, "discover-tag")
        post.tap()
        XCTAssertTrue(app.navigationBars["@\(men["Mahesh"]!.handle)"].waitForExistence(timeout: 5), app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(post.waitForExistence(timeout: 5))
        search.tap()
        search.buttons.firstMatch.tap() // clears the text
        search.typeText("mahe")
        XCTAssertTrue(found("Mahesh").waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "discover-people")
        found("Mahesh").tap()
        XCTAssertTrue(app.buttons["Send interest"].waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars.buttons["More options"].tap()
        app.buttons["Block"].tap()
        app.alerts.buttons["Block"].tap()
        XCTAssertTrue(app.staticTexts["Nothing found. Try a first name, a username or a #tag."].waitForExistence(timeout: 10), app.debugDescription)
    }

    @MainActor
    func testBestFits() async throws {
        let base = "uitest\(Int(Date().timeIntervalSince1970))n3"
        // Names no other test uses, because the list shows everyone who fits.
        for name in ["Kumaran", "Lakshan", "Devan"] {
            let man = try await Other.signUp(api, base + name.lowercased(), firstName: name)
            if name != "Devan" { try await man.addBirth() }
        }
        var app = newAccount(base + "m", bride: true)
        var me = Other(api: api, name: base + "m")
        me.token = try await me.call("POST", "auth/dev", ["name": me.name])["token"] as! String

        // Nothing to compare yet: My chart is open, and Matches leads there.
        app.tabBars.buttons["Horoscope"].firstMatch.tap() // two for a moment, while sign-up goes away
        XCTAssertTrue(app.buttons["My chart"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["My chart"].isSelected)
        app.buttons["Matches"].tap()
        XCTAssertTrue(app.staticTexts["Add your birth details to see match scores."].waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "nochart")
        app.buttons["Add birth details"].tap()
        XCTAssertTrue(app.buttons["My chart"].isSelected)
        let nonBeliever = app.buttons["Non-believer"]
        for _ in 0..<3 where !nonBeliever.isInClear { app.swipeUp(velocity: .slow) }
        nonBeliever.tap()
        XCTAssertTrue(nonBeliever.isSelected)

        try await me.addBirth()
        app.terminate()
        app = launch()
        XCTAssertTrue(app.tabBars.buttons["Horoscope"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Horoscope"].tap()
        // Still a non-believer after a restart, though there is a chart now.
        XCTAssertTrue(app.staticTexts["You chose Non-believer, so there are no horoscope matches."].waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "nonbeliever")
        app.buttons["Change"].tap()
        let believes = app.buttons["Non-believer"]
        for _ in 0..<3 where !believes.isInClear { app.swipeUp(velocity: .slow) }
        believes.tap()
        XCTAssertFalse(believes.isSelected)
        for _ in 0..<4 where !app.buttons["Matches"].isHittable { app.swipeDown() }
        app.buttons["Matches"].tap()
        let row = { (name: String) in app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS '/10'", name)).firstMatch }
        XCTAssertTrue(row("Kumaran").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(row("Lakshan").exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Devan'")).firstMatch.exists, "Devan gave no birth details")
        let footer = { (system: String) in app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "The scores are from \(system).")).firstMatch }
        XCTAssertTrue(footer("Vakya").exists, app.debugDescription)
        snap(app, "bestfits")

        // All systems, his profile, and gone from the list once blocked.
        row("Kumaran").tap()
        XCTAssertTrue(app.staticTexts["You & Kumaran"].waitForExistence(timeout: 5))
        // Not verified: the question comes once the sheet is gone.
        app.buttons["Send interest"].tap()
        XCTAssertTrue(app.alerts["Get verified first"].waitForExistence(timeout: 5), app.debugDescription)
        app.alerts.buttons["Not now"].tap()
        row("Kumaran").tap()
        XCTAssertTrue(app.buttons["See profile"].waitForExistence(timeout: 5))
        app.buttons["See profile"].tap()
        XCTAssertTrue(app.buttons["Send interest"].waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "fromfits")
        app.navigationBars.buttons["More options"].tap()
        app.buttons["Block"].tap()
        app.alerts.buttons["Block"].tap()
        XCTAssertTrue(row("Lakshan").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(row("Kumaran").waitForNonExistence(timeout: 10), "a blocked person is still in the list")

        // Another first system ranks the list.
        app.buttons["My chart"].tap()
        let vakya = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vakya'")).firstMatch
        for _ in 0..<5 where !vakya.isHittable { app.swipeUp() }
        snap(app, "systems")
        vakya.tap()
        for _ in 0..<5 where !app.buttons["Matches"].isHittable { app.swipeDown() }
        app.buttons["Matches"].tap()
        XCTAssertTrue(footer("Thirukanitham").waitForExistence(timeout: 10), app.debugDescription)
    }

    /// Four men and the user, who starts unverified. Verifying needs someone
    /// who does so in the database for everyone posting "verify me"
    /// (TEST_RUNNER_LD_REVIEWER=1).
    @MainActor
    func testRequestsAndMatches() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["LD_REVIEWER"] == nil, "nobody to verify people")
        let base = "uitest\(Int(Date().timeIntervalSince1970))r" // short: a username has 25 letters at most
        var men: [String: Other] = [:]
        for name in ["Arun", "Bala", "Chandran", "Dev"] {
            let man = try await Other.signUp(api, base + name.lowercased(), firstName: name)
            if name != "Dev" { try await man.addBirth() }
            try await man.post("verify me", photos: 1)
            men[name] = man
        }
        var app = newAccount(base + "m", bride: true)
        var me = Other(api: api, name: base + "m")
        me.token = try await me.call("POST", "auth/dev", ["name": me.name])["token"] as! String
        let myID = try await me.id()
        for name in ["Arun", "Chandran"] { try await men[name]!.call("POST", "interests", ["profile_id": myID]) }

        // Not verified: can see requests, not answer them with yes.
        let row = { (text: String) in app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch }
        app.tabBars.buttons["Inbox"].firstMatch.tap() // two for a moment, while sign-up goes away
        XCTAssertTrue(app.buttons["Accept Arun"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Amma"].exists, "sample chats in a real inbox")
        snap(app, "requests")
        app.buttons["Accept Arun"].tap()
        XCTAssertTrue(app.alerts["Get verified first"].waitForExistence(timeout: 5))
        app.alerts.buttons["Get verified"].tap()
        XCTAssertTrue(app.staticTexts["Get verified"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Close"].firstMatch.tap()
        app.tabBars.buttons["Inbox"].tap()
        row("Arun").tap()
        XCTAssertTrue(row("Compatibility, Needs your birth details").waitForExistence(timeout: 10), app.debugDescription)
        row("Compatibility, Needs your birth details").tap()
        XCTAssertTrue(app.staticTexts["You & Arun"].waitForExistence(timeout: 5) || row("You & Arun").exists, app.debugDescription)
        XCTAssertFalse(app.buttons["See profile"].exists, "his profile is open already")
        app.buttons["Close"].firstMatch.tap()

        // Without birth details there are no scores, but a way to add them.
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(app.buttons["Match"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Match"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Add birth details"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["See profile"].exists)
        sleep(1)
        snap(app, "nobirth")
        app.buttons["Add birth details"].tap()
        XCTAssertTrue(app.navigationBars["Horoscope"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["My chart"].isSelected)

        try await me.addBirth()
        try await me.post("verify me", photos: 1)
        try await men["Dev"]!.post("Hello from Dev", photos: 1)
        try await men["Bala"]!.post("Hello from Bala", photos: 1)
        sleep(4)
        app.terminate()
        app = launch()

        // The score on his post opens every system, and from there his profile.
        let score = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Match, ' AND value CONTAINS '/10'")).firstMatch
        XCTAssertTrue(score.waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "score")
        let shown = score.value as! String
        score.tap()
        XCTAssertTrue(app.staticTexts["You & Bala"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", shown)).firstMatch.exists)
        sleep(1)
        snap(app, "scoresheet")
        XCTAssertTrue(app.buttons["Send interest"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '30 · '")).firstMatch.exists || app.staticTexts["30"].exists, app.debugDescription)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' × '")).firstMatch.exists, "his chart is private")
        app.buttons["See profile"].tap()
        XCTAssertTrue(app.buttons["Send interest"].waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap()

        // Asking someone; he says yes.
        XCTAssertTrue(app.buttons["Bala's profile"].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["Bala's profile"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Send interest"].waitForExistence(timeout: 10))
        app.buttons["Send interest"].tap()
        XCTAssertTrue(app.buttons["Interest sent"].waitForExistence(timeout: 5), app.debugDescription)
        let received = try await men["Bala"]!.call("GET", "interests?direction=received")["interests"] as! [[String: Any]]
        try await men["Bala"]!.call("POST", "interests/\(received[0]["id"]!)/accept")
        app.navigationBars.buttons.firstMatch.tap()

        // Asking and taking it back, which can't be repeated at once.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6))
            .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.15)))
        sleep(1)
        app.buttons.matching(NSPredicate(format: "label == %@", "Dev's profile")).allElementsBoundByIndex.first { $0.isHittable }!.tap()
        XCTAssertTrue(row("Compatibility, Dev gave no birth details").exists || app.staticTexts["Dev gave no birth details"].waitForExistence(timeout: 10))
        app.buttons["Send interest"].tap()
        XCTAssertTrue(app.buttons["Interest sent"].waitForExistence(timeout: 5))
        app.buttons["Interest sent"].tap()
        app.buttons["Take back"].tap()
        XCTAssertTrue(app.buttons["Send interest"].waitForExistence(timeout: 5))
        app.buttons["Send interest"].tap()
        XCTAssertTrue(app.staticTexts["You can't ask this person again yet."].waitForExistence(timeout: 5))

        // Compatibility, and accepting on the profile
        app.tabBars.buttons["Inbox"].tap()
        XCTAssertTrue(row("Bala Secret").waitForExistence(timeout: 10), "the match is missing, or without the full name")
        XCTAssertTrue(row("Arun").waitForExistence(timeout: 5))
        row("Arun").tap()
        let fit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Compatibility' AND label CONTAINS '/10'")).firstMatch
        XCTAssertTrue(fit.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Arun Secret"].exists)
        snap(app, "fitprofile")
        fit.tap()
        XCTAssertTrue(app.staticTexts["You & Arun"].waitForExistence(timeout: 5))
        sleep(1)
        snap(app, "fit")
        row("Vakya").tap()
        XCTAssertTrue(app.staticTexts["Arun's stars and numbers are private."].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Dina'")).firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        app.swipeUp()
        sleep(1)
        snap(app, "poruthams")
        app.navigationBars["Vakya"].buttons.firstMatch.tap()
        app.buttons["Close"].firstMatch.tap()
        app.buttons["Accept interest"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'You and Arun can now chat.'")).firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Arun Secret"].waitForExistence(timeout: 10), "no full name after matching")
        XCTAssertTrue(app.buttons["Message"].exists)
        // Matches see each other's stars.
        fit.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' × '")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        snap(app, "fitstars")
        XCTAssertLessThan(row("Numerology").frame.midY, app.buttons.matching(identifier: "Message").allElementsBoundByIndex.map(\.frame.minY).max()!, "a system is behind the button")
        row("Numerology").tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'You, '")).firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        sleep(1)
        snap(app, "fitnumbers")
        app.navigationBars["Numerology"].buttons.firstMatch.tap()
        app.buttons["Close"].firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Decline Chandran"].tap()
        XCTAssertTrue(app.buttons["Decline Chandran"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(row("Arun Secret").exists)
        sleep(3)
        snap(app, "matches")

        // Unmatching on the profile, which is open on top of the chat
        row("Arun Secret").tap()
        app.buttons["Arun Secret, profile"].tap()
        XCTAssertTrue(app.buttons["Message"].waitForExistence(timeout: 10))
        app.buttons["More options"].tap()
        app.buttons["Unmatch"].tap()
        app.alerts.buttons["Unmatch"].tap()
        XCTAssertTrue(app.buttons["Send interest"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Arun Secret"].waitForNonExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row("Bala Secret").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(row("Arun").exists)

        // Blocking in the chat
        row("Bala Secret").tap()
        app.buttons["More options"].tap()
        snap(app, "chatmenu")
        app.buttons["Block"].tap()
        app.alerts.buttons["Block"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'You blocked'")).firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(row("Bala").exists)
    }

    /// Notifications as Apple would deliver them, sent to the simulator by
    /// whoever runs the tests when a post says "push …". Needs a fresh install,
    /// because iOS asks only once.
    @MainActor
    func testNotifications() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["LD_PUSH"] == nil, "nobody to send notifications")
        let base = "uitest\(Int(Date().timeIntervalSince1970))n5"
        let (me, man, chat) = try await matched(base)
        try await man.call("POST", "conversations/\(chat)/messages", ["client_id": UUID().uuidString, "body": "Hello from Arun"])
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'NotificationShortLookView'")).firstMatch
        let app = launch(signedOut: true)
        signIn(app, me.name)
        let bubble = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Hello from Arun'")).firstMatch
        XCTAssertTrue(app.tabBars.buttons["Inbox"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Inbox"].tap()
        let composer = app.descendants(matching: .any)["composer"].firstMatch
        XCTAssertTrue(app.buttons["Turn on notifications"].waitForExistence(timeout: 10), app.debugDescription)
        snap(app, "turnon")
        app.buttons["Turn on notifications"].tap()
        XCTAssertTrue(springboard.alerts.buttons["Allow"].waitForExistence(timeout: 5))
        springboard.alerts.buttons["Allow"].tap()
        XCTAssertTrue(app.buttons["Turn on notifications"].waitForNonExistence(timeout: 5))
        app.tabBars.buttons["Home"].tap()

        // While the app is open: shown elsewhere, but not in that chat
        try await man.post("push message", photos: 1)
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "no banner while the app is open")
        snap(app, "banner")
        banner.tap()
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), app.debugDescription)
        try await man.post("push message", photos: 1)
        XCTAssertFalse(banner.waitForExistence(timeout: 8), "a banner in the chat it is about")

        // From the background, a request goes to the Inbox and not to that chat.
        XCUIDevice.shared.press(.home)
        try await man.post("push interest", photos: 1)
        XCTAssertTrue(banner.waitForExistence(timeout: 15))
        banner.tap()
        XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(composer.waitForNonExistence(timeout: 5), "still in the chat")

        // The tap starts the app, without this test's launch arguments.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-chosenLanguage", "en", "-ldAPI", api, "-ldKeepAPI", "YES"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Inbox"].waitForExistence(timeout: 15))
        app.terminate()
        let other = try await Other.signUp(api, base + "z", firstName: "Zed")
        try await other.post("push match", photos: 1)
        XCTAssertTrue(banner.waitForExistence(timeout: 15))
        banner.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(composer.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(bubble.waitForExistence(timeout: 5))
        snap(app, "opened")
    }

    /// The free month, its end and a paid plan. Buying itself is in
    /// LensDMTests. The free month is ended by whoever runs the tests, when a
    /// post says so.
    @MainActor
    func testPlan() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["LD_REVIEWER"] == nil, "nobody to end the free month")
        let me = try await Other.signUp(api, "uitest\(Int(Date().timeIntervalSince1970))p", firstName: "Amaya", gender: "female")
        let app = launch(signedOut: true)
        signIn(app, me.name)
        let plan = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Plan'")).firstMatch
        func settings() {
            XCTAssertTrue(app.tabBars.buttons["Me"].waitForExistence(timeout: 15), app.debugDescription)
            app.tabBars.buttons["Me"].tap()
            app.buttons["Settings"].tap()
            XCTAssertTrue(plan.waitForExistence(timeout: 5))
        }
        settings()
        XCTAssertTrue(plan.label.contains("Free month"), plan.label)
        plan.tap()
        let buy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Subscribe for'")).firstMatch
        // The price, or that there is none: the test store may not work here.
        let noStore = app.staticTexts["The App Store can't be reached."]
        XCTAssertTrue(noStore.waitForExistence(timeout: 15) || buy.exists, app.debugDescription)
        snap(app, "trial")
        app.buttons["Close"].firstMatch.tap()

        // Reminded once, near the end
        try await me.post("plan almost over", photos: 1)
        try await Task.sleep(for: .seconds(3))
        app.terminate()
        app.launchArguments.removeAll { $0 == "-ldSignedOut" || $0 == "YES" }
        app.launch()
        XCTAssertTrue(app.alerts["Your free month is nearly over"].waitForExistence(timeout: 15), app.debugDescription)
        snap(app, "reminder")
        app.alerts.buttons["Later"].tap()

        // It ends while the app is open.
        try await me.post("end my plan", photos: 1)
        try await Task.sleep(for: .seconds(3))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["Keep using LensDM"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        snap(app, "ended")

        // Paid on another phone: the app opens again by itself.
        let account = try await me.call("GET", "me")["id"] as! String
        try await me.call("POST", "me/plan/apple", ["signed_transaction": TestPayment.token(account: account, until: .now + 30 * 24 * 3600)])
        XCUIDevice.shared.press(.home)
        app.activate()
        settings()
        XCTAssertTrue(plan.label.contains("Monthly"), plan.label)
        let paid = try await me.call("GET", "me/plan")
        XCTAssertEqual(paid["plan"] as? String, "basic")
        XCTAssertEqual(paid["source"] as? String, "apple")
        plan.tap()
        XCTAssertTrue(app.buttons["Manage subscription"].waitForExistence(timeout: 5))
        XCTAssertFalse(buy.exists)
        snap(app, "paid")
        app.buttons["Close"].firstMatch.tap()

        // Someone else, who starts the app with an ended plan and signs out
        app.terminate()
        let other = try await Other.signUp(api, me.name + "2", firstName: "Bala")
        try await other.post("end my plan", photos: 1)
        try await Task.sleep(for: .seconds(3))
        let second = launch(signedOut: true)
        signIn(second, other.name)
        XCTAssertTrue(second.staticTexts["Keep using LensDM"].waitForExistence(timeout: 15), second.debugDescription)
        second.buttons["Sign out"].tap()
        XCTAssertTrue(second.staticTexts["Keep using LensDM"].waitForNonExistence(timeout: 10))
    }

    /// Two verified people who are matched, and their conversation.
    @MainActor
    func matched(_ base: String) async throws -> (me: Other, man: Other, chat: String) {
        try XCTSkipIf(ProcessInfo.processInfo.environment["LD_REVIEWER"] == nil, "nobody to verify people")
        let me = try await Other.signUp(api, base + "w", firstName: "Amaya", gender: "female")
        let man = try await Other.signUp(api, base + "a", firstName: "Arun")
        for person in [me, man] { try await person.post("verify me", photos: 1) }
        try await Task.sleep(for: .seconds(4))
        let request = try await man.call("POST", "interests", ["profile_id": try await me.id()])
        let match = try await me.call("POST", "interests/\(request["id"]!)/accept")
        return (me, man, match["conversation_id"] as! String)
    }

    @MainActor
    func testChat() async throws {
        let base = "uitest\(Int(Date().timeIntervalSince1970))n6"
        let (me, man, chat) = try await matched(base)
        func say(_ text: String) async throws {
            try await man.call("POST", "conversations/\(chat)/messages", ["client_id": UUID().uuidString, "body": text])
        }
        func messages() async throws -> [[String: Any]] {
            try await man.call("GET", "conversations/\(chat)/messages")["messages"] as! [[String: Any]]
        }
        try await say("Hello from Arun")

        let app = launch(signedOut: true)
        signIn(app, me.name)
        let bubble = { (text: String) in app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch }
        XCTAssertTrue(app.tabBars.buttons["Inbox"].waitForExistence(timeout: 15))
        sleep(2)
        app.tabBars.buttons["Inbox"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Arun Secret'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(row.label.contains("Hello from Arun") && row.label.contains("1 unread"), row.label)
        snap(app, "chats")
        row.tap()
        XCTAssertTrue(bubble("Hello from Arun").waitForExistence(timeout: 5), app.debugDescription)

        // Mine arrives; he reads it, types, answers and hearts it.
        let field = app.descendants(matching: .any)["composer"].firstMatch
        field.tap()
        field.typeText("Hi Arun, how are you?")
        app.buttons["Send"].tap()
        XCTAssertTrue(bubble("You: Hi Arun, how are you?, sent").waitForExistence(timeout: 5), app.debugDescription)
        let mine = try await messages()[0]
        XCTAssertEqual(mine["body"] as? String, "Hi Arun, how are you?")
        try await man.call("PUT", "conversations/\(chat)/read", ["message_id": mine["id"]!])
        XCTAssertTrue(bubble("You: Hi Arun, how are you?, read").waitForExistence(timeout: 5), "no read mark")
        var request = URLRequest(url: URL(string: api.replacingOccurrences(of: "http", with: "ws") + "/v1/live")!)
        request.setValue("Bearer " + man.token, forHTTPHeaderField: "Authorization")
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.resume()
        try await socket.send(.string(#"{"type":"typing","conversation_id":"\#(chat)"}"#))
        XCTAssertTrue(app.descendants(matching: .any)["Typing"].firstMatch.waitForExistence(timeout: 4), "no typing sign")
        try await say("Very well, thank you! My parents would love to meet your family one day.")
        XCTAssertTrue(bubble("Very well").waitForExistence(timeout: 5), "nothing arrives while the chat is open")
        XCTAssertFalse(app.descendants(matching: .any)["Typing"].exists)
        try await man.call("PUT", "messages/\(mine["id"]!)/like")
        XCTAssertTrue(bubble("You: Hi Arun, how are you?, read, with a heart").waitForExistence(timeout: 5), "no heart")
        bubble("Very well").doubleTap()
        sleep(1)
        let liked = try await messages()[0]["liked"] as? Bool
        XCTAssertEqual(liked, true)
        let conversation = try await man.call("GET", "conversations/\(chat)")
        XCTAssertNotNil(conversation["their_read_at"] as? String, "he can't see that I read it")

        // A photo
        app.buttons["Send a photo"].tap()
        app.buttons["Choose a photo"].tap()
        choose("Photo", in: app)
        XCTAssertTrue(bubble("You: Photo, sent").waitForExistence(timeout: 20), app.debugDescription)
        let kind = try await messages()[0]["type"] as? String
        XCTAssertEqual(kind, "photo")
        sleep(1)
        snap(app, "chat")
        bubble("You: Photo").tap()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Close"].firstMatch.tap()

        // The list changes by itself.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(row.label.contains("unread"), row.label)
        try await say("Good night")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Arun Secret' AND label CONTAINS 'Good night' AND label CONTAINS '1 unread'")).firstMatch
            .waitForExistence(timeout: 5), row.label)

        // From the profile, and reporting a message
        row.tap()
        app.buttons["Arun Secret, profile"].tap()
        XCTAssertTrue(app.buttons["Message"].waitForExistence(timeout: 10))
        app.buttons["Message"].tap()
        XCTAssertTrue(bubble("Good night").waitForExistence(timeout: 5))
        bubble("Good night").press(forDuration: 1)
        app.buttons["Report"].tap()
        app.buttons["Harassment or threats"].tap()
        XCTAssertTrue(app.staticTexts["Thanks. We'll look at this report."].waitForExistence(timeout: 5))

        // He unmatches while the chat is open.
        let match = (try await man.call("GET", "matches")["matches"] as! [[String: Any]])[0]["id"]!
        try await man.call("DELETE", "matches/\(match)")
        XCTAssertTrue(app.staticTexts["This chat has ended"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        socket.cancel()
    }

    /// A long conversation, and the server stopping for a while. That needs
    /// someone who restarts it when a post says "restart server".
    @MainActor
    func testChatAfterOutage() async throws {
        let base = "uitest\(Int(Date().timeIntervalSince1970))n7"
        let (me, man, chat) = try await matched(base)
        for n in 1...45 {
            try await man.call("POST", "conversations/\(chat)/messages", ["client_id": UUID().uuidString, "body": "Message number \(n)."])
        }
        let app = launch(signedOut: true)
        signIn(app, me.name)
        XCTAssertTrue(app.tabBars.buttons["Inbox"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Inbox"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Arun Secret'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.contains("45 unread"), row.label)
        row.tap()
        let bubble = { (text: String) in app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch }
        XCTAssertTrue(bubble("Message number 45.").waitForExistence(timeout: 5))
        XCTAssertTrue(bubble("Message number 45.").isHittable, "doesn't start at the newest message")
        for _ in 0..<12 where !bubble("Message number 1.").exists { app.swipeDown() }
        XCTAssertTrue(bubble("Message number 1.").waitForExistence(timeout: 5), "older messages are not loaded")
        snap(app, "history")
        for _ in 0..<14 where !(bubble("Message number 45.").exists && bubble("Message number 45.").isHittable) { app.swipeUp() }

        try await man.post("restart server", photos: 1)
        try await Task.sleep(for: .seconds(4))
        let field = app.descendants(matching: .any)["composer"].firstMatch
        field.tap()
        field.typeText("Written while offline")
        app.buttons["Send"].tap()
        XCTAssertTrue(bubble("You: Written while offline, not sent").waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        snap(app, "offline")
        let composer = field.frame.minY
        XCTAssertLessThan(bubble("You: Written while offline").frame.maxY, composer, "one's own new message is hidden")
        XCTAssertTrue(bubble("You: Written while offline, sent").waitForExistence(timeout: 60), "not sent after the server came back")
        try await man.call("POST", "conversations/\(chat)/messages", ["client_id": UUID().uuidString, "body": "I got it"])
        XCTAssertTrue(bubble("I got it").waitForExistence(timeout: 5), "not connected again")
        sleep(1)
        XCTAssertLessThan(bubble("I got it").frame.maxY, composer, "the new message is hidden")
        snap(app, "back")
        // Reading further up, a new message doesn't move the page.
        app.swipeDown()
        app.swipeDown()
        sleep(1)
        XCTAssertFalse(bubble("I got it").exists && bubble("I got it").isHittable)
        try await man.call("POST", "conversations/\(chat)/messages", ["client_id": UUID().uuidString, "body": "One more"])
        sleep(2)
        XCTAssertFalse(bubble("One more").exists && bubble("One more").isHittable, "the page jumped")
        let list = try await man.call("GET", "conversations/\(chat)/messages")["messages"] as! [[String: Any]]
        XCTAssertEqual(list.filter { $0["body"] as? String == "Written while offline" }.count, 1)
    }

    @MainActor
    func testOwnPosts() async throws {
        let name = "uitest\(Int(Date().timeIntervalSince1970))o"
        let app = newAccount(name)
        XCTAssertTrue(app.buttons["Create a post"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Create a post"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Add photos"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Post"].isEnabled)
        app.buttons["Add photos"].tap()
        pickPhoto(app)
        XCTAssertTrue(app.buttons["Photo 1"].waitForExistence(timeout: 15), app.debugDescription)
        let caption = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Write something'")).firstMatch
        caption.tap()
        caption.typeText("Hello from Negombo")
        snap(app, "newpost")
        app.buttons["Post"].tap()
        let mine = app.buttons["@" + name + ".lens"].firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 20), app.debugDescription)
        sleep(1)
        snap(app, "mine")

        // Two more from elsewhere. Pulling down shows them; a fourth in one
        // day is refused, and what was written stays.
        var me = Other(api: api, name: name)
        me.token = try await me.call("POST", "auth/dev", ["name": name])["token"] as! String
        for n in 2...3 { try await me.post("Elsewhere \(n)", photos: 1) }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3))
            .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.7)))
        sleep(3)
        mine.tap()
        XCTAssertTrue(app.staticTexts["Elsewhere 3"].waitForExistence(timeout: 5), "pulling down found nothing new")
        app.buttons["Create a post"].firstMatch.tap()
        app.buttons["Add photos"].tap()
        pickPhoto(app)
        XCTAssertTrue(app.buttons["Photo 1"].waitForExistence(timeout: 15))
        app.buttons["Post"].tap()
        XCTAssertTrue(app.staticTexts["You've reached today's limit. Try again tomorrow."].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["Photo 1"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Discard"].tap()
        XCTAssertTrue(app.buttons["Photo 1"].waitForNonExistence(timeout: 5))
        sleep(1) // the page is still sliding away
        app.tabBars.buttons["Me"].tap()
        XCTAssertTrue(app.buttons["Post 3"].waitForExistence(timeout: 10))
        sleep(1)
        snap(app, "meposts")
        XCTAssertTrue(app.staticTexts["3"].exists, "posts from elsewhere are not counted")
        app.buttons["Post 3"].tap()
        XCTAssertTrue(app.staticTexts["Hello from Negombo"].waitForExistence(timeout: 5))
        app.buttons["More"].tap()
        app.buttons["Delete post"].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Post 2"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Post 3"].waitForNonExistence(timeout: 5), "the deleted post is still there")
    }

    @MainActor
    private func pickPhoto(_ app: XCUIApplication) {
        if app.buttons["Choose photos"].waitForExistence(timeout: 3) { app.buttons["Choose photos"].tap() }
        choose("Photo", in: app)
        app.buttons["Add"].firstMatch.tap()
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
        for option in ["Vakya", "Thirukanitham", "Astrology", "Numerology", "Non-believer"] {
            XCTAssertFalse(app.buttons[option].isSelected, "\(option) was chosen already")
        }
        app.buttons["Vakya"].tap()
        XCTAssertTrue(app.buttons["Vakya"].isSelected)
        XCTAssertFalse(app.buttons["Astrology"].isSelected)
        app.buttons["Non-believer"].tap() // needs no birth details
        XCTAssertTrue(app.staticTexts["Time of birth"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Continue"].isEnabled)
        XCTAssertFalse(app.buttons["Vakya"].isSelected)
        XCTAssertFalse(app.buttons["Add later"].exists)
        snap(app, "nonbeliever")
        app.buttons["Non-believer"].tap() // nothing again
        XCTAssertFalse(app.buttons["Non-believer"].isSelected)
        XCTAssertFalse(app.buttons["Vakya"].isSelected)
        app.buttons["Vakya"].tap()
        app.buttons["Astrology"].tap()
        XCTAssertFalse(app.buttons["Continue"].isEnabled)
        snap(app, "systems")
        app.swipeUp()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Time of birth'")).firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Place of birth'")).firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        sleep(1)
        app.navigationBars.buttons["Close"].firstMatch.tap() // one tap, though the search is open
        XCTAssertTrue(search.waitForNonExistence(timeout: 5), app.debugDescription)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Place of birth'")).firstMatch.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        sleep(1)
        app.typeText("Negombo") // the keyboard is open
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
        XCTAssertFalse(app.buttons["Forecast"].exists, "there are no real readings yet")
        XCTAssertTrue(app.buttons["Matches"].isSelected)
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

    /// Match preferences, who sees the chart, the help pages and the copy of
    /// one's data. And nothing in Settings that isn't real.
    @MainActor
    func testPreferencesAndHelp() async throws {
        let base = "uitest\(Int(Date().timeIntervalSince1970))n8"
        let man = try await Other.signUp(api, base + "m") // Tamil Hindu, born in 1996
        try await man.post("Hello", photos: 1)
        let me = try await Other.signUp(api, base + "w", firstName: "Amaya", gender: "female")
        try await me.addBirth()
        try await me.call("PUT", "me/partner-preferences", ["seeking": "groom", "min_age": 18, "max_age": 99, "numerology_system": "CHALDEAN"])

        let app = launch(signedOut: true)
        signIn(app, me.name)
        let handle = app.buttons["@\(man.handle)"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 15), app.debugDescription)
        let mark = app.staticTexts["Fits your preferences"].firstMatch
        XCTAssertTrue(mark.exists, app.debugDescription)
        snap(app, "fits")
        XCTAssertFalse(app.buttons["LDM"].exists, "the assistant is not real yet")

        func row(_ start: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
        }
        func open(_ title: String) {
            for _ in 0..<8 where !row(title).isHittable { app.swipeUp(velocity: .slow) }
            row(title).tap()
        }
        let back = { app.navigationBars.buttons.firstMatch.tap() }
        app.tabBars.buttons["Me"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(row("Match preferences").waitForExistence(timeout: 5))
        XCTAssertTrue(row("Match preferences").label.contains("Any age"), row("Match preferences").label)
        snap(app, "settings1")

        open("Match preferences")
        row("Youngest").tap()
        app.buttons["25"].tap()
        app.buttons["Muslim"].tap()
        snap(app, "preferences")
        back() // at once: the choice is saved all the same
        XCTAssertTrue(row("Match preferences").label.contains("25 or older, Muslim"), row("Match preferences").label)
        try await Task.sleep(for: .seconds(2))
        let saved = try await me.call("GET", "me/partner-preferences")
        XCTAssertEqual(saved["min_age"] as? Int, 25)
        XCTAssertEqual(saved["communities"] as? [String], ["Muslim"])
        XCTAssertEqual(saved["numerology_system"] as? String, "CHALDEAN", "a preference the app doesn't show was lost")

        open("Who can see my chart")
        app.buttons["All verified"].tap()
        back()
        try await Task.sleep(for: .seconds(2))
        let birth = try await me.call("GET", "me/horoscope")["birth"] as? [String: Any]
        XCTAssertEqual(birth?["visible_to"] as? String, "verified")
        XCTAssertEqual((birth?["birth_time"] as? String)?.prefix(5), "06:30")

        open("Safety tips")
        XCTAssertTrue(app.staticTexts["Never send money"].waitForExistence(timeout: 5))
        snap(app, "safety")
        back()
        open("Help")
        XCTAssertTrue(app.staticTexts["How does matching work?"].waitForExistence(timeout: 5))
        snap(app, "help")
        back()
        open("Download my data")
        app.buttons["Prepare my data"].tap()
        let save = app.buttons["Save or send the file"]
        XCTAssertTrue(save.waitForExistence(timeout: 15), app.debugDescription)
        snap(app, "download")
        save.tap()
        sleep(3)
        snap(app, "share")
        app.terminate()

        // The same after a restart, and nothing that isn't built
        app.launchArguments.removeAll { $0 == "-ldSignedOut" || $0 == "YES" }
        app.launch()
        XCTAssertTrue(handle.waitForExistence(timeout: 15))
        XCTAssertFalse(mark.exists, "he does not fit any more")
        app.tabBars.buttons["Me"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(row("Match preferences").waitForExistence(timeout: 5))
        XCTAssertTrue(row("Match preferences").label.contains("25 or older, Muslim"), row("Match preferences").label)
        var seen = ""
        for i in 0..<5 {
            seen += app.debugDescription // one call for the whole page
            snap(app, "all\(i)")
            app.swipeUp()
        }
        XCTAssertTrue(seen.contains("label: 'Sign out"), "did not reach the end")
        XCTAssertTrue(seen.contains("label: 'Pause my profile"), "a page was skipped")
        for real in ["Who can send me interests", "Activity status", "Hidden words", "Quiet hours", "Drafts", "Report history"] {
            XCTAssertTrue(seen.contains("label: '\(real)"), "\(real) is missing")
        }
        for gone in ["Blind date", "Who can contact", "Daily horoscope", "Video and data", "Saved posts", "Linked sign-ins"] {
            XCTAssertFalse(seen.contains("label: '\(gone)"), "\(gone) is not real yet")
        }
    }

    @MainActor
    func testAccountFromSignUpToDeletion() {
        let name = "uitest\(Int(Date().timeIntervalSince1970))n9"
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
        XCTAssertTrue(app.staticTexts["@" + name + ".lens"].exists)

        // A photo, and changes to the profile
        app.buttons["Edit profile"].tap()
        XCTAssertTrue(app.buttons["Add photo"].waitForExistence(timeout: 5))
        app.buttons["Add photo"].tap()
        let photo = app.scrollViews.images.matching(NSPredicate(format: "label CONTAINS 'Photo'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15), app.debugDescription)
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Main photo"].waitForExistence(timeout: 20), "the photo was not added")
        app.swipeUp()
        choose("4' 6\" · 137 cm", for: "Height", in: app)
        choose("Tamil Hindu", for: "Community", in: app)
        pick("Teacher", for: "Profession", typing: "teac", in: app)
        pick("Use “Toronto”", for: "Lives in", typing: "Toronto", in: app)
        let city = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lives in'")).firstMatch
        city.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        app.navigationBars.buttons["Close"].firstMatch.tap() // one tap, though the search is open
        XCTAssertTrue(app.searchFields.firstMatch.waitForNonExistence(timeout: 5), app.debugDescription)
        city.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        app.typeText("kandy\n") // the keyboard is open, and Return takes the town with that name
        XCTAssertTrue(app.searchFields.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(city.label.contains("Kandy"), city.label)
        snap(app, "chosen")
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
        XCTAssertTrue(app.staticTexts["Your language"].waitForExistence(timeout: 10), "the old account still exists")
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Test sign-in"].waitForExistence(timeout: 10))
    }

    /// Starting while the server is down: the app opens with one's own things,
    /// only what must be loaded is missing, and that comes by itself later.
    /// Whoever runs the tests stops the server when a post says "long outage".
    @MainActor
    func testStartWithoutServer() async throws {
        let base = "uitest\(Int(Date().timeIntervalSince1970))n10"
        let (me, man, _) = try await matched(base)
        let first = launch(signedOut: true)
        signIn(first, me.name)
        XCTAssertTrue(first.tabBars.buttons["Me"].waitForExistence(timeout: 15))
        sleep(2)
        try await man.post("long outage", photos: 1)
        try await Task.sleep(for: .seconds(4))
        first.terminate()

        let app = launch()
        XCTAssertTrue(app.tabBars.buttons["Inbox"].waitForExistence(timeout: 5), "the app did not open")
        XCTAssertTrue(app.staticTexts["Can't load posts"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.buttons["Try again"].exists)
        snap(app, "offline-home")
        app.buttons["Try again"].tap()
        XCTAssertTrue(app.staticTexts["Can't load posts"].waitForExistence(timeout: 12))
        app.tabBars.buttons["Me"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "@" + me.handle)).firstMatch
            .waitForExistence(timeout: 5), app.debugDescription)
        snap(app, "offline-me")
        app.tabBars.buttons["Horoscope"].tap()
        sleep(1)
        snap(app, "offline-horoscope")
        app.tabBars.buttons["Inbox"].tap()
        XCTAssertTrue(app.staticTexts["Can't reach LensDM. Check your connection."].waitForExistence(timeout: 12), app.debugDescription)
        snap(app, "offline-inbox")

        // The server comes back: nothing to tap.
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Arun Secret'")).firstMatch
            .waitForExistence(timeout: 90), app.debugDescription)
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(app.staticTexts["Can't load posts"].waitForNonExistence(timeout: 10))
        snap(app, "back-home")

        // Signing out forgets everything, also without a server.
        app.terminate()
        let out = launch(signedOut: true)
        XCTAssertTrue(out.buttons["Test sign-in"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testServerOutOfReach() {
        let app = launch(api: "http://localhost:9", signedOut: true)
        signIn(app, "nobody")
        XCTAssertTrue(app.staticTexts["Can't reach LensDM. Check your connection."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Test sign-in"].exists)
    }
}
