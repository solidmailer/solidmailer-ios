import Foundation
import Security

// A single unfinished setup has a separate Keychain entry. It never becomes a
// configured account until both incoming and outgoing authentication succeed.
struct AccountSetup: Codable, Equatable {
    var account = Account()
    var secrets = Credentials()
    var advanced = false

    var empty: Bool {
        account == Account(id:account.id) && secrets == Credentials()
    }
}

enum Keychain {
    private static func query(_ name: String) -> Fields {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:"dev.solidmailer.ios.accounts",
         kSecAttrAccount as String:name]
    }

    private static func write<T: Encodable>(_ value: T, name: String) throws {
        let key = query(name)
        let values: Fields = [kSecValueData as String:try JSONEncoder().encode(value),
                              kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(key as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(key.merging(values) { _, value in value } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw MailIssue.storage }
    }

    private static func load<T: Decodable>(_ name: String, as type: T.Type) throws -> T? {
        var q = query(name)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let value = try? JSONDecoder().decode(type,from:data) else { throw MailIssue.storage }
        return value
    }

    private static func delete(_ name: String) throws {
        let code = SecItemDelete(query(name) as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else { throw MailIssue.storage }
    }

    static func set(_ credentials: Credentials, for id: UUID) throws {
        try write(credentials,name:id.uuidString)
    }

    static func read(_ id: UUID) throws -> Credentials {
        guard let value = try load(id.uuidString,as:Credentials.self) else { throw MailIssue.storage }
        return value
    }

    static func remove(_ id: UUID) throws { try delete(id.uuidString) }

    static func setup(_ key: String) throws -> AccountSetup? {
        try load("setup."+key,as:AccountSetup.self)
    }

    static func saveSetup(_ setup: AccountSetup?, key: String) throws {
        if let setup, !setup.empty { try write(setup,name:"setup."+key) }
        else { try delete("setup."+key) }
    }
}

// Do not retain every attachment (up to 15 MiB per draft) to draw the drafts list.
struct DraftPreview: Identifiable, Codable, Equatable {
    let id: UUID
    let account: UUID
    let subject: String
    let excerpt: String
    func title(in locale: Locale) -> String { subject.trimmed.isEmpty ? locale.mailString("No subject") : subject }

    init(_ draft: Draft) {
        id = draft.id
        account = draft.account
        subject = String(draft.subject.prefix(256))
        excerpt = String((draft.to.isEmpty ? draft.body : draft.to).prefix(180))
    }
}

struct Snapshot: Codable {
    var accounts: [Account] = []
    var folders: [UUID:[Folder]] = [:]
    var pages: [Location:[Letter]] = [:]
    var localFlags: [MessageID:LocalFlags] = [:]
    var drafts = [UUID]()
    // Older indexes only contain draft IDs. Upgrade on the next save.
    var draftPreviews: [UUID:DraftPreview]?
    var pendingDelivery: Set<UUID>?
}

struct LocalFlags: Codable {
    var seen = false
    var starred = false
    var hidden = false
}

// Never put credentials, draft contents or message previews into UserDefaults.
struct Vault {
    let directory: URL
    init(directory: URL = URL.applicationSupportDirectory.appending(path:"Mail",directoryHint:.isDirectory)) {
        self.directory = directory
    }

    private func write<T: Encodable>(_ value: T, file: String) throws {
        do {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,
                attributes:[.protectionKey:FileProtectionType.complete])
            var root = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try root.setResourceValues(values)
            let data = try PropertyListEncoder().encode(value)
            try data.write(to:directory.appending(path:file),options:[.atomic,.completeFileProtection])
        } catch { throw MailIssue.storage }
    }
    func save(_ snapshot: Snapshot) throws { try write(snapshot,file:"index") }
    func save(_ draft: Draft) throws { try write(draft,file:draft.id.uuidString) }
    func removeDraft(_ id: UUID) throws {
        do { try FileManager.default.removeItem(at:directory.appending(path:id.uuidString)) }
        catch CocoaError.fileNoSuchFile { return }
        catch { throw MailIssue.storage }
    }

    func draft(_ id: UUID) throws -> Draft {
        let file = directory.appending(path:id.uuidString)
        let draft = try PropertyListDecoder().decode(Draft.self,from:Data(contentsOf:file))
        guard draft.id == id else { throw MailIssue.changed }
        return draft
    }

    func load() throws -> (Snapshot,[DraftPreview]) {
        let bytes: Data
        do { bytes = try Data(contentsOf:directory.appending(path:"index")) }
        catch CocoaError.fileReadNoSuchFile { return (Snapshot(),[]) }
        let state = try PropertyListDecoder().decode(Snapshot.self, from:bytes)
        let accounts = Set(state.accounts.map(\.id))
        var seen = Set<UUID>()
        let drafts = try state.drafts.compactMap { id -> DraftPreview? in
            guard seen.insert(id).inserted else { return nil }
            let preview: DraftPreview
            if let cached = state.draftPreviews?[id], cached.id == id {
                preview = cached
            } else {
                // Older versions have no preview. Isolate damage to this draft.
                do { preview = DraftPreview(try draft(id)) }
                catch is DecodingError { return nil }
                catch CocoaError.fileReadNoSuchFile { return nil }
                catch MailIssue.changed { return nil }
            }
            return accounts.contains(preview.account) ? preview : nil
        }
        return (state,drafts)
    }
}
