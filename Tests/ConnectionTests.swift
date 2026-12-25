#if LOCAL_MAIL_TESTS
import XCTest
@testable import SolidMailer

final class ConnectionTests: XCTestCase {
    func testJMAP() async throws { try await exercise(.jmap, port:18443) }
    func testIMAP() async throws { try await exercise(.imap, port:18993) }
    func testPOP() async throws { try await exercise(.pop, port:18995) }

    func testJMAPRejectsRedirectAndOversizedResponseBeforeReading() async throws {
        let a = Account(email:"alex@example.test",incoming:Endpoint(host:"127.0.0.1",port:18443))
        let client = MailService.connect(a,Credentials(password:"local-test-only"))
        let id = MessageID(location:Location(account:a.id,folder:"inbox"),remote:"1")
        for (blob, expected) in [("oversize",MailIssue.size),("redirect",MailIssue.server)] {
            do {
                _ = try await client.read(Letter(id:id,blob:blob))
                XCTFail("Accepted invalid download")
            } catch { XCTAssertEqual(error as? MailIssue,expected) }
        }
    }

    @MainActor func testAddRestoreAndRemove() async throws {
        let vault = Vault(directory:URL.temporaryDirectory.appending(path:UUID().uuidString))
        let account = Account(email:"alex@example.test",incoming:Endpoint(host:"127.0.0.1",port:18443))
        defer {
            try? Keychain.remove(account.id)
            try? FileManager.default.removeItem(at:vault.directory)
        }
        let store = MailStore(vault:vault)
        do {
            try await store.add(account,credentials:Credentials(password:"wrong"))
            XCTFail("An invalid login must fail")
        } catch { XCTAssertEqual(error as? MailIssue,.login) }
        XCTAssertThrowsError(try Keychain.read(account.id))
        XCTAssertTrue(store.data.accounts.isEmpty)
        let valid = Credentials(password:"local-test-only")
        try await store.add(account,credentials:valid)
        let restored = MailStore(vault:vault)
        XCTAssertEqual(restored.messages.first?.subject,"Local mail")
        XCTAssertEqual(try Keychain.read(account.id),valid)
        try restored.remove(account.id)
        XCTAssertThrowsError(try Keychain.read(account.id))
        XCTAssertTrue(MailStore(vault:vault).data.accounts.isEmpty)
    }

    private func exercise(_ kind: MailKind, port: Int) async throws {
        let a = Account(email:"alex@example.test",kind:kind,incoming:Endpoint(host:"127.0.0.1",port:port),
                        smtp:Endpoint(host:"127.0.0.1",port:18465))
        let client = MailService.connect(a,Credentials(password:"local-test-only"))
        let boxes = try await client.folders()
        let inbox = try XCTUnwrap(boxes.first(where:{ $0.role == .inbox }))
        try await client.verifySending()
        let page = try await client.page(Location(account:a.id,folder:inbox.id),offset:0)
        let item = try XCTUnwrap(page.items.first)
        XCTAssertEqual(item.subject,"Local mail")
        let content = try await client.read(item)
        XCTAssertTrue(content.text.contains("Delivered in the simulator."))
        if kind != .pop { try await client.change(item,.seen(true)) }
        let part = Attachment(name:"Test.txt",type:"text/plain",data:Data("attached".utf8))
        let draft = Draft(account:a.id,to:"sam@example.test",bcc:"hidden@example.test",subject:"Example",body:"Body",files:[part])
        try await client.send(draft.delivery(from:a),folders:boxes)
        if kind == .imap {
            do {
                try await client.send(draft.delivery(from:a),folders:[inbox])
                XCTFail("Expected a warning about the missing Sent copy")
            } catch { XCTAssertEqual(error as? MailIssue,.sentCopy) }
        }
    }
}
#endif
