import Foundation

struct MailServiceRecord: Equatable {
    let host: String
    let port: Int
    let priority: Int
    let weight: Int

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard (8...261).contains(bytes.count), bytes.last == 0 else { return nil }
        func word(_ i: Int) -> Int { Int(bytes[i]) * 256 + Int(bytes[i+1]) }
        var i = 6
        var labels = [String]()
        while i < bytes.count - 1 {
            let count = Int(bytes[i])
            i += 1
            guard (1...63).contains(count), i+count < bytes.count,
                  let label = String(bytes:bytes[i..<(i+count)],encoding:.ascii),
                  !label.contains(".") else { return nil }
            labels.append(label)
            i += count
        }
        let target = labels.joined(separator:".").lowercased()
        guard ServerSuggestion.publicName(target), word(4) != 0 else { return nil }
        host = target
        priority = word(0)
        weight = word(2)
        port = word(4)
    }

    static func preferred(_ records: [Data]) -> MailServiceRecord? {
        let parsed = records.compactMap(MailServiceRecord.init)
        guard let priority = parsed.map(\.priority).min() else { return nil }
        let candidates = parsed.filter { $0.priority == priority }
        let total = candidates.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return candidates.randomElement() }
        var draw = Int.random(in:0..<total)
        for record in candidates {
            if draw < record.weight { return record }
            draw -= record.weight
        }
        return nil
    }
}

struct ServerSuggestion: Identifiable, Equatable {
    let kind: MailKind
    let incoming: Endpoint
    var smtp: Endpoint?
    var id: MailKind { kind }

    static func publicName(_ name: String) -> Bool {
        guard name.contains("."), Endpoint(host:name).valid,
              let last = name.split(separator:".").last else { return false }
        return last.contains(where:\.isLetter) && !["local","localhost","internal","onion"].contains(String(last))
    }

    static func domain(for email: String) -> String? {
        guard Address.valid(email.trimmed), let value = email.trimmed.split(separator:"@").last else { return nil }
        let domain = value.lowercased()
        return publicName(domain) ? domain : nil
    }

    static func options(_ records: [String:[Data]]) -> [ServerSuggestion] {
        func endpoint(_ service: String, startTLS: Bool = false) -> Endpoint? {
            guard let found = MailServiceRecord.preferred(records[service] ?? []) else { return nil }
            return Endpoint(host:found.host,port:found.port,startTLS:startTLS)
        }
        var result = [ServerSuggestion]()
        if let jmap = endpoint("jmap") {
            result.append(ServerSuggestion(kind:.jmap,incoming:jmap))
        }
        if let submission = endpoint("submissions") ?? endpoint("submission",startTLS:true) {
            if let imap = endpoint("imaps") ?? endpoint("imap",startTLS:true) {
                result.append(ServerSuggestion(kind:.imap,incoming:imap,smtp:submission))
            }
            if let pop = endpoint("pop3s") ?? endpoint("pop3",startTLS:true) {
                result.append(ServerSuggestion(kind:.pop,incoming:pop,smtp:submission))
            }
        }
        return result
    }

    // Only the domain is sent to the system resolver. Credentials are unavailable
    // here and the user reviews both destinations before tapping Add account.
    static func discover(_ domain: String) async -> [ServerSuggestion] {
        guard publicName(domain) else { return [] }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-tests") {
            return domain == "example.test" ?
                [ServerSuggestion(kind:.imap,incoming:Endpoint(host:"imap.example.test",port:993),
                                  smtp:Endpoint(host:"smtp.example.test",port:465))] : []
        }
        #endif
        return await withTaskGroup(of:(String,[Data]).self) { group in
            for service in ["jmap","imaps","imap","pop3s","pop3","submissions","submission"] {
                group.addTask {
                    let name = "_\(service)._tcp.\(domain)."
                    guard name.utf8.count <= 254, !Task.isCancelled else { return (service,[]) }
                    return await withCheckedContinuation { continuation in
                        DispatchQueue.global(qos:.utility).async {
                            continuation.resume(returning:(service,SMMail.serviceRecords(name)))
                        }
                    }
                }
            }
            var records = [String:[Data]]()
            for await (service,data) in group { records[service] = data }
            return options(records)
        }
    }
}
