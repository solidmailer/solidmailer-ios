import Foundation
import Observation

enum Scope: Hashable {
    case all, folder(Location), drafts
}

enum MailNotice: Equatable {
    case sent, refreshed
    func message(in locale: Locale) -> String {
        switch self {
        case .sent: locale.mailString("Message sent")
        case .refreshed: locale.mailString("Mailbox updated")
        }
    }
}

enum ListFilter: String, CaseIterable {
    case all, unread, starred
    func title(in locale: Locale) -> String {
        switch self {
        case .all: locale.mailString("All mail")
        case .unread: locale.mailString("Unread")
        case .starred: locale.mailString("Starred")
        }
    }
}

@Observable @MainActor
final class MailStore {
    private(set) var data = Snapshot()
    private(set) var drafts: [DraftPreview] = []
    @ObservationIgnored private var sampleDrafts = [UUID:Draft]()
    @ObservationIgnored private var sending = Set<UUID>()
    private(set) var changing = Set<MessageID>()
    private(set) var refreshing = false
    private(set) var lastRefresh = Date.distantPast
    private(set) var extended = Set<Location>()
    private(set) var more = [Location:Int]()
    private(set) var storageUnavailable = false
    var scope: Scope? = .all {
        didSet {
            if oldValue != scope {
                selection = nil
                search = ""
                filter = .all
                loadID = UUID()
                refreshing = false
                lastRefresh = .distantPast
                if notice == .refreshed { notice = nil }
            }
        }
    }
    var selection: MessageID?
    var filter = ListFilter.all
    var search = ""
    var alert: MailIssue?
    var notice: MailNotice?
    var draft: Draft?
    var failures = [UUID:MailIssue]()
    @ObservationIgnored private var loadID = UUID()
    @ObservationIgnored private var revision = [Location:Int]()
    @ObservationIgnored private let vault: Vault
    @ObservationIgnored private let setupKey: String
    @ObservationIgnored private let fixture: (any MailTransport)?

    init(vault: Vault = Vault(), fixture: (any MailTransport)? = nil, accounts: [Account] = [],
         setupKey: String = "current") {
        self.setupKey = setupKey
        self.vault = vault
        self.fixture = fixture
        if fixture != nil {
            data.accounts = accounts
        } else {
            restore()
        }
    }

    func restore() {
        do {
            (data,drafts) = try vault.load()
            if drafts.count != data.drafts.count { alert = .draftUnavailable }
            data.pendingDelivery = data.pendingDelivery?.intersection(drafts.map(\.id))
            storageUnavailable = false
        } catch { storageUnavailable = true }
    }

    private func persist() throws {
        if storageUnavailable { throw MailIssue.storage }
        if fixture != nil { return }
        var copy = data
        copy.drafts = drafts.map(\.id)
        copy.draftPreviews = Dictionary(uniqueKeysWithValues:drafts.map { ($0.id,$0) })
        // Keep only recent summaries on disk. Bodies and received files stay in memory.
        copy.pages = data.pages.mapValues { Array($0.prefix(100)) }
        try vault.save(copy)
    }

    func account(_ id: UUID) -> Account? { data.accounts.first { $0.id == id } }
    func folders(_ owner: UUID) -> [Folder] { data.folders[owner] ?? [] }
    func inbox(_ owner: UUID) -> Location? { location(owner,role:.inbox) }
    func location(_ owner: UUID, role: Role) -> Location? {
        guard let folder = folders(owner).first(where:{ $0.role == role }) else { return nil }
        return Location(account:owner, folder:folder.id)
    }
    func folder(_ location: Location) -> Folder? {
        folders(location.account).first { $0.id == location.folder }
    }
    func unread(_ box: Location) -> Int {
        if let total = folder(box)?.unread { return total }
        return data.pages[box]?.lazy.filter { !$0.seen }.count ?? 0
    }

    var inboxUnread: Int {
        data.accounts.compactMap { inbox($0.id) }.reduce(0) { $0 + unread($1) }
    }

    var currentAccount: Account? {
        if case .folder(let box) = scope { return account(box.account) }
        return nil
    }
    func title(in locale: Locale) -> String {
        switch scope {
        case .folder(let box): return folder(box)?.title(in:locale) ?? box.folder
        case .drafts: return locale.mailString("Local drafts")
        default: return locale.mailString("All inboxes")
        }
    }
    var locations: [Location] {
        switch scope {
        case .folder(let box): [box]
        case .drafts: []
        default: data.accounts.compactMap { inbox($0.id) }
        }
    }
    var canLoadMore: Bool { locations.contains { more[$0] != nil } }
    var messages: [Letter] {
        let term = search.trimmed
        return locations.flatMap { data.pages[$0] ?? [] }.filter { letter in
            if filter == .unread && letter.seen { return false }
            if filter == .starred && !letter.starred { return false }
            if term.isEmpty { return true }
            return [letter.subject,letter.sender,letter.address,letter.snippet,letter.to.joined(separator:" ")]
                .contains { $0.localizedCaseInsensitiveContains(term) }
        }.sorted { $0.date > $1.date }
    }
    func message(_ id: MessageID) -> Letter? { data.pages[id.location]?.first { $0.id == id } }

    private func transport(for account: Account) throws -> any MailTransport {
        if let fixture { return fixture }
        return try MailService.connect(account,Keychain.read(account.id))
    }
    private func transport(for id: UUID) throws -> any MailTransport {
        guard let owner = account(id) else { throw MailIssue.changed }
        return try transport(for:owner)
    }

    func unfinishedSetup() throws -> AccountSetup? {
        guard fixture == nil, let setup = try Keychain.setup(setupKey) else { return nil }
        // Recover if the app quit between committing the account and cleanup.
        guard account(setup.account.id) == nil else {
            try Keychain.saveSetup(nil,key:setupKey)
            return nil
        }
        return setup
    }

    func saveSetup(_ value: AccountSetup?) throws {
        guard fixture == nil else { return }
        if let value, account(value.account.id) != nil { return }
        try Keychain.saveSetup(value,key:setupKey)
    }

    func add(_ input: Account, credentials: Credentials) async throws {
        guard fixture == nil else { throw MailIssue.unsupported }
        let a = try input.validated(credentials)
        let client = MailService.connect(a,credentials)
        let list = try await client.folders()
        guard list.contains(where:{ $0.role == .inbox }) else { throw MailIssue.response }
        if a.kind == .jmap && (!list.contains(where:{ $0.role == .drafts }) || !list.contains(where:{ $0.role == .sent })) {
            throw MailIssue.submission
        }
        try await client.verifySending()
        try Task.checkCancellation()
        guard account(a.id) == nil, !data.accounts.contains(where:{ $0.email.caseInsensitiveCompare(a.email) == .orderedSame &&
            $0.incoming == a.incoming && $0.kind == a.kind }) else { throw MailIssue.changed }
        let previous = data
        try Keychain.set(credentials,for:a.id)
        data.accounts.append(a)
        data.folders[a.id] = list
        do { try persist() } catch {
            data = previous
            try? Keychain.remove(a.id)
            throw error
        }
        // The account and its credentials are committed. Remove only its own
        // temporary setup before an inbox refresh can block or be cancelled.
        do {
            if try Keychain.setup(setupKey)?.account.id == a.id { try Keychain.saveSetup(nil,key:setupKey) }
        } catch { alert = .storage }
        scope = .all
        await refresh()
    }

    func update(_ input: Account, newPassword: String, outgoing: String) async throws {
        guard let original = account(input.id) else { throw MailIssue.changed }
        var a = original
        a.label = input.label.trimmed
        a.name = input.name.trimmed
        a.signature = input.signature
        a.saveSent = input.saveSent
        guard a.name.safeHeader && a.label.safeHeader else { throw MailIssue.header }
        var previousCredentials: Credentials?
        if !newPassword.isEmpty || !outgoing.isEmpty {
            guard fixture == nil else { throw MailIssue.unsupported }
            var credentials = try Keychain.read(a.id)
            previousCredentials = credentials
            if !newPassword.isEmpty { credentials.password = newPassword }
            if a.separateLogin && !outgoing.isEmpty { credentials.outgoing = outgoing }
            _ = try a.validated(credentials)
            let client = MailService.connect(a,credentials)
            _ = try await client.folders()
            try await client.verifySending()
            guard account(a.id) != nil else { throw MailIssue.changed }
            try Keychain.set(credentials,for:a.id)
        }
        guard let index = data.accounts.firstIndex(where:{ $0.id == a.id }) else { throw MailIssue.changed }
        data.accounts[index] = a
        do { try persist() } catch {
            data.accounts[index] = original
            if let previousCredentials { try Keychain.set(previousCredentials,for:a.id) }
            throw error
        }
    }

    func remove(_ owner: UUID) throws {
        let removed = drafts.filter { $0.account == owner }
        guard !removed.contains(where:{ sending.contains($0.id) }) else { throw MailIssue.alreadySending }
        let before = data
        let saved = drafts
        data.accounts.removeAll { $0.id == owner }
        data.folders[owner] = nil
        data.pages = data.pages.filter { $0.key.account != owner }
        data.localFlags = data.localFlags.filter { $0.key.location.account != owner }
        drafts.removeAll { $0.account == owner }
        data.pendingDelivery?.subtract(removed.map(\.id))
        data.draftPreviews = nil
        data.drafts = drafts.map(\.id)
        do {
            try persist()
            if fixture == nil { try Keychain.remove(owner) }
        } catch {
            data = before
            drafts = saved
            try? persist()
            throw error
        }
        loadID = UUID()
        revision = revision.filter { $0.key.account != owner }
        refreshing = false
        extended = extended.filter { $0.account != owner }
        more = more.filter { $0.key.account != owner }
        failures[owner] = nil
        scope = .all
        if selection?.location.account == owner { selection = nil }
        if draft?.account == owner { draft = nil }
        for d in removed {
            if fixture == nil { try vault.removeDraft(d.id) }
            else { sampleDrafts[d.id] = nil }
        }
    }

    func refresh(older: Bool = false, manual: Bool = false) async {
        guard scope != .drafts, !Task.isCancelled, !manual || !refreshing else { return }
        if notice == .refreshed { notice = nil }
        let generation = UUID()
        loadID = generation
        refreshing = true
        defer { if loadID == generation { refreshing = false } }
        let owners = currentAccount.map { [$0] } ?? data.accounts
        // Start independent accounts together, keeping a bound on open connections.
        await withTaskGroup(of:Void.self) { group in
            var iterator = owners.makeIterator()
            for _ in 0..<min(owners.count, 3) {
                guard let next = iterator.next() else { break }
                group.addTask { await self.refresh(next, older:older, generation:generation) }
            }
            while await group.next() != nil {
                if generation != loadID || Task.isCancelled { group.cancelAll(); break }
                if let next = iterator.next() {
                    group.addTask { await self.refresh(next, older:older, generation:generation) }
                }
            }
        }
        guard generation == loadID, !Task.isCancelled else { return }
        if !older { lastRefresh = Date() }
        do {
            try persist()
            if manual && notice == nil && !owners.isEmpty && owners.allSatisfy({ failures[$0.id] == nil }) {
                notice = .refreshed
            }
        } catch { alert = Self.describe(error) }
    }

    private func refresh(_ a: Account, older: Bool, generation: UUID) async {
        guard generation == loadID, !Task.isCancelled else { return }
        do {
            let client = try transport(for:a)
            if !older {
                let folders = try await client.folders()
                guard loadID == generation, !Task.isCancelled else { return }
                guard folders.contains(where:{ $0.role == .inbox }) else { throw MailIssue.response }
                let allowed = Set(folders.map(\.id))
                for box in data.pages.keys.filter({ $0.account == a.id && !allowed.contains($0.folder) }) {
                    data.pages[box] = nil
                    more[box] = nil
                    extended.remove(box)
                    revision[box] = nil
                    if selection?.location == box { selection = nil }
                }
                data.folders[a.id] = folders
            }
            let location: Location
            if case .folder(let box) = scope { location = box }
            else if let box = inbox(a.id) { location = box }
            else { throw MailIssue.changed }
            guard folder(location) != nil else { throw MailIssue.changed }
            if older && more[location] == nil { return }
            let start = older ? more[location] ?? 0 : 0
            let before = revision[location]
            var page = try await client.page(location,offset:start)
            guard loadID == generation, !Task.isCancelled, account(a.id) != nil else { return }
            var append = older
            if older && a.kind == .imap, let cached = data.pages[location]?.first,
               let next = page.items.first, cached.id.epoch != next.id.epoch {
                // A server rebuild invalidates every cached UID for the mailbox.
                append = false
                page = try await client.page(location,offset:0)
            }
            guard loadID == generation, !Task.isCancelled, before == revision[location] else { return }
            guard page.items.allSatisfy({ $0.id.location == location }) else { throw MailIssue.response }
            var existing = Set<MessageID>()
            let items = (append ? data.pages[location] ?? [] : []) + page.items
            data.pages[location] = items.compactMap { item in
                guard existing.insert(item.id).inserted else { return nil }
                guard let flags = data.localFlags[item.id] else { return item }
                if flags.hidden { return nil }
                var copy = item
                copy.seen = flags.seen
                copy.starred = flags.starred
                return copy
            }.sorted { $0.date > $1.date }
            if let id = selection, id.location == location && !existing.contains(id) { selection = nil }
            if append { extended.insert(location) } else { extended.remove(location) }
            more[location] = page.next
            failures[a.id] = nil
        } catch is CancellationError { return }
          catch {
            if generation == loadID { failures[a.id] = Self.describe(error) }
        }
    }

    func open(_ item: Letter) async throws -> Content {
        let result = try await transport(for:item.id.location.account).read(item)
        try Task.checkCancellation()
        guard message(item.id) != nil else { throw MailIssue.changed }
        return result
    }

    func change(_ item: Letter, _ change: Change) async {
        let box = item.id.location
        guard let a = account(box.account), message(item.id) != nil, changing.insert(item.id).inserted else { return }
        defer { changing.remove(item.id) }
        do {
            if a.kind != .pop { try await transport(for:a).change(item,change) }
            guard let index = data.pages[box]?.firstIndex(where:{ $0.id == item.id }),
                  var value = data.pages[box]?[index] else { return }
            revision[box,default:0] += 1
            var moved = false
            switch change {
            case .starred(let flag): value.starred = flag
            case .seen(let flag):
                if value.seen != flag, let i = folders(a.id).firstIndex(where:{ $0.id == box.folder }),
                   let unread = data.folders[a.id]?[i].unread {
                    data.folders[a.id]?[i].unread = max(0,min(unread,Int(Int32.max)) + (flag ? -1 : 1))
                }
                value.seen = flag
            case .move(let destination):
                if !value.seen {
                    for (id,delta) in [(box.folder,-1),(destination,1)] {
                        if let i = folders(a.id).firstIndex(where:{ $0.id == id }),
                           let unread = data.folders[a.id]?[i].unread {
                            data.folders[a.id]?[i].unread = max(0,min(unread,Int(Int32.max)) + delta)
                        }
                    }
                }
                moved = true
                if selection == item.id { selection = nil }
            }
            if a.kind == .pop {
                data.localFlags[item.id] = LocalFlags(seen:value.seen,starred:value.starred,hidden:moved)
            }
            if moved { data.pages[box]?.remove(at:index) }
            else { data.pages[box]?[index] = value }
            try persist()
        } catch { alert = Self.describe(error) }
    }

    func compose() {
        if let owner = currentAccount ?? data.accounts.first {
            draft = Draft(account:owner.id, body:owner.signature.isEmpty ? "" : "\n\n"+owner.signature)
        }
    }
    func openDraft(_ preview: DraftPreview) {
        do {
            guard !sending.contains(preview.id) else { throw MailIssue.alreadySending }
            let value: Draft
            if let demo = sampleDrafts[preview.id] { value = demo }
            else { value = try vault.draft(preview.id) }
            guard account(value.account) != nil, preview.account == value.account,
                  drafts.contains(where:{ $0.id == preview.id }) else { throw MailIssue.draftUnavailable }
            draft = value
        } catch { alert = error as? MailIssue ?? .draftUnavailable }
    }

    func save(_ value: Draft) throws {
        guard account(value.account) != nil else { throw MailIssue.changed }
        guard !sending.contains(value.id) else { throw MailIssue.alreadySending }
        if value.empty { try discard(value.id); return }
        var d = value
        d.updated = Date()
        if fixture == nil { try vault.save(d) }
        else { sampleDrafts[d.id] = d }
        drafts.removeAll { $0.id == d.id }
        drafts.insert(DraftPreview(d),at:0)
        try persist()
    }

    func discard(_ id: UUID) throws {
        guard !sending.contains(id) else { throw MailIssue.alreadySending }
        if fixture == nil { try vault.removeDraft(id) }
        else { sampleDrafts[id] = nil }
        drafts.removeAll { $0.id == id }
        data.pendingDelivery?.remove(id)
        try persist()
    }

    func needsDeliveryCheck(_ id: UUID) -> Bool { data.pendingDelivery?.contains(id) == true }

    func send(_ value: Draft, confirmedRetry: Bool = false) async throws {
        guard !sending.contains(value.id) else { throw MailIssue.alreadySending }
        let pending = needsDeliveryCheck(value.id)
        guard !pending || confirmedRetry else { throw MailIssue.unknownSend }
        guard let a = account(value.account) else { throw MailIssue.changed }
        let delivery = try value.delivery(from:a)
        let client = try transport(for:a)
        // Persist uncertainty before submission, including across a crash or force quit.
        data.pendingDelivery = (data.pendingDelivery ?? []).union([value.id])
        do { try save(value) } catch {
            if !pending { data.pendingDelivery?.remove(value.id) }
            throw error
        }
        sending.insert(value.id)
        do {
            try await client.send(delivery,folders:folders(a.id))
            notice = .sent
        } catch MailIssue.sentCopy {
            alert = .sentCopy
        } catch {
            sending.remove(value.id)
            if !pending, let issue = error as? MailIssue, issue != .unknownSend {
                data.pendingDelivery?.remove(value.id)
                try persist()
            }
            throw error
        }
        sending.remove(value.id)
        do { try discard(value.id) } catch { alert = .draftCleanup }
        if draft?.id == value.id { draft = nil }
    }

    static func describe(_ error: Error) -> MailIssue {
        error as? MailIssue ?? .network
    }
}
