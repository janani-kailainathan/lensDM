import XCTest

/// The app in Tamil and Sinhala, with a real account. Labels come from the
/// app's own string catalogs, so new translations need no changes here.
extension LiveAccountTests {
    /// A text in a language, from Localizable.xcstrings.
    private struct Texts {
        let language: String
        let all: [String: String]

        init(_ language: String) throws {
            self.language = language
            let file = URL(filePath: #filePath).deletingLastPathComponent()
                .appending(path: "../LensDM/Resources/Localizable.xcstrings")
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
            all = (json["strings"] as! [String: [String: Any]]).compactMapValues {
                let one = ($0["localizations"] as? [String: [String: Any]])?[language]?["stringUnit"] as? [String: String]
                return one?["value"]
            }
        }

        subscript(_ key: String) -> String { all[key] ?? key }
    }

    /// No text on the screen is an English one that has a translation.
    @MainActor
    private func assertNoEnglish(_ app: XCUIApplication, _ t: Texts, _ page: String) {
        snap(app, "\(t.language)-\(page)")
        var english: Set<String> = []
        // Not the pictures: iOS describes its symbols in its own language.
        let texts = app.debugDescription.split(separator: "\n").filter { !$0.contains(" Image, ") }.joined(separator: "\n") + "\n"
        for match in texts.matches(of: /(?:label|placeholderValue): '([^\n]*?)'(?:,|\n)/) {
            let label = String(match.1)
            if let other = t.all[label], other != label { english.insert(label) }
        }
        if page == "language" { english.remove("English") }
        // iOS's own buttons follow the phone's language until the app starts again.
        continueAfterFailure = true // to find them all at once
        defer { continueAfterFailure = false }
        XCTAssertEqual(english.subtracting(["Back", "Close", "Remove", "Cancel", "Delete", "Done", "Search"]), [], "English on \(page)")
    }

    /// Sign-up in Tamil from the second step on. The app stays in the chosen
    /// language after a restart, also while signed out.
    @MainActor
    func testSignUpInTamil() throws {
        let ta = try Texts("ta"), si = try Texts("si"), name = "uitest\(Int(Date().timeIntervalSince1970))ta"
        let app = launch(signedOut: true)
        signIn(app, name)
        XCTAssertTrue(app.staticTexts["Your language"].waitForExistence(timeout: 10))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'தமிழ்'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts[ta["Your language"]].waitForExistence(timeout: 3), app.debugDescription)
        assertNoEnglish(app, ta, "language")
        let next = app.buttons[ta["Continue"]]
        next.tap()
        XCTAssertTrue(app.textFields[ta["First name"]].waitForExistence(timeout: 5), app.debugDescription)
        assertNoEnglish(app, ta, "about-empty")
        replace(app.textFields[ta["First name"]], with: "அமலா")
        app.typeText("\n")
        app.typeText("Perera\n\n")
        app.staticTexts[".lens"].tap() // a name in Tamil letters has a suggestion too
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        let suggested = (app.textFields[ta["Username"]].value as? String) ?? ""
        XCTAssertTrue(suggested.hasPrefix("amala"), suggested)
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: suggested.count) + name)
        XCTAssertEqual(app.textFields[ta["Username"]].value as? String, name)
        app.typeText("\n")
        choose(ta["Bride"], for: ta["I am a"], in: app)
        choose("தமிழ் இந்து", for: ta["Community"], in: app)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", ta["City"])).firstMatch.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        assertNoEnglish(app, ta, "cities")
        pick("கண்டி", for: ta["City"], typing: "Kandy", in: app)
        assertNoEnglish(app, ta, "about")
        // The picker's own date, 1 January, is asked about.
        let year = String(Calendar(identifier: .gregorian).component(.year, from: .now) - 18)
        XCTAssertTrue((app.datePickers.firstMatch.buttons.firstMatch.value as? String ?? "").contains(year), app.debugDescription)
        next.tap()
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(question.label.contains(year), question.label)
        assertNoEnglish(app, ta, "birthday")
        question.buttons[ta["Change"]].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
        setBirthYear(app, "1998")
        next.tap()
        XCTAssertTrue(app.staticTexts[ta["Add your photos"]].waitForExistence(timeout: 10), app.debugDescription)
        assertNoEnglish(app, ta, "photos")
        app.buttons[ta["Add later"]].tap()
        XCTAssertTrue(app.staticTexts[ta["Your horoscope"]].waitForExistence(timeout: 5))
        assertNoEnglish(app, ta, "birth")
        app.buttons[ta["Add later"]].tap()
        XCTAssertTrue(app.staticTexts[ta["Get verified"]].waitForExistence(timeout: 5))
        assertNoEnglish(app, ta, "id")
        app.swipeUp()
        assertNoEnglish(app, ta, "id2")
        app.buttons[ta["Do this later"]].tap()
        XCTAssertTrue(app.tabBars.buttons[ta["Me"]].waitForExistence(timeout: 10), app.debugDescription)
        app.terminate()

        // Started without asking for English, unlike the other tests.
        app.launchArguments.removeAll { ["-ldSignedOut", "YES", "-accountLanguage", "none", "-AppleLanguages", "(en)", "-chosenLanguage", "en"].contains($0) }
        app.launch()
        XCTAssertTrue(app.tabBars.buttons[ta["Me"]].waitForExistence(timeout: 15), app.debugDescription)
        app.tabBars.buttons[ta["Me"]].tap()
        app.buttons[ta["Settings"]].tap()
        let row = { (title: String) in app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch }
        for _ in 0..<4 where !row(ta["Language"]).isHittable { app.swipeUp(velocity: .slow) }
        row(ta["Language"]).tap()
        app.buttons["සිංහල"].tap()
        XCTAssertTrue(app.navigationBars[si["Language"]].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["English"].tap()
        XCTAssertTrue(app.navigationBars["Language"].waitForExistence(timeout: 3), app.debugDescription)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Matching"].waitForExistence(timeout: 3), app.debugDescription)
        snap(app, "back-to-english")
        app.buttons["Sign out"].firstMatch.tap(withScrolling: app)
        XCTAssertTrue(app.staticTexts["Meet your match,\nthen meet the family."].waitForExistence(timeout: 5), app.debugDescription)
    }

    @MainActor
    func testPagesInTamil() async throws { try await walk("ta") }

    @MainActor
    func testPagesInSinhala() async throws { try await walk("si") }

    /// The language everyone starts with: English, but the horoscope words are
    /// in Tamil. New profiles have it on the server without choosing.
    @MainActor
    func testMultilingual() async throws {
        let (me, man, _) = try await matched("uitest\(Int(Date().timeIntervalSince1970))m")
        for person in [me, man] { try await person.addBirth() }
        let app = launch(signedOut: true)
        signIn(app, me.name)
        let has = { (text: String) in app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
        func assertNoLatinWords(_ page: String) {
            sleep(1)
            snap(app, "mul-" + page)
            let labels = app.debugDescription.matches(of: /label: '([^\n]*?)'(?:,|\n)/).map { String($0.1) }
            let words = /(?i)\b(vakya|thirukanitham|poruthams?|nakshatram|navamsam|lagnam|dosham|sevvai|rasi|porondam)\b/
            XCTAssertEqual(labels.filter { $0.contains(words) }, [], "in Latin letters on \(page)")
        }
        XCTAssertTrue(app.tabBars.buttons["Horoscope"].waitForExistence(timeout: 15), app.debugDescription)
        app.tabBars.buttons["Horoscope"].tap()
        XCTAssertTrue(app.navigationBars["Horoscope"].waitForExistence(timeout: 5))
        assertNoLatinWords("matches")
        app.buttons["My chart"].tap()
        XCTAssertTrue(has("Birth details").waitForExistence(timeout: 5))
        for i in 0..<5 {
            assertNoLatinWords("horoscope\(i)")
            if i == 0 { XCTAssertTrue(has("திருக்கணிதம்").exists, app.debugDescription) }
            app.swipeUp()
        }
        app.tabBars.buttons["Inbox"].tap()
        let row = { (title: String) in app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch }
        XCTAssertTrue(row("Arun Secret").waitForExistence(timeout: 10))
        row("Arun Secret").tap()
        row("Arun Secret").tap()
        XCTAssertTrue(row("Compatibility").waitForExistence(timeout: 10), app.debugDescription)
        assertNoLatinWords("person")
        row("Compatibility").tap()
        let system = app.buttons.matching(NSPredicate(format: "label ENDSWITH '/10'")).firstMatch
        XCTAssertTrue(system.waitForExistence(timeout: 10), app.debugDescription)
        assertNoLatinWords("fitsummary")
        system.tap()
        XCTAssertTrue(has("பொருத்த").waitForExistence(timeout: 10), app.debugDescription)
        assertNoLatinWords("fit")
        app.swipeUp()
        assertNoLatinWords("fit2")
        app.terminate()

        // After a restart it is still chosen, and English is only English.
        app.launchArguments.removeAll { ["-ldSignedOut", "YES", "-accountLanguage", "none", "-AppleLanguages", "(en)", "-chosenLanguage", "en"].contains($0) }
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Me"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Me"].tap()
        XCTAssertTrue(app.buttons["My horoscope, புனர்பூசம்"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Settings"].tap()
        for _ in 0..<4 where !row("Language").isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(row("Language").label.contains("Multilingual"), row("Language").label)
        row("Language").tap()
        sleep(1)
        snap(app, "mul-choices")
        app.buttons["English"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["My horoscope, Punarpoosam"].waitForExistence(timeout: 5), app.debugDescription)
    }

    /// Every page of the app, for someone with a match and a chat.
    @MainActor
    private func walk(_ language: String) async throws {
        let t = try Texts(language)
        let base = "uitest\(Int(Date().timeIntervalSince1970))\(language)"
        let (me, man, chat) = try await matched(base)
        for person in [me, man] { try await person.addBirth() }
        try await man.call("POST", "conversations/\(chat)/messages", ["client_id": UUID().uuidString, "body": "வணக்கம்"])
        try await me.call("PUT", "me/settings", ["language": language, "visible_to": "everyone", "paused": false,
                                                 "notify_interests": true, "notify_messages": true])
        let app = launch(signedOut: true)
        signIn(app, me.name)
        let tab = { (name: String) in app.tabBars.buttons[t[name]] }
        let row = { (title: String) in app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", t[title])).firstMatch }
        let back = { app.navigationBars.buttons.firstMatch.tap() }
        let settle = { _ = app.wait(for: .notRunning, timeout: 1) }
        XCTAssertTrue(tab("Inbox").waitForExistence(timeout: 15), app.debugDescription)
        settle()
        assertNoEnglish(app, t, "feed")
        app.buttons[t["Discover"]].tap()
        settle()
        settle()
        assertNoEnglish(app, t, "discover")
        back()

        tab("Inbox").tap()
        let thread = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Arun Secret'")).firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 10), app.debugDescription)
        assertNoEnglish(app, t, "inbox")
        row("Activity").tap()
        settle()
        assertNoEnglish(app, t, "activity")
        back()
        thread.tap()
        XCTAssertTrue(app.descendants(matching: .any)["composer"].firstMatch.waitForExistence(timeout: 5))
        settle()
        assertNoEnglish(app, t, "chat")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Arun Secret'")).firstMatch.tap()
        let fit = row("Compatibility")
        XCTAssertTrue(fit.waitForExistence(timeout: 10), app.debugDescription)
        settle()
        assertNoEnglish(app, t, "person")
        fit.tap()
        settle()
        assertNoEnglish(app, t, "fit")
        app.buttons.matching(NSPredicate(format: "label ENDSWITH '/10'")).firstMatch.tap()
        settle()
        assertNoEnglish(app, t, "fitsystem")
        app.swipeUp()
        settle()
        assertNoEnglish(app, t, "fit2")
        app.terminate()

        app.launchArguments.removeAll { ["-ldSignedOut", "YES"].contains($0) }
        app.launch()
        XCTAssertTrue(tab("Horoscope").waitForExistence(timeout: 15), app.debugDescription)
        tab("Horoscope").tap()
        settle()
        assertNoEnglish(app, t, "matches")
        app.buttons[t["My chart"]].tap()
        settle()
        for i in 0..<5 {
            assertNoEnglish(app, t, "horoscope\(i)")
            app.swipeUp()
        }
        tab("Me").tap()
        settle()
        assertNoEnglish(app, t, "me")
        app.buttons[t["Likes"]].tap()
        settle()
        assertNoEnglish(app, t, "likes")
        app.buttons[t["Saved posts"]].tap()
        settle()
        assertNoEnglish(app, t, "saved")
        row("Edit profile").tap()
        settle()
        assertNoEnglish(app, t, "edit")
        app.swipeUp()
        assertNoEnglish(app, t, "edit2")
        back()
        app.buttons[t["Settings"]].tap()
        settle()
        for i in 0..<4 {
            assertNoEnglish(app, t, "settings\(i)")
            app.swipeUp()
        }
        for title in ["Help", "Safety tips", "Download my data", "Report history", "Drafts", "Hidden words", "Blocked accounts", "Activity status", "Who can send me interests", "Match preferences", "Plan"] {
            for _ in 0..<12 where !row(title).isInClear {
                if ["Drafts", "Hidden words", "Blocked accounts", "Activity status", "Who can send me interests", "Match preferences", "Plan"].contains(title) { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
            }
            row(title).tap()
            settle()
            XCTAssertFalse(app.navigationBars[t["Settings"]].exists && title != "Plan", "\(title) did not open")
            assertNoEnglish(app, t, title.replacingOccurrences(of: " ", with: "-"))
            if title != "Plan" { back() }
        }
    }
}

extension XCUIElement {
    /// Can be tapped, and is not half under the title or the tab bar.
    @MainActor
    var isInClear: Bool { exists && isHittable && frame.minY > 125 && frame.maxY < 780 }
}

private extension XCUIElement {
    @MainActor
    func tap(withScrolling app: XCUIApplication) {
        for _ in 0..<8 where !isHittable { app.swipeUp() }
        tap()
    }
}
