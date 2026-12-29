import AppKit

/// The memory report in the System module: the apps that take the most, and a way to quit them.
@MainActor
final class MemoryUsage: ObservableObject {
    @Published private(set) var users: [MemoryUser] = []
    @Published private(set) var loaded = false
    @Published private(set) var message = ""
    /// Apps asked to quit that are still open: only these can be forced.
    @Published private(set) var stuck: Set<String> = []
    /// On while the Memory tab is chosen: the report is read only then.
    var watching = false { didSet { if watching && !oldValue { message = ""; refresh() } } }
    private var reading = false
    private var lastRead = Date.distantPast

    /// For the System tile, while it lists the apps: every few seconds is enough there.
    func glance() {
        guard Date().timeIntervalSince(lastRead) > 6 else { return }
        read()
    }

    func refresh() {
        if watching { read() }
    }

    private func read() {
        guard !reading else { return }
        lastRead = Date()
        reading = true
        Task.detached {
            let found = MemoryScan.group(MemoryScan.processes(), footprint: Self.footprint)
            await MainActor.run {
                let apps = NSWorkspace.shared.runningApplications
                self.users = found.map { user in
                    var user = user
                    if let app = apps.first(where: { user.pids.contains($0.processIdentifier) && Self.canQuit($0) }) {
                        user.canQuit = true
                        user.name = app.localizedName ?? user.name
                    } else if user.id == "com.apple.WebKit.WebContent" {
                        user.name = L("Pagine web (Safari e altre app)", "Web pages (Safari and other apps)")
                    }
                    return user
                }
                self.stuck.formIntersection(found.map(\.id))
                self.reading = false
                self.loaded = true
            }
        }
    }

    /// Asks the app to quit, as ⌘Q does, so it can offer to save; `force` closes it at once.
    func quit(_ user: MemoryUser, force: Bool) {
        // Looked up again: the app may have gone since the report.
        let apps = NSWorkspace.shared.runningApplications.filter { user.pids.contains($0.processIdentifier) && Self.canQuit($0) }
        message = L("Chiusura di \(user.name)…", "Quitting \(user.name)…")
        for app in apps { _ = force ? app.forceTerminate() : app.terminate() }
        Task {
            for _ in 0..<10 {
                if apps.allSatisfy(\.isTerminated) { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            if apps.allSatisfy(\.isTerminated) {
                stuck.remove(user.id)
                message = L("\(user.name) chiusa", "\(user.name) closed")
            } else {
                stuck.insert(user.id)
                message = L("\(user.name) è ancora aperta: forse chiede di salvare", "\(user.name) is still open: it may be asking to save")
            }
            read()
        }
    }

    private static func canQuit(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy != .prohibited && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            && app.bundleURL?.path.hasPrefix("/System/Library/") == false
    }

    /// The figure in Activity Monitor's Memory column; macOS gives it only for the user's own processes.
    nonisolated private static func footprint(_ pid: Int32) -> Int64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? Int64(info.ri_phys_footprint) : nil
    }
}
