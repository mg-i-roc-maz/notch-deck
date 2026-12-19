import AppKit

enum VPNKind: String {
    case tunnelblick, system, wgQuick
}

enum VPNState {
    case off, on, changing
}

struct Connection: Identifiable {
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
            if connections.isEmpty { publish(others.0 + others.1) }
            let blick = await scripted
            publish(blick.connections + others.0 + others.1)
            needsPermission = blick.denied
            wireGuardEmpty = wireGuardInstalled && !others.0.contains { $0.detail == "WireGuard" }
            summary = "Tunnelblick \(blick.connections.count) · macOS \(others.0.count) · wg-quick \(others.1.count)"
            loading = false
        }
    }

    private func publish(_ found: [Connection]) {
        connections = found.map { connection in
            var copy = connection
            if pending.contains(copy.id) { copy.state = .changing }
            return copy
        }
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
    private nonisolated static func tunnelblick(running: Bool) -> (connections: [Connection], denied: Bool) {
        var states: [(String, VPNState)] = []
        var denied = false
        if running {
            let script = """
            tell application "Tunnelblick"
                set out to ""
                repeat with c in configurations
                    set out to out & (name of c) & tab & (state of c) & linefeed
                end repeat
                return out
            end tell
            """
            let answer = runTool("/usr/bin/osascript", ["-e", script])
            denied = answer.status != 0
            states = answer.output.split(separator: "\n").compactMap { line in
                let parts = line.split(separator: "\t").map(String.init)
                guard parts.count == 2 else { return nil }
                return (parts[0], parts[1] == "CONNECTED" ? .on : parts[1] == "EXITING" ? .off : .changing)
            }
        }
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
        return (found, denied)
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
        return ["/opt/homebrew/etc/wireguard", "/usr/local/etc/wireguard", "/etc/wireguard"].flatMap { folder in
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            return files.sorted().compactMap { file -> Connection? in
                guard file.hasSuffix(".conf") else { return nil }
                let name = String(file.dropLast(5))
                guard seen.insert(name).inserted else { return nil }
                let up = FileManager.default.fileExists(atPath: "/var/run/wireguard/\(name).name")
                return Connection(kind: .wgQuick, name: name, target: "\(folder)/\(file)",
                                  detail: "wg-quick", state: up ? .on : .off)
            }
        }
    }

    private nonisolated static func wgTool() -> String? {
        ["/opt/homebrew/bin/wg-quick", "/usr/local/bin/wg-quick"].first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }

    func toggle(_ connection: Connection) {
        guard !pending.contains(connection.id), connection.state != .changing || connection.kind != .wgQuick else { return }
        // A connection that is still being made is cancelled by the same button.
        let connect = connection.state == .off
        problem = nil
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
                if await Login.confirm(L("connettere \(connection.name)", "connect \(connection.name)")) {
                    if let login = Login.load(connection.target) {
                        done = await Task.detached { await VPN.logIn(connection.target, login) }.value
                    } else {
                        // The Keychain refused or lost the login: connect as usual, Tunnelblick asks for it.
                        done = await Task.detached { VPN.run(connection, connect: true) }.value
                    }
                }
            } else {
                done = await Task.detached { VPN.run(connection, connect: connect) }.value
            }
            if !done {
                problem = L("\(connection.name): operazione non riuscita o annullata",
                            "\(connection.name): failed or cancelled")
            }
            pending.remove(connection.id)
            refresh()
        }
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
        _ = runTool("/usr/bin/osascript", ["-e", "on run argv",
                                           "-e", "tell application \"Tunnelblick\" to delete all credentials for (item 1 of argv)",
                                           "-e", "end run", name])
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
