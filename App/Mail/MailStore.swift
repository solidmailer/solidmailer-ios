import Foundation
import Observation

enum Scope: Hashable {
    case all, folder(Location), drafts
}

enum ListFilter: String, CaseIterable {
    case all, unread, starred
    var title: String {
        switch self {
        case .all: String(localized:"All mail")
        case .unread: String(localized:"Unread")
        case .starred: String(localized:"Starred")
        }
    }
}

@Observable @MainActor
final class MailStore {
    private(set) var data = Snapshot()
    private(set) var drafts: [Draft] = []
    private(set) var changing = Set<MessageID>()
    private(set) var refreshing = false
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
            }
        }
    }
    var selection: MessageID?
    var filter = ListFilter.all
    var search = ""
    var alert: String?
    var notice: String?
    var draft: Draft?
    var failures = [UUID:String]()
    @ObservationIgnored private var loadID = UUID()
    @ObservationIgnored private var revision = [Location:Int]()
    @ObservationIgnored private let vault: Vault
    @ObservationIgnored private let fixture: (any MailTransport)?

    init(vault: Vault = Vault(), fixture: (any MailTransport)? = nil, accounts: [Account] = []) {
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
            storageUnavailable = false
        } catch { storageUnavailable = true }
    }

    private func persist() throws {
        if storageUnavailable { throw MailIssue.storage }
        if fixture != nil { return }
        var copy = data
        copy.drafts = drafts.map(\.id)
        // Keep only recent summaries on disk. Bodies and received files stay in memory.
        copy.pages = data.pages.mapValues { Array($0.prefix(100)) }
        try vault.save(copy)
    }

    func account(_ id: UUID) -> Account? { data.accounts.first { $0.id == id } }
    func folders(_ owner: UUID) -> [Folder] { data.folders[owner] ?? [] }
    func inbox(_ owner: UUID) -> Location? {
        guard let folder = folders(owner).first(where:{ $0.role == .inbox }) else { return nil }
        return Location(account:owner, folder:folder.id)
    }
    func folder(_ location: Location) -> Folder? {
        folders(location.account).first { $0.id == location.folder }
    }
    var currentAccount: Account? {
        if case .folder(let box) = scope { return account(box.account) }
        return nil
    }
    var title: String {
        switch scope {
        case .folder(let box): return folder(box)?.title ?? box.folder
        case .drafts: return String(localized:"Local drafts")
        default: return String(localized:"All inboxes")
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
            return [letter.subject,letter.author,letter.address,letter.snippet,letter.to.joined(separator:" ")]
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

    func add(_ input: Account, credentials: Credentials) async throws {
        guard fixture == nil else { throw MailIssue.unsupported }
        let a = try input.validated(credentials)
        let client = MailService.connect(a,credentials)
        let list = try await client.folders()
        guard list.contains(where:{ $0.role == .inbox }) else { throw MailIssue.response }
        try await client.verifySending()
        try Task.checkCancellation()
        guard !data.accounts.contains(where:{ $0.email.caseInsensitiveCompare(a.email) == .orderedSame &&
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
        let before = data
        let saved = drafts
        data.accounts.removeAll { $0.id == owner }
        data.folders[owner] = nil
        data.pages = data.pages.filter { $0.key.account != owner }
        data.localFlags = data.localFlags.filter { $0.key.location.account != owner }
        drafts.removeAll { $0.account == owner }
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
        if fixture == nil {
            for d in saved where d.account == owner { try vault.removeDraft(d.id) }
        }
    }

    func refresh(older: Bool = false) async {
        if scope == .drafts { return }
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
        if generation == loadID {
            do { try persist() } catch { alert = Self.describe(error) }
        }
    }

    private func refresh(_ a: Account, older: Bool, generation: UUID) async {
        guard generation == loadID, !Task.isCancelled else { return }
        do {
            let client = try transport(for:a)
            if !older {
                let folders = try await client.folders()
                guard loadID == generation, !Task.isCancelled else { return }
                data.folders[a.id] = folders
            }
            let location: Location
            if case .folder(let box) = scope { location = box }
            else if let box = inbox(a.id) { location = box }
            else { throw MailIssue.changed }
            if older && more[location] == nil { return }
            let start = older ? more[location] ?? 0 : 0
            let before = revision[location]
            let page = try await client.page(location,offset:start)
            guard loadID == generation, !Task.isCancelled, account(a.id) != nil else { return }
            if before != revision[location] { return }
            var existing = Set<MessageID>()
            let items = (older ? data.pages[location] ?? [] : []) + page.items
            data.pages[location] = items.compactMap { item in
                guard existing.insert(item.id).inserted else { return nil }
                guard let flags = data.localFlags[item.id] else { return item }
                if flags.hidden { return nil }
                var copy = item
                copy.seen = flags.seen
                copy.starred = flags.starred
                return copy
            }.sorted { $0.date > $1.date }
            if older { extended.insert(location) } else { extended.remove(location) }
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
        if !item.seen { await change(item,.seen(true)) }
        return result
    }

    func change(_ item: Letter, _ change: Change) async {
        let box = item.id.location
        guard let a = account(box.account), changing.insert(item.id).inserted else { return }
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
                    data.folders[a.id]?[i].unread = max(0,unread + (flag ? -1 : 1))
                }
                value.seen = flag
            case .move:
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
    func save(_ value: Draft) throws {
        guard account(value.account) != nil else { throw MailIssue.changed }
        if value.empty { try discard(value.id); return }
        var d = value
        d.updated = Date()
        if fixture == nil { try vault.save(d) }
        drafts.removeAll { $0.id == d.id }
        drafts.insert(d,at:0)
        try persist()
    }
    func discard(_ id: UUID) throws {
        if fixture == nil { try vault.removeDraft(id) }
        drafts.removeAll { $0.id == id }
        try persist()
    }
    func send(_ value: Draft) async throws {
        guard let a = account(value.account) else { throw MailIssue.changed }
        let delivery = try value.delivery(from:a)
        try save(value)
        do {
            try await transport(for:a).send(delivery,folders:folders(a.id))
            notice = String(localized:"Message sent")
        } catch MailIssue.sentCopy { notice = MailIssue.sentCopy.localizedDescription }
        do { try discard(value.id) } catch { alert = String(localized:"Sent. Remove the local draft manually.") }
        draft = nil
    }

    static func describe(_ error: Error) -> String {
        (error as? MailIssue)?.localizedDescription ?? MailIssue.network.localizedDescription
    }
}
