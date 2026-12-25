import XCTest
@testable import SolidMailer

final class StateTests: XCTestCase {
    @MainActor func testSwitchPreservesPerAccountFlagsAndDrafts() async throws {
        let owners = SampleMail.accounts
        let store = MailStore(fixture: SampleMail(),accounts: owners)
        await store.refresh()
        XCTAssertEqual(store.messages.count,6)
        let item = try XCTUnwrap(store.messages.first)
        store.selection = item.id
        _ = try await store.open(item)
        XCTAssertEqual(store.message(item.id)?.seen,true)
        let other = owners[1]
        store.scope = .folder(try XCTUnwrap(store.inbox(other.id)))
        XCTAssertNil(store.selection)
        XCTAssertEqual(store.messages.count,3)
        XCTAssertTrue(store.messages.allSatisfy { $0.id.location.account == other.id })
        store.compose()
        var draft = try XCTUnwrap(store.draft)
        XCTAssertEqual(draft.account,other.id)
        draft.to = "test@example.test"
        draft.subject = "Saved draft"
        try store.save(draft)
        XCTAssertEqual(store.drafts.count,1)
        try await store.send(draft)
        XCTAssertTrue(store.drafts.isEmpty)
        store.scope = .folder(Location(account:other.id,folder:"sent"))
        await store.refresh()
        XCTAssertEqual(store.messages.first?.title,draft.subject)
        try store.remove(other.id)
        XCTAssertEqual(store.data.accounts.count,1)
        XCTAssertTrue(store.data.pages.keys.allSatisfy { $0.account != other.id })
    }

    func testReplyAllKeepsTheReceivingIdentity() throws {
        let owner = Account(email:"owner@example.test")
        let item = Letter(id:MessageID(location:Location(account:owner.id,folder:"Inbox"),remote:"1"),
                          address:"alex@example.test",subject:"Review")
        let body = Content(text:"Text",messageID:"message@example.test",replyTo:["reply@example.test"],
                           to:["OWNER@example.test","team@example.test"],cc:["reply@example.test","team@example.test"])
        let draft = Draft.responding(.everyone,letter:item,content:body,account:owner)
        XCTAssertEqual(draft.account,owner.id)
        XCTAssertEqual(draft.to,"reply@example.test")
        XCTAssertEqual(draft.cc,"team@example.test")
        XCTAssertEqual(draft.parent,body.messageID)
        XCTAssertEqual(draft.references,[body.messageID])
        XCTAssertTrue(draft.bcc.isEmpty)
    }

    func testSwitchSenderReplacesOnlyAnIntactSignature() {
        var draft = Draft(account:UUID(),body:"Hello\n\nStudio\n\nNora wrote\n> Hi")
        draft.updateSignature(from:"Studio",to:"Personal")
        XCTAssertEqual(draft.body,"Hello\n\nPersonal\n\nNora wrote\n> Hi")
        draft.body = "Hello\n\nPersonal edits"
        draft.updateSignature(from:"Personal",to:"Studio")
        XCTAssertEqual(draft.body,"Hello\n\nPersonal edits")
    }

    func testProtectedDraftRoundTrip() throws {
        let vault = Vault(directory:URL.temporaryDirectory.appending(path:UUID().uuidString))
        defer { try? FileManager.default.removeItem(at:vault.directory) }
        let owner = Account(email:"alex@example.test")
        let file = Attachment(name:"../../bad/path",type:"application/octet-stream",data:Data([1,2]))
        XCTAssertFalse(file.name.contains("/"))
        let draft = Draft(account:owner.id,subject:"Saved",files:[file])
        try vault.save(draft)
        try vault.save(Snapshot(accounts:[owner],drafts:[draft.id]))
        XCTAssertEqual(try vault.load().1,[draft])
        try vault.removeDraft(draft.id)
        XCTAssertTrue(try vault.load().1.isEmpty)
    }
}

private actor PartialFailure: MailTransport {
    let offline: UUID
    private var active = 0
    private(set) var maxActive = 0
    init(offline: UUID) { self.offline = offline }

    func folders() async throws -> [Folder] { [Folder(id:"inbox")] }
    func page(_ location: Location, offset: Int) async throws -> MailPage {
        active += 1
        maxActive = max(active, maxActive)
        defer { active -= 1 }
        try await Task.sleep(for:.milliseconds(100))
        if location.account == offline { throw MailIssue.network }
        return MailPage(items:[Letter(id:MessageID(location:location,remote:"1"))],next:nil)
    }
    func verifySending() async throws {}
    func read(_ letter: Letter) async throws -> Content { Content() }
    func change(_ letter: Letter, _ change: Change) async throws {}
    func send(_ delivery: Delivery, folders: [Folder]) async throws {}
}

extension StateTests {
    @MainActor func testOfflineServerDoesNotBlockOtherInboxes() async throws {
        let accounts = (0..<5).map { Account(email:"person"+String($0)+"@example.test") }
        let transport = PartialFailure(offline:accounts[0].id)
        let store = MailStore(fixture:transport,accounts:accounts)
        await store.refresh()
        XCTAssertEqual(store.messages.count,4)
        XCTAssertEqual(Set(store.failures.keys),[accounts[0].id])
        let peak = await transport.maxActive
        XCTAssertTrue((2...3).contains(peak))
    }
}
