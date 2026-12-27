import SwiftUI

enum SwitcherDestination {
    case settings, add
}

struct MailboxSwitcher: View {
    @Environment(MailStore.self) private var store
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Binding var next: SwitcherDestination?
    let wide: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { choose(.all) } label: {
                        HStack(spacing:12) {
                            Image(systemName:"tray.2.fill").font(.title3).foregroundStyle(Color.brand)
                                .frame(width:40,height:40).background(Color.brand.opacity(0.10),in:Circle())
                            Text("All inboxes").font(.headline)
                            Spacer()
                            count(store.inboxUnread,selected:store.scope == .all)
                        }.contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("all-inboxes")
                    .accessibilityAddTraits(store.scope == .all ? .isSelected : [])
                    ForEach(store.data.accounts) { owner in
                        accountRow(owner)
                    }
                }
                Section {
                    if let owner = store.currentAccount ?? (store.data.accounts.count == 1 ? store.data.accounts.first : nil) {
                        ForEach(store.folders(owner.id).filter { $0.role != .inbox }) { folder in
                            let box = Location(account:owner.id,folder:folder.id)
                            Button { choose(.folder(box)) } label: {
                                HStack {
                                    Label(folder.title(in:locale),systemImage:folder.role.icon)
                                    Spacer()
                                    count(store.unread(box),selected:store.scope == .folder(box))
                                }.contentShape(Rectangle())
                            }
                            .accessibilityIdentifier(folder.role == .sent ? "open-sent" : "folder-"+folder.id)
                        }
                    }
                    Button { choose(.drafts) } label: {
                        HStack {
                            Label("Local drafts",systemImage:"square.and.pencil")
                            Spacer()
                            count(store.drafts.count,selected:store.scope == .drafts)
                        }.contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("drafts")
                }
                Button { next = .add; dismiss() } label: {
                    Label("Add account",systemImage:"plus.circle").foregroundStyle(Color.brand)
                }
            }
            .buttonStyle(.plain)
            .navigationTitle(locale.mailString("Mailboxes"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    Button { next = .settings; dismiss() } label: { Label("Settings",systemImage:"gearshape") }
                        .accessibilityIdentifier("open-settings")
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents(wide || type.isAccessibilitySize ? [.large] : [.fraction(0.78),.large])
        .presentationDragIndicator(.visible)
    }

    private func accountRow(_ owner: Account) -> some View {
        let inbox = store.inbox(owner.id)
        let selected = inbox.map { store.scope == .folder($0) } ?? false
        return Button {
            if let inbox { choose(.folder(inbox)) }
        } label: {
            HStack(spacing:12) {
                Avatar(title:owner.title,color:MailStyle.accountColor(owner,in:store.data.accounts))
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:owner.title).font(.headline).lineLimit(1)
                    if owner.title != owner.email {
                        Text(verbatim:owner.email).font(.subheadline).foregroundStyle(Color.detail)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength:4)
                if let inbox { count(store.unread(inbox),selected:selected) }
            }.contentShape(Rectangle())
        }
        .disabled(inbox == nil)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("switch-"+owner.email)
    }

    @ViewBuilder private func count(_ number: Int,selected: Bool) -> some View {
        if number > 0 {
            Text(number,format:.number).font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(Color.detail).padding(.horizontal,9).padding(.vertical,4)
                .background(Color.detail.opacity(0.09),in:Capsule())
        }
        if selected {
            Image(systemName:"checkmark").font(.subheadline.bold()).foregroundStyle(Color.brand)
                .accessibilityHidden(true)
        }
    }

    private func choose(_ scope: Scope) {
        store.scope = scope
        dismiss()
    }
}
