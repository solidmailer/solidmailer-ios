#if DEBUG
import Foundation

// Only injected by the simulator UI tests. This account never reaches a server or Keychain.
actor SampleMail: MailTransport {
    static let accounts = [
        Account(email:"alex@example.test",name:"Alex Morgan",label:"Studio"),
        Account(email:"home@example.test",name:"Alex Morgan",label:"Personal",kind:.imap)
    ]
    private var entries: [Location:[Letter]] = [:]
    func folders() async throws -> [Folder] {
        ["inbox","sent","archive","junk","trash"].map { Folder(id:$0,role:$0) }
    }
    func verifySending() async throws {}
    func page(_ location: Location, offset: Int) async throws -> MailPage {
        if let page = entries[location] { return MailPage(items:page,next:nil) }
        guard location.folder == "inbox" else { return MailPage(items:[],next:nil) }
        let work = location.account == Self.accounts[0].id
        let examples = work ? [
            ("Maya Chen","Design review","The new layouts are ready. Can we take a look together tomorrow?"),
            ("Ravi Patel","Launch checklist","Just a few finishing touches before Friday."),
            ("Studio North","December notes","The final set of photos is in the shared folder.")
        ] : [
            ("Nora Klein","Weekend plans","I found a quiet trail by the lake. How about Saturday morning?"),
            ("Theo Marin","Your train tickets","Here’s the updated departure time for our trip."),
            ("Ella Brooks","Dinner on Tuesday","I can bring the bread and dessert.")
        ]
        let rows = examples.enumerated().map { index, sample in
            Letter(id:MessageID(location:location,remote:(work ? "studio" : "home")+String(index)),
                   sender:sample.0,address:String(sample.0.split(separator:" ")[0]).lowercased()+"@example.test",to:[work ? "alex@example.test" : "home@example.test"],
                   subject:sample.1,snippet:sample.2,
                   date:Date().addingTimeInterval(-Double(300+index*5400+(work ? 0 : 2100))),
                   seen:index > 0,starred:work && index == 1,attached:work && index == 0)
        }
        entries[location] = rows
        return MailPage(items:rows,next:nil)
    }
    func read(_ letter: Letter) async throws -> Content {
        if letter.id.remote == "studio0" {
            let source = """
            Subject: Design review
            To: alex@example.test
            Content-Type: text/html; charset=utf-8

            <p>Hi Alex,</p><p>The new layouts are ready. Can we take a look together <b>tomorrow</b>?</p>
            <p><a href="https://example.test/plan">Review agenda</a></p><p>Maya</p>
            """
            var body = try await MailService.parse(Data(source.replacingOccurrences(of:"\n",with:"\r\n").utf8))
            body.files = [Attachment(name:"Design notes.txt",type:"text/plain",data:Data("Review".utf8))]
            return body
        }
        return Content(text:"Hi Alex,\n\n"+letter.snippet+"\n\n"+letter.sender,
                messageID:"test@example.test",to:letter.to,files:letter.attached ?
                [Attachment(name:"Notes.txt",type:"text/plain",data:Data("Review".utf8))] : [])
    }
    func change(_ letter: Letter, _ change: Change) async throws {
        let location = letter.id.location
        guard let i = entries[location]?.firstIndex(where:{ $0.id == letter.id }) else { throw MailIssue.changed }
        switch change {
        case .seen(let v): entries[location]?[i].seen = v
        case .starred(let v): entries[location]?[i].starred = v
        case .move(let box):
            entries[location]?.remove(at:i)
            let target = Location(account:location.account,folder:box)
            let item = Letter(id:MessageID(location:target,remote:letter.id.remote),sender:letter.sender,
                              address:letter.address,to:letter.to,subject:letter.subject,snippet:letter.snippet,
                              date:letter.date,seen:letter.seen,starred:letter.starred,attached:letter.attached)
            entries[target,default:[]].insert(item,at:0)
        }
    }
    func send(_ delivery: Delivery, folders: [Folder]) async throws {
        let target = Location(account:delivery.account.id,folder:"sent")
        let item = Letter(id:MessageID(location:target,remote:UUID().uuidString),sender:delivery.account.sender,
                          address:delivery.account.email,to:delivery.to,subject:delivery.draft.subject,
                          snippet:delivery.draft.body,seen:true)
        entries[target,default:[]].insert(item,at:0)
    }
}
#endif
