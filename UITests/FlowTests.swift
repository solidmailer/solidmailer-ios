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
        app.launch()
        return app
    }

    func testGermanSetup() {
        let app = launch("de")
        XCTAssertTrue(app.staticTexts["Postfach hinzufügen"].waitForExistence(timeout:12))
        XCTAssertTrue(app.textFields["email"].exists)
        XCTAssertTrue(app.secureTextFields["password"].exists)
        snapshot("setup-de")
        app.terminate()
    }

    func testLargeTextSetup() {
        let app = launch("de",large:true)
        XCTAssertTrue(app.staticTexts["Postfach hinzufügen"].waitForExistence(timeout:15))
        XCTAssertTrue(app.textFields["email"].exists)
        snapshot("setup-large-de")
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
        // The first keyboard activation on a new simulator can block accessibility queries.
        XCTAssertTrue(send.waitForExistence(timeout:30))
        snapshot("reply")
        send.tap()
        XCTAssertTrue(app.staticTexts["notice"].firstMatch.waitForExistence(timeout:6))
        app.terminate()
    }
}
