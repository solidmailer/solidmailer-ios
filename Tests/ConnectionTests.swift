#if LOCAL_MAIL_TESTS
import XCTest
@testable import SolidMailer

final class ConnectionTests: XCTestCase {
    func testJMAP() async throws { try await exercise(.jmap, port:18443) }
    func testIMAP() async throws { try await exercise(.imap, port:18993) }
    func testPOP() async throws { try await exercise(.pop, port:18995) }

    func testJMAPRejectsRedirectAndBoundsDeclaredAndStreamedSizes() async throws {
        let a = Account(email:"alex@example.test",incoming:Endpoint(host:"127.0.0.1",port:18443))
        let client = MailService.connect(a,Credentials(password:"local-test-only"))
        let id = MessageID(location:Location(account:a.id,folder:"inbox"),remote:"1")
        for (blob, expected) in [("oversize",MailIssue.size),("unbounded",MailIssue.size),("redirect",MailIssue.server)] {
            do {
                _ = try await client.read(Letter(id:id,blob:blob))
                XCTFail("Accepted invalid download")
            } catch { XCTAssertEqual(error as? MailIssue,expected,blob) }
        }
    }

    @MainActor func testAddRestoreAndRemove() async throws {
        let vault = Vault(directory:URL.temporaryDirectory.appending(path:UUID().uuidString))
        let account = Account(email:"alex@example.test",incoming:Endpoint(host:"127.0.0.1",port:18443))
        let key = UUID().uuidString
        defer {
            try? Keychain.saveSetup(nil,key:key)
            try? Keychain.remove(account.id)
            try? FileManager.default.removeItem(at:vault.directory)
        }
        let store = MailStore(vault:vault,setupKey:key)
        var setup = AccountSetup(account:account,secrets:Credentials(password:"wrong"))
        try store.saveSetup(setup)
        do {
            try await store.add(account,credentials:setup.secrets)
            XCTFail("An invalid login must fail")
        } catch { XCTAssertEqual(error as? MailIssue,.login) }
        XCTAssertThrowsError(try Keychain.read(account.id))
        XCTAssertTrue(store.data.accounts.isEmpty)
        let resume = MailStore(vault:vault,setupKey:key)
        XCTAssertEqual(try resume.unfinishedSetup(),setup)
        let valid = Credentials(password:"local-test-only")
        setup.secrets = valid
        try resume.saveSetup(setup)
        XCTAssertEqual(try Keychain.setup(key)?.secrets,valid)
        try await resume.add(account,credentials:valid)
        XCTAssertNil(try Keychain.setup(key))
        let restored = MailStore(vault:vault,setupKey:key)
        XCTAssertEqual(restored.messages.first?.subject,"Local mail")
        XCTAssertEqual(try Keychain.read(account.id),valid)
        try restored.remove(account.id)
        XCTAssertThrowsError(try Keychain.read(account.id))
        XCTAssertTrue(MailStore(vault:vault).data.accounts.isEmpty)
    }

    @MainActor func testResumeLatestSetupAndClearIt() async throws {
        let key = UUID().uuidString
        let vault = Vault(directory:URL.temporaryDirectory.appending(path:key))
        defer { try? Keychain.saveSetup(nil,key:key) }
        let store = MailStore(vault:vault,setupKey:key)
        var pending = AccountSetup()
        pending.account.email = "alex@example.test"
        pending.account.kind = .imap
        pending.account.incoming = Endpoint(host:"imap.example.test",port:10143,startTLS:true)
        pending.account.smtp = Endpoint(host:"smtp.example.test",port:10587,startTLS:true)
        pending.account.separateLogin = true
        pending.account.smtpUser = "outgoing"
        pending.advanced = true
        pending.secrets = Credentials(password:"first",outgoing:"second")
        try store.saveSetup(pending)
        pending.secrets.password = "replacement"
        try store.saveSetup(pending)
        let restored = MailStore(vault:vault,setupKey:key)
        XCTAssertEqual(try restored.unfinishedSetup(),pending)
        XCTAssertTrue(restored.data.accounts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath:vault.directory.path))
        try restored.saveSetup(nil)
        XCTAssertNil(try store.unfinishedSetup())
    }

    private func exercise(_ kind: MailKind, port: Int) async throws {
        let a = Account(email:"alex@example.test",kind:kind,incoming:Endpoint(host:"127.0.0.1",port:port),
                        smtp:Endpoint(host:"127.0.0.1",port:18465))
        let client = MailService.connect(a,Credentials(password:"local-test-only"))
        let boxes = try await client.folders()
        let inbox = try XCTUnwrap(boxes.first(where:{ $0.role == .inbox }))
        if kind == .imap { XCTAssertEqual(inbox.unread,1) }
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
