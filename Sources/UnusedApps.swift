import Foundation

/// An installed app that has not been opened for a while.
struct UnusedApp: Identifiable, Equatable {
    let url: URL
    let size: Int64
    /// The last time it was opened, or when it was installed if macOS has no record of it being opened.
    let since: Date
    /// False when `since` is only the installation date.
    let opened: Bool
    var id: String { url.path }
    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// Finds the apps nobody opens any more. Foundation only, so build.sh can test it: when an app was last opened comes from outside.
enum UnusedApps {
    /// The choices in the panel, in months; apps used more recently than the first are not even measured.
    static let months = [3, 6, 12]

    static func cutoff(months: Int, now: Date = Date()) -> Date {
        Calendar.current.date(byAdding: .month, value: -months, to: now) ?? .distantPast
    }

    /// The apps in the given folders and one level below (Utilities, a vendor's folder). Links (Safari) and uninstallers are left out.
    static func installed(in folders: [URL]) -> [URL] {
        func children(_ folder: URL) -> [URL] {
            let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                                     options: .skipsHiddenFiles)) ?? []
            return found.filter {
                let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return values?.isDirectory == true && values?.isSymbolicLink != true
            }
        }
        func isApp(_ url: URL) -> Bool { url.pathExtension.lowercased() == "app" }
        return folders.flatMap { folder in children(folder).flatMap { isApp($0) ? [$0] : children($0).filter(isApp) } }
            .filter { !$0.lastPathComponent.lowercased().contains("uninstall") }
    }

    /// Whether a process runs from inside the app: the app itself, or a helper it left in the background.
    static func isRunning(_ app: URL, _ executables: [String]) -> Bool {
        executables.contains { $0.hasPrefix(app.path + "/") }
    }

    /// The executable of every process; nil when they cannot be listed.
    static func executables() -> [String]? {
        let result = runTool("/bin/ps", ["-axww", "-o", "comm="])
        guard result.status == 0 else { return nil }
        return result.output.split(separator: "\n").map(String.init)
    }

    /// The apps not opened since `cutoff` and not running, the longest unused first.
    /// An app with no date at all is left out: nothing says it is old.
    static func scan(_ apps: [URL], before cutoff: Date, executables: [String],
                     lastOpened: (URL) -> Date?, installed: (URL) -> Date?) -> [UnusedApp] {
        apps.compactMap { url in
            let opened = lastOpened(url)
            guard let since = opened ?? installed(url), since < cutoff, !isRunning(url, executables) else { return nil }
            return UnusedApp(url: url, size: DiskScan.size(of: url) ?? 0, since: since, opened: opened != nil)
        }
        .sorted { $0.since < $1.since }
    }
}
