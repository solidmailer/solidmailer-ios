import SwiftUI
import UniformTypeIdentifiers

struct ReadButton: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    let letter: Letter
    var body: some View {
        Button {
            Task { await store.change(letter,.seen(!letter.seen)) }
        } label: {
            Label(letter.seen ? locale.mailString("Mark unread") : locale.mailString("Mark read"),
                  systemImage:letter.seen ? "envelope" : "envelope.open")
        }.tint(.blue).disabled(store.changing.contains(letter.id))
    }
}

struct StarButton: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    let letter: Letter
    var body: some View {
        Button {
            Task { await store.change(letter,.starred(!letter.starred)) }
        } label: {
            Label(letter.starred ? locale.mailString("Remove star") : locale.mailString("Star"),
                  systemImage:letter.starred ? "star.fill" : "star")
        }.tint(.orange).disabled(store.changing.contains(letter.id)).accessibilityIdentifier("star")
    }
}

struct MoveButton: View {
    @Environment(\.locale) private var locale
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
                Label(role == .trash ? locale.mailString("Move to Trash") : role.title(in:locale), systemImage:role.icon)
            }.tint(role == .trash ? .red : .brand).disabled(store.changing.contains(letter.id))
        }
    }
}

struct MoveMenu: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    let letter: Letter
    var body: some View {
        let folders = store.folders(letter.id.location.account).filter { $0.id != letter.id.location.folder }
        if !folders.isEmpty {
            Menu {
                ForEach(folders) { folder in
                    Button { Task { await store.change(letter,.move(folder.id)) } } label: {
                        Label(folder.title(in:locale),systemImage:folder.role.icon)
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
    static func responding(_ kind: ResponseKind, letter: Letter, content: Content, account: Account,
                           sent: Bool = false, locale: Locale = .current) -> Draft {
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
        let date = letter.date.formatted(Date.FormatStyle(date:.abbreviated,time:.shortened,locale:locale))
        let author = letter.author(in:locale)
        let line = locale.mailString("\(author) wrote on \(date)")
        let quoted = content.text.components(separatedBy:.newlines).map { "> "+$0 }.joined(separator:"\n")
        let signature = account.signature.isEmpty ? "" : "\n\n"+account.signature
        result.body = signature+"\n\n"+line+"\n"+quoted
        return result
    }
}

struct Reader: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let letter: Letter
    @State private var content: Content?
    @State private var error: MailIssue?
    @State private var file: Attachment?
    @State private var exporting = false
    @State private var retry = 0
    @State private var details = false
    @State private var plain = false

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Text(verbatim:letter.title(in:locale)).font(.title2.bold()).textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("message-subject")
                header
                Divider()
                if let content {
                    if let html = content.formatted, !plain {
                        FormattedMail(html:html,plain:$plain)
                    } else {
                        Text(verbatim:content.text.isEmpty ? letter.snippet : content.text)
                            .font(.body).lineSpacing(5).textSelection(.enabled)
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .accessibilityIdentifier("plain-mail")
                    }
                    ForEach(content.files) { part in
                        AttachmentCard(part:part) {
                            file = part
                            exporting = true
                        }
                    }
                } else if let error {
                    Feedback(issue:error)
                    Button("Try again") { retry += 1 }
                } else { MailSkeleton(reader:true) }
            }
            .padding(.horizontal,20).padding(.vertical,16)
            .frame(maxWidth:720).frame(maxWidth:.infinity)
        }
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge:.bottom,spacing:0) {
            ReaderActions(letter:letter,content:content)
        }
        .toolbar {
            ToolbarItemGroup(placement:.primaryAction) {
                StarButton(letter:letter)
                Menu {
                    ReadButton(letter:letter)
                    MoveMenu(letter:letter)
                    MoveButton(letter:letter,role:.junk)
                    if content?.formatted != nil {
                        Button { plain.toggle() } label: {
                            Label(plain ? locale.mailString("Show formatted email") : locale.mailString("Show plain text"),
                                  systemImage:plain ? "doc.richtext" : "doc.plaintext")
                        }
                        .accessibilityIdentifier("change-format")
                    }
                } label: { Label("More actions",systemImage:"ellipsis.circle") }
                .accessibilityIdentifier("message-more")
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
            if case .failure = result { store.alert = .fileSave }
            file = nil
        }
    }

    private var header: some View {
        VStack(alignment:.leading,spacing:12) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration:0.18)) { details.toggle() }
            } label: {
                HStack(spacing:12) {
                    Avatar(title:letter.author(in:locale),seed:letter.address,size:44)
                    VStack(alignment:.leading,spacing:4) {
                        Text(verbatim:letter.author(in:locale)).font(.headline).foregroundStyle(.primary)
                        if !letter.address.isEmpty && letter.address != letter.author(in:locale) {
                            Text(verbatim:letter.address).font(.subheadline).foregroundStyle(Color.detail)
                                .fixedSize(horizontal:false,vertical:true)
                        }
                        if letter.date != .distantPast {
                            Text(letter.date.formatted(Date.FormatStyle(date:.abbreviated,time:.shortened,locale:locale)))
                                .font(.caption).foregroundStyle(Color.detail)
                        }
                    }
                    Spacer(minLength:0)
                    Image(systemName:details ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.detail)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("recipient-details")
            .accessibilityHint("Show or hide recipients")
            .sensoryFeedback(.selection,trigger:details)
            if details {
                VStack(alignment:.leading,spacing:10) {
                    LabeledContent("To",value:(content?.to ?? letter.to).joined(separator:", "))
                    if let content, !content.cc.isEmpty { LabeledContent("Cc",value:content.cc.joined(separator:", ")) }
                    if let content, !content.replyTo.isEmpty {
                        LabeledContent("Reply to",value:content.replyTo.joined(separator:", "))
                    }
                    if let owner = store.account(letter.id.location.account) { LabeledContent("Account",value:owner.email) }
                }
                .font(.subheadline).textSelection(.enabled).padding(14)
                .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:MailStyle.cardRadius))
                .transition(.opacity)
            }
        }
    }
}

private struct AttachmentCard: View {
    @Environment(\.locale) private var locale
    let part: Attachment
    let save: () -> Void
    var body: some View {
        Button(action:save) {
            HStack(spacing:12) {
                Image(systemName:part.symbol).font(.title3).foregroundStyle(Color.brand)
                    .frame(width:38,height:42).background(Color.brand.opacity(0.10),in:RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:part.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                        .truncationMode(.middle).foregroundStyle(.primary)
                    Text(part.sizeLabel(in:locale)).font(.caption).foregroundStyle(Color.detail)
                }
                Spacer(minLength:0)
                Image(systemName:"arrow.down.circle").font(.title2).foregroundStyle(Color.brand)
            }
            .padding(12)
            .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:MailStyle.cardRadius))
        }
        .buttonStyle(.plain).accessibilityHint("Save to Files")
        .accessibilityIdentifier("save-attachment")
    }
}

private struct ReaderActions: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    let letter: Letter
    let content: Content?

    var body: some View {
        HStack(spacing:0) {
            Button { respond(.reply) } label: { Label("Reply",systemImage:"arrowshape.turn.up.left") }
                .disabled(content == nil).accessibilityIdentifier("reply")
            Button { respond(.everyone) } label: { Label("Reply all",systemImage:"arrowshape.turn.up.left.2") }
                .disabled(content == nil).accessibilityIdentifier("reply-all")
            Button { respond(.forward) } label: { Label("Forward",systemImage:"arrowshape.turn.up.right") }
                .disabled(content == nil).accessibilityIdentifier("forward")
            MoveButton(letter:letter,role:.archive)
            MoveButton(letter:letter,role:.trash)
        }
        .labelStyle(ActionLabel()).buttonStyle(.borderless)
        .frame(maxWidth:560).padding(.horizontal,8).padding(.vertical,4)
        .frame(maxWidth:.infinity).background(.bar)
        .overlay(alignment:.top) { Divider() }
    }

    private func respond(_ kind: ResponseKind) {
        guard let content, let account = store.account(letter.id.location.account) else { return }
        let sent = store.folder(letter.id.location)?.role == .sent
        store.draft = .responding(kind,letter:letter,content:content,account:account,sent:sent,locale:locale)
    }
}

private struct ActionLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration).labelStyle(.iconOnly).font(.title3).frame(maxWidth:.infinity,minHeight:44)
            .contentShape(Rectangle())
    }
}
