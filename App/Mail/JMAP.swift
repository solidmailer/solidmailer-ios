import Foundation

private let core = "urn:ietf:params:jmap:core"
private let mail = "urn:ietf:params:jmap:mail"
private let submission = "urn:ietf:params:jmap:submission"

struct JMAPSession {
    let owner: String
    let api: URL
    let upload: String
    let download: String
    let hasSubmission: Bool
    let endpoint: Endpoint

    init(document: Fields, endpoint: Endpoint) throws {
        guard let accounts = document["primaryAccounts"] as? Fields,
              let owner = accounts[mail] as? String, !owner.isEmpty else { throw MailIssue.response }
        self.owner = owner
        self.endpoint = endpoint
        self.api = try Self.checked(document.string("apiUrl"), for: endpoint)
        self.upload = document.string("uploadUrl")
        self.download = document.string("downloadUrl")
        self.hasSubmission = accounts.string(submission) == owner
    }

    // Never forward the account's Basic credential to an origin chosen by a response.
    static func checked(_ address: String, for endpoint: Endpoint) throws -> URL {
        guard let url = URL(string: address), url.scheme?.lowercased() == "https",
              url.host?.lowercased() == endpoint.host.lowercased(), (url.port ?? 443) == endpoint.port,
              url.user == nil, url.password == nil, url.fragment == nil else { throw MailIssue.server }
        return url
    }

    func transfer(_ template: String, blob: String = "") throws -> URL {
        var address = template.replacingOccurrences(of:"{name}",with:"message.eml")
        let chars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-_"))
        for (key,value) in ["accountId":owner, "blobId":blob, "type":"message/rfc822"] {
            guard let encoded = value.addingPercentEncoding(withAllowedCharacters: chars) else { throw MailIssue.response }
            address = address.replacingOccurrences(of: "{"+key+"}", with: encoded)
        }
        return try Self.checked(address, for: endpoint)
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor JMAP: MailTransport {
    let account: Account
    private let credentials: Credentials
    private var discovered: JMAPSession?
    private static let client: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    init(account: Account, credentials: Credentials) {
        self.account = account
        self.credentials = credentials
    }

    private func request(_ url: URL, body: Data? = nil, type: String = "application/json",
                         limit: Int = 6 * 1024 * 1024) async throws -> Data {
        try Task.checkCancellation()
        var req = URLRequest(url: url)
        req.httpMethod = body == nil ? "GET" : "POST"
        req.httpBody = body
        if body != nil { req.setValue(type, forHTTPHeaderField: "Content-Type") }
        let auth = Data((account.login + ":" + credentials.password).utf8).base64EncodedString()
        req.setValue("Basic " + auth, forHTTPHeaderField: "Authorization")
        let file: URL
        let response: URLResponse
        do { (file, response) = try await Self.client.download(for: req) }
        catch let e as URLError {
            if e.code == .cancelled { throw CancellationError() }
            if (-1206 ... -1200).contains(e.errorCode) { throw MailIssue.certificate }
            throw MailIssue.network
        }
        defer { try? FileManager.default.removeItem(at: file) }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200...299: break
        case 401,403: throw MailIssue.login
        case 413: throw MailIssue.size
        case 300...399: throw MailIssue.server
        default: throw MailIssue.response
        }
        guard let count = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, count <= limit else { throw MailIssue.size }
        return try Data(contentsOf: file)
    }

    private func object(_ data: Data) throws -> Fields {
        guard let value = try JSONSerialization.jsonObject(with: data) as? Fields else { throw MailIssue.response }
        return value
    }

    private func session() async throws -> JMAPSession {
        if let discovered { return discovered }
        var c = URLComponents()
        c.scheme = "https"
        c.host = account.incoming.host
        c.port = account.incoming.port
        c.path = "/.well-known/jmap"
        guard let url = c.url else { throw MailIssue.server }
        let info = try await object(request(url))
        let session = try JMAPSession(document: info, endpoint: account.incoming)
        discovered = session
        return session
    }

    private func call(_ name: String, _ arguments: Fields = [:], sending: Bool = false) async throws -> Fields {
        let session = try await session()
        var args = arguments
        args["accountId"] = session.owner
        let body: Fields = ["using": sending ? [core,mail,submission] : [core,mail], "methodCalls":[[name,args,"a"] as [Any]]]
        let reply = try await object(request(session.api, body: JSONSerialization.data(withJSONObject: body)))
        guard let methods = reply["methodResponses"] as? [[Any]], let first = methods.first, first.count == 3,
              first[0] as? String == name, first[2] as? String == "a", let response = first[1] as? Fields else { throw MailIssue.response }
        for key in ["notCreated","notUpdated","notDestroyed"] {
            if let failed = response[key] as? Fields, !failed.isEmpty { throw MailIssue.refused }
        }
        if name == "EmailSubmission/set" {
            guard let created = response["created"] as? Fields, created["send"] != nil else { throw MailIssue.unknownSend }
            guard methods.count > 1, methods[1].count == 3, methods[1][0] as? String == "Email/set",
                  let update = methods[1][1] as? Fields, let updated = update["updated"] as? Fields,
                  !updated.isEmpty else { throw MailIssue.sentCopy }
        }
        return response
    }

    func folders() async throws -> [Folder] {
        let response = try await call("Mailbox/get", ["properties":["id","name","role","unreadEmails"]])
        return response.objects("list").map {
            Folder(id:$0.string("id"), name:$0.string("name"), role:$0.string("role"), unread:$0["unreadEmails"] as? Int)
        }
    }

    static func letter(_ r: Fields, at location: Location) throws -> Letter {
        let id = MessageID(location:location, remote:r.string("id"))
        guard !id.remote.isEmpty, !r.string("blobId").isEmpty else { throw MailIssue.response }
        let sender = r.objects("from").first ?? [:]
        let keys = r["keywords"] as? Fields ?? [:]
        let stamp = r.string("receivedAt")
        let date = (try? Date(stamp, strategy:.iso8601)) ?? (try? Date(stamp, strategy:Date.ISO8601FormatStyle(includingFractionalSeconds:true))) ?? .distantPast
        return Letter(id:id, blob:r.string("blobId"), sender:sender.string("name"), address:sender.string("email"),
                      to:r.objects("to").map { $0.string("email") }, subject:r.string("subject"),
                      snippet:r.string("preview"), date:date, seen:keys.flag("$seen"), starred:keys.flag("$flagged"),
                      attached:r.flag("hasAttachment"), size:r["size"] as? Int ?? 0)
    }

    func page(_ location: Location, offset: Int) async throws -> MailPage {
        let limit = 40
        let result = try await call("Email/query", ["filter":["inMailbox":location.folder], "position":offset,
            "limit":limit, "sort":[["property":"receivedAt","isAscending":false] as Fields]])
        guard let ids = result["ids"] as? [String] else { throw MailIssue.response }
        if ids.isEmpty { return MailPage(items:[], next:nil) }
        let fields = ["id","blobId","subject","from","to","keywords","preview","receivedAt","hasAttachment","size"]
        let emails = try await call("Email/get", ["ids":ids, "properties":fields])
        let items = try emails.objects("list").map { try Self.letter($0, at:location) }
        return MailPage(items:items, next:ids.count == limit ? offset+limit : nil)
    }

    func read(_ letter: Letter) async throws -> Content {
        guard letter.size <= MailService.maxDownload else { throw MailIssue.size }
        let info = try await session()
        let url = try info.transfer(info.download, blob:letter.blob)
        return try await MailService.parse(request(url, limit: MailService.maxDownload))
    }

    func change(_ letter: Letter, _ change: Change) async throws {
        var patch = Fields()
        switch change {
        case .seen(let value): patch["keywords/$seen"] = value ? true as Any : NSNull()
        case .starred(let value): patch["keywords/$flagged"] = value ? true as Any : NSNull()
        case .move(let id):
            patch["mailboxIds/" + letter.id.location.folder] = NSNull()
            patch["mailboxIds/" + id] = true
        }
        let response = try await call("Email/set", ["update":[letter.id.remote:patch]])
        guard let updates = response["updated"] as? Fields, updates.keys.contains(letter.id.remote) else { throw MailIssue.changed }
    }

    private func identity() async throws -> Fields {
        let info = try await session()
        guard info.hasSubmission else { throw MailIssue.submission }
        let ids = try await call("Identity/get", sending:true)
        guard let selected = ids.objects("list").first(where:{ $0.string("email").lowercased() == account.email.lowercased() })
        else { throw MailIssue.submission }
        return selected
    }

    func verifySending() async throws { _ = try await identity() }

    func send(_ delivery: Delivery, folders: [Folder]) async throws {
        let info = try await session()
        let identity = try await identity()
        guard let drafts = folders.first(where: { $0.role == .drafts }),
              let sent = folders.first(where: { $0.role == .sent }) else { throw MailIssue.submission }
        let draft = delivery.draft
        var attachments = [Fields]()
        for file in draft.files {
            let upload = try await object(request(info.transfer(info.upload), body:file.data, type:file.type))
            guard let blob = upload["blobId"] as? String else { throw MailIssue.response }
            attachments.append(["blobId":blob,"type":file.type,"name":file.name])
        }
        var message: Fields = [
            "mailboxIds":[drafts.id:true], "keywords":["$draft":true],
            "from":[["email":account.email,"name":account.name.isEmpty ? identity.string("name") : account.name]],
            "to":delivery.to.map { ["email":$0] }, "cc":delivery.cc.map { ["email":$0] },
            "bcc":delivery.bcc.map { ["email":$0] }, "subject":draft.subject,
            "textBody":[["partId":"text","type":"text/plain"]], "bodyValues":["text":["value":draft.body]],
            "attachments":attachments
        ]
        if !draft.parent.isEmpty {
            message["inReplyTo"] = [draft.parent]
            message["references"] = draft.references
        }
        let saved = try await call("Email/set", ["create":["draft":message]])
        guard let created = saved["created"] as? Fields, let entry = created["draft"] as? Fields,
              let id = entry["id"] as? String else { throw MailIssue.response }
        let patch: Fields = ["mailboxIds":[sent.id:true],"keywords/$draft":NSNull(),"keywords/$seen":true]
        do {
            _ = try await call("EmailSubmission/set", [
                "create":["send":["identityId":identity.string("id"), "emailId":id]],
                "onSuccessUpdateEmail":["#send":patch]
            ], sending:true)
        } catch MailIssue.sentCopy { throw MailIssue.sentCopy }
          catch MailIssue.refused { throw MailIssue.refused }
          catch { throw MailIssue.unknownSend }
    }
}
