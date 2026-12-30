import AppKit

enum VPNKind: String {
    case tunnelblick, system, wgQuick, openVPN
}

enum VPNState {
    case off, on, changing
}

struct Connection: Identifiable, Equatable {
    var id: String { "\(kind.rawValue):\(target)" }
    let kind: VPNKind
    let name: String
    let target: String      // Tunnelblick name, system service UUID or wg-quick file
    let detail: String
    var state: VPNState
}

/// VPNs from Tunnelblick, from macOS itself (WireGuard app, IKEv2, L2TP and similar) and from wg-quick.
@MainActor
final class VPN: ObservableObject {
    @Published private(set) var connections: [Connection] = []
    @Published private(set) var problem: String?
    /// How many connections each source returned, shown in the card to explain a missing VPN.
    @Published private(set) var summary = ""
    @Published private(set) var needsPermission = false
    @Published private(set) var wireGuardEmpty = false
    /// The Tunnelblick configuration whose automatic login form is open in the panel.
    @Published var editingLogin: String?
    /// Something typed in that form: the panel stays open until it is saved or cancelled.
    var loginDraft = false
    /// The one last connected or disconnected from here, shown first in the tile.
    @Published private(set) var lastUsed = UserDefaults.standard.string(forKey: "vpnLastUsed")
    private var pending: Set<String> = []
    private var loading = false

    private nonisolated static let tunnelblickID = "net.tunnelblick.tunnelblick"

    func refresh() {
        guard !loading else { return }
        loading = true
        // Never launch Tunnelblick just to look at it.
        let tunnelblickRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.tunnelblickID).isEmpty
        let wireGuardInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.wireguard.macos") != nil
        Task { @MainActor in
            // Tunnelblick can take seconds to answer: it must not hold back the other sources.
            async let scripted = Task.detached { VPN.tunnelblick(running: tunnelblickRunning) }.value
            let others = await Task.detached { (VPN.system(), VPN.wgQuick()) }.value
            let processes = await Task.detached { VPN.openVPNProcesses() }.value
            let loose = processes.filter { $0.tunnelblick == nil }.map {
                Connection(kind: .openVPN, name: $0.name, target: String($0.pid), detail: "OpenVPN", state: .on)
            }
            if connections.isEmpty { publish(others.0 + others.1 + loose) }
            var blick = await scripted
            // Tunnelblick did not answer (busy connecting, or the query timed out): the names read from disk
            // all say off, which would hide a VPN connected from Tunnelblick's own menu. Keep what it said last.
            if blick.fromDisk {
                let last = Dictionary(connections.filter { $0.kind == .tunnelblick }.map { ($0.target, $0.state) },
                                      uniquingKeysWith: { first, _ in first })
                blick.connections = blick.connections.map { found in
                    var copy = found
                    if let state = last[found.target] { copy.state = state }
                    return copy
                }
            }
            // An openvpn process started by Tunnelblick means that configuration is up, whatever Tunnelblick said or did not say.
            let up = Set(processes.compactMap(\.tunnelblick))
            blick.connections = blick.connections.map { found in
                var copy = found
                if up.contains(found.target) && copy.state == .off { copy.state = .on }
                return copy
            }
            for name in up.sorted() where !blick.connections.contains(where: { $0.target == name }) {
                blick.connections.append(Connection(kind: .tunnelblick, name: name, target: name, detail: "Tunnelblick", state: .on))
            }
            publish(blick.connections + others.0 + others.1 + loose)
            if needsPermission != blick.denied { needsPermission = blick.denied }
            // Says why Tunnelblick could not be read, until it answers again.
            if let failure = blick.failure, !failure.isEmpty, pending.isEmpty {
                problem = "Tunnelblick: " + failure
            } else if blick.failure == nil, problem?.hasPrefix("Tunnelblick: ") == true {
                problem = nil
            }
            let empty = wireGuardInstalled && !others.0.contains { $0.detail == "WireGuard" }
            if wireGuardEmpty != empty { wireGuardEmpty = empty }
            let counts = "Tunnelblick \(blick.connections.count) · macOS \(others.0.count) · wg-quick \(others.1.count) · OpenVPN \(loose.count)"
            if summary != counts { summary = counts }
            loading = false
        }
    }

    /// The one that is on or changing first, then the last used, then the others.
    var byUse: [Connection] {
        func rank(_ item: Connection) -> Int { item.state != .off ? 0 : item.id == lastUsed ? 1 : 2 }
        return connections.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    private func publish(_ found: [Connection]) {
        let marked = found.map { connection in
            var copy = connection
            if pending.contains(copy.id) { copy.state = .changing }
            return copy
        }
        if marked != connections { connections = marked }
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    func openWireGuard() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.wireguard.macos") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Asks Tunnelblick; if it is closed or does not let us, the names come from disk.
    private nonisolated static func tunnelblick(running: Bool) -> (connections: [Connection], denied: Bool, fromDisk: Bool, failure: String?) {
        var states: [(String, VPNState)] = []
        var denied = false
        var failure: String?
        if running {
            // Two questions in all, like `get {name, state} of configurations`; the text is put together outside
            // the tell block, so nothing in it can be read as one of Tunnelblick's own words.
            let script = """
            tell application "Tunnelblick"
                set names to name of configurations
                set states to state of configurations
            end tell
            set out to ""
            repeat with i from 1 to count of names
                set out to out & (item i of names) & tab & (item i of states) & linefeed
            end repeat
            return out
            """
            let answer = runTool("/usr/bin/osascript", ["-e", script], errors: true)
            if answer.status == 0 {
                states = answer.output.split(separator: "\n").compactMap { line in
                    let parts = line.split(separator: "\t").map(String.init)
                    guard parts.count == 2 else { return nil }
                    return (parts[0], parts[1] == "CONNECTED" ? .on : parts[1] == "EXITING" ? .off : .changing)
                }
            } else {
                // -1743: macOS refused the Automation permission. Anything else (a timeout, a script error) is not about it.
                denied = answer.output.contains("-1743") || answer.output.localizedCaseInsensitiveContains("not authori")
                failure = denied ? nil : answer.output.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        // Tunnelblick was running but gave no answer: the states read below are a guess.
        let fromDisk = running && states.isEmpty
        if states.isEmpty {
            let folders = [supportFolder.appendingPathComponent("Tunnelblick/Configurations").path,
                           "/Library/Application Support/Tunnelblick/Shared"]
            for folder in folders {
                let files = FileManager.default.enumerator(atPath: folder)
                while let file = files?.nextObject() as? String {
                    guard file.hasSuffix(".tblk") else { continue }
                    files?.skipDescendants()
                    states.append((String(file.dropLast(5)), .off))
                }
            }
        }
        let found = states.map { Connection(kind: .tunnelblick, name: $0.0, target: $0.0, detail: "Tunnelblick", state: $0.1) }
        return (found, denied, fromDisk, failure)
    }

    private nonisolated static func system() -> [Connection] {
        let output = runTool("/usr/sbin/scutil", ["--nc", "list"]).output
        return output.split(separator: "\n").compactMap { raw in
            let line = String(raw)
            guard let open = line.firstIndex(of: "("), let close = line.firstIndex(of: ")"), open < close,
                  let uuid = line.range(of: "[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}", options: .regularExpression),
                  let first = line.firstIndex(of: "\""), let last = line.lastIndex(of: "\""), first < last else { return nil }
            let status = line[line.index(after: open)..<close]
            let state: VPNState = status == "Connected" ? .on : status == "Disconnected" || status == "Invalid" ? .off : .changing
            let detail = line.lowercased().contains("wireguard") ? "WireGuard" : L("VPN di sistema", "System VPN")
            return Connection(kind: .system, name: String(line[line.index(after: first)..<last]),
                              target: String(line[uuid]), detail: detail, state: state)
        }
    }

    private nonisolated static func wgQuick() -> [Connection] {
        guard wgTool() != nil else { return [] }
        var seen: Set<String> = []
        let tunnels = tunnelAddresses()
        return ["/opt/homebrew/etc/wireguard", "/usr/local/etc/wireguard", "/etc/wireguard"].flatMap { folder in
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            return files.sorted().compactMap { file -> Connection? in
                guard file.hasSuffix(".conf") else { return nil }
                let name = String(file.dropLast(5))
                guard seen.insert(name).inserted else { return nil }
                // wg-quick keeps /var/run/wireguard readable by root only, so that file is rarely visible:
                // the tunnel counts as up when a utun interface holds one of the config's addresses.
                let path = "\(folder)/\(file)"
                let up = FileManager.default.fileExists(atPath: "/var/run/wireguard/\(name).name")
                    || !addresses(inConfig: path).isDisjoint(with: tunnels)
                return Connection(kind: .wgQuick, name: name, target: "\(folder)/\(file)",
                                  detail: "wg-quick", state: up ? .on : .off)
            }
        }
    }

    /// Running openvpn processes: the Tunnelblick configuration they belong to, or the name of their config file.
    private nonisolated static func openVPNProcesses() -> [(pid: Int32, name: String, tunnelblick: String?)] {
        let output = runTool("/bin/ps", ["-axww", "-o", "pid=,args="]).output
        return output.split(separator: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let space = line.firstIndex(of: " "), let pid = Int32(line[..<space]) else { return nil }
            let command = line[line.index(after: space)...].trimmingCharacters(in: .whitespaces)
            let program = command.split(separator: " ").first.map { ($0 as NSString).lastPathComponent } ?? ""
            guard program == "openvpn" else { return nil }
            // Tunnelblick runs it from the configuration's copy: .../Tunnelblick/Users/<user>/<name>.tblk or .../Shared/<name>.tblk.
            if let match = command.range(of: "/Tunnelblick/(Users/[^/]+|Shared)/.+?\\.tblk/", options: .regularExpression) {
                var path = String(command[match].dropLast(6))
                path = String(path.dropFirst("/Tunnelblick/".count))
                let name = path.hasPrefix("Shared/") ? String(path.dropFirst(7))
                                                     : path.split(separator: "/", maxSplits: 2).dropFirst(2).joined()
                return (pid, name, name)
            }
            var name = "OpenVPN"
            if let match = command.range(of: "--config +.+?\\.(ovpn|conf)( |$)", options: .regularExpression) {
                let path = command[match].replacingOccurrences(of: "--config", with: "").trimmingCharacters(in: .whitespaces)
                name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            }
            return (pid, name, nil)
        }
    }

    /// The Address lines of a WireGuard config, without the prefix length. Empty when the file cannot be read.
    private nonisolated static func addresses(inConfig path: String) -> Set<String> {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        var found: Set<String> = []
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0].lowercased() == "address" else { continue }
            for item in parts[1].split(separator: ",") {
                let address = item.split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
                if !address.isEmpty { found.insert(address) }
            }
        }
        return found
    }

    /// Every address held by a utun interface, where VPN tunnels live.
    private nonisolated static func tunnelAddresses() -> Set<String> {
        var found: Set<String> = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return found }
        defer { freeifaddrs(list) }
        var cursor = list
        while let entry = cursor?.pointee {
            defer { cursor = entry.ifa_next }
            guard String(cString: entry.ifa_name).hasPrefix("utun"), let address = entry.ifa_addr,
                  [AF_INET, AF_INET6].contains(Int32(address.pointee.sa_family)) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            // IPv6 link-local addresses carry the interface after a %.
            found.insert(String(cString: host).split(separator: "%").first.map(String.init)?.lowercased() ?? "")
        }
        return found
    }

    private nonisolated static func wgTool() -> String? {
        let found = ["/opt/homebrew/bin/wg-quick", "/usr/local/bin/wg-quick"].filter { FileManager.default.isExecutableFile(atPath: $0) }
        return found.first { changeableWithoutRoot($0) == nil } ?? found.first
    }

    /// wg-quick runs as root the tools next to it and the commands in the configuration: what can be changed without a password, if anything.
    private nonisolated static func wgWeakness(_ config: String) -> String? {
        guard let tool = wgTool() else { return nil }
        let folder = (tool as NSString).deletingLastPathComponent
        let helpers = ["wg", "wireguard-go", "bash"].map { "\(folder)/\($0)" }.filter { FileManager.default.fileExists(atPath: $0) }
        return ([tool, config] + helpers).lazy.compactMap { changeableWithoutRoot($0) }.first
    }

    func toggle(_ connection: Connection) {
        guard !pending.contains(connection.id), connection.state != .changing || connection.kind != .wgQuick else { return }
        // A connection that is still being made is cancelled by the same button.
        let connect = connection.state == .off
        // A connection made by hand is known by its process: it will not come back with the same name.
        if connection.kind != .openVPN {
            lastUsed = connection.id
            UserDefaults.standard.set(connection.id, forKey: "vpnLastUsed")
        }
        problem = nil
        if connection.kind == .wgQuick, let weak = Self.wgWeakness(connection.target) {
            problem = L("wg-quick non eseguito come amministratore: \(weak) si può cambiare senza password. Usa l'app WireGuard",
                        "wg-quick not run as administrator: \(weak) can be changed without a password. Use the WireGuard app")
            Log.failed(.permission, "wg-quick refused: not protected")
            return
        }
        pending.insert(connection.id)
        let automatic = connect && connection.kind == .tunnelblick && Login.configured.contains(connection.target)
        Task { @MainActor in
            var done = false
            if automatic && !Login.passwordSet {
                // The Mac password was removed after setup: the stored login is no longer protected, so it is not used.
                done = await Task.detached { VPN.run(connection, connect: true) }.value
                problem = L("\(connection.name): accesso automatico sospeso, il Mac non ha una password",
                            "\(connection.name): automatic login paused, this Mac has no password")
            } else if automatic {
                let (login, access) = await Login.load(connection.target, reason: L("connettere \(connection.name)", "connect \(connection.name)"))
                if let login {
                    done = await Task.detached { await VPN.logIn(connection.target, login) }.value
                } else if access == .unreadable {
                    // The Keychain refused or lost the login: connect as usual, Tunnelblick asks for it.
                    done = await Task.detached { VPN.run(connection, connect: true) }.value
                }
            } else {
                done = await Task.detached { VPN.run(connection, connect: connect) }.value
            }
            if !done {
                Log.failed(.process, "VPN change failed", connection.kind.rawValue)
                problem = L("\(connection.name): operazione non riuscita o annullata",
                            "\(connection.name): failed or cancelled")
            }
            pending.remove(connection.id)
            refresh()
        }
    }

    private nonisolated static let handedKey = "vpnHandedLogins"

    /// Configurations whose credentials are in Tunnelblick now. On disk, so quitting or a crash during a connection does not leave them there.
    nonisolated static var handed: [String] {
        get { UserDefaults.standard.stringArray(forKey: handedKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: handedKey) }
    }

    /// Removes the credentials handed to Tunnelblick. A name stays in the list until that works, to be tried again when the app quits or starts.
    nonisolated static func forgetHanded(_ names: [String] = handed, delete: (String) -> Bool = deleteCredentials) {
        for name in names where delete(name) { handed.removeAll { $0 == name } }
    }

    nonisolated static func deleteCredentials(_ name: String) -> Bool {
        runTool("/usr/bin/osascript", ["-e", "on run argv",
                                       "-e", "tell application \"Tunnelblick\" to delete all credentials for (item 1 of argv)",
                                       "-e", "end run", name]).status == 0
    }

    /// Hands Tunnelblick a fresh password, connects, then removes the saved credentials.
    private nonisolated static func logIn(_ name: String, _ login: Login) async -> Bool {
        // A code about to expire would be refused by the server.
        let left = login.totp.secondsLeft()
        if left < 4 { try? await Task.sleep(for: .seconds(left + 0.5)) }
        let password = "\"" + login.password().replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
        // Only the password is pasted into the script, which goes through standard input so it never
        // appears among the arguments; the names travel as arguments, like everywhere else.
        let script = """
        on run argv
            tell application "Tunnelblick"
                save username (item 2 of argv) for (item 1 of argv)
                save password \(password) for (item 1 of argv)
                connect (item 1 of argv)
            end tell
        end run
        """
        if !handed.contains(name) { handed.append(name) }
        let started = runTool("/usr/bin/osascript", ["-", name, login.username], timeout: 60, input: script).status == 0
        var connected = false
        if started {
            // A deadline, not a count: each question to Tunnelblick can itself take seconds.
            let start = Date()
            while Date().timeIntervalSince(start) < 90 {
                try? await Task.sleep(for: .seconds(1))
                let answer = tunnelblick(running: true)
                let state = answer.connections.first(where: { $0.target == name })?.state
                if state == .on {
                    connected = true
                    break
                }
                // Back to off once it had time to start: the server said no, waiting longer will not help.
                // A failed query reads the names from disk as off, so only Tunnelblick's own answer counts.
                if state == .off && !answer.denied && Date().timeIntervalSince(start) > 5 { break }
            }
        }
        forgetHanded([name])
        return connected
    }

    /// Names and paths are passed as arguments, never pasted into a script.
    private nonisolated static func run(_ connection: Connection, connect: Bool) -> Bool {
        switch connection.kind {
        case .tunnelblick:
            let verb = connect ? "connect" : "disconnect"
            return runTool("/usr/bin/osascript", ["-e", "on run argv",
                                                  "-e", "tell application \"Tunnelblick\" to \(verb) (item 1 of argv)",
                                                  "-e", "end run", connection.target], timeout: 60).status == 0
        case .system:
            return runTool("/usr/sbin/scutil", ["--nc", connect ? "start" : "stop", connection.target]).status == 0
        case .openVPN:
            // Started outside the app, by hand and as root: it can only be stopped, with an administrator password.
            guard !connect else { return false }
            return runTool("/usr/bin/osascript", ["-e", "on run argv",
                                                  "-e", "do shell script \"kill \" & (item 1 of argv) with administrator privileges",
                                                  "-e", "end run", connection.target], timeout: 120).status == 0
        case .wgQuick:
            guard let tool = wgTool() else { return false }
            let command = "do shell script \"PATH=\" & quoted form of (item 1 of argv) & \":/usr/bin:/bin:/usr/sbin:/sbin \" & "
                + "quoted form of (item 2 of argv) & \" \(connect ? "up" : "down") \" & quoted form of (item 3 of argv) & "
                + "\" >/dev/null 2>&1\" with administrator privileges"
            return runTool("/usr/bin/osascript", ["-e", "on run argv", "-e", command, "-e", "end run",
                                                  (tool as NSString).deletingLastPathComponent, tool, connection.target],
                           timeout: 120).status == 0
        }
    }
}
