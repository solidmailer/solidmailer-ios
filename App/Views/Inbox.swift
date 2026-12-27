import SwiftUI

struct MailWindow: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    @Environment(\.scenePhase) private var phase
    // A wide window can contain a compact column. Measure above NavigationSplitView.
    @Environment(\.horizontalSizeClass) private var windowWidth
    @State private var column = NavigationSplitViewColumn.content
    @State private var settings = false
    @State private var adding = false

    var body: some View {
        @Bindable var store = store
        NavigationSplitView(preferredCompactColumn:$column) {
            Sidebar(settings:$settings,adding:$adding)
                .navigationSplitViewColumnWidth(min:240,ideal:265)
        } content: {
            InboxView(wide:windowWidth == .regular,settings:$settings,adding:$adding)
                .navigationSplitViewColumnWidth(min:300,ideal:370)
        } detail: {
            if let id = store.selection, let letter = store.message(id) {
                Reader(letter:letter).id(id)
            } else {
                VStack(spacing:16) {
                    Image("mark").resizable().frame(width:48,height:48).accessibilityHidden(true)
                    if store.locations.contains(where:{ store.data.pages[$0]?.isEmpty == false }) {
                        Text("Select a message").font(.headline)
                    } else {
                        Text(verbatim:"solidMailer").font(.title2.bold()).tracking(-0.7)
                    }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .sensoryFeedback(.selection,trigger:store.scope) { _, new in new != nil }
        .sensoryFeedback(.success,trigger:store.notice) { _, value in value != nil }
        .sensoryFeedback(.warning,trigger:store.alert) { _, value in value != nil }
        .onChange(of:store.scope) { if store.scope != nil { column = .content } }
        .onChange(of:store.selection) { column = store.selection == nil ? .content : .detail }
        .sheet(isPresented:$settings) { Settings() }
        .sheet(isPresented:$adding) { AddAccount() }
        .sheet(item:$store.draft) { draft in Compose(initial:draft) }
        .task(id:store.scope) { await store.refresh() }
        .task(id:phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(60)) } catch { return }
                if !store.refreshing && store.selection == nil && store.draft == nil && store.extended.isDisjoint(with:store.locations)
                    && Date().timeIntervalSince(store.lastRefresh) > 55 {
                    await store.refresh()
                }
            }
        }
        .alert("Mail",isPresented:Binding(get:{ store.alert != nil },set:{ if !$0 { store.alert = nil } })) {
            Button("OK") { store.alert = nil }
        } message: { Text(store.alert?.message(in:locale) ?? "") }
        .overlay(alignment:.bottom) {
            if store.notice == .sent {
                Text(MailNotice.sent.message(in:locale)).font(.subheadline.weight(.medium)).padding()
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
                    .padding(.bottom,76).allowsHitTesting(false)
                    .accessibilityIdentifier("notice")
            }
        }
        .task(id:store.notice) {
            guard let notice = store.notice else { return }
            do { try await Task.sleep(for:.seconds(notice == .sent ? 4 : 2)) } catch { return }
            if store.notice == notice { store.notice = nil }
        }
    }
}

private struct Sidebar: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    @Binding var settings: Bool
    @Binding var adding: Bool

    var body: some View {
        @Bindable var store = store
        List(selection:$store.scope) {
            Section {
                NavigationLink(value:Scope.all) { Label("All inboxes",systemImage:"tray.2").badge(store.inboxUnread) }
                NavigationLink(value:Scope.drafts) {
                    Label("Local drafts",systemImage:"square.and.pencil").badge(store.drafts.count)
                }
            }
            ForEach(store.data.accounts) { account in
                Section {
                    ForEach(ordered(account)) { folder in
                        NavigationLink(value:Scope.folder(Location(account:account.id,folder:folder.id))) {
                            Label(folder.title(in:locale),systemImage:folder.role.icon).badge(store.unread(Location(account:account.id,folder:folder.id)))
                        }
                    }
                } header: {
                    HStack(spacing:8) {
                        Avatar(title:account.title,color:MailStyle.accountColor(account,in:store.data.accounts),size:28)
                        Text(verbatim:account.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    }.textCase(nil).foregroundStyle(.primary)
                }
            }
            Button { adding = true } label: { Label("Add account",systemImage:"plus.circle") }
        }
        .navigationTitle(locale.mailString("Mailboxes"))
        .toolbar {
            ToolbarItem(placement:.topBarLeading) {
                Button { settings = true } label: { Label("Settings",systemImage:"gearshape") }
            }
        }
    }

    private func ordered(_ account: Account) -> [Folder] {
        store.folders(account.id).sorted {
            let a = Role.allCases.firstIndex(of:$0.role) ?? 0
            let b = Role.allCases.firstIndex(of:$1.role) ?? 0
            return a == b ? $0.title(in:locale).localizedStandardCompare($1.title(in:locale)) == .orderedAscending : a < b
        }
    }
}

private struct InboxView: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    let wide: Bool
    @Binding var settings: Bool
    @Binding var adding: Bool
    @State private var discard: DraftPreview?

    @State private var switching = false
    @State private var next: SwitcherDestination?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var store = store
        Group {
            if store.scope == .drafts {
                draftList
            } else {
                messageList.searchable(text:$store.search,placement:.navigationBarDrawer(displayMode:.automatic),prompt:"Search loaded mail")
            }
        }
        .listStyle(.plain)
        .navigationTitle(store.title(in:locale))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.principal) { mailboxButton }
            if !wide {
                ToolbarItem(placement:.primaryAction) {
                    Button { settings = true } label: { Label("Settings",systemImage:"gearshape") }
                }
                if store.selection == nil {
                    ToolbarItemGroup(placement:.bottomBar) { actions }
                }
            }
        }
        .safeAreaInset(edge:.bottom,spacing:0) {
            // Keep the controls in this column when the reader is beside it.
            if wide {
                HStack { actions }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3)
                    .padding(.horizontal,16).padding(.vertical,4)
                    .background(.bar).overlay(alignment:.top) { Divider() }
            }
        }
        .sheet(isPresented:$switching,onDismiss:openDestination) {
            MailboxSwitcher(next:$next,wide:wide)
        }
        .sensoryFeedback(.selection,trigger:store.filter)
        .animation(reduceMotion ? nil : .easeInOut(duration:0.18),value:store.scope)
    }

    private func openDestination() {
        switch next {
        case .settings: settings = true
        case .add: adding = true
        case nil: break
        }
        next = nil
    }

    private func reload() {
        Task { await store.refresh(manual:true) }
    }

    @ViewBuilder private var actions: some View {
        @Bindable var store = store
        if store.scope != .drafts {
            Menu {
                Picker("Filter",selection:$store.filter) {
                    ForEach(ListFilter.allCases,id:\.self) { item in
                        Text(item.title(in:locale)).tag(item)
                    }
                }
            } label: {
                Label("Filter",systemImage:store.filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .frame(minWidth:44,minHeight:44)
            }.accessibilityIdentifier("filter-mail")
            Spacer()
            Button(action:reload) {
                Label("Refresh",systemImage:store.notice == .refreshed ? "checkmark" : "arrow.clockwise")
                    .contentTransition(.symbolEffect(.replace))
                    .opacity(store.refreshing ? 0 : 1)
                    .frame(minWidth:44,minHeight:44)
                    .overlay { if store.refreshing { ProgressView().controlSize(.small) } }
            }
            .keyboardShortcut("r",modifiers:.command)
            .disabled(store.refreshing)
            .accessibilityIdentifier("refresh-mail")
            .accessibilityValue(store.notice == .refreshed ? MailNotice.refreshed.message(in:locale) : "")
        }
        Spacer()
        Button { store.compose() } label: {
            Label("Compose",systemImage:"square.and.pencil").frame(minWidth:44,minHeight:44)
        }
        .keyboardShortcut("n",modifiers:.command)
        .accessibilityIdentifier("compose")
    }

    private var mailboxButton: some View {
        Button { switching = true } label: {
            VStack(spacing:1) {
                HStack(spacing:5) {
                    Text(store.title(in:locale)).font(.headline).foregroundStyle(.primary)
                    Image(systemName:"chevron.down").font(.caption2.bold()).foregroundStyle(Color.detail)
                }
                if let owner = store.currentAccount {
                    Text(verbatim:owner.title).font(.caption.weight(.medium)).foregroundStyle(Color.detail)
                }
            }.lineLimit(1).frame(minHeight:44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Switch mailbox")
        .accessibilityValue(Text(verbatim:store.title(in:locale)))
        .accessibilityIdentifier("account-menu")
    }

    private var messageList: some View {
        @Bindable var store = store
        let rows = store.messages
        let visibleFailures = store.data.accounts.filter {
            store.failures[$0.id] != nil && (store.currentAccount == nil || store.currentAccount?.id == $0.id)
        }
        let selection: Binding<MessageID?>? = wide ? nil : $store.selection
        return List(selection:selection) {
            ForEach(visibleFailures) { owner in
                if let failure = store.failures[owner.id] {
                    Button(action:reload) {
                        VStack(alignment:.leading,spacing:4) {
                            Label(owner.title,systemImage:"arrow.clockwise").font(.subheadline.bold())
                            Text(failure.message(in:locale)).foregroundStyle(Color.detail).font(.caption)
                        }
                    }.listRowBackground(Color.mist)
                }
            }
            if store.filter != .all {
                Button { store.filter = .all } label: {
                    Label(store.filter.title(in:locale),systemImage:"xmark.circle.fill").font(.subheadline)
                }
            }
            ForEach(rows) { item in
                row(item)
                .listRowSeparatorTint(Color.detail.opacity(0.20))
                .accessibilityIdentifier("letter-"+item.id.remote)
                .swipeActions(edge:.leading) { ReadButton(letter:item) }
                .swipeActions(edge:.trailing,allowsFullSwipe:false) {
                    MoveButton(letter:item,role:.trash)
                    MoveButton(letter:item,role:.archive)
                    StarButton(letter:item)
                }
                .contextMenu {
                    ReadButton(letter:item)
                    StarButton(letter:item)
                    MoveMenu(letter:item)
                }
            }
            if store.refreshing && rows.isEmpty && visibleFailures.isEmpty {
                ForEach(0..<4) { _ in MailSkeleton().listRowSeparator(.hidden) }
            } else if store.refreshing {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowSeparator(.hidden)
            } else if store.canLoadMore {
                Button("Load older messages") { Task { await store.refresh(older:true) } }
            } else if rows.isEmpty && visibleFailures.isEmpty {
                VStack(spacing:12) {
                    MailPlaceholder(title:store.search.isEmpty && store.filter == .all ?
                                    locale.mailString("No messages") : locale.mailString("No matching messages"))
                    Button("Refresh",action:reload).buttonStyle(.bordered).accessibilityIdentifier("empty-refresh")
                }
                .listRowSeparator(.hidden)
            }
        }
        .scrollBounceBehavior(.always,axes:.vertical)
        .refreshable { await store.refresh(manual:true) }
    }

    @ViewBuilder private func row(_ item: Letter) -> some View {
        if wide {
            // Keep selection inside the content column, including under a floating sidebar.
            let selected = store.selection == item.id
            Button { store.selection = item.id } label: {
                MessageRow(letter:item)
                    .padding(.horizontal,10).padding(.vertical,12)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .background(selected ? Color.brand.opacity(0.13) : Color.clear,
                                in:RoundedRectangle(cornerRadius:16))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .listRowInsets(EdgeInsets(top:2,leading:6,bottom:2,trailing:6))
        } else {
            NavigationLink(value:item.id) { MessageRow(letter:item) }
                .listRowInsets(EdgeInsets(top:14,leading:MailStyle.inset,bottom:14,trailing:12))
        }
    }

    private var draftList: some View {
        List {
            ForEach(store.drafts) { value in
                Button { store.openDraft(value) } label: {
                    VStack(alignment:.leading,spacing:5) {
                        Text(verbatim:value.title(in:locale)).font(.headline)
                        Text(verbatim:value.excerpt).lineLimit(2).foregroundStyle(Color.detail)
                        if let owner = store.account(value.account) { Text(verbatim:owner.title).font(.caption).foregroundStyle(Color.brand) }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4)
                }.tint(.primary).swipeActions(allowsFullSwipe:false) {
                    Button("Discard",role:.destructive) { discard = value }
                }
            }
        }
        .overlay { if store.drafts.isEmpty { MailPlaceholder(title:locale.mailString("No saved drafts")) } }
        .confirmationDialog("Discard draft?",isPresented:Binding(get:{discard != nil},set:{ if !$0 { discard = nil } }),
                            titleVisibility:.visible, presenting:discard) { item in
            Button("Discard",role:.destructive) {
                do { try store.discard(item.id) } catch { store.alert = MailStore.describe(error) }
            }
        }
    }
}

private struct MessageRow: View {
    @Environment(\.locale) private var locale
    @Environment(MailStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    let letter: Letter

    var body: some View {
        let sent = store.folder(letter.id.location)?.role == .sent
        let sender = (sent ? letter.to.first : nil) ?? letter.author(in:locale)
        let owner = store.scope == .all ? store.account(letter.id.location.account) : nil
        HStack(alignment:.top,spacing:12) {
            if !type.isAccessibilitySize {
                Avatar(title:sender,seed:sent || letter.address.isEmpty ? sender : letter.address)
                    .overlay(alignment:.topTrailing) {
                        if !letter.seen {
                            Circle().fill(Color.brand).frame(width:12,height:12)
                                .overlay(Circle().stroke(Color(uiColor:.systemBackground),lineWidth:2))
                        }
                    }
            }
            VStack(alignment:.leading,spacing:4) {
                if type.isAccessibilitySize {
                    senderName(sender).lineLimit(2)
                    HStack {
                        if !letter.seen { Text("Unread").foregroundStyle(Color.brand) }
                        Spacer(minLength:0)
                        timestamp
                    }
                } else if let owner {
                    ViewThatFits(in:.horizontal) {
                        senderLine(sender,owner:owner,compact:false)
                        senderLine(sender,owner:owner,compact:true)
                    }
                } else {
                    HStack(spacing:6) {
                        senderName(sender).lineLimit(1)
                        Spacer(minLength:0)
                        timestamp
                    }
                }
                HStack(alignment:.firstTextBaseline,spacing:6) {
                    Text(verbatim:letter.title(in:locale)).font(.subheadline.weight(letter.seen ? .regular : .semibold))
                        .lineLimit(type.isAccessibilitySize ? 3 : 2)
                    Spacer(minLength:0)
                    if letter.starred { Image(systemName:"star.fill").font(.caption).foregroundStyle(Color.favorite).accessibilityLabel("Starred") }
                    if letter.attached {
                        Image(systemName:"paperclip").font(.caption).foregroundStyle(Color.detail).accessibilityLabel("Attachment")
                    }
                }
                if !letter.snippet.isEmpty {
                    Text(verbatim:letter.snippet).font(.subheadline).foregroundStyle(Color.detail)
                        .lineLimit(type.isAccessibilitySize ? 3 : 2)
                }
                if let owner, type.isAccessibilitySize { accountBadge(owner) }
            }
        }
        .accessibilityElement(children:.combine)
        .accessibilityValue(letter.seen || type.isAccessibilitySize ? "" : locale.mailString("Unread"))
    }

    private func senderName(_ sender: String) -> some View {
        Text(verbatim:sender).font(.body.weight(letter.seen ? .medium : .bold))
    }

    private func senderLine(_ sender: String,owner: Account,compact: Bool) -> some View {
        HStack(spacing:6) {
            senderName(sender).lineLimit(1).fixedSize(horizontal:!compact,vertical:false)
            Spacer(minLength:0)
            accountBadge(owner,compact:compact)
            timestamp
        }
    }

    @ViewBuilder private var timestamp: some View {
        if letter.date != .distantPast {
            Text(letter.date,format:Calendar.current.isDateInToday(letter.date) ?
                .dateTime.hour().minute() : .dateTime.day().month(.abbreviated))
                .font(.caption).foregroundStyle(Color.detail)
                .monospacedDigit().lineLimit(1).layoutPriority(1)
        }
    }

    private func accountBadge(_ account: Account,compact: Bool = false) -> some View {
        let tint = MailStyle.accountColor(account,in:store.data.accounts)
        let text = compact ? String(account.title.prefix(1)).uppercased() : account.title
        return Text(verbatim:text).lineLimit(1).truncationMode(.middle)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint).frame(maxWidth:type.isAccessibilitySize ? nil : 68)
            .fixedSize(horizontal:!type.isAccessibilitySize,vertical:false)
            .padding(.horizontal,6).padding(.vertical,2)
            .background(tint.opacity(0.10),in:Capsule())
            .accessibilityLabel(Text(verbatim:account.title))
    }
}

#if DEBUG
#Preview("All inboxes") {
    MailWindow()
        .environment(MailStore(fixture:SampleMail(),accounts:SampleMail.accounts))
        .tint(.brand)
}
#endif
