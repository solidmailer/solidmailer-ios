import SwiftUI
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
        await store.change(item,.seen(true))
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
        XCTAssertEqual(store.messages.first?.subject,draft.subject)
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
        XCTAssertEqual(try vault.load().1,[DraftPreview(draft)])
        XCTAssertEqual(try vault.draft(draft.id),draft)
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
    private(set) var submissions = 0
    func send(_ delivery: Delivery, folders: [Folder]) async throws {
        submissions += 1
        throw submissions == 1 ? MailIssue.unknownSend : MailIssue.sentCopy
    }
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

extension StateTests {
    func testReplyNeverFallsBackToOtherRecipientsInInbox() throws {
        let owner = Account(email:"owner@example.test")
        let id = MessageID(location:Location(account:owner.id,folder:"inbox"),remote:"1")
        var message = Letter(id:id,address:"sam@example.test")
        var content = Content(replyTo:["invalid"],to:["list@example.test"])
        for address in ["invalid","owner@example.test"] {
            content.replyTo = [address]
            let reply = Draft.responding(.reply,letter:message,content:content,account:owner)
            XCTAssertTrue(reply.to.isEmpty && reply.cc.isEmpty)
            XCTAssertThrowsError(try reply.delivery(from:owner))
        }
        message.address = owner.email
        content.replyTo = []
        XCTAssertTrue(Draft.responding(.reply,letter:message,content:content,account:owner).to.isEmpty)
        let sent = Draft.responding(.reply,letter:message,content:content,account:owner,sent:true)
        XCTAssertEqual(sent.to,"list@example.test")
    }

    func testBccMustNotAppearInVisibleRecipients() {
        let account = Account(email:"alex@example.test")
        for (to, cc) in [("sam@example.test",""),("other@example.test","sam@example.test")] {
            let draft = Draft(account:account.id,to:to,cc:cc,bcc:"SAM@example.test")
            XCTAssertThrowsError(try draft.delivery(from:account)) { XCTAssertEqual($0 as? MailIssue,.bccConflict) }
        }
    }

    @MainActor func testUnconfirmedDeliveryRequiresExplicitRetry() async throws {
        let owner = SampleMail.accounts[0]
        let client = PartialFailure(offline:owner.id)
        let store = MailStore(fixture:client,accounts:[owner])
        var draft = Draft(account:owner.id,to:"sam@example.test",subject:"First attempt")
        for _ in 0..<2 {
            do {
                try await store.send(draft)
                XCTFail("Unconfirmed submission")
            } catch { XCTAssertEqual(error as? MailIssue,.unknownSend) }
            XCTAssertTrue(store.needsDeliveryCheck(draft.id))
            draft.subject = "Edited"
            try store.save(draft)
        }
        let attempts = await client.submissions
        XCTAssertEqual(attempts,1)
        try await store.send(draft,confirmedRetry:true)
        XCTAssertEqual(store.alert,.sentCopy)
        XCTAssertFalse(store.needsDeliveryCheck(draft.id))
        XCTAssertTrue(store.drafts.isEmpty)
    }

    @MainActor func testRestoredDraftPreviewsIsolateUnreadableAttachments() async throws {
        let vault = Vault(directory:URL.temporaryDirectory.appending(path:UUID().uuidString))
        defer { try? FileManager.default.removeItem(at:vault.directory) }
        let owner = Account(email:"alex@example.test")
        try vault.save(Snapshot(accounts:[owner]))
        let file = Attachment(name:"file.txt",type:"text/plain",data:Data("Hello".utf8))
        let first = Draft(account:owner.id,body:String(repeating:"A",count:500),files:[file])
        let second = Draft(account:owner.id,subject:"Another draft",files:[file])
        let store = MailStore(vault:vault)
        try store.save(first)
        try store.save(second)
        var snapshot = try vault.load().0
        snapshot.pendingDelivery = [first.id]
        try vault.save(snapshot)
        try Data("invalid".utf8).write(to:vault.directory.appending(path:second.id.uuidString))
        let restored = MailStore(vault:vault)
        XCTAssertFalse(restored.storageUnavailable)
        XCTAssertTrue(restored.needsDeliveryCheck(first.id))
        XCTAssertEqual(restored.drafts.count,2)
        restored.openDraft(try XCTUnwrap(restored.drafts.first))
        XCTAssertEqual(restored.alert,.draftUnavailable)
        XCTAssertNil(restored.draft)
        let preview = try XCTUnwrap(restored.drafts.last)
        XCTAssertEqual(preview.excerpt.count,180)
        restored.openDraft(preview)
        XCTAssertEqual(restored.draft?.files,first.files)
        try restored.discard(first.id)
        XCTAssertFalse(MailStore(vault:vault).needsDeliveryCheck(first.id))
    }
}

extension StateTests {
    @MainActor func testManualRefreshLoadsSelectedInboxAndSent() async throws {
        let client = SampleMail()
        let accounts = SampleMail.accounts
        let store = MailStore(fixture:client,accounts:accounts)
        await store.refresh()
        let owner = accounts[1]
        let inbox = try XCTUnwrap(store.inbox(owner.id))
        let sent = try XCTUnwrap(store.location(owner.id,role:.sent))
        let other = try XCTUnwrap(store.inbox(accounts[0].id))
        let otherMessages = store.data.pages[other]
        store.scope = .folder(sent)
        await store.refresh()
        XCTAssertTrue(store.messages.isEmpty)
        let draft = Draft(account:owner.id,to:"sam@example.test",subject:"Sent from another device")
        try await client.send(draft.delivery(from:owner),folders:store.folders(owner.id))
        XCTAssertTrue(store.messages.isEmpty)
        await store.refresh(manual:true)
        XCTAssertEqual(store.notice,.refreshed)
        let item = try XCTUnwrap(store.messages.first)
        XCTAssertEqual(item.subject,draft.subject)
        XCTAssertEqual(item.id.location,sent)

        store.scope = .folder(inbox)
        store.search = "another device"
        XCTAssertTrue(store.messages.isEmpty)
        try await client.change(item,.move(inbox.folder))
        await store.refresh(manual:true)
        XCTAssertEqual(store.messages.map(\.subject),[draft.subject])
        XCTAssertEqual(store.search,"another device")
        XCTAssertEqual(store.data.pages[other],otherMessages)
        XCTAssertGreaterThan(store.lastRefresh,.distantPast)
        store.compose()
        XCTAssertEqual(store.draft?.account,owner.id)

        store.scope = .drafts
        await store.refresh(manual:true)
        XCTAssertNil(store.notice)
        XCTAssertEqual(store.lastRefresh,.distantPast)
    }

    @MainActor func testManualRefreshDoesNotReportSuccessOnFailure() async throws {
        let owners = SampleMail.accounts
        let store = MailStore(fixture:PartialFailure(offline:owners[0].id),accounts:owners)
        await store.refresh(manual:true)
        XCTAssertNil(store.notice)
        XCTAssertEqual(store.failures[owners[0].id],.network)
        store.scope = .folder(try XCTUnwrap(store.inbox(owners[1].id)))
        await store.refresh(manual:true)
        XCTAssertEqual(store.notice,.refreshed)
    }

    func testLanguageSearchAndDeferredLocalization() {
        let de = Locale(identifier:"de")
        let en = Locale(identifier:"en")
        XCTAssertNil(AppLanguage.system.locale)
        XCTAssertTrue(AppLanguage.german.matches(" deutsch ",in:en))
        XCTAssertTrue(AppLanguage.german.matches("GERMAN",in:de))
        XCTAssertTrue(AppLanguage.english.matches("Englisch",in:de))
        XCTAssertTrue(AppLanguage.english.matches("🇺🇸",in:de))
        XCTAssertFalse(AppLanguage.english.matches("Deutsch",in:de))
        let inbox = Folder(id:"inbox")
        XCTAssertEqual(inbox.title(in:de),"Posteingang")
        XCTAssertEqual(inbox.title(in:en),"Inbox")
        XCTAssertEqual(Folder(id:"custom",name:"Team").title(in:de),"Team")
        XCTAssertEqual(MailIssue.address.message(in:de),"Gib eine gültige E-Mail-Adresse ein.")
        XCTAssertEqual(MailNotice.refreshed.message(in:de),"Postfach aktualisiert")
        let owner = Account(email:"owner@example.test")
        let message = Letter(id:MessageID(location:Location(account:owner.id,folder:"inbox"),remote:"test"),
                             sender:"Sam",address:"sam@example.test")
        XCTAssertEqual(message.title(in:de),"Kein Betreff")
        let reply = Draft.responding(.reply,letter:message,content:Content(text:"Hello"),account:owner,locale:de)
        XCTAssertTrue(reply.body.contains("Sam schrieb am"))
        XCTAssertTrue(reply.body.contains("> Hello"))
    }
}

extension StateTests {
    @MainActor func testUnreadCountsAndAppearance() async throws {
        let store = MailStore(fixture:SampleMail(),accounts:SampleMail.accounts)
        await store.refresh()
        XCTAssertEqual(store.inboxUnread,2)
        let first = try XCTUnwrap(store.messages.first)
        await store.change(first,.seen(true))
        XCTAssertEqual(store.inboxUnread,1)
        XCTAssertEqual(store.unread(first.id.location),0)
        XCTAssertNil(AppAppearance.system.scheme)
        XCTAssertEqual(AppAppearance.dark.scheme,.dark)
        XCTAssertEqual(AppAppearance.light.scheme,.light)
        XCTAssertEqual(AppAppearance.light.title(in:Locale(identifier:"de")),"Hell")
    }
}
