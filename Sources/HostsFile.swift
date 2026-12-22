import Foundation

/// Text and profiles.json changes behind the hosts editor, without UI or disk access.
enum HostsFile {
    struct Failure: LocalizedError {
        let text: String
        init(_ text: String) { self.text = text }
        var errorDescription: String? { text }
    }

    /// The first invalid line, ready to show.
    static func check(_ text: String, name: String) throws {
        if HostsComposer.containsMarkers(text) {
            throw Failure(L("\(name): il testo non può contenere i marcatori HostsSwap.", "\(name): the text cannot contain the HostsSwap markers."))
        }
        if let issue = HostsComposer.issues(in: text).first {
            throw Failure(L("\(name), riga \(issue.line): \(issue.reason)", "\(name), line \(issue.line): \(issue.reason)"))
        }
    }

    /// Adds "address names" at the end; refuses a name that already points to another address in the same text.
    static func adding(address: String, names: String, to text: String) throws -> String {
        let ip = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let hosts = names.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !hosts.isEmpty, !hosts.contains(where: { $0.contains("#") }) else {
            throw Failure(L("Inserisci un nome host valido", "Enter a valid host name"))
        }
        guard !ip.isEmpty, HostsComposer.family(ip) != nil else {
            throw Failure(L("\"\(ip)\" non è un indirizzo IP", "\"\(ip)\" is not an IP address"))
        }
        var result = text
        while result.last?.isNewline == true { result.removeLast() }
        result += (result.isEmpty ? "" : "\n") + ip + "\t" + hosts.joined(separator: " ") + "\n"
        let added = Set(hosts.map { $0.lowercased() })
        if HostsComposer.conflicts(in: result).contains(where: { added.contains(String($0.prefix { $0 != " " })) }) {
            throw Failure(L("Questo nome è già associato a un altro IP nello stesso file", "This name already points to another IP in the same file"))
        }
        return result
    }

    // profiles.json belongs to HostsSwap: unknown keys are kept, and "enabled" is always written because HostsSwap requires it.

    static func profiles(_ data: Data?) throws -> [[String: Any]] {
        guard let data else { return [] }
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            throw Failure(L("profiles.json di HostsSwap è illeggibile: non lo sovrascrivo.", "HostsSwap's profiles.json is unreadable: it is not overwritten."))
        }
        return list
    }

    /// Changes the profile with this id, or adds it.
    static func saving(id: String, name: String, content: String, in data: Data?) throws -> Data {
        var list = try profiles(data)
        let header = HostsComposer.headerName(name)
        // /etc/hosts tells profiles apart by name only.
        if list.contains(where: { $0["id"] as? String != id && HostsComposer.headerName($0["name"] as? String ?? "") == header }) {
            throw Failure(L("Esiste già un profilo \"\(name)\"", "There is already a profile \"\(name)\""))
        }
        if let index = list.firstIndex(where: { $0["id"] as? String == id }) {
            list[index]["name"] = name
            list[index]["content"] = content
        } else {
            list.append(["id": id, "name": name, "enabled": false, "content": content])
        }
        return try JSONSerialization.data(withJSONObject: list)
    }

    static func deleting(id: String, in data: Data?) throws -> Data {
        try JSONSerialization.data(withJSONObject: profiles(data).filter { $0["id"] as? String != id })
    }
}
