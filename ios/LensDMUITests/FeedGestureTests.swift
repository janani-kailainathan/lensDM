import XCTest

/// Drives the real app in the simulator to check the feed's gestures and the
/// main flows work, not just render. Runs on mock data.
@MainActor
final class FeedGestureTests: XCTestCase {
    private func launch(_ screen: String = "feed", waitForFeed: Bool = true) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-chosenLanguage", "en", "-ldScreen", screen]
        app.launch()
        if waitForFeed {
            XCTAssertTrue(app.buttons["@amaya.cooks"].waitForExistence(timeout: 5), "feed did not load")
        }
        return app
    }

    /// A point on the media, away from the caption and the action rail.
    private func surface(_ app: XCUIApplication) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4))
    }

    func testSwipeUpAndDownChangesPost() {
        let app = launch()
        surface(app).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.1)))
        XCTAssertTrue(app.buttons["@ruwan.lens"].waitForHittable(), "swipe up did not move to the next post")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.7)))
        XCTAssertTrue(app.buttons["@amaya.cooks"].firstMatch.waitForHittable(), "swipe down did not go back")
    }

    func testTapPausesAndResumes() {
        let app = launch()
        surface(app).tap()
        XCTAssertTrue(app.images["Paused"].waitForExistence(timeout: 2), "tap did not pause")
        sleep(1)
        surface(app).tap()
        XCTAssertTrue(app.images["Paused"].waitForNonExistence(timeout: 2), "second tap did not resume")
    }

    func testDoubleTapLikes() {
        let app = launch()
        XCTAssertTrue(app.buttons["Like"].firstMatch.exists)
        surface(app).doubleTap()
        XCTAssertTrue(app.buttons["Reacted Love"].firstMatch.waitForExistence(timeout: 2), "double-tap did not like")
        XCTAssertFalse(app.images["Paused"].exists, "double-tap should not pause")
    }

    func testHoldHeartOffersReactions() {
        let app = launch()
        app.buttons["Like"].firstMatch.press(forDuration: 0.8)
        let wow = app.buttons["Wow"]
        XCTAssertTrue(wow.waitForExistence(timeout: 2), "holding the heart did not open the picker")
        wow.tap()
        XCTAssertTrue(app.buttons["Reacted Wow"].firstMatch.waitForExistence(timeout: 2))
    }

    func testSwipeLeftOpensProfile() {
        let app = launch()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.4)))
        XCTAssertTrue(app.buttons["Back"].waitForHittable(), "swipe left did not open the profile")
        XCTAssertTrue(app.staticTexts["Amaya Perera"].firstMatch.exists)
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["@amaya.cooks"].firstMatch.waitForHittable())
    }

    func testPhotoCarouselPagesSideways() {
        let app = launch()
        surface(app).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.1)))
        XCTAssertTrue(app.staticTexts["1/5"].waitForExistence(timeout: 3))
        surface(app).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.4)))
        XCTAssertTrue(app.staticTexts["2/5"].waitForExistence(timeout: 2), "sideways swipe did not change photo")
        XCTAssertFalse(app.buttons["Back"].isHittable, "a photo swipe should not open the profile")
    }

    /// The match button on the rail, for people who fit the preference.
    private func matchButtons(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Match' AND label CONTAINS 'percent'"))
    }

    func testMatchButtonOpensReport() {
        let app = launch()
        matchButtons(app).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["You & Amaya"].waitForExistence(timeout: 2))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Porondam'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["All 10 factors"].waitForExistence(timeout: 2), "system detail did not open")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        // The one in front; the ring on the post behind has the same name.
        app.buttons.matching(NSPredicate(format: "label == 'Send interest'")).allElementsBoundByIndex.first { $0.isHittable }!.tap()
        XCTAssertTrue(app.buttons["Interest sent"].firstMatch.waitForExistence(timeout: 2))
    }

    func testAddComment() {
        let app = launch()
        app.buttons["Comments"].firstMatch.tap()
        let field = app.textFields["Add a comment…"]
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        field.tap()
        field.typeText("Lovely recipe\n")
        XCTAssertTrue(app.staticTexts["Lovely recipe"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["1,205 comments"].exists)
    }

    func testBlindDateCall() {
        let app = launch()
        app.buttons["Blind date"].tap()
        app.buttons["Start a blind date"].tap()
        XCTAssertTrue(app.staticTexts["Finding a good match…"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["Next person"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '% match'")).firstMatch
                        .waitForExistence(timeout: 4), "call did not connect")
        snap(app, "blind-date-call")
        app.buttons["End blind date"].tap()
        XCTAssertTrue(app.staticTexts["Blind date ended"].waitForExistence(timeout: 2))
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Start a blind date"].waitForExistence(timeout: 2))
    }

    func testCaptionOpensOnTap() {
        let app = launch()
        app.buttons["@amaya.cooks"].tap()
        XCTAssertTrue(app.staticTexts["#srilankanfood"].waitForExistence(timeout: 2), "caption did not open")
    }

    func testTabsAndChat() {
        let app = launch()
        app.tabBars.buttons["Inbox"].tap()
        XCTAssertTrue(app.staticTexts["Dilan"].waitForExistence(timeout: 3))
        app.staticTexts["Dilan"].tap()
        let field = app.descendants(matching: .any).matching(identifier: "composer").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        field.tap()
        field.typeText("On my way\n")
        XCTAssertTrue(app.staticTexts["On my way"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["Told you. Number three is even better."].waitForExistence(timeout: 4),
                      "no reply arrived")
    }

    func testAssistantReplies() {
        let app = launch()
        app.tabBars.buttons["LDM"].tap()
        let field = app.descendants(matching: .any).matching(identifier: "ldm-composer").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        field.tap()
        field.typeText("Who is my best match?\n")
        XCTAssertTrue(app.staticTexts["Who is my best match?"].waitForExistence(timeout: 2))
        let reply = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Nethmi is your strongest match'")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 4), "assistant did not reply")
        snap(app, "assistant-reply")
    }

    func testAcceptInterestOpensChat() {
        let app = launch()
        app.tabBars.buttons["Inbox"].tap()
        XCTAssertTrue(app.buttons["Accept"].firstMatch.waitForExistence(timeout: 3), "interests should be at the top")
        app.buttons["Accept"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Interest accepted"].waitForExistence(timeout: 2), "no celebration")
        snap(app, "celebration")
        XCTAssertTrue(app.buttons["Say hello 👋"].waitForExistence(timeout: 5), "accepting should open the chat")
        snap(app, "new-chat")
    }

    func testProfileSendInterest() {
        // A profile is pushed over the feed, so don't wait for the feed.
        let app = launch("profile", waitForFeed: false)
        let send = app.buttons["Send interest"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 3))
        send.tap()
        XCTAssertTrue(app.buttons["Interest sent"].firstMatch.waitForExistence(timeout: 2))
    }

    func testOnlyPreferredPeopleGetMatchScores() {
        let app = launch()
        XCTAssertTrue(matchButtons(app).firstMatch.exists, "Amaya (a bride) should have a score")
        surface(app).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.1)))
        XCTAssertTrue(app.buttons["@ruwan.lens"].waitForHittable())
        XCTAssertFalse(matchButtons(app).allElementsBoundByIndex.contains { $0.isHittable },
                       "Ruwan (a groom) should have no score for someone looking for a bride")
    }

    func testHoroscopeSystemsShowTheirSections() {
        let app = launch("mehoroscope", waitForFeed: false)
        XCTAssertTrue(app.staticTexts["Birth details"].waitForExistence(timeout: 3))
        snap(app, "horo-1")
        for i in 2...7 {
            app.swipeUp()
            snap(app, "horo-\(i)")
        }
        let tamil = app.buttons["Thirukanitham"]
        for _ in 0..<8 where !(tamil.exists && tamil.isHittable) { app.swipeDown() }
        XCTAssertTrue(tamil.waitForHittable(), "system cards missing")
        XCTAssertTrue(tamil.isSelected)
        XCTAssertTrue(app.staticTexts["Rasi & navamsam"].exists, "Tamil section missing")
        tamil.tap()
        XCTAssertFalse(tamil.isSelected)
        XCTAssertFalse(app.staticTexts["Rasi & navamsam"].waitForExistence(timeout: 1), "Tamil section should hide")
        for name in ["Porondam", "Astrology", "Numerology"] { app.buttons[name].tap() }
        XCTAssertTrue(app.buttons["Numerology"].isSelected, "the last system stays on")
    }

    func testLookingForGroomMovesMatchChips() {
        let app = launch("medetails", waitForFeed: false)
        XCTAssertTrue(app.staticTexts["Not verified yet"].waitForExistence(timeout: 3))
        snap(app, "form-top")
        app.swipeUp()
        snap(app, "form-middle")
        let groom = app.buttons["Groom"]
        for _ in 0..<6 where !(groom.exists && groom.isHittable) { app.swipeUp() }
        XCTAssertTrue(groom.waitForHittable(), "Looking for choices missing")
        snap(app, "form-bottom")
        groom.tap()
        XCTAssertTrue(groom.isSelected, "Groom should be selected")
        // Edit Profile hides the tab bar, as in the design: go back first.
        app.buttons["Back"].firstMatch.tap()
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(app.buttons["@amaya.cooks"].waitForHittable())
        surface(app).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.1)))
        XCTAssertTrue(app.buttons["@ruwan.lens"].waitForHittable())
        XCTAssertTrue(matchButtons(app).allElementsBoundByIndex.contains { $0.isHittable },
                      "Ruwan (a groom) should get a score when looking for a groom")
    }

    func testInterestedInMeList() {
        let app = launch("me", waitForFeed: false)
        let stat = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Interested in me'")).firstMatch
        XCTAssertTrue(stat.waitForExistence(timeout: 3))
        stat.tap()
        XCTAssertTrue(app.buttons["Accept"].firstMatch.waitForExistence(timeout: 2), "interests list did not open")
        let people = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '@'"))
        XCTAssertTrue(people.firstMatch.exists, "usernames have no @")
        snap(app, "people")
        let count = people.count
        app.searchFields.firstMatch.tap()
        app.typeText("@")
        XCTAssertEqual(people.count, count, "a typed @ finds nobody")
        app.typeText("zz")
        XCTAssertTrue(people.firstMatch.waitForNonExistence(timeout: 2))
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "\n")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'My interests'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Send an interest from someone's profile or the feed."].waitForExistence(timeout: 2))
    }

    func testCameraTextTool() {
        let app = launch("create", waitForFeed: false)
        let aa = app.buttons["Add text"]
        XCTAssertTrue(aa.waitForExistence(timeout: 3))
        aa.tap()
        app.typeText("Sunday")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Text: Sunday'"))
                        .firstMatch.waitForExistence(timeout: 2), "text was not placed")
        app.buttons["Filters"].tap()
        let mono = app.buttons["Mono"] // past the edge of the row at first
        XCTAssertTrue(mono.waitForExistence(timeout: 2))
        let row = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 300, dy: mono.frame.midY))
        row.press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: -200, dy: 0)))
        mono.tap()
        XCTAssertTrue(app.buttons["Filters, Mono"].waitForExistence(timeout: 2))
    }

    func testDiscoverShowsMatches() {
        let app = launch("discover", waitForFeed: false)
        XCTAssertTrue(app.staticTexts["Matches for you"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'percent match'")).firstMatch.exists)
        snap(app, "discover")
    }

    func testOnboardingToFeed() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-chosenLanguage", "en", "-ldScreen", "welcome"]
        app.launch()
        app.buttons["Continue with phone number"].tap()
        let phone = app.textFields["Phone number"]
        XCTAssertTrue(phone.waitForExistence(timeout: 2))
        phone.typeText("771234567")
        app.buttons["Send code"].tap()
        let code = app.textFields["6-digit code"]
        XCTAssertTrue(code.waitForExistence(timeout: 2))
        code.typeText("123456")
        XCTAssertTrue(app.staticTexts["Your language"].waitForExistence(timeout: 3), "code did not sign in")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["About you"].waitForExistence(timeout: 2))
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["Your horoscope"].waitForExistence(timeout: 2))
        app.buttons["Add later"].tap()
        XCTAssertTrue(app.staticTexts["Get verified"].waitForExistence(timeout: 2))
        app.buttons["Do this later"].tap()
        XCTAssertTrue(app.staticTexts["What do you enjoy?"].waitForExistence(timeout: 2))
        app.buttons["Dance"].tap()
        app.buttons["Start exploring"].tap()
        XCTAssertTrue(app.buttons["@amaya.cooks"].waitForExistence(timeout: 3))
    }

    /// Welcome keeps only the phone button; everything else is in the
    /// "Other sign-in options" sheet, including looking around first.
    func testOtherSignInOptionsSheet() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-chosenLanguage", "en", "-ldScreen", "welcome"]
        app.launch()
        XCTAssertTrue(app.buttons["Continue with phone number"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Sign in with Apple"].exists)
        app.buttons["Other sign-in options"].tap()
        for name in ["Sign in with Apple", "Continue with Google", "Continue with Facebook", "Continue with Instagram"] {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 2), "\(name) missing from the sheet")
        }
        snap(app, "other-sign-in-options")
        app.buttons["Look around first"].tap()
        XCTAssertTrue(app.buttons["@amaya.cooks"].waitForExistence(timeout: 3), "looking around did not open the feed")
    }
}

extension XCTestCase {
    func snap(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}

extension XCUIElement {
    func waitForHittable(timeout: TimeInterval = 3) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if exists && isHittable { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return false
    }
}
