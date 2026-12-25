import SwiftUI

struct AddAccount: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var account = Account()
    @State private var secrets = Credentials()
    @State private var advanced = false
    @State private var busy = false
    @State private var error: String?
    var first = false

    var body: some View {
        NavigationStack {
            Form {
                if first {
                    Section {
                        HStack(spacing:8) {
                            VStack(alignment:.leading,spacing:8) {
                                Wordmark()
                                Text("Add your mailbox").font(.title2.bold()).fixedSize(horizontal:false,vertical:true)
                            }
                            Spacer(minLength:0)
                            if !type.isAccessibilitySize {
                                Image("flight").resizable().scaledToFit().frame(width:66).accessibilityHidden(true)
                            }
                        }
                    }.listRowBackground(Color.clear).listRowInsets(EdgeInsets(top:6,leading:0,bottom:3,trailing:0))
                }
                Section {
                    TextField("Email address",text:$account.email,prompt:Text("Email address").foregroundStyle(Color.detail)).addressInput().textContentType(.username)
                        .accessibilityIdentifier("email")
                    SecureField("Password or app password",text:$secrets.password,prompt:Text("Password or app password").foregroundStyle(Color.detail))
                        .textContentType(.password).accessibilityIdentifier("password")
                    TextField("Your name",text:$account.name,prompt:Text("Your name").foregroundStyle(Color.detail)).textContentType(.name)
                } footer: {
                    Text("Use an app password if your provider requires one.").foregroundStyle(Color.detail)
                }
                Section {
                    Picker("Protocol",selection:$account.kind) {
                        ForEach(MailKind.allCases) { kind in Text(verbatim:kind.title).tag(kind) }
                    }.onChange(of:account.kind) {
                        account.incoming.startTLS = false
                        account.incoming.port = account.kind.port
                    }
                    serverField("Incoming server",host:$account.incoming.host,example:"mail.example.com")
                        .accessibilityIdentifier("host")
                    if account.kind != .jmap {
                        serverField("SMTP server",host:$account.smtp.host,example:"smtp.example.com")
                            .accessibilityIdentifier("smtpHost")
                    }
                    DisclosureGroup("Advanced settings",isExpanded:$advanced) {
                        TextField("Account label",text:$account.label,prompt:Text("Account label").foregroundStyle(Color.detail))
                        TextField("Username",text:$account.username,prompt:Text("Use email address").foregroundStyle(Color.detail)).addressInput()
                        EndpointFields(endpoint:$account.incoming, kind:account.kind)
                        if account.kind != .jmap {
                            EndpointFields(endpoint:$account.smtp, kind:nil)
                            Toggle("Separate SMTP login",isOn:$account.separateLogin)
                            if account.separateLogin {
                                TextField("SMTP username",text:$account.smtpUser,prompt:Text("SMTP username").foregroundStyle(Color.detail)).addressInput()
                                SecureField("SMTP password",text:$secrets.outgoing,prompt:Text("SMTP password").foregroundStyle(Color.detail))
                            }
                            if account.kind == .imap { Toggle("Save a copy in Sent",isOn:$account.saveSent) }
                        }
                    }
                } footer: {
                    if account.kind == .pop {
                        Text("POP3 reads the inbox only. Stars and read status stay on this device.").foregroundStyle(Color.detail)
                    } else if account.kind == .jmap {
                        Text("For solidMailer, use the mail server hostname.").foregroundStyle(Color.detail)
                    } else if !account.separateLogin {
                        Text("The same login is used for both servers.").foregroundStyle(Color.detail)
                    }
                }
                if let error { Feedback(text:error) }
                Section {
                    Button(action:connect) {
                        HStack {
                            Spacer()
                            if busy { ProgressView().tint(.white) }
                            Text(busy ? String(localized:"Connecting…") : String(localized:"Add account")).fontWeight(.semibold)
                            Spacer()
                        }.frame(minHeight:32).foregroundStyle(.white)
                    }.disabled(busy).listRowBackground(Color.pine).accessibilityIdentifier("connect")
                }
                if first {
                    NavigationLink("About solidMailer") { About() }
                        .listRowBackground(Color.clear).font(.footnote)
                }
            }
            .disabled(busy)
            .scrollDismissesKeyboard(.interactively)
            .listSectionSpacing(.compact)
            .toolbar(first ? .hidden : .visible,for:.navigationBar)
            .scrollContentBackground(.hidden)
            .frame(maxWidth:first ? 600 : .infinity)
            .frame(maxWidth:.infinity)
            .background(Color.mist)
            .navigationTitle(first ? "" : String(localized:"Add account"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !first {
                    ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    private func serverField(_ label: LocalizedStringKey,host: Binding<String>,example: String) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(Color.detail)
            TextField(label,text:host,prompt:Text(verbatim:example).foregroundStyle(Color.detail)).serverInput()
        }
    }

    private func connect() {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let input = Credentials(password:secrets.password,
                                        outgoing:account.kind != .jmap && account.separateLogin ? secrets.outgoing : "")
                try await store.add(account,credentials:input)
                if !first { dismiss() }
            } catch { self.error = MailStore.describe(error) }
        }
    }
}

private extension View {
    func serverInput() -> some View {
        keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}

private struct EndpointFields: View {
    @Binding var endpoint: Endpoint
    let kind: MailKind?

    var body: some View {
        if kind != .jmap {
            Picker(kind == nil ? String(localized:"SMTP security") : String(localized:"Incoming security"),selection:$endpoint.startTLS) {
                Text(verbatim:"TLS").tag(false)
                Text(verbatim:"STARTTLS").tag(true)
            }.onChange(of:endpoint.startTLS) {
                endpoint.port = endpoint.startTLS ? kind?.upgradedPort ?? 587 : kind?.port ?? 465
            }
        }
        LabeledContent(kind == nil ? String(localized:"SMTP port") : String(localized:"Incoming port")) {
            TextField("Port",value:$endpoint.port,format:.number.grouping(.never)).keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct Settings: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                Section("Accounts") {
                    ForEach(store.data.accounts) { account in
                        NavigationLink { EditAccount(original:account) } label: {
                            HStack {
                                Avatar(title:account.sender)
                                VStack(alignment:.leading) {
                                    Text(verbatim:account.title).lineLimit(1)
                                    Text(verbatim:account.kind.title+" · "+account.incoming.host).font(.caption).foregroundStyle(Color.detail)
                                }
                            }
                        }
                    }
                    Button { adding = true } label: { Label("Add account",systemImage:"plus.circle") }
                }
                Section {
                    NavigationLink("About solidMailer") { About() }
                } footer: {
                    Text("Recent headers and saved drafts stay on this device. Remote images are blocked.").foregroundStyle(Color.detail)
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented:$adding) { AddAccount() }
        }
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
    @State private var problem: String?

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
                SecureField("New app password",text:$password,prompt:Text("New app password").foregroundStyle(Color.detail))
                if edit.kind != .jmap {
                    LabeledContent("SMTP server",value:edit.smtp.host+":"+String(edit.smtp.port))
                    if edit.separateLogin { SecureField("SMTP password",text:$outgoing,prompt:Text("SMTP password").foregroundStyle(Color.detail)) }
                    if edit.kind == .imap { Toggle("Save a copy in Sent",isOn:$edit.saveSent) }
                }
            } footer: { Text("Leave passwords empty to keep them unchanged.").foregroundStyle(Color.detail) }
            if let problem { Feedback(text:problem) }
            Button("Remove account",role:.destructive) { confirming = true }
        }
        .disabled(busy)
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
