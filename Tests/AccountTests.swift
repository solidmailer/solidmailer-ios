import XCTest
@testable import SolidMailer

final class AccountTests: XCTestCase {
    let owner = Account(email:"alex@example.test", incoming:Endpoint(host:"mail.example.test"))

    func testAddressAndHosts() throws {
        XCTAssertTrue(Address.valid("maria+ios@example.test"))
        XCTAssertFalse(Address.valid("a@example.test\r\nBcc: other@example.test"))
        XCTAssertThrowsError(try Address.list("a@example.test, bad"))
        for host in ["https://example.test","mail.test/path","a@b.test","x..com","a:test",""] {
            XCTAssertFalse(Endpoint(host: host).valid)
        }
        XCTAssertThrowsError(try owner.validated(Credentials()))
        XCTAssertThrowsError(try owner.validated(Credentials(password:"secret\r\nNOOP")))
    }

    func testOriginBoundary() throws {
        for url in ["http://mail.example.test", "https://mail.example.test.evil.test",
                    "https://mail.example.test:8443", "https://user@mail.example.test"] {
            XCTAssertThrowsError(try JMAPSession.checked(url, for:owner.incoming))
        }
        let doc: Fields = ["primaryAccounts":["urn:ietf:params:jmap:mail":"local"],
                           "apiUrl":"https://mail.example.test/jmap",
                           "downloadUrl":"https://mail.example.test/d/{accountId}/{blobId}/{name}"]
        let session = try JMAPSession(document:doc, endpoint:owner.incoming)
        XCTAssertEqual(try session.transfer(session.download,blob:"b").absoluteString,
                       "https://mail.example.test/d/local/b/message.eml")
    }

    func testMessageIdentitySurvivesAccountSwitch() throws {
        let wire: Fields = ["id":"1","blobId":"b","subject":"Update","keywords":["$seen":true,"$flagged":true]]
        let a = try JMAP.letter(wire, at:Location(account:owner.id,folder:"inbox"))
        let b = try JMAP.letter(wire, at:Location(account:UUID(),folder:"inbox"))
        XCTAssertNotEqual(a.id,b.id)
        XCTAssertTrue(a.seen && a.starred)
    }

    func testBlindCopyOnlyInEnvelope() throws {
        let draft = Draft(account:owner.id,to:"one@example.test",bcc:"secret@example.test",subject:"Grüße",body:"Hallo")
        let mail = try draft.delivery(from:owner)
        XCTAssertEqual(mail.recipients.count,2)
        XCTAssertThrowsError(try draft.delivery(from:Account()))
        let data = try XCTUnwrap(SMMail.encode(mail.fields))
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("secret@example.test"))
        XCTAssertEqual(SMMail.parse(data)["subject"] as? String,"Grüße")
    }
}
