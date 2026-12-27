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
        app.launchArguments = ["--ui-tests","--reset-language","-AppleLanguages","("+language+")","-AppleLocale",language == "de" ? "de_DE" : "en_US"]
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
        XCTAssertEqual(XCTWaiter.wait(for:[updated],timeout:35),.completed,file:file,line:line)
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

    func testLiveLanguageSwitch() {
        let app = launch("en",sample:true)
        let mailbox = app.buttons["account-menu"].firstMatch
        XCTAssertTrue(mailbox.waitForExistence(timeout:15))
        mailbox.tap()
        let settings = app.buttons["open-settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout:10))
        settings.tap()
        let link = app.descendants(matching:.any)["language-settings"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout:10))
        link.tap()
        let german = app.buttons["language-de"].firstMatch
        XCTAssertTrue(german.waitForExistence(timeout:10))
        XCTAssertTrue(app.searchFields.firstMatch.exists)
        snapshot("languages")
        german.tap()
        let title = app.descendants(matching:.any)["Einstellungen"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout:15))
        let done = app.buttons["settings-done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout:10))
        XCTAssertEqual(done.label,"Fertig")
        snapshot("settings-de")
        done.tap()
        let refresh = app.buttons["refresh-mail"].firstMatch
        XCTAssertTrue(refresh.waitForExistence(timeout:10))
        XCTAssertEqual(refresh.label,"Aktualisieren")
        snapshot("mail-de")
        app.terminate()
        app.launchArguments.removeAll { $0 == "--reset-language" }
        app.launch()
        XCTAssertTrue(refresh.waitForExistence(timeout:15))
        XCTAssertEqual(refresh.label,"Aktualisieren")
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
        snapshot("switcher")
        personal.tap()
        let subject = app.descendants(matching:.any)["letter-home0"].firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout:6))
        XCTAssertFalse(work.exists)
        let refresh = app.buttons["refresh-mail"].firstMatch
        XCTAssertTrue(refresh.waitForExistence(timeout:10))
        refresh.tap()
        XCTAssertTrue(subject.waitForExistence(timeout:10))
        snapshot("account")
        menu.tap()
        let sent = app.buttons["open-sent"].firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout:10))
        sent.tap()
        let empty = app.buttons["empty-refresh"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout:10))
        XCTAssertFalse(subject.exists)
        refresh.tap()
        XCTAssertTrue(empty.waitForExistence(timeout:10))
        snapshot("sent")
        menu.tap()
        XCTAssertTrue(personal.waitForExistence(timeout:10))
        personal.tap()
        XCTAssertTrue(subject.waitForExistence(timeout:10))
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

    func testAppearanceAndHTML() {
        let app = launch("en",sample:true)
        let menu = app.buttons["account-menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout:25))
        menu.tap()
        let settings = app.buttons["open-settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout:15))
        settings.tap()
        let appearance = app.descendants(matching:.any)["appearance-settings"].firstMatch
        XCTAssertTrue(appearance.waitForExistence(timeout:15))
        appearance.tap()
        let dark = app.buttons["appearance-dark"].firstMatch
        XCTAssertTrue(dark.waitForExistence(timeout:15))
        dark.tap()
        let selected = XCTNSPredicateExpectation(predicate:NSPredicate(format:"isSelected == true"),object:dark)
        XCTAssertEqual(XCTWaiter.wait(for:[selected],timeout:15),.completed)
        snapshot("appearance")
        app.terminate()
        app.launchArguments.removeAll { $0 == "--reset-language" }
        app.launch()
        let row = app.descendants(matching:.any)["letter-studio0"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:25))
        snapshot("inbox-dark")
        row.tap()
        let agenda = app.links["Review agenda"].firstMatch
        XCTAssertTrue(agenda.waitForExistence(timeout:25))
        snapshot("formatted")
        agenda.tap()
        let cancel = app.alerts.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout:12))
        snapshot("link-confirm")
        cancel.tap()
        let details = app.buttons["recipient-details"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout:15))
        details.tap()
        snapshot("recipients")
        app.buttons["message-more"].firstMatch.tap()
        let change = app.buttons["change-format"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout:12))
        change.tap()
        XCTAssertTrue(app.staticTexts["plain-mail"].firstMatch.waitForExistence(timeout:15))
        app.terminate()
    }

    func testAutomaticServerSelection() {
        let app = launch("en")
        let field = app.textFields["email"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:25))
        field.tap()
        let tutorial = app.buttons["Continue"].firstMatch
        if tutorial.waitForExistence(timeout:4) && tutorial.isHittable { tutorial.tap() }
        field.typeText("alex@example.test")
        assertEntry(field,equals:"alex@example.test")
        app.staticTexts["Add your mailbox"].firstMatch.tap()
        let result = app.buttons["use-imap"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout:20))
        snapshot("discovery")
        result.tap()
        let host = app.textFields["host"].firstMatch
        XCTAssertTrue(host.waitForExistence(timeout:12))
        assertEntry(host,equals:"imap.example.test")
        assertEntry(app.textFields["smtpHost"].firstMatch,equals:"smtp.example.test")
        snapshot("review-servers")
        app.terminate()
    }
}
