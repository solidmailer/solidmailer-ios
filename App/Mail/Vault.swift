import Foundation
import Security

enum Keychain {
    private static func query(_ id: UUID) -> Fields {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:"dev.solidmailer.ios.accounts",
         kSecAttrAccount as String:id.uuidString]
    }

    static func set(_ credentials: Credentials, for id: UUID) throws {
        let key = query(id)
        let values: Fields = [kSecValueData as String:try JSONEncoder().encode(credentials),
                              kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(key as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(key.merging(values) { _, value in value } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw MailIssue.storage }
    }

    static func read(_ id: UUID) throws -> Credentials {
        var q = query(id)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let value = try? JSONDecoder().decode(Credentials.self, from:data)
        else { throw MailIssue.storage }
        return value
    }

    static func remove(_ id: UUID) throws {
        let code = SecItemDelete(query(id) as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else { throw MailIssue.storage }
    }
}

struct Snapshot: Codable {
    var accounts: [Account] = []
    var folders: [UUID:[Folder]] = [:]
    var pages: [Location:[Letter]] = [:]
    var localFlags: [MessageID:LocalFlags] = [:]
    var drafts = [UUID]()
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
        let url = directory.appending(path:id.uuidString)
        if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) }
    }
    func load() throws -> (Snapshot,[Draft]) {
        let url = directory.appending(path:"index")
        guard FileManager.default.fileExists(atPath:url.path) else { return (Snapshot(),[]) }
        let state = try PropertyListDecoder().decode(Snapshot.self, from:Data(contentsOf:url))
        let drafts = try state.drafts.compactMap { id -> Draft? in
            let file = directory.appending(path:id.uuidString)
            guard FileManager.default.fileExists(atPath:file.path) else { return nil }
            let draft = try PropertyListDecoder().decode(Draft.self,from:Data(contentsOf:file))
            return state.accounts.contains(where:{ $0.id == draft.account }) ? draft : nil
        }
        return (state,drafts)
    }
}
