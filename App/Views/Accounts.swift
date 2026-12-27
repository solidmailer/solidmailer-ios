import SwiftUI

struct AddAccount: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingEmail: Bool
    @State private var manual = false
    @State private var searching = false
    @State private var noServers = false
    @State private var query: String?
    @State private var found = [ServerSuggestion]()
    @Environment(\.scenePhase) private var phase
    @State private var setup = AccountSetup()
    @State private var saved: AccountSetup?
    @State private var restored = false
    @State private var clearing = false
    @State private var busy = false
    @State private var error: MailIssue?
    var first = false

    var body: some View {
        NavigationStack {
            Form {
                if restored {
                    fields
                } else if let error {
                    Feedback(issue:error)
                    Button("Try again") { restore() }
                    Button("Clear saved setup",role:.destructive) { clearing = true }
                }
            }
            .disabled(busy)
            .onAppear { restore() }
            .onChange(of:phase) {
                if phase == .active { restore() } else { remember() }
            }
            .onDisappear { remember() }
            .onChange(of:editingEmail) { wasEditing, editing in
                if wasEditing && !editing && !manual && found.isEmpty && ServerSuggestion.domain(for:setup.account.email) != nil {
                    findServers()
                }
            }
            .onChange(of:setup.account.email) {
                guard !manual else { return }
                if query != ServerSuggestion.domain(for:setup.account.email) {
                    query = nil
                    searching = false
                    found = []
                }
                if error == .address { error = nil }
            }
            .task(id:query) {
                guard let domain = query, searching else { return }
                let results = await ServerSuggestion.discover(domain)
                guard !Task.isCancelled, !manual, domain == query,
                      domain == ServerSuggestion.domain(for:setup.account.email) else { return }
                found = results
                searching = false
                if results.isEmpty {
                    showManual()
                    noServers = true
                }
            }
            .task(id:setup) {
                do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
                remember()
            }
            .confirmationDialog("Clear saved setup?",isPresented:$clearing,titleVisibility:.visible) {
                Button("Clear saved setup",role:.destructive) { clear() }
            }
            .sensoryFeedback(.error,trigger:error) { _, value in value != nil }
            .scrollDismissesKeyboard(.interactively)
            .listSectionSpacing(.compact)
            .toolbar(first ? .hidden : .visible,for:.navigationBar)
            .scrollContentBackground(.hidden)
            .frame(maxWidth:first ? 520 : .infinity)
            .frame(maxWidth:.infinity)
            .background(Color.mist)
            .navigationTitle(first ? "" : locale.mailString("Add account"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !first {
                    ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    @ViewBuilder private var fields: some View {
        Section {
            TextField("Email address",text:$setup.account.email,prompt:Text("Email address").foregroundStyle(Color.detail)).addressInput().textContentType(.username)
                .focused($editingEmail).submitLabel(.next)
                .onSubmit { editingEmail = false }
                .accessibilityIdentifier("email")
            PasswordField("Password",text:$setup.secrets.password,id:"password").id(setup.account.id)
            TextField("Your name",text:$setup.account.name,prompt:Text("Your name").foregroundStyle(Color.detail)).textContentType(.name)
        } header: {
            if first {
                VStack(spacing:18) {
                    Wordmark(large:true)
                    Text("Add your mailbox").font(.title2.bold())
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal:false,vertical:true)
                }
                .frame(maxWidth:.infinity)
                .textCase(nil)
                .foregroundStyle(.primary)
                .padding(.top,18).padding(.bottom,12)
            }
        } footer: {
            Text("Use an app password if your provider requires one.").foregroundStyle(Color.detail)
        }
        if let error { Feedback(issue:error) }
        if manual {
            if noServers {
                Text("No settings found. Enter your server details.").font(.subheadline)
                    .foregroundStyle(Color.detail).listRowBackground(Color.clear)
            }
            servers
            connectButton
        } else {
            suggestions
        }
        if !setup.empty {
            Section {
                Button("Clear saved setup",role:.destructive) { clearing = true }
                    .accessibilityIdentifier("clear-setup")
            } footer: {
                Text("Setup is saved in this device’s Keychain until you connect.").foregroundStyle(Color.detail)
            }
        }
        if first {
            Section {
                LanguageLink()
                NavigationLink { About() } label: { Label("About solidMailer",systemImage:"info.circle") }
            }
            .font(.subheadline)
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder private var suggestions: some View {
        if searching {
            Section {
                HStack(spacing:12) {
                    ProgressView()
                    Text("Finding mail servers…").foregroundStyle(Color.detail)
                }
            }
        } else if !found.isEmpty {
            Section("Choose a server") {
                ForEach(found) { option in
                    Button { accept(option) } label: {
                        HStack(spacing:12) {
                            Image(systemName:"server.rack").foregroundStyle(Color.brand)
                            VStack(alignment:.leading,spacing:4) {
                                Text(verbatim:option.kind.title).font(.headline)
                                serverName(option.incoming)
                                if let smtp = option.smtp { serverName(smtp) }
                            }
                            Spacer(minLength:0)
                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(Color.detail)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("use-"+option.kind.rawValue)
                }
            }
        } else {
            Section {
                Button(action:findServers) {
                    Text("Find mail servers").fontWeight(.semibold)
                        .frame(maxWidth:.infinity,minHeight:32).foregroundStyle(.white)
                }
                .listRowBackground(Color.pine)
                .accessibilityIdentifier("find-servers")
            } footer: {
                Text("Only the domain is used for discovery.").foregroundStyle(Color.detail)
            }
        }
        Section {
            Button { showManual() } label: {
                Label("Set up manually",systemImage:"slider.horizontal.3")
            }
            .accessibilityIdentifier("manual-setup")
        }
    }

    private func serverName(_ endpoint: Endpoint) -> some View {
        Text(verbatim:endpoint.host+":"+String(endpoint.port)+(endpoint.startTLS ? " · STARTTLS" : " · TLS"))
            .font(.subheadline).foregroundStyle(Color.detail)
            .fixedSize(horizontal:false,vertical:true)
    }

    private func findServers() {
        guard !manual, !searching else { return }
        guard let domain = ServerSuggestion.domain(for:setup.account.email) else {
            if Address.valid(setup.account.email.trimmed) { showManual() }
            else { error = .address }
            return
        }
        error = nil
        searching = true
        query = domain
    }

    private func showManual() {
        query = nil
        searching = false
        found = []
        error = nil
        manual = true
    }

    private func accept(_ option: ServerSuggestion) {
        setup.account.kind = option.kind
        setup.account.incoming = option.incoming
        if let smtp = option.smtp { setup.account.smtp = smtp }
        showManual()
    }

    private var servers: some View {
        Section {
            Picker("Protocol",selection:protocolChoice) {
                ForEach(MailKind.allCases) { kind in Text(verbatim:kind.title).tag(kind) }
            }
            serverField("Incoming server",host:$setup.account.incoming.host,example:"mail.example.com")
                .accessibilityIdentifier("host")
            if setup.account.kind != .jmap {
                serverField("SMTP server",host:$setup.account.smtp.host,example:"smtp.example.com")
                    .accessibilityIdentifier("smtpHost")
            }
            DisclosureGroup("Advanced settings",isExpanded:$setup.advanced) {
                TextField("Account label",text:$setup.account.label,prompt:Text("Account label").foregroundStyle(Color.detail))
                TextField("Username",text:$setup.account.username,prompt:Text("Use email address").foregroundStyle(Color.detail)).addressInput()
                EndpointFields(endpoint:$setup.account.incoming, kind:setup.account.kind)
                if setup.account.kind != .jmap {
                    EndpointFields(endpoint:$setup.account.smtp, kind:nil)
                    Toggle("Separate SMTP login",isOn:$setup.account.separateLogin)
                    if setup.account.separateLogin {
                        TextField("SMTP username",text:$setup.account.smtpUser,prompt:Text("SMTP username").foregroundStyle(Color.detail)).addressInput()
                        PasswordField("SMTP password",text:$setup.secrets.outgoing,id:"smtp-password")
                    }
                    if setup.account.kind == .imap { Toggle("Save a copy in Sent",isOn:$setup.account.saveSent) }
                }
            }
        } footer: {
            if setup.account.kind == .pop {
                Text("POP3 reads the inbox only. Stars and read status stay on this device.").foregroundStyle(Color.detail)
            } else if setup.account.kind == .jmap {
                Text("For solidMailer, use the mail server hostname.").foregroundStyle(Color.detail)
            } else if !setup.account.separateLogin {
                Text("The same login is used for both servers.").foregroundStyle(Color.detail)
            }
        }
    }

    private var connectButton: some View {
        Section {
            Button(action:connect) {
                HStack {
                    Spacer()
                    if busy { ProgressView().tint(.white) }
                    Text(busy ? locale.mailString("Connecting…") : locale.mailString("Add account")).fontWeight(.semibold)
                    Spacer()
                }.frame(minHeight:32).foregroundStyle(.white)
            }.disabled(busy).listRowBackground(Color.pine).accessibilityIdentifier("connect")
        }
    }

    private func serverField(_ label: LocalizedStringKey,host: Binding<String>,example: String) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(Color.detail)
            TextField(label,text:host,prompt:Text(verbatim:example).foregroundStyle(Color.detail)).serverInput()
        }
    }

    // Only a deliberate change of protocol should reset a restored port or STARTTLS choice.
    private var protocolChoice: Binding<MailKind> {
        Binding(get:{ setup.account.kind },set:{ kind in
            guard kind != setup.account.kind else { return }
            setup.account.kind = kind
            setup.account.incoming.startTLS = false
            setup.account.incoming.port = kind.port
        })
    }

    private func restore() {
        guard !restored else { return }
        do {
            saved = try store.unfinishedSetup()
            if let saved {
                setup = saved
                manual = saved.advanced || saved.account.kind != .jmap ||
                    saved.account.incoming != Endpoint() || !saved.account.smtp.host.isEmpty
            }
            restored = true
            error = nil
        } catch { self.error = MailStore.describe(error) }
    }

    private func remember() {
        guard restored, saved != setup, !(setup.empty && saved == nil) else { return }
        do {
            try store.saveSetup(setup)
            saved = setup.empty ? nil : setup
        } catch { self.error = MailStore.describe(error) }
    }

    private func clear() {
        do {
            try store.saveSetup(nil)
            saved = nil
            editingEmail = false
            query = nil
            manual = false
            searching = false
            noServers = false
            found = []
            setup = AccountSetup()
            restored = true
            error = nil
        } catch { self.error = MailStore.describe(error) }
    }

    private func connect() {
        remember()
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let input = Credentials(password:setup.secrets.password,
                                        outgoing:setup.account.kind != .jmap && setup.account.separateLogin ? setup.secrets.outgoing : "")
                try await store.add(setup.account,credentials:input)
                if !first { dismiss() }
            } catch { self.error = MailStore.describe(error) }
        }
    }
}

private struct PasswordField: View {
    @Environment(\.locale) private var locale
    private enum Entry { case masked, visible }
    @Environment(\.scenePhase) private var phase
    @FocusState private var focus: Entry?
    @Binding private var text: String
    @State private var revealed = false
    private let title: LocalizedStringKey
    private let id: String

    init(_ title: LocalizedStringKey,text: Binding<String>,id: String) {
        self.title = title
        self._text = text
        self.id = id
    }

    var body: some View {
        let prompt = Text(title).foregroundStyle(Color.detail)
        HStack(spacing:4) {
            Group {
                if revealed && phase == .active {
                    TextField(title,text:$text,prompt:prompt).focused($focus,equals:.visible)
                } else {
                    SecureField(title,text:$text,prompt:prompt).focused($focus,equals:.masked)
                }
            }
            .textContentType(.password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .privacySensitive()
            .accessibilityIdentifier(id)

            Button {
                let editing = focus != nil
                revealed.toggle()
                if editing { focus = revealed ? .visible : .masked }
            } label: {
                Image(systemName:revealed ? "eye.slash" : "eye")
                    .font(.body).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(revealed ? locale.mailString("Hide password") : locale.mailString("Show password"))
            .accessibilityIdentifier(id+"-visibility")
        }
        .listRowInsets(EdgeInsets(top:4,leading:16,bottom:4,trailing:8))
        .sensoryFeedback(.selection,trigger:revealed) { _, _ in phase == .active }
        .onChange(of:phase) { if phase != .active { revealed = false } }
        .onDisappear { revealed = false }
    }
}

private extension View {
    func serverInput() -> some View {
        keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}

private struct EndpointFields: View {
    @Environment(\.locale) private var locale
    @Binding var endpoint: Endpoint
    let kind: MailKind?

    var body: some View {
        if kind != .jmap {
            Picker(kind == nil ? locale.mailString("SMTP security") : locale.mailString("Incoming security"),selection:$endpoint.startTLS) {
                Text(verbatim:"TLS").tag(false)
                Text(verbatim:"STARTTLS").tag(true)
            }.onChange(of:endpoint.startTLS) {
                endpoint.port = endpoint.startTLS ? kind?.upgradedPort ?? 587 : kind?.port ?? 465
            }
        }
        LabeledContent(kind == nil ? locale.mailString("SMTP port") : locale.mailString("Incoming port")) {
            TextField("Port",value:$endpoint.port,format:.number.grouping(.never)).keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct Settings: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system

    var body: some View {
        NavigationStack {
            List {
                Section("Accounts") {
                    ForEach(store.data.accounts) { account in
                        NavigationLink { EditAccount(original:account) } label: {
                            HStack {
                                Avatar(title:account.title,color:MailStyle.accountColor(account,in:store.data.accounts))
                                VStack(alignment:.leading) {
                                    Text(verbatim:account.title).font(.headline).lineLimit(1)
                                    Text(verbatim:account.title == account.email ? account.kind.title : account.email).font(.caption).foregroundStyle(Color.detail)
                                }
                            }
                        }
                    }
                    Button { adding = true } label: { Label("Add account",systemImage:"plus.circle") }
                }
                Section("Preferences") {
                    AppearanceLink()
                    LanguageLink()
                }
                Section {
                    NavigationLink { About() } label: { Label("About solidMailer",systemImage:"info.circle") }
                } footer: {
                    Text("Recent headers and saved drafts stay on this device. Remote images are blocked.").foregroundStyle(Color.detail)
                }
            }
            .navigationTitle(locale.mailString("Settings"))
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("settings-done") } }
            .sheet(isPresented:$adding) { AddAccount() }
        }
        // UIKit can restore the old large title while popping the language picker.
        // Refresh just this sheet's navigation when its language changes.
        .id(locale.language.languageCode)
        .preferredColorScheme(appearance.scheme)
    }
}

private struct EditAccount: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var edit: Account
    @State private var password = ""
    @State private var outgoing = ""
    @State private var confirming = false
    @State private var busy = false
    @State private var problem: MailIssue?

    init(original: Account) {
        // A private editing copy keeps cancelled edits out of the store.
        _edit = State(initialValue:original)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Email address",value:edit.email)
                TextField("Account label",text:$edit.label,prompt:Text("Account label").foregroundStyle(Color.detail))
                TextField("Your name",text:$edit.name,prompt:Text("Your name").foregroundStyle(Color.detail))
            }
            Section("Signature") {
                TextEditor(text:$edit.signature).frame(minHeight:70)
            }
            Section {
                LabeledContent("Protocol",value:edit.kind.title)
                LabeledContent("Incoming server",value:edit.incoming.host+":"+String(edit.incoming.port))
                PasswordField("New app password",text:$password,id:"new-password")
                if edit.kind != .jmap {
                    LabeledContent("SMTP server",value:edit.smtp.host+":"+String(edit.smtp.port))
                    if edit.separateLogin { PasswordField("SMTP password",text:$outgoing,id:"smtp-password") }
                    if edit.kind == .imap { Toggle("Save a copy in Sent",isOn:$edit.saveSent) }
                }
            } footer: { Text("Leave passwords empty to keep them unchanged.").foregroundStyle(Color.detail) }
            if let problem { Feedback(issue:problem) }
            Button("Remove account",role:.destructive) { confirming = true }
        }
        .disabled(busy)
        .sensoryFeedback(.error,trigger:problem) { _, value in value != nil }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.confirmationAction) {
                Button("Save") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do { try await store.update(edit,newPassword:password,outgoing:outgoing); dismiss() }
                        catch { problem = MailStore.describe(error) }
                    }
                }.disabled(busy)
            }
        }
        .confirmationDialog("Remove account?",isPresented:$confirming,titleVisibility:.visible) {
            Button("Remove from this device",role:.destructive) {
                do { try store.remove(edit.id); dismiss() }
                catch { problem = MailStore.describe(error) }
            }
        } message: { Text("This removes saved drafts, cached mail and the password from this device. Server mail is kept.") }
    }
}

private struct About: View {
    var body: some View {
        List {
            Section {
                Wordmark()
                Link("Website",destination:URL(string:"https://www.solidmailer.dev/")!)
                Link("Source code",destination:URL(string:"https://github.com/solidmailer/solidmailer-ios")!)
            }
            Section("Open source licenses") {
                if let url = Bundle.main.url(forResource:"Notices",withExtension:"txt"),
                   let text = try? String(contentsOf:url, encoding:.utf8) {
                    Text(verbatim:text).font(.caption).textSelection(.enabled)
                }
            }
        }.navigationTitle("About solidMailer").toolbar(.visible,for:.navigationBar)
    }
}

#if DEBUG
#Preview("Add account") {
    AddAccount(first:true)
        .environment(MailStore(fixture:SampleMail()))
        .tint(.brand)
}
#endif
