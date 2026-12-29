import CoreServices
import SwiftUI

/// The cache report in the System module: heaviest cache folders, moved to the Trash on request,
/// the apps not opened for months, moved there too,
/// and, when Docker is installed, its images, containers, volumes and build cache, pruned on request.
@MainActor
final class DiskUsage: ObservableObject {
    @Published private(set) var entries: [DiskEntry] = []
    @Published private(set) var scanning = false
    @Published private(set) var scanned = false
    @Published private(set) var trashCount: Int?
    @Published private(set) var message = ""
    @Published var selected: Set<String> = []
    private let home = FileManager.default.homeDirectoryForCurrentUser

    var selectedBytes: Int64 { entries.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.size } }

    func scan() {
        guard !scanning else { return }
        scanning = true
        message = ""
        scanDocker()
        scanApps()
        let home = home
        Task.detached {
            let found = DiskScan.scan(home: home)
            let count = Self.countTrash()
            await MainActor.run {
                self.entries = found
                self.trashCount = count
                self.selected.formIntersection(found.map(\.id))
                self.scanning = false
                self.scanned = true
            }
        }
    }

    func trashSelected() {
        let chosen = entries.filter { selected.contains($0.id) }
        selected = []
        scanning = true
        Task.detached {
            var moved: Int64 = 0, skipped = 0
            for item in chosen {
                do { try FileManager.default.trashItem(at: item.url, resultingItemURL: nil); moved += item.size } catch { skipped += 1 }
            }
            let (freed, failed) = (moved, skipped)
            await MainActor.run {
                self.scanning = false
                self.scan()
                self.message = L("Spostati \(gigabytes(freed)) nel Cestino", "Moved \(gigabytes(freed)) to the Trash")
                    + (failed > 0 ? L(" · \(failed) elementi saltati", " · \(failed) items skipped") : "")
            }
        }
    }

    func emptyTrash() {
        let before = Self.freeBytes()
        scanning = true
        Task.detached {
            let ok = runTool("/usr/bin/osascript", ["-e", "tell application \"Finder\" to empty trash"], timeout: 300).status == 0
            let freed = max(Self.freeBytes() - before, 0)
            let count = Self.countTrash()
            await MainActor.run {
                self.scanning = false
                self.trashCount = count
                self.message = ok ? L("Liberati \(gigabytes(freed))", "Freed \(gigabytes(freed))")
                    : L("Cestino non svuotato: consenti a NotchDeck di controllare Finder in Impostazioni di Sistema > Privacy > Automazione",
                        "Trash not emptied: allow NotchDeck to control Finder in System Settings > Privacy > Automation")
            }
        }
    }

    /// For the System tile: how many things are in the Trash, asked once while nothing else is running.
    func countTrashOnce() {
        guard trashCount == nil, !scanning, !counted else { return }
        counted = true
        Task {
            let count = await Task.detached { Self.countTrash() }.value
            if trashCount == nil { trashCount = count }
        }
    }
    private var counted = false

    // ~/.Trash is protected by macOS: Finder (Automation permission) counts and empties it.
    nonisolated private static func countTrash() -> Int? {
        let result = runTool("/usr/bin/osascript", ["-e", "tell application \"Finder\" to count items of trash"])
        return result.status == 0 ? Int(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
    }

    // MARK: Unused apps

    @Published private var apps: [UnusedApp] = []
    @Published private(set) var appsScanned = false
    @Published private(set) var appsBusy = false
    /// How long an app must have been left alone to be listed; what is no longer listed is no longer chosen.
    @Published var appMonths = 6 { didSet { appsSelected.formIntersection(unusedApps.map(\.id)) } }
    @Published var appsSelected: Set<String> = []

    var unusedApps: [UnusedApp] {
        let cutoff = UnusedApps.cutoff(months: appMonths)
        return apps.filter { $0.since < cutoff }
    }
    var appsSelectedBytes: Int64 { unusedApps.filter { appsSelected.contains($0.id) }.reduce(0) { $0 + $1.size } }

    func scanApps() {
        guard !appsBusy else { return }
        appsBusy = true
        let folders = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        Task.detached {
            // Without the list of processes an app in use could look unused: then nothing is listed.
            let found = UnusedApps.executables().map {
                UnusedApps.scan(UnusedApps.installed(in: folders), before: UnusedApps.cutoff(months: UnusedApps.months[0]),
                                executables: $0, lastOpened: Self.lastOpened, installed: Self.installedOn)
            } ?? []
            await MainActor.run {
                self.apps = found
                self.appsSelected.formIntersection(self.unusedApps.map(\.id))
                self.appsBusy = false
                self.appsScanned = true
            }
        }
    }

    /// Moves the chosen apps to the Trash; one opened since the scan stays where it is.
    func trashApps() {
        let chosen = unusedApps.filter { appsSelected.contains($0.id) }
        guard !appsBusy, !chosen.isEmpty else { return }
        appsSelected = []
        appsBusy = true
        message = ""
        Task.detached {
            let running = UnusedApps.executables()
            let idle = chosen.filter { app in running.map { !UnusedApps.isRunning(app.url, $0) } ?? false }
            var refused: [String] = []
            for app in idle {
                do { try FileManager.default.trashItem(at: app.url, resultingItemURL: nil) } catch { refused.append(app.url.path) }
            }
            // App Store apps belong to the system: Finder moves them, asking for an administrator password once for all.
            if !refused.isEmpty {
                let script = """
                on run argv
                set found to {}
                repeat with p in argv
                set end of found to (POSIX file (contents of p)) as alias
                end repeat
                with timeout of 300 seconds
                tell application "Finder" to delete found
                end timeout
                end run
                """
                _ = runTool("/usr/bin/osascript", ["-e", script] + refused, timeout: 300)
            }
            let moved = idle.filter { !FileManager.default.fileExists(atPath: $0.url.path) }
            let count = Self.countTrash()
            await MainActor.run {
                self.apps.removeAll { moved.contains($0) }
                self.trashCount = count
                self.appsBusy = false
                let failed = chosen.count - moved.count
                self.message = L("App nel Cestino: \(moved.count) (\(gigabytes(moved.reduce(0) { $0 + $1.size })))",
                                 "Apps in the Trash: \(moved.count) (\(gigabytes(moved.reduce(0) { $0 + $1.size })))")
                    + (failed > 0 ? L(" · \(failed) non spostate", " · \(failed) not moved") : "")
            }
        }
    }

    /// From Spotlight, as Finder's "Last opened"; nil when it has no record.
    nonisolated private static func lastOpened(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    nonisolated private static func installedOn(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
    }

    // MARK: Docker

    /// The docker command, nil when Docker is not installed: then System shows no Docker part.
    let docker = DockerCLI.path(home: FileManager.default.homeDirectoryForCurrentUser)
    @Published private(set) var dockerItems: [DockerItem] = []
    /// nil until checked; false when Docker is installed but not running.
    @Published private(set) var dockerRunning: Bool?
    @Published private(set) var dockerBusy = false
    /// The kinds to prune (images, containers, volumes, build cache), chosen in the Docker tab.
    @Published var dockerSelected: Set<String> = []

    var dockerSize: Int64 { dockerItems.reduce(0) { $0 + $1.size } }
    /// The chosen kinds, in the order they are pruned.
    var dockerSelectedItems: [DockerItem] {
        DockerCLI.pruneOrder.compactMap { kind in dockerItems.first { $0.id == kind && dockerSelected.contains(kind) } }
    }
    /// Images or volumes are chosen and there are stopped containers: those go first, so Containers stays ticked.
    var dockerContainersRequired: Bool {
        !dockerSelected.isDisjoint(with: DockerCLI.needsContainers) && dockerItems.contains { $0.id == "Containers" && $0.reclaimable > 0 }
    }

    /// Ticks or clears a kind; ticking images or volumes ticks the stopped containers too, which are pruned before them.
    func setDocker(_ kind: String, _ on: Bool) {
        if on { dockerSelected.insert(kind) } else { dockerSelected.remove(kind) }
        if dockerContainersRequired { dockerSelected.insert("Containers") }
    }
    var dockerReclaimable: Int64 { dockerSelectedItems.reduce(0) { $0 + $1.reclaimable } }

    func scanDocker() {
        guard let docker, !dockerBusy else { return }
        dockerBusy = true
        Task.detached {
            let items = DockerCLI.usage(docker)
            await MainActor.run {
                self.dockerItems = items ?? []
                self.dockerRunning = items != nil
                self.dockerBusy = false
                // Only what is still there and can still be freed stays selected.
                self.dockerSelected.formIntersection(self.dockerItems.filter { $0.reclaimable > 0 }.map(\.id))
            }
        }
    }

    func pruneDocker() {
        guard let docker, !dockerBusy, !dockerSelected.isEmpty else { return }
        let kinds = dockerSelected
        let before = dockerReclaimable
        dockerBusy = true
        dockerSelected = []
        message = ""
        Task.detached {
            DockerCLI.prune(docker, kinds: kinds)
            let items = DockerCLI.usage(docker)
            await MainActor.run {
                self.dockerItems = items ?? []
                self.dockerRunning = items != nil
                self.dockerBusy = false
                let after = (items ?? []).filter { kinds.contains($0.id) }.reduce(Int64(0)) { $0 + $1.reclaimable }
                let freed = max(before - after, 0)
                self.message = L("Docker: liberati \(gigabytes(freed))", "Docker: freed \(gigabytes(freed))")
            }
        }
    }

    /// Docker Desktop or OrbStack, whichever is installed.
    func startDocker() {
        let app = ["Docker", "OrbStack"].first { FileManager.default.fileExists(atPath: "/Applications/\($0).app") }
        guard let app else { return }
        _ = runTool("/usr/bin/open", ["-a", app])
        message = L("Avvio di \(app)…", "Starting \(app)…")
        // The daemon needs a few seconds before it answers.
        Task { try? await Task.sleep(for: .seconds(15)); scanDocker() }
    }

    nonisolated private static func freeBytes() -> Int64 {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}

func gigabytes(_ bytes: Int64) -> String { String(format: "%.1f GB", Double(bytes) / 1_000_000_000) }
