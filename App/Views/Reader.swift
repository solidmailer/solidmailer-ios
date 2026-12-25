import SwiftUI
import UniformTypeIdentifiers

struct ReadButton: View {
    @Environment(MailStore.self) private var store
    let letter: Letter
    var body: some View {
        Button {
            Task { await store.change(letter,.seen(!letter.seen)) }
        } label: {
            Label(letter.seen ? String(localized:"Mark unread") : String(localized:"Mark read"),
                  systemImage:letter.seen ? "envelope" : "envelope.open")
        }.tint(.blue).disabled(store.changing.contains(letter.id))
    }
}

struct StarButton: View {
    @Environment(MailStore.self) private var store
    let letter: Letter
    var body: some View {
        Button {
            Task { await store.change(letter,.starred(!letter.starred)) }
        } label: {
            Label(letter.starred ? String(localized:"Remove star") : String(localized:"Star"),
                  systemImage:letter.starred ? "star.fill" : "star")
        }.tint(.orange).disabled(store.changing.contains(letter.id)).accessibilityIdentifier("star")
    }
}

struct MoveButton: View {
    @Environment(MailStore.self) private var store
    let letter: Letter
    let role: Role
    var body: some View {
        let owner = letter.id.location.account
        if store.account(owner)?.kind != .pop,
           let folder = store.folders(owner).first(where:{ $0.role == role }), folder.id != letter.id.location.folder {
            Button {
                Task { await store.change(letter,.move(folder.id)) }
            } label: {
                Label(role == .trash ? String(localized:"Move to Trash") : role.title, systemImage:role.icon)
            }.tint(role == .trash ? .red : .brand).disabled(store.changing.contains(letter.id))
        }
    }
}

struct MoveMenu: View {
    @Environment(MailStore.self) private var store
    let letter: Letter
    var body: some View {
        let folders = store.folders(letter.id.location.account).filter { $0.id != letter.id.location.folder }
        if !folders.isEmpty {
            Menu {
                ForEach(folders) { folder in
                    Button { Task { await store.change(letter,.move(folder.id)) } } label: {
                        Label(folder.title,systemImage:folder.role.icon)
                    }
                }
            } label: { Label("Move to folder",systemImage:"folder") }
                .disabled(store.changing.contains(letter.id))
        }
    }
}

struct FileDocumentData: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let bytes: Data
    init(_ data: Data) { bytes = data }
    init(configuration: ReadConfiguration) throws { bytes = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:bytes) }
}

enum ResponseKind { case reply, everyone, forward }

extension Draft {
    static func responding(_ kind: ResponseKind, letter: Letter, content: Content, account: Account, sent: Bool = false) -> Draft {
        var result = Draft(account:account.id)
        let forwarding = kind == .forward
        var recipients = Set<String>()
        func include(_ s: String) -> Bool {
            let key = s.lowercased()
            return Address.valid(s) && key != account.email.lowercased() && recipients.insert(key).inserted
        }
        if forwarding {
            result.files = content.files
        } else {
            // A missing or malformed reply address must never redirect a private reply
            // to a list of other recipients. Use To only for the user's own sent mail.
            let ownMessage = sent && letter.address.caseInsensitiveCompare(account.email) == .orderedSame
            let candidates = content.replyTo.isEmpty ? (ownMessage ? content.to : [letter.address]) : content.replyTo
            let primary = candidates.filter(include)
            result.to = primary.joined(separator:", ")
            if kind == .everyone {
                result.cc = (content.to + content.cc).filter(include).joined(separator:", ")
            }
            if content.messageID.safeHeader && !content.messageID.isEmpty {
                result.parent = content.messageID
                result.references = Array((content.references + [content.messageID]).filter(\.safeHeader).suffix(20))
            }
        }
        let prefix = forwarding ? "Fwd: " : "Re: "
        result.subject = (letter.subject.lowercased().hasPrefix(prefix.lowercased()) ? "" : prefix) + letter.subject
        let date = letter.date.formatted(date:.abbreviated,time:.shortened)
        let line = String(localized:"\(letter.author) wrote on \(date)")
        let quoted = content.text.components(separatedBy:.newlines).map { "> "+$0 }.joined(separator:"\n")
        let signature = account.signature.isEmpty ? "" : "\n\n"+account.signature
        result.body = signature+"\n\n"+line+"\n"+quoted
        return result
    }
}

struct Reader: View {
    @Environment(MailStore.self) private var store
    let letter: Letter
    @State private var content: Content?
    @State private var error: String?
    @State private var file: Attachment?
    @State private var exporting = false
    @State private var retry = 0
    @State private var details = false

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Text(verbatim:letter.title).font(.title3.bold()).textSelection(.enabled)
                    .accessibilityIdentifier("message-subject")
                header
                Divider()
                if let content {
                    Text(verbatim:content.text.isEmpty ? letter.snippet : content.text)
                        .font(.body).lineSpacing(4).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading)
                    ForEach(content.files) { part in
                        Button {
                            file = part
                            exporting = true
                        } label: {
                            HStack {
                                Image(systemName:"doc").font(.title2)
                                VStack(alignment:.leading) {
                                    Text(verbatim:part.name).fontWeight(.medium).lineLimit(2)
                                    Text(part.sizeLabel).font(.caption).foregroundStyle(Color.detail)
                                }
                                Spacer()
                                Image(systemName:"square.and.arrow.down")
                            }.padding(14).background(Color.mist,in:RoundedRectangle(cornerRadius:14))
                        }.accessibilityHint("Save to Files")
                    }
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:8) { responseButtons(content) }.font(.subheadline)
                        VStack(alignment:.leading,spacing:12) { responseButtons(content) }
                    }.buttonStyle(.bordered)
                } else if let error {
                    Feedback(text:error)
                    Button("Try again") { retry += 1 }
                } else { ProgressView().frame(maxWidth:.infinity) }
            }
            .padding(16).frame(maxWidth:720).frame(maxWidth:.infinity)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement:.primaryAction) {
                StarButton(letter:letter)
                MoveButton(letter:letter,role:.archive)
                Menu {
                    ReadButton(letter:letter)
                    MoveMenu(letter:letter)
                    MoveButton(letter:letter,role:.junk)
                    MoveButton(letter:letter,role:.trash)
                } label: { Label("More actions",systemImage:"ellipsis.circle") }
            }
        }
        .task(id:retry) {
            error = nil
            do {
                content = try await store.open(letter)
                if !letter.seen && !Task.isCancelled { await store.change(letter,.seen(true)) }
            }
            catch is CancellationError {}
            catch { self.error = MailStore.describe(error) }
        }
        .fileExporter(isPresented:$exporting,document:file.map { FileDocumentData($0.data) },
                      contentType:.data,defaultFilename:file?.name) { result in
            if case .failure = result { store.alert = String(localized:"The file could not be saved.") }
            file = nil
        }
    }

    private var header: some View {
        VStack(alignment:.leading,spacing:10) {
            Button { details.toggle() } label: {
                HStack {
                    Avatar(title:letter.author)
                    VStack(alignment:.leading,spacing:3) {
                        Text(verbatim:letter.author).font(.headline).foregroundStyle(.primary)
                        if !letter.address.isEmpty && letter.address != letter.author {
                            Text(verbatim:letter.address).font(.subheadline).foregroundStyle(Color.detail)
                                .fixedSize(horizontal:false,vertical:true)
                        }
                        if letter.date != .distantPast {
                            Text(letter.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(Color.detail)
                        }
                    }
                    Spacer()
                    Image(systemName:details ? "chevron.up" : "chevron.down").font(.caption)
                }
            }.buttonStyle(.plain)
            if details {
                Group {
                    LabeledContent("To",value:(content?.to ?? letter.to).joined(separator:", "))
                    if let content, !content.cc.isEmpty { LabeledContent("Cc",value:content.cc.joined(separator:", ")) }
                    if let owner = store.account(letter.id.location.account) { LabeledContent("Account",value:owner.email) }
                }.font(.subheadline).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private func responseButtons(_ content: Content) -> some View {
        if let account = store.account(letter.id.location.account) {
            let sent = store.folder(letter.id.location)?.role == .sent
            Button { store.draft = .responding(.reply,letter:letter,content:content,account:account,sent:sent) } label: {
                Label("Reply",systemImage:"arrowshape.turn.up.left")
            }.accessibilityIdentifier("reply")
            Button { store.draft = .responding(.everyone,letter:letter,content:content,account:account,sent:sent) } label: {
                Label("Reply all",systemImage:"arrowshape.turn.up.left.2")
            }
            Button { store.draft = .responding(.forward,letter:letter,content:content,account:account,sent:sent) } label: {
                Label("Forward",systemImage:"arrowshape.turn.up.right")
            }
        }
    }
}
