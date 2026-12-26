import SwiftUI
import UniformTypeIdentifiers

struct Compose: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var draft: Draft
    @State private var expanded: Bool
    @State private var importing = false
    @State private var confirming = false
    @State private var retry = false
    @State private var noSubject = false
    @State private var sending = false
    @State private var importingFiles = false
    @State private var problem: MailIssue?
    @State private var dirty = false
    @FocusState private var focus: Field?
    private enum Field { case to, subject, body }

    init(initial: Draft) {
        // The sheet owns an editable snapshot until it is saved, discarded or sent.
        _draft = State(initialValue:initial)
        _expanded = State(initialValue:!initial.cc.isEmpty || !initial.bcc.isEmpty)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    Picker("From",selection:$draft.account) {
                        ForEach(store.data.accounts) { owner in
                            Text(verbatim:owner.email).tag(owner.id)
                        }
                    }.pickerStyle(.menu).accessibilityIdentifier("sender")
                        .onChange(of:draft.account) { old, new in
                            if let previous = store.account(old), let current = store.account(new) {
                                draft.updateSignature(from:previous.signature, to:current.signature)
                            }
                        }
                    Divider()
                    HStack {
                        recipient("To",text:$draft.to).focused($focus,equals:.to)
                            .accessibilityIdentifier("to")
                        if !expanded {
                            Button("Cc, Bcc") { expanded = true }.font(.subheadline)
                        }
                    }
                    if expanded {
                        Divider()
                        recipient("Cc",text:$draft.cc)
                        Divider()
                        recipient("Bcc",text:$draft.bcc)
                    }
                    Divider()
                    TextField("Subject",text:$draft.subject,prompt:Text("Subject").foregroundStyle(Color.detail)).font(.headline).focused($focus,equals:.subject)
                        .accessibilityIdentifier("subject")
                    Divider()
                    ForEach(draft.files) { file in
                        HStack(spacing:10) {
                            Image(systemName:"paperclip")
                            Text(verbatim:file.name).lineLimit(1)
                            Spacer()
                            Text(file.sizeLabel(in:locale)).foregroundStyle(Color.detail)
                            Button {
                                draft.files.removeAll { $0.id == file.id }
                            } label: { Label("Remove attachment",systemImage:"xmark.circle.fill").labelStyle(.iconOnly) }
                        }.font(.subheadline).padding(10).background(Color.mist,in:RoundedRectangle(cornerRadius:10))
                    }
                    Group {
                        if #available(iOS 18, *) {
                            BodyField(text:$draft.body)
                        } else {
                            TextField("Write a message",text:$draft.body,prompt:Text("Write a message").foregroundStyle(Color.detail),axis:.vertical)
                        }
                    }.lineLimit(10...).focused($focus,equals:.body).accessibilityIdentifier("body")
                }
                .padding().disabled(sending)
            }
            .sensoryFeedback(.error,trigger:problem) { _, value in value != nil }
            .sensoryFeedback(.warning,trigger:retry) { _, shown in shown }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("New message")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!draft.empty || sending || importingFiles)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Cancel") {
                        if draft.empty { discard() } else { confirming = true }
                    }.disabled(sending || importingFiles).accessibilityIdentifier("cancel")
                }
                ToolbarItem(placement:.primaryAction) {
                    Button { importing = true } label: { Label("Attach file",systemImage:"paperclip") }
                        .disabled(sending || importingFiles)
                }
                ToolbarItem(placement:.confirmationAction) {
                    if sending || importingFiles { ProgressView() }
                    else {
                        Button {
                            if store.needsDeliveryCheck(draft.id) { retry = true }
                            else if draft.subject.trimmed.isEmpty { noSubject = true }
                            else { send() }
                        } label: {
                            Label("Send",systemImage:"arrow.up.circle.fill").labelStyle(.iconOnly).font(.title2)
                        }.accessibilityIdentifier("send")
                    }
                }
            }
            .confirmationDialog("Keep this draft?",isPresented:$confirming,titleVisibility:.visible) {
                Button("Save draft") { save(close:true) }
                Button("Discard",role:.destructive) { discard() }
            }
            .alert("Send without a subject?",isPresented:$noSubject) {
                Button("Send") { send() }
                Button("Cancel",role:.cancel) {}
            }
            .alert("Send again?",isPresented:$retry) {
                Button("Send again",role:.destructive) { send(confirmedRetry:true) }
                Button("Cancel",role:.cancel) {}
            } message: { Text(MailIssue.unknownSend.message(in:locale)) }
            .alert("Mail",isPresented:Binding(get:{ problem != nil },set:{ if !$0 { problem = nil } })) {
                Button("OK") { problem = nil }
            } message: { Text(problem?.message(in:locale) ?? "") }
            .fileImporter(isPresented:$importing,allowedContentTypes:[.data],allowsMultipleSelection:true) { result in
                guard case .success(let urls) = result else { return }
                importingFiles = true
                let remaining = Attachment.maxTotal - draft.files.reduce(0) { $0+$1.data.count }
                Task {
                    defer { importingFiles = false }
                    do {
                        let files = try await Self.load(urls,remaining:remaining)
                        draft.files.append(contentsOf:files)
                    } catch { problem = .attachment }
                }
            }
            .onAppear { focus = draft.to.isEmpty ? .to : .body }
            .onChange(of:draft) { dirty = true }
            .onChange(of:phase) { if phase != .active && dirty && !sending { save(close:false) } }
            .task(id:draft) {
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
                if dirty && !sending { save(close:false) }
            }
        }
    }

    private func recipient(_ title: LocalizedStringKey, text: Binding<String>) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:8) {
            Text(title).font(.subheadline).foregroundStyle(Color.detail).accessibilityHidden(true)
            TextField(title,text:text,prompt:Text(verbatim:""),axis:.vertical).addressInput()
        }.frame(minHeight:32)
    }

    private func save(close: Bool) {
        do {
            try store.save(draft)
            dirty = false
            if close { store.draft = nil }
        } catch { problem = MailStore.describe(error) }
    }
    private func discard() {
        do { try store.discard(draft.id); dirty = false; store.draft = nil }
        catch { problem = MailStore.describe(error) }
    }
    private func send(confirmedRetry: Bool = false) {
        guard !sending else { return }
        focus = nil
        sending = true
        problem = nil
        Task {
            do {
                try await store.send(draft,confirmedRetry:confirmedRetry)
                dirty = false
                await store.refresh()
            } catch {
                problem = MailStore.describe(error)
                sending = false
            }
        }
    }

    nonisolated private static func load(_ urls: [URL], remaining: Int) async throws -> [Attachment] {
        var budget = remaining
        return try urls.map { url in
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            let values = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.contentTypeKey])
            guard values.isRegularFile == true, let size = values.fileSize, size <= budget else { throw MailIssue.attachment }
            let handle = try FileHandle(forReadingFrom:url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount:budget+1) ?? Data()
            guard data.count == size else { throw MailIssue.attachment }
            budget -= size
            return Attachment(name:url.lastPathComponent,type:values.contentType?.preferredMIMEType ?? "",data:data)
        }
    }
}

@available(iOS 18, *)
private struct BodyField: View {
    @Binding var text: String
    @State private var selection: TextSelection?

    var body: some View {
        TextField("Write a message",text:$text,selection:$selection,prompt:Text("Write a message").foregroundStyle(Color.detail),axis:.vertical)
            .onAppear {
                // Place the insertion point above prefilled signatures and quoted replies.
                if text.hasPrefix("\n\n") { selection = TextSelection(insertionPoint:text.startIndex) }
            }
    }
}
