import AppKit

/// Checks the latest GitHub release once a day and installs it on request.
@MainActor
final class Updater: ObservableObject {
    enum Status: Equatable {
        case idle, checking, upToDate, installing
        case failed(String)
    }

    struct Release: Equatable {
        let version: String
        let download: URL
    }

    @Published private(set) var available: Release?
    @Published private(set) var status = Status.idle

    private static let repo = "mg-i-roc-maz/notch-deck"
    private static let asset = "NotchDeck-arm64.zip"
    private static let lastCheckKey = "lastUpdateCheck"
    static let releasesPage = URL(string: "https://github.com/\(repo)/releases/latest")!

    private var timer: Timer?

    var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    init() {
        // Check at launch, then every hour see whether 24 hours have passed
        // (so it also happens after the Mac has been asleep).
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
    }

    private func checkIfDue() {
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        if Date().timeIntervalSince1970 - last >= 24 * 3600 { check() }
    }

    /// Clears an old "up to date" or error message before the panel is shown again.
    func dismissMessage() {
        if status != .checking && status != .installing { status = .idle }
    }

    /// - manual: asked by the user, so the outcome is shown even when nothing is new.
    func check(manual: Bool = false) {
        guard status != .checking, status != .installing else { return }
        status = .checking
        Task { @MainActor in
            do {
                let release = try await Self.latest()
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
                if let release, release.version.compare(current, options: .numeric) == .orderedDescending {
                    available = release
                    status = .idle
                } else {
                    available = nil
                    status = manual ? .upToDate : .idle
                }
            } catch {
                Log.failed(.update, "Update check failed", error)
                status = manual ? .failed(L("Controllo non riuscito", "Update check failed")) : .idle
            }
        }
    }

    private struct Payload: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        let tag_name: String
        let assets: [Asset]
    }

    private static func latest() async throws -> Release? {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard let file = payload.assets.first(where: { $0.name == asset }),
              file.browser_download_url.scheme == "https" else { return nil }
        let version = payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name
        return Release(version: version, download: file.browser_download_url)
    }

    /// Downloads, verifies, replaces the app and restarts it.
    func install() {
        guard let release = available, status != .installing else { return }
        status = .installing
        let target = Bundle.main.bundleURL
        Task { @MainActor in
            do {
                let (file, response) = try await URLSession.shared.download(from: release.download)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                try await Task.detached { try Self.replace(target, with: file, version: release.version) }.value
                try Self.relaunch(target)
            } catch {
                Log.failed(.update, "Update not installed", error)
                status = .failed(L("Installazione non riuscita: scarica a mano", "Install failed: download manually"))
                NSWorkspace.shared.open(Self.releasesPage)
            }
        }
    }

    private struct InstallError: Error {}

    private nonisolated static func run(_ tool: String, _ arguments: [String]) throws {
        guard runTool(tool, arguments, timeout: 600).status == 0 else { throw InstallError() }
    }

    private nonisolated static func replace(_ target: URL, with zip: URL, version: String) throws {
        let files = FileManager.default
        // Temporary folder on the same volume as the app, needed for the swap.
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: target, create: true)
        defer { try? files.removeItem(at: work) }
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])

        let fresh = work.appendingPathComponent("NotchDeck.app")
        let info = NSDictionary(contentsOf: fresh.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == "it.rocco.notchdeck",
              info?["CFBundleShortVersionString"] as? String == version else { throw InstallError() }
        // Checks the bundle is intact (it does not say who signed it).
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", fresh.path])
        _ = try files.replaceItemAt(target, withItemAt: fresh)
    }

    /// Waits for this instance to quit, then reopens the app.
    private static func relaunch(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"",
                             "sh", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try process.run()
        NSApp.terminate(nil)
    }
}
