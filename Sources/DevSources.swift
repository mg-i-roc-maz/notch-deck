import AppKit

// MARK: - Terminals

struct Session: Identifiable, Equatable {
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
            let found = await Task.detached { Terminals.read() }.value
            if found != sessions { sessions = found }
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

struct HostProfile: Identifiable, Equatable {
    let id: String
    let name: String
    let content: String
    let active: Bool
}

/// What the hosts editor in the panel is working on.
enum HostsEdit: Hashable {
    case entry              // one line, added to the system lines or to a profile
    case system             // the lines of /etc/hosts outside the HostsSwap block
    case newProfile
    case profile(String)    // id
}

@MainActor
final class Hosts: ObservableObject {
    @Published private(set) var profiles: [HostProfile] = []
    @Published private(set) var problem: String?
    /// The last action that worked, shown for a moment.
    @Published private(set) var notice: String?
    @Published private(set) var flushing = false
    /// The administrator process is changing /etc/hosts.
    @Published private(set) var busy = false
    @Published var editing: HostsEdit?
    /// Something typed in the editor: the panel stays open until it is saved or cancelled.
    var draft = false
    /// The profile last turned on or off from here, shown first in the tile.
    @Published private(set) var lastUsed = UserDefaults.standard.string(forKey: "hostsLastUsed")

    var byUse: [HostProfile] {
        func rank(_ item: HostProfile) -> Int { item.active ? 0 : item.id == lastUsed ? 1 : 2 }
        return profiles.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
    private let helper = Privileged()
    private let store = supportFolder.appendingPathComponent("HostsSwap/profiles.json")
    private static let appID = "local.hostsswap"

    private struct Saved: Decodable { let id: String; let name: String; let content: String }

    private func hostsData() -> Data { (try? Data(contentsOf: URL(fileURLWithPath: "/etc/hosts"))) ?? Data() }

    func refresh() {
        guard let data = try? Data(contentsOf: store),
              let saved = try? JSONDecoder().decode([Saved].self, from: data) else {
            if !profiles.isEmpty { profiles = [] }
            return
        }
        let applied = HostsComposer.appliedNames(in: String(decoding: hostsData(), as: UTF8.self))
        let found = saved.map {
            HostProfile(id: $0.id, name: $0.name, content: $0.content,
                        active: applied.contains(HostsComposer.headerName($0.name)))
        }
        if found != profiles { profiles = found }
    }

    func toggle(_ profile: HostProfile) {
        guard !busy else { return }
        lastUsed = profile.id
        UserDefaults.standard.set(profile.id, forKey: "hostsLastUsed")
        problem = nil
        refresh()
        Task { @MainActor in
            do {
                try await write(profiles.filter { $0.id == profile.id ? !profile.active : $0.active })
            } catch {
                problem = error.localizedDescription
            }
            refresh()
        }
    }

    /// The administrator process is waited for in the background: meanwhile nothing else may change the same files.
    private func checkFree() throws {
        if busy { throw HostsFile.Failure(L("Un'altra modifica al file hosts è in corso", "Another change to the hosts file is in progress")) }
    }

    /// The lines of /etc/hosts outside the HostsSwap block; nil if they cannot be read.
    func systemLines() -> String? {
        let disk = hostsData()
        // Text that is not UTF-8 would be written back damaged.
        guard !disk.isEmpty, let text = String(data: disk, encoding: .utf8) else { return nil }
        return HostsComposer.base(of: text)
    }

    /// Rewrites /etc/hosts with these profiles in the HostsSwap block, with a backup and a change check.
    /// - system: new text for the lines outside the block; nil keeps them.
    private func write(_ wanted: [HostProfile], system: String? = nil) async throws {
        try checkFree()
        let disk = hostsData()
        guard let base = systemLines() else {
            throw HostsFile.Failure(L("Non riesco a leggere /etc/hosts o il blocco HostsSwap è danneggiato.",
                                      "Cannot read /etc/hosts, or the HostsSwap block is damaged."))
        }
        for profile in wanted { try HostsFile.check(profile.content, name: profile.name) }
        let content = HostsComposer.compose(base: system ?? base, sections: wanted.map {
            HostsComposer.Section(name: $0.name, content: $0.content)
        })
        NSApp.activate(ignoringOtherApps: true)
        busy = true
        defer { busy = false }
        do {
            let helper = self.helper
            try await Task.detached { try helper.writeHosts(content, expected: disk) }.value
        } catch {
            // The file can be written even when a later step fails, or the answer never comes: that is a warning, not a failure.
            guard hostsData() == Data(content.utf8) else { throw error }
            problem = error.localizedDescription
        }
    }

    /// Replaces the lines outside the block. `original` is the text the editor started from.
    func saveSystem(_ text: String, original: String) async throws {
        problem = nil
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw HostsFile.Failure(L("Il file hosts non può restare vuoto", "The hosts file cannot be left empty"))
        }
        try HostsFile.check(text, name: "/etc/hosts")
        guard systemLines() == original else {
            throw HostsFile.Failure(L("/etc/hosts è cambiato nel frattempo: chiudi e riapri l'editor", "/etc/hosts has changed in the meantime: close and reopen the editor"))
        }
        refresh()
        // The block is written again from profiles.json: a profile missing there would be lost from /etc/hosts.
        let known = Set(profiles.map { HostsComposer.headerName($0.name) })
        let lost = HostsComposer.appliedNames(in: String(decoding: hostsData(), as: UTF8.self)).subtracting(known)
        guard lost.isEmpty else {
            let names = lost.sorted().joined(separator: ", ")
            throw HostsFile.Failure(L("Profili attivi assenti dall'elenco di HostsSwap: \(names)", "Active profiles missing from HostsSwap's list: \(names)"))
        }
        try await write(profiles.filter(\.active), system: text)
        done(L("File hosts salvato", "Hosts file saved"))
    }

    /// Saves a profile (nil id: a new one); if it is on, /etc/hosts follows.
    func saveProfile(_ id: String?, name: String, content: String) async throws {
        problem = nil
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw HostsFile.Failure(L("Dai un nome al profilo", "Give the profile a name")) }
        try HostsFile.check(content, name: name)
        let key = id ?? UUID().uuidString
        try await change({ try HostsFile.saving(id: key, name: name, content: content, in: $0) }, touching: key) { active in
            active.map { $0.id == key ? HostProfile(id: key, name: name, content: content, active: true) : $0 }
        }
        done(L("Profilo \(name) salvato", "Profile \(name) saved"))
    }

    func deleteProfile(_ profile: HostProfile) async throws {
        problem = nil
        try await change({ try HostsFile.deleting(id: profile.id, in: $0) }, touching: profile.id) { active in
            active.filter { $0.id != profile.id }
        }
        done(L("Profilo \(profile.name) eliminato", "Profile \(profile.name) deleted"))
    }

    /// Adds one line to the system lines (nil) or to a profile.
    func addEntry(address: String, names: String, to id: String?) async throws {
        if let id {
            refresh()
            guard let profile = profiles.first(where: { $0.id == id }) else {
                throw HostsFile.Failure(L("Profilo non trovato", "Profile not found"))
            }
            try await saveProfile(id, name: profile.name, content: HostsFile.adding(address: address, names: names, to: profile.content))
        } else {
            guard let base = systemLines() else {
                throw HostsFile.Failure(L("Non riesco a leggere /etc/hosts", "Cannot read /etc/hosts"))
            }
            try await saveSystem(HostsFile.adding(address: address, names: names, to: base), original: base)
        }
        done(L("Voce aggiunta", "Entry added"))
    }

    /// Changes profiles.json and, if the profile is on, /etc/hosts; the first is put back if the second fails.
    private func change(_ edit: (Data?) throws -> Data, touching id: String, active: ([HostProfile]) -> [HostProfile]) async throws {
        try checkFree()
        // HostsSwap reads its profiles only at launch, and would write its own copy over this change.
        guard !hostsSwapRunning else {
            throw HostsFile.Failure(L("HostsSwap è aperto e annullerebbe la modifica: chiudilo e riprova", "HostsSwap is open and would undo the change: quit it and try again"))
        }
        refresh()
        let on = profiles.filter(\.active)
        let exists = FileManager.default.fileExists(atPath: store.path)
        let old = exists ? try Data(contentsOf: store) : nil
        let new = try edit(old)
        try FileManager.default.createDirectory(at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
        try new.write(to: store, options: .atomic)
        defer { refresh() }
        guard on.contains(where: { $0.id == id }) else { return }
        do {
            try await write(active(on))
        } catch {
            if let old { try? old.write(to: store, options: .atomic) }
            throw error
        }
    }

    var hostsSwapRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.appID).isEmpty
    }

    func quitHostsSwap() {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.appID).forEach { $0.terminate() }
    }

    func flushDNS() {
        guard !flushing else { return }
        problem = nil
        NSApp.activate(ignoringOtherApps: true)
        flushing = true
        let helper = self.helper
        Task { @MainActor in
            let failure = await Task.detached { () -> String? in
                do { try helper.flushDNS(); return nil } catch { return error.localizedDescription }
            }.value
            flushing = false
            if let failure { problem = failure } else { done(L("Cache DNS svuotata", "DNS cache flushed")) }
        }
    }

    private func done(_ text: String) {
        notice = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if notice == text { notice = nil }
        }
    }

    var appInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.appID) != nil }

    func openApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.appID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Opens /etc/hosts in TextEdit, to read it whole.
    func openFile() {
        _ = runTool("/usr/bin/open", ["-e", "/etc/hosts"])
    }
}
