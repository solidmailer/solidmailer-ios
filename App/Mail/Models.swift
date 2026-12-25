import Foundation
import UniformTypeIdentifiers

typealias Fields = [String: Any]

enum MailKind: String, Codable, CaseIterable, Identifiable {
    case jmap, imap, pop
    var id: Self { self }
    var title: String {
        switch self {
        case .jmap: "JMAP"
        case .imap: "IMAP + SMTP"
        case .pop: "POP3 + SMTP"
        }
    }
    var port: Int { self == .jmap ? 443 : (self == .imap ? 993 : 995) }
    var upgradedPort: Int { self == .imap ? 143 : 110 }
}

enum MailIssue: Error, LocalizedError, Equatable {
    case address, server, password, login, certificate, network, response, changed, storage
    case size, attachment, unsupported, recipients, header, submission, refused, unknownSend, sentCopy
    case bccConflict, alreadySending, draftUnavailable
    var errorDescription: String? {
        switch self {
        case .bccConflict: String(localized:"A Bcc address is also in To or Cc. Remove it from one field.")
        case .draftUnavailable: String(localized:"A saved draft could not be opened.")
        case .alreadySending: String(localized:"This message is already being sent.")
        case .address: String(localized: "Enter a valid email address.")
        case .server: String(localized: "Check the server names and ports.")
        case .password: String(localized: "Enter your password or app password.")
        case .login: String(localized: "Sign-in failed. Check your username and app password.")
        case .certificate: String(localized: "The server could not establish a trusted TLS connection.")
        case .network: String(localized: "Could not connect. Check the server and your connection.")
        case .response: String(localized: "The server sent an unexpected response.")
        case .changed: String(localized: "The mailbox changed. Refresh and try again.")
        case .storage: String(localized: "Cannot access protected storage. Unlock your device and try again.")
        case .size: String(localized: "This message exceeds the 25 MB download limit.")
        case .attachment: String(localized: "Choose readable files totaling 15 MB or less.")
        case .unsupported: String(localized: "This server does not support that action.")
        case .recipients: String(localized: "Enter valid email addresses separated by commas.")
        case .header: String(localized: "Check the sender and subject for invalid characters.")
        case .submission: String(localized: "Check your sending identity and the Drafts and Sent folders.")
        case .refused: String(localized: "The server declined this change.")
        case .unknownSend: String(localized: "Delivery could not be confirmed. Check Sent before retrying.")
        case .sentCopy: String(localized: "Message sent. The copy could not be saved in Sent.")
        }
    }
}

struct Endpoint: Codable, Equatable {
    var host = ""
    var port = 443
    var startTLS = false
    var valid: Bool {
        guard (1...65535).contains(port), host.utf8.count <= 253 else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return labels.allSatisfy { label in
            (1...63).contains(label.count) && label.first != "-" && label.last != "-" &&
            label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}

struct Credentials: Codable, Equatable {
    var password = ""
    var outgoing = ""
}

struct Account: Identifiable, Codable, Equatable {
    var id = UUID()
    var email = ""
    var name = ""
    var label = ""
    var username = ""
    var kind = MailKind.jmap
    var incoming = Endpoint()
    var smtp = Endpoint(port: 465)
    var smtpUser = ""
    var separateLogin = false
    var saveSent = true
    var signature = ""
    var title: String { label.isEmpty ? email : label }
    var login: String { username.isEmpty ? email : username }
    var sender: String { name.isEmpty ? email : name }

    func validated(_ secrets: Credentials) throws -> Account {
        var copy = self
        copy.email = email.trimmed
        copy.name = name.trimmed
        copy.label = label.trimmed
        copy.username = username.trimmed
        copy.smtpUser = smtpUser.trimmed
        copy.incoming.host = incoming.host.trimmed.lowercased()
        copy.smtp.host = smtp.host.trimmed.lowercased()
        guard Address.valid(copy.email) else { throw MailIssue.address }
        guard copy.incoming.valid, kind == .jmap || copy.smtp.valid else { throw MailIssue.server }
        guard [copy.name, copy.login, copy.smtpUser, copy.label].allSatisfy({ $0.safeHeader }),
              !copy.login.contains(":") else { throw MailIssue.header }
        guard !secrets.password.isEmpty, secrets.password.safeHeader,
              kind == .jmap || !separateLogin || (!copy.smtpUser.isEmpty && !secrets.outgoing.isEmpty && secrets.outgoing.safeHeader)
        else { throw MailIssue.password }
        return copy
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var safeHeader: Bool { rangeOfCharacter(from: .controlCharacters) == nil }
}

enum Address {
    static func valid(_ text: String) -> Bool {
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, text.utf8.count <= 254, (1...64).contains(parts[0].count),
              !parts[0].hasPrefix("."), !parts[0].hasSuffix("."), !parts[0].contains(".."),
              Endpoint(host: String(parts[1])).valid else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.!#$%&'*+-/=?^_`{|}~")
        return parts[0].unicodeScalars.allSatisfy(allowed.contains)
    }
    static func list(_ text: String) throws -> [String] {
        let items = text.split(whereSeparator: { $0 == "," || $0 == ";" }).map { String($0).trimmed }
        guard text.safeHeader, items.allSatisfy(valid) else { throw MailIssue.recipients }
        return items
    }
}

enum Role: String, Codable, CaseIterable {
    case inbox, sent, drafts, archive, junk, trash, other
    var title: String {
        switch self {
        case .inbox: String(localized: "Inbox")
        case .sent: String(localized: "Sent")
        case .drafts: String(localized: "Drafts")
        case .archive: String(localized: "Archive")
        case .junk: String(localized: "Junk")
        case .trash: String(localized: "Trash")
        case .other: String(localized: "Folder")
        }
    }
    var icon: String {
        switch self {
        case .inbox: "tray"
        case .sent: "paperplane"
        case .drafts: "doc"
        case .archive: "archivebox"
        case .junk: "exclamationmark.shield"
        case .trash: "trash"
        case .other: "folder"
        }
    }
}

struct Folder: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let role: Role
    var unread: Int?
    var title: String { role == .other ? name : role.title }

    init(id: String, name: String = "", role: String = "", unread: Int? = nil) {
        self.id = id
        self.name = name.isEmpty ? id : name
        self.unread = unread.map { min(Int(Int32.max),max(0,$0)) }
        let inferred = ["sent messages":"sent","sent items":"sent","deleted items":"trash","spam":"junk",
                        "gesendet":"sent","papierkorb":"trash","archiv":"archive","entwürfe":"drafts"]
        let value = self.name.lowercased()
        self.role = Role(rawValue: role.isEmpty ? inferred[value] ?? value : role) ?? .other
    }
}

struct Location: Hashable, Codable {
    let account: UUID
    let folder: String
}

struct MessageID: Hashable, Codable {
    let location: Location
    let remote: String
    var epoch: UInt32 = 0
}

struct Letter: Identifiable, Codable, Equatable {
    let id: MessageID
    var blob = ""
    var sender = ""
    var address = ""
    var to = [String]()
    var subject = ""
    var snippet = ""
    var date = Date()
    var seen = false
    var starred = false
    var attached = false
    var size = 0
    var title: String { subject.trimmed.isEmpty ? String(localized: "No subject") : subject }
    var author: String { sender.isEmpty ? (address.isEmpty ? String(localized: "Unknown sender") : address) : sender }
}

struct MailPage {
    var items: [Letter]
    var next: Int?
}

struct Attachment: Identifiable, Codable, Equatable {
    var id = UUID()
    let name: String
    let type: String
    let data: Data
    static let maxTotal = 15 * 1024 * 1024
    init(name: String, type: String, data: Data) {
        let clean = name.components(separatedBy: CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))).joined(separator: "_")
        self.name = clean.trimmed.isEmpty || clean.hasPrefix(".") ? "attachment" : String(clean.prefix(150))
        self.type = type.safeHeader && type.range(of: #"^[a-zA-Z0-9._+-]+/[a-zA-Z0-9._+-]+$"#, options: .regularExpression) != nil ? type : "application/octet-stream"
        self.data = data
    }
    var fields: Fields { ["name":name, "type":type, "data":data] }
    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file) }
}

struct Content {
    var text = ""
    var messageID = ""
    var references = [String]()
    var replyTo = [String]()
    var to = [String]()
    var cc = [String]()
    var files = [Attachment]()
}

struct Draft: Identifiable, Codable, Equatable {
    var id = UUID()
    var account: UUID
    var to = ""
    var cc = ""
    var bcc = ""
    var subject = ""
    var body = ""
    var parent = ""
    var references = [String]()
    var files = [Attachment]()
    var updated = Date()
    var empty: Bool { [to, cc, bcc, subject, body].allSatisfy(\.isEmpty) && files.isEmpty }
    var title: String { subject.isEmpty ? String(localized: "No subject") : subject }

    mutating func updateSignature(from old: String, to new: String) {
        guard old != new else { return }
        let previous = old.isEmpty ? "" : "\n\n" + old
        let current = new.isEmpty ? "" : "\n\n" + new
        // Only replace an intact signature. Keep the user's own edits.
        if !previous.isEmpty {
            if body.hasSuffix(previous) {
                body = String(body.dropLast(previous.count)) + current
            } else if let range = body.range(of:previous + "\n\n",options:.backwards),
                      body[range.upperBound...].contains("\n> ") {
                body.replaceSubrange(range, with:current + "\n\n")
            }
        } else if let quote = body.range(of:"\n> "),
                  let start = body[..<quote.lowerBound].range(of:"\n\n",options:.backwards) {
            body.insert(contentsOf:current,at:start.lowerBound)
        } else {
            body += current
        }
    }

    func delivery(from owner: Account) throws -> Delivery {
        guard owner.id == account, subject.safeHeader, owner.name.safeHeader,
              parent.safeHeader, references.allSatisfy(\.safeHeader) else { throw MailIssue.header }
        guard files.reduce(0, { $0 + $1.data.count }) <= Attachment.maxTotal else { throw MailIssue.attachment }
        let visible = try Address.list(to)
        let copies = try Address.list(cc)
        let privateCopies = try Address.list(bcc)
        // Never silently promote a blind recipient to a publicly visible header.
        let publicAddresses = Set((visible + copies).map { $0.lowercased() })
        guard !privateCopies.contains(where:{ publicAddresses.contains($0.lowercased()) })
        else { throw MailIssue.bccConflict }
        let d = Delivery(account:owner,draft:self,to:visible,cc:copies,bcc:privateCopies)
        guard !d.recipients.isEmpty, d.recipients.count <= 100 else { throw MailIssue.recipients }
        return d
    }
}

struct Delivery {
    let account: Account
    let draft: Draft
    let to: [String]
    let cc: [String]
    let bcc: [String]
    var recipients: [String] {
        var seen = Set<String>()
        return (to + cc + bcc).filter { seen.insert($0).inserted }
    }
    var fields: Fields {
        ["name":account.name, "email":account.email, "subject":draft.subject, "body":draft.body,
         "parent":draft.parent, "references":draft.references, "to":to, "cc":cc,
         "attachments":draft.files.map(\.fields)]
    }
}
