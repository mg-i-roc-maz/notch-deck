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
    /// What the last ▶ could not do, shown under the list.
    @Published private(set) var notice: String?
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
        // Since macOS 14 only the active app can hand the front to another one. The click on the panel does not make
        // NotchDeck active (the panel never takes focus), so it is made active now, while the click still counts.
        NSApp.activate(ignoringOtherApps: true)
        notice = nil
        // Each script only picks the window and the tab, and says whether it found them.
        var scripts: [(bundle: String, script: String)] = []
        if isRunning("com.apple.Terminal") {
            scripts.append(("com.apple.Terminal", """
            on run argv
                tell application "Terminal"
                    -- Terminal also lists windows without tabs (Settings, Inspector): they are skipped.
                    repeat with i from 1 to (count windows)
                        set w to window i
                        set ts to {}
                        try
                            set ts to tabs of w
                        end try
                        repeat with t in ts
                            set here to ""
                            try
                                set here to tty of t
                            end try
                            if here is (item 1 of argv) then
                                try
                                    set miniaturized of w to false
                                end try
                                set selected of t to true
                                set index of w to 1
                                try
                                    set frontmost of w to true
                                end try
                                return "found"
                            end if
                        end repeat
                    end repeat
                end tell
                return ""
            end run
            """))
        }
        if isRunning("com.googlecode.iterm2") {
            scripts.append(("com.googlecode.iterm2", """
            on run argv
                tell application "iTerm2"
                    repeat with i from 1 to (count windows)
                        set w to window i
                        set ts to {}
                        try
                            set ts to tabs of w
                        end try
                        repeat with t in ts
                            set ss to {}
                            try
                                set ss to sessions of t
                            end try
                            repeat with s in ss
                                set here to ""
                                try
                                    set here to tty of s
                                end try
                                if here is (item 1 of argv) then
                                    select w
                                    select t
                                    select s
                                    return "found"
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
                return ""
            end run
            """))
        }
        let found = scripts
        Task { @MainActor in
            let answers = await Task.detached {
                found.map { (bundle: $0.bundle, script: $0.script, answer: runTool("/usr/bin/osascript", ["-e", $0.script, tty], timeout: 30, errors: true)) }
            }.value
            needsPermission = answers.contains { $0.answer.output.contains("-1743") }
            // The app that holds the tab, or else any terminal that is open.
            let hit = answers.first { $0.answer.status == 0 && $0.answer.output.contains("found") }
            let target = hit?.bundle ?? found.first?.bundle
            if found.isEmpty {
                notice = L("Né Terminale né iTerm2 sono aperti", "Neither Terminal nor iTerm2 is open")
            } else if hit == nil, !needsPermission {
                let error = answers.first { $0.answer.status != 0 }?.answer.output.trimmingCharacters(in: .whitespacesAndNewlines)
                notice = error.map { L("Terminale: ", "Terminal: ") + $0 }
                    ?? L("Scheda \(session.id) non trovata", "Tab \(session.id) not found")
            }
            guard let target else { return }
            // A tab on another desktop is reached only if macOS switches desktops for the app that comes forward
            // (Mission Control: "When switching to an application, switch to a Space with open windows for the application").
            if hit != nil, UserDefaults(suiteName: "com.apple.dock")?.object(forKey: "workspaces-auto-swoosh") as? Bool == false {
                notice = L("Se la scheda è su un'altra scrivania: Mission Control › \"Passa a uno spazio con finestre aperte per l'app\"",
                           "If the tab is on another desktop: Mission Control › \"switch to a Space with open windows for the application\"")
            }
            // Hand the front over, as the active app, then ask the terminal to come forward; Launch Services as a last resort.
            NSApp.yieldActivation(toApplicationWithBundleIdentifier: target)
            let activated = NSRunningApplication.runningApplications(withBundleIdentifier: target).first?.activate() ?? false
            if !activated, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            }
            // A background app's window order does not count when it comes forward: it shows the window it had in front,
            // whichever tab was asked for. Once the terminal is the active app, the same script raises the chosen window,
            // and macOS goes to its desktop.
            guard let hit else { return }
            try? await Task.sleep(for: .milliseconds(250))
            let script = hit.script
            _ = await Task.detached { runTool("/usr/bin/osascript", ["-e", script, tty], timeout: 30) }.value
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
