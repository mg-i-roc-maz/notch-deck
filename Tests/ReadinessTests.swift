import AppKit

/// Check who is shown the introduction, and that nothing is recorded or asked for before it ends.
@MainActor
func testFirstRun() {
    let suite = "notchdeck-first-\(getpid())"
    let defaults = UserDefaults(suiteName: suite)!
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    precondition(Settings.isFirstRun(defaults, folder: folder), "a clean account")
    defaults.set(true, forKey: "dashboardTiles")
    precondition(Settings.isFirstRun(defaults, folder: folder), "quit before the end: it comes back")
    for key in ["lastUpdateCheck", "dashboardTiles", "module", "tab"] {
        defaults.removePersistentDomain(forName: suite)
        defaults.set("1", forKey: key)
        precondition(!Settings.isFirstRun(defaults, folder: folder), "an update: \(key)")
    }
    defaults.removePersistentDomain(forName: suite)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    precondition(!Settings.isFirstRun(defaults, folder: folder), "an update: data on disk")

    precondition(Settings(firstRun: true).clipOff && !Settings().clipOff, "no copy is recorded before the sections are chosen")

    let dashboard = Dashboard(folder: folder, defaults: defaults)
    dashboard.leaveOut([.dev, .health])
    precondition(dashboard.profiles[0].slots == [.weather, .reminders, .screenTime], "\(dashboard.profiles[0].slots)")
    dashboard.leaveOut(Set(Module.allCases))
    precondition(dashboard.profiles.allSatisfy { $0.slots.count >= Dashboard.minTiles && $0.slots.allSatisfy { $0.module == nil } })
    print("First run ok")
}

/// Check that a saved login can be removed from a Mac that lost its password, and stays listed when it is not removed.
func testLoginRemoval() async {
    let key = "autoLogin", before = UserDefaults.standard.stringArray(forKey: key)
    defer { UserDefaults.standard.set(before, forKey: key) }
    UserDefaults.standard.set(["Office"], forKey: key)
    var deleted = 0
    func remove(secured: Bool, confirmed: Bool, status: OSStatus = errSecSuccess) async -> Login.Access {
        await Login.remove("Office", secured: secured, confirm: { _ in confirmed }, delete: { _ in deleted += 1; return status })
    }
    var access = await remove(secured: true, confirmed: false)
    precondition(access == .cancelled && deleted == 0 && Login.configured == ["Office"], "not confirmed")
    access = await remove(secured: true, confirmed: true, status: errSecAuthFailed)
    precondition(access == .unreadable && Login.configured == ["Office"], "refused by the Keychain: still listed")
    access = await remove(secured: false, confirmed: false)
    precondition(access == .done && Login.configured.isEmpty, "no Mac password: nothing to confirm with")
    print("Login removal ok")
}

/// Check the update on made-up apps in a temporary folder: what is refused, the swap, and the way back when the new version does not start.
@MainActor
func testUpdate() {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("notchdeck update \(getpid())")
    defer {
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("Locked").path)
        try? files.removeItem(at: root)
    }
    let requirement = "identifier \"it.rocco.notchdeck\""

    func make(_ version: String, in folder: String, id: String = "it.rocco.notchdeck", minimum: String = "14.0", signed: Bool = true) -> URL {
        let app = root.appendingPathComponent("\(folder)/NotchDeck.app")
        try? files.removeItem(at: app)
        try! files.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try! files.copyItem(atPath: "/usr/bin/true", toPath: app.appendingPathComponent("Contents/MacOS/NotchDeck").path)
        let info: NSDictionary = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "NotchDeck",
                                  "CFBundlePackageType": "APPL", "LSMinimumSystemVersion": minimum]
        try! info.write(to: app.appendingPathComponent("Contents/Info.plist"))
        precondition(runTool("/usr/bin/codesign", ["--force", "--sign", "-", app.path]).status == 0)
        if !signed { try! Data("changed".utf8).write(to: app.appendingPathComponent("Contents/added")) }
        return app
    }
    func pack(_ app: URL) -> (zip: URL, digest: String) {
        let zip = root.appendingPathComponent(UUID().uuidString + ".zip")
        precondition(runTool("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path]).status == 0)
        return (zip, "sha256:" + runTool("/usr/bin/shasum", ["-a", "256", zip.path]).output.prefix(64))
    }
    func version(_ app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }
    let data = root.appendingPathComponent("Data")
    try! files.createDirectory(at: data, withIntermediateDirectories: true)
    let notes = data.appendingPathComponent("notes.json")
    try! Data("mine".utf8).write(to: notes)
    let previous = data.appendingPathComponent(Updater.previousName), pending = data.appendingPathComponent(Updater.pendingName)
    let undone = data.appendingPathComponent(Updater.undoneName)
    let target = make("1.0", in: "Applications")

    func update(_ target: URL, to fresh: URL, as name: String, digest: String? = nil, requirement: String = requirement) -> Updater.InstallError? {
        let (zip, real) = pack(fresh)
        let release = Updater.Release(version: name, download: zip, digest: digest ?? real)
        do {
            try Updater.replace(target, with: zip, release: release, current: "1.0", requirement: requirement, folder: data)
            return nil
        } catch { return error as? Updater.InstallError ?? .tool }
    }
    func refused(_ why: Updater.InstallError, _ result: Updater.InstallError?) {
        precondition(result == why, "expected \(why), got \(String(describing: result))")
        precondition(version(target) == "1.0" && !files.fileExists(atPath: pending.path) && !files.fileExists(atPath: previous.path), "\(why): the app must not change")
    }
    refused(.digest, update(target, to: make("1.1", in: "New"), as: "1.1", digest: "sha256:0"))
    refused(.version, update(target, to: make("0.9", in: "New"), as: "0.9"))
    refused(.version, update(target, to: make("1.0", in: "New"), as: "1.0"))
    refused(.version, update(target, to: make("2.0/x", in: "New"), as: "2.0/x"))
    refused(.bundle, update(target, to: make("1.2", in: "New"), as: "1.1"))
    refused(.bundle, update(target, to: make("1.1", in: "New", id: "com.example.other"), as: "1.1"))
    refused(.system, update(target, to: make("1.1", in: "New", minimum: "99.0"), as: "1.1"))
    refused(.signature, update(target, to: make("1.1", in: "New", signed: false), as: "1.1"))
    refused(.signature, update(target, to: make("1.1", in: "New"), as: "1.1", requirement: requirement + " and anchor apple generic"))

    // A folder that cannot be written: the swap fails and the app stays.
    let locked = make("1.0", in: "Locked")
    try! files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.deletingLastPathComponent().path)
    precondition(update(locked, to: make("1.1", in: "New"), as: "1.1") != nil && version(locked) == "1.0")
    precondition(!files.fileExists(atPath: pending.path) && !files.fileExists(atPath: previous.path))

    // Stand-ins for `open`: the first new version says it started, the second one dies at once.
    func opener(_ script: String) -> String {
        let file = root.appendingPathComponent(UUID().uuidString)
        try! "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
        try! files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file.path
    }
    precondition(update(target, to: make("1.1", in: "New"), as: "1.1") == nil && version(target) == "1.1")
    precondition(version(previous) == "1.0" && files.fileExists(atPath: pending.path))
    try! Updater.relaunch(target, after: 999_999, folder: data, opener: opener("rm '\(pending.path)'"), turns: 4).waitUntilExit()
    precondition(version(target) == "1.1" && !files.fileExists(atPath: previous.path) && !files.fileExists(atPath: undone.path))

    precondition(update(target, to: make("1.2", in: "New"), as: "1.2") == nil && version(target) == "1.2")
    try! Updater.relaunch(target, after: 999_999, folder: data, opener: opener(":"), turns: 2).waitUntilExit()
    precondition(version(target) == "1.1", "the version before comes back")
    precondition(runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", target.path]).status == 0, "and whole")
    precondition((try? String(contentsOf: undone, encoding: .utf8)) == "1.2" && !files.fileExists(atPath: previous.path))
    precondition((try? String(contentsOf: notes, encoding: .utf8)) == "mine")
    print("Update ok")
}
