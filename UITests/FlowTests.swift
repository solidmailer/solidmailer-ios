import XCTest

@MainActor
final class FlowTests: XCTestCase {
    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func launch(_ language: String, sample: Bool = false, large: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","("+language+")","-AppleLocale",language == "de" ? "de_DE" : "en_US"]
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryXXXL"] }
        if sample { app.launchArguments.append("--sample-inboxes") }
        else { app.launchArguments += ["--test-setup","--reset-test-setup"] }
        app.launch()
        return app
    }

    func testGermanSetup() {
        let app = launch("de")
        XCTAssertTrue(app.staticTexts["Postfach hinzufügen"].waitForExistence(timeout:12))
        XCTAssertTrue(app.textFields["email"].exists)
        XCTAssertTrue(app.secureTextFields["password"].exists)
        let toggle = app.buttons["password-visibility"].firstMatch
        XCTAssertTrue(toggle.exists)
        XCTAssertEqual(toggle.label,"Passwort anzeigen")
        snapshot("setup-de")
        toggle.tap()
        let visible = app.textFields["password"].firstMatch
        XCTAssertTrue(visible.waitForExistence(timeout:8))
        XCTAssertEqual(toggle.label,"Passwort ausblenden")
        toggle.tap()
        XCTAssertTrue(app.secureTextFields["password"].waitForExistence(timeout:8))
        app.terminate()
    }

    func testLargeTextSetup() {
        let app = launch("de",large:true)
        XCTAssertTrue(app.staticTexts["Postfach hinzufügen"].waitForExistence(timeout:15))
        XCTAssertTrue(app.textFields["email"].exists)
        snapshot("setup-large-de")
        app.terminate()
    }

    private func assertEntry(_ field: XCUIElement, equals expected: String,
                             file: StaticString = #filePath,line: UInt = #line) {
        // Remote simulators can finish typing after typeText returns.
        let match = NSPredicate(format:"value == %@",expected)
        let updated = XCTNSPredicateExpectation(predicate:match,object:field)
        XCTAssertEqual(XCTWaiter.wait(for:[updated],timeout:15),.completed,file:file,line:line)
    }

    func testPasswordRoundTripAndKeyboardDismissal() {
        let app = launch("en")
        let toggle = app.buttons["password-visibility"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout:15))
        toggle.tap()
        let field = app.textFields["password"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:8))
        field.tap()
        let keyboard = app.keyboards.firstMatch
        // A fresh simulator may present the system typing tutorial above its keys.
        let tutorial = app.buttons["Continue"].firstMatch
        if tutorial.waitForExistence(timeout:5) && tutorial.isHittable { tutorial.tap() }
        field.typeText("sample123")
        assertEntry(field,equals:"sample123")
        let keyboardWasVisible = keyboard.exists
        app.staticTexts["Add your mailbox"].firstMatch.tap()
        if keyboardWasVisible {
            let hidden = NSPredicate(format:"exists == false")
            let dismissed = XCTNSPredicateExpectation(predicate:hidden,object:keyboard)
            XCTAssertEqual(XCTWaiter.wait(for:[dismissed],timeout:8),.completed)
        }
        toggle.tap()
        XCTAssertTrue(app.secureTextFields["password"].waitForExistence(timeout:8))
        toggle.tap()
        XCTAssertTrue(field.waitForExistence(timeout:8))
        assertEntry(field,equals:"sample123")
        app.terminate()
        app.launchArguments.removeAll { $0 == "--reset-test-setup" }
        app.launch()
        XCTAssertTrue(app.secureTextFields["password"].waitForExistence(timeout:15))
        toggle.tap()
        XCTAssertTrue(field.waitForExistence(timeout:8))
        assertEntry(field,equals:"sample123")
        app.terminate()
    }

    func testSwitchAndReply() {
        let app = launch("en",sample:true)
        let menu = app.buttons["account-menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout:12))
        let work = app.descendants(matching:.any)["letter-studio0"].firstMatch
        XCTAssertTrue(work.waitForExistence(timeout:8))
        snapshot("all-inboxes")
        menu.tap()
        let personal = app.buttons["switch-home@example.test"].firstMatch
        XCTAssertTrue(personal.waitForExistence(timeout:6))
        personal.tap()
        let subject = app.descendants(matching:.any)["letter-home0"].firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout:6))
        XCTAssertFalse(work.exists)
        snapshot("account")
        subject.tap()
        let reply = app.buttons["reply"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout:8))
        snapshot("reader")
        reply.tap()
        let send = app.buttons["send"].firstMatch
        // The iPad sheet moves up when its keyboard appears. Resolve the Send
        // button after that move, including on a freshly booted simulator.
        _ = app.keyboards.firstMatch.waitForExistence(timeout:15)
        XCTAssertTrue(send.waitForExistence(timeout:30))
        XCTAssertTrue(send.isHittable)
        snapshot("reply")
        send.tap()
        XCTAssertTrue(app.staticTexts["notice"].firstMatch.waitForExistence(timeout:6))
        app.terminate()
    }
}
