import Foundation

/// One row of the memory report: an app with all its processes, or the processes of a tool with the same name.
struct MemoryUser: Identifiable, Equatable {
    /// The path of the app, or the name of the tool.
    let id: String
    var name: String
    var bytes: Int64
    var pids: Set<Int32>
    /// Whether the panel can ask it to quit: an app of the user's, not a part of macOS and not NotchDeck.
    var canQuit = false
}

/// Who takes the memory, from the list of processes. Foundation only, so build.sh can test it.
enum MemoryScan {
    /// The output of `ps`: process, resident kilobytes and executable of each one.
    static func processes() -> String { runTool("/bin/ps", ["-axww", "-o", "pid=,rss=,comm="]).output }

    /// The heaviest `limit` apps and tools. The helpers inside an app (browser tabs, a virtual machine) count with it.
    /// - footprint: the memory Activity Monitor shows for a process; nil when macOS does not say, then the resident size is used.
    static func group(_ output: String, limit: Int = 12, footprint: (Int32) -> Int64?) -> [MemoryUser] {
        var users: [String: MemoryUser] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]), let resident = Int64(parts[1]) else { continue }
            let path = parts[2].trimmingCharacters(in: .whitespaces)
            let bytes = footprint(pid) ?? resident * 1024
            let (id, name) = owner(of: path)
            users[id, default: MemoryUser(id: id, name: name, bytes: 0, pids: [])].bytes += bytes
            users[id]?.pids.insert(pid)
        }
        return Array(users.values.filter { $0.bytes > 0 }.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }.prefix(limit))
    }

    /// The outermost app around an executable, or the executable's own name.
    static func owner(of path: String) -> (id: String, name: String) {
        if let end = path.range(of: ".app/") {
            let app = String(path[..<end.lowerBound])
            return (app + ".app", (app as NSString).lastPathComponent)
        }
        let name = (path as NSString).lastPathComponent
        return (name, name)
    }
}
