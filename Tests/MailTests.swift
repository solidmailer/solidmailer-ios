import XCTest
@testable import SolidMailer

final class MailTests: XCTestCase {
    func testPlainTextMIME() {
        let message = SMMail.parse(Data("Subject: Hello\r\n\r\nWelcome\r\n".utf8))
        XCTAssertEqual(message["subject"] as? String, "Hello")
        XCTAssertTrue((message["text"] as? String)?.contains("Welcome") == true)
    }
}
