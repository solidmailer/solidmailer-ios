import Foundation

enum Change: Equatable {
    case seen(Bool), starred(Bool), move(String)
}

protocol MailTransport {
    func folders() async throws -> [Folder]
    func page(_ location: Location, offset: Int) async throws -> MailPage
    func read(_ letter: Letter) async throws -> Content
    func change(_ letter: Letter, _ change: Change) async throws
    func send(_ delivery: Delivery, folders: [Folder]) async throws
    func verifySending() async throws
}

enum MailService {
    static let maxDownload = 25 * 1024 * 1024
    static func connect(_ account: Account, _ credentials: Credentials) -> any MailTransport {
        if account.kind == .jmap { return JMAP(account: account, credentials: credentials) }
        return ClassicMail(account: account, credentials: credentials)
    }

    static func parse(_ data: Data) async throws -> Content {
        guard data.count <= maxDownload else { throw MailIssue.size }
        guard !data.isEmpty else { throw MailIssue.changed }
        return await Task.detached(priority: .userInitiated) {
            let item = SMMail.parse(data)
            let files = (item["attachments"] as? [Fields] ?? []).compactMap { file -> Attachment? in
                guard let bytes = file["data"] as? Data else { return nil }
                return Attachment(name: file.string("name"), type: file.string("type"), data: bytes)
            }
            let formatted = (item["formatted"] as? Fields).flatMap(MailHTML.init)
            return Content(formatted: formatted, text: item.string("text"), messageID: item.string("messageID"),
                           references: item["references"] as? [String] ?? [],
                           replyTo: item["replyTo"] as? [String] ?? [], to: item["to"] as? [String] ?? [],
                           cc: item["cc"] as? [String] ?? [], files: files)
        }.value
    }
}

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String { self[key] as? String ?? "" }
    func flag(_ key: String) -> Bool { self[key] as? Bool ?? false }
    func objects(_ key: String) -> [Fields] { self[key] as? [Fields] ?? [] }
}

struct ClassicMail: MailTransport {
    let account: Account
    let credentials: Credentials

    private func run(_ action: String, _ args: Fields = [:]) async throws -> Fields {
        try Task.checkCancellation()
        let outgoing = action == "smtp" || action == "send"
        let endpoint = outgoing ? account.smtp : account.incoming
        let separate = outgoing && account.separateLogin
        let config: Fields = ["host": endpoint.host, "port": endpoint.port, "startTLS": endpoint.startTLS,
                              "username": separate ? account.smtpUser : account.login,
                              "password": separate ? credentials.outgoing : credentials.password, "protocol": account.kind.rawValue]
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.main.async {
                SMMail.run(action, account: config, args: args) { value, code in
                    if let value { continuation.resume(returning: value); return }
                    let issue: MailIssue
                    switch code {
                    case 1: issue = .login
                    case 2: issue = .certificate
                    case 4: issue = .changed
                    case 5: issue = .size
                    default: issue = action == "send" ? .unknownSend : .network
                    }
                    continuation.resume(throwing: issue)
                }
            }
        }
    }

    func verifySending() async throws { _ = try await run("smtp") }

    func folders() async throws -> [Folder] {
        let response = try await run("folders")
        return response.objects("folders").map { Folder(id: $0.string("id"), role: $0.string("role"), unread:$0["unread"] as? Int) }
    }

    func page(_ location: Location, offset: Int) async throws -> MailPage {
        let limit = account.kind == .pop ? 20 : 50
        let result = try await run("page", ["folder": location.folder, "offset": offset, "limit": limit])
        let rows = result.objects("rows").map { r -> Letter in
            let id = MessageID(location: location, remote: r.string("id"), epoch: r["epoch"] as? UInt32 ?? 0)
            return Letter(id: id, sender: r.string("sender"), address: r.string("address"),
                          to: r["to"] as? [String] ?? [], subject: r.string("subject"),
                          date: r["date"] as? Date ?? .distantPast, seen: r.flag("seen"),
                          starred: r.flag("starred"), attached: r.flag("attached"), size: r["size"] as? Int ?? 0)
        }
        return MailPage(items: rows, next: result.flag("more") ? offset + limit : nil)
    }

    private func arguments(_ letter: Letter) -> Fields {
        ["id":letter.id.remote, "folder":letter.id.location.folder, "epoch":letter.id.epoch]
    }

    func read(_ letter: Letter) async throws -> Content {
        guard letter.size <= MailService.maxDownload else { throw MailIssue.size }
        let result = try await run("read", arguments(letter))
        guard let data = result["data"] as? Data else { throw MailIssue.changed }
        return try await MailService.parse(data)
    }

    func change(_ letter: Letter, _ change: Change) async throws {
        guard account.kind == .imap else { throw MailIssue.unsupported }
        var args = arguments(letter)
        let action: String
        switch change {
        case .seen(let value): action = "seen"; args["value"] = value
        case .starred(let value): action = "starred"; args["value"] = value
        case .move(let folder): action = "move"; args["destination"] = folder
        }
        _ = try await run(action, args)
    }

    func send(_ delivery: Delivery, folders: [Folder]) async throws {
        guard delivery.account == account else { throw MailIssue.changed }
        guard let data = SMMail.encode(delivery.fields) else { throw MailIssue.header }
        _ = try await run("send", ["from":account.email, "recipients":delivery.recipients, "data":data])
        if account.kind == .imap && account.saveSent {
            guard let sent = folders.first(where: { $0.role == .sent }) else { throw MailIssue.sentCopy }
            do { _ = try await run("append", ["data":data, "folder":sent.id]) }
            catch { throw MailIssue.sentCopy }
        }
    }
}
