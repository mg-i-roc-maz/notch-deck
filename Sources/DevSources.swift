import AppKit

// MARK: - Terminals

struct Session: Identifiable {
    let id: String        // tty
    let command: String
    let busy: Bool
}

/// The foreground command of every open terminal.
@MainActor
final class Terminals: ObservableObject {
    @Published private(set) var sessions: [Session] = []
    /// The last ▶ could not reach Terminal or iTerm2: macOS has not given the app the Automation permission.
    @Published private(set) var needsPermission = false
    private var loading = false

    func refresh() {
        guard !loading else { return }
        loading = true
        Task { @MainActor in
            sessions = await Task.detached { Terminals.read() }.value
            loading = false
        }
    }

    nonisolated static func read() -> [Session] {
        let output = runTool("/bin/ps", ["-axo", "pid=,pgid=,tpgid=,tty=,command="]).output
        var found: [String: Session] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true).map(String.init)
            guard parts.count == 5, parts[0] == parts[1], parts[1] == parts[2], parts[3].hasPrefix("ttys") else { continue }
            var words = parts[4].split(separator: " ").map(String.init)
            guard let first = words.first else { continue }
            let name = (first as NSString).lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            words[0] = name
            let shell = ["zsh", "bash", "fish", "sh", "login"].contains(name) && words.count == 1
            found[parts[3]] = Session(id: parts[3], command: words.joined(separator: " "), busy: !shell)
        }
        return found.values.sorted { ($0.busy ? 0 : 1, $0.id) < ($1.busy ? 0 : 1, $1.id) }
    }

    /// Brings the window or tab that owns this tty to the front (Terminal or iTerm2).
    func focus(_ session: Session) {
        let tty = "/dev/" + session.id
        var scripts: [String] = []
        if isRunning("com.apple.Terminal") {
            scripts.append("""
            on run argv
                tell application "Terminal"
                    repeat with w in windows
                        repeat with t in tabs of w
                            if (tty of t) is (item 1 of argv) then
                                set selected of t to true
                                set index of w to 1
                                activate
                            end if
                        end repeat
                    end repeat
                end tell
            end run
            """)
        }
        if isRunning("com.googlecode.iterm2") {
            scripts.append("""
            on run argv
                tell application "iTerm2"
                    repeat with w in windows
                        repeat with t in tabs of w
                            repeat with s in sessions of t
                                if (tty of s) is (item 1 of argv) then
                                    select w
                                    select t
                                    select s
                                    activate
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
            end run
            """)
        }
        let found = scripts
        let apps = ["com.apple.Terminal", "com.googlecode.iterm2"].filter(isRunning)
        Task { @MainActor in
            let worked = await Task.detached {
                found.map { runTool("/usr/bin/osascript", ["-e", $0, tty], timeout: 60).status == 0 }.contains(true)
            }.value
            needsPermission = !found.isEmpty && !worked
            // Without the permission the right tab cannot be chosen: bring the terminal app forward all the same.
            if !worked {
                for bundle in apps { NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.activate() }
            }
        }
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    func openNew() {
        _ = runTool("/usr/bin/open", ["-a", "Terminal", NSHomeDirectory()])
    }

    private func isRunning(_ bundle: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
    }
}

// MARK: - Hosts (profiles made in HostsSwap, switched from here)

struct HostProfile: Identifiable {
    let id: String
    let name: String
    let content: String
    let active: Bool
}

@MainActor
final class Hosts: ObservableObject {
    @Published private(set) var profiles: [HostProfile] = []
    @Published private(set) var problem: String?
    private let helper = Privileged()

    private struct Saved: Decodable { let id: String; let name: String; let content: String }

    private func hostsData() -> Data { (try? Data(contentsOf: URL(fileURLWithPath: "/etc/hosts"))) ?? Data() }

    func refresh() {
        let file = supportFolder.appendingPathComponent("HostsSwap/profiles.json")
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode([Saved].self, from: data) else {
            profiles = []
            return
        }
        let applied = HostsComposer.appliedNames(in: String(decoding: hostsData(), as: UTF8.self))
        profiles = saved.map {
            HostProfile(id: $0.id, name: $0.name, content: $0.content,
                        active: applied.contains(HostsComposer.headerName($0.name)))
        }
    }

    /// Rewrites only the HostsSwap block of /etc/hosts, with a backup and a change check.
    func toggle(_ profile: HostProfile) {
        problem = nil
        refresh()
        let disk = hostsData()
        guard !disk.isEmpty, let base = HostsComposer.base(of: String(decoding: disk, as: UTF8.self)) else {
            problem = L("Non riesco a leggere /etc/hosts o il blocco HostsSwap è danneggiato.",
                        "Cannot read /etc/hosts, or the HostsSwap block is damaged.")
            return
        }
        let wanted = profiles.filter { $0.id == profile.id ? !profile.active : $0.active }
        if let bad = wanted.first(where: { !HostsComposer.issues(in: $0.content).isEmpty }) {
            problem = L("\(bad.name): righe non valide, correggile in HostsSwap.",
                        "\(bad.name): invalid lines, fix them in HostsSwap.")
            return
        }
        let content = HostsComposer.compose(base: base, sections: wanted.map {
            HostsComposer.Section(name: $0.name, content: $0.content)
        })
        do {
            NSApp.activate(ignoringOtherApps: true)
            try helper.writeHosts(content, expected: disk)
        } catch {
            problem = error.localizedDescription
        }
        refresh()
    }

    func openApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "local.hostsswap") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
