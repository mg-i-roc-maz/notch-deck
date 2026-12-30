import AppKit
import CryptoKit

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
        /// SHA-256 of the file, as GitHub computed it when it was uploaded.
        let digest: String
    }

    @Published private(set) var available: Release?
    @Published private(set) var status = Status.idle
    /// The version that did not start and was replaced by the one before it.
    @Published private(set) var undone: String?

    private static let repo = "mg-i-roc-maz/notch-deck"
    private static let asset = "NotchDeck-arm64.zip"
    private static let lastCheckKey = "lastUpdateCheck"
    static let releasesPage = URL(string: "https://github.com/\(repo)/releases/latest")!

    private var timer: Timer?

    var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    init() {
        let note = Self.folder.appendingPathComponent(Self.undoneName)
        if let version = try? String(contentsOf: note, encoding: .utf8) {
            undone = version
            Log.failed(.update, "Update did not start, previous version restored")
            try? FileManager.default.removeItem(at: note)
        }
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
            let digest: String?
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
              file.browser_download_url.scheme == "https", let digest = file.digest else { return nil }
        let version = payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name
        return Release(version: version, download: file.browser_download_url, digest: digest)
    }

    /// Downloads, verifies, replaces the app and restarts it.
    func install() {
        guard let release = available, status != .installing else { return }
        status = .installing
        let target = Bundle.main.bundleURL, current = current
        Task { @MainActor in
            do {
                let (file, response) = try await URLSession.shared.download(from: release.download)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                try await Task.detached {
                    try Self.replace(target, with: file, release: release, current: current, requirement: Self.ownRequirement(), folder: Self.folder)
                }.value
                try Self.relaunch(target, after: ProcessInfo.processInfo.processIdentifier, folder: Self.folder)
                NSApp.terminate(nil)
            } catch {
                Log.failed(.update, "Update not installed", error)
                status = .failed(L("Installazione non riuscita: scarica a mano", "Install failed: download manually"))
                NSWorkspace.shared.open(Self.releasesPage)
            }
        }
    }

    enum InstallError: Error { case tool, digest, version, bundle, system, signature }

    nonisolated static let folder = supportFolder.appendingPathComponent("NotchDeck")
    /// The app before the update, with no .app at the end so that macOS does not take it for a second NotchDeck.
    nonisolated static let previousName = "previous-version"
    /// There from the swap until the new version has started.
    nonisolated static let pendingName = "update-pending"
    nonisolated static let undoneName = "update-undone"

    /// The new version is up: the script that opened it can stop waiting.
    static func started() { try? FileManager.default.removeItem(at: folder.appendingPathComponent(pendingName)) }

    private nonisolated static func run(_ tool: String, _ arguments: [String], or error: InstallError = .tool) throws {
        guard runTool(tool, arguments, timeout: 600).status == 0 else { throw error }
    }

    /// What macOS checks to say that two versions are the same app. Signed ad hoc it names only the bundle;
    /// with a Developer ID it will name the publisher too, and an update from anyone else will be refused.
    nonisolated static func ownRequirement() throws -> String {
        var code: SecCode?, still: SecStaticCode?, requirement: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
              SecCodeCopyDesignatedRequirement(still, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else { throw InstallError.signature }
        return text as String
    }

    /// Checks the download, keeps a copy of the app in `folder` and swaps it. The app is not touched until every check has passed.
    nonisolated static func replace(_ target: URL, with zip: URL, release: Release, current: String, requirement: String, folder: URL) throws {
        let files = FileManager.default
        let digest = SHA256.hash(data: try Data(contentsOf: zip, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
        guard release.digest == "sha256:" + digest else { throw InstallError.digest }
        guard release.version.range(of: "^[0-9]+(\\.[0-9]+)*$", options: .regularExpression) != nil,
              release.version.compare(current, options: .numeric) == .orderedDescending else { throw InstallError.version }

        // Temporary folder on the same volume as the app, needed for the swap.
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? files.removeItem(at: work) }
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])

        let fresh = work.appendingPathComponent("NotchDeck.app")
        let info = NSDictionary(contentsOf: fresh.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == "it.rocco.notchdeck",
              info?["CFBundleShortVersionString"] as? String == release.version else { throw InstallError.bundle }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        if let needed = info?["LSMinimumSystemVersion"] as? String,
           needed.compare("\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)", options: .numeric) == .orderedDescending { throw InstallError.system }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=" + requirement, fresh.path], or: .signature)

        let previous = folder.appendingPathComponent(previousName), pending = folder.appendingPathComponent(pendingName)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        if files.fileExists(atPath: previous.path) { try files.removeItem(at: previous) }
        try files.copyItem(at: target, to: previous)
        try Data(release.version.utf8).write(to: pending)
        do { _ = try files.replaceItemAt(target, withItemAt: fresh) } catch {
            try? files.removeItem(at: pending)
            try? files.removeItem(at: previous)
            throw error
        }
    }

    /// Waits for this instance to quit, opens the new version and watches it start. If it is gone before it said so, the previous one comes back.
    /// - opener, turns: for the tests; a turn is half a second.
    @discardableResult
    nonisolated static func relaunch(_ app: URL, after pid: Int32, folder: URL, opener: String = "/usr/bin/open", turns: Int = 60) throws -> Process {
        let script = """
        app="$2" previous="$3" pending="$4" undone="$5" opener="$6" turns="$7"
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        "$opener" "$app"
        while [ -e "$pending" ] && [ "$turns" -gt 0 ]; do sleep 0.5; turns=$((turns - 1)); done
        if [ ! -e "$pending" ]; then rm -rf "$previous"; exit 0; fi
        # Slow, but there.
        if pgrep -qf "$app/Contents/MacOS/"; then exit 0; fi
        rm -rf "$app.restoring"
        ditto "$previous" "$app.restoring" || exit 1
        rm -rf "$app" && mv "$app.restoring" "$app" && mv "$pending" "$undone" && rm -rf "$previous"
        "$opener" "$app"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh", String(pid), app.path] + [previousName, pendingName, undoneName].map { folder.appendingPathComponent($0).path }
            + [opener, String(turns)]
        try process.run()
        return process
    }
}
