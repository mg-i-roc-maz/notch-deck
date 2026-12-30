import AppKit
import Foundation

private func pause(_ milliseconds: Int = 30) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

/// Check which choices for the colours of the hour read the location or contact Open-Meteo, without the Weather tile.
@MainActor
func testSkySources() async {
    final class Place: Locating {
        var here: Position.Here?
        var asked = 0, reading = false
        var unasked = false
        func current(ask: Bool) -> Position.Here? {
            guard ask || !unasked else { return nil }
            asked += 1; reading = true; return here
        }
        func stop() { reading = false }
    }
    let settings = Settings(), place = Place()
    let (city, sky) = (settings.city, settings.sky)
    defer { (settings.city, settings.sky) = (city, sky) }
    settings.city = "Roma"
    var requests: [URL] = []
    let weather = Weather(settings: settings, position: place) { requests.append($0); return nil }
    for offline in [SkySource.estimated, .still] {
        settings.sky = offline
        weather.refreshSky()
        await pause()
        precondition(requests.isEmpty && place.asked == 0, "\(offline)")
    }
    precondition(weather.light == .still && weather.light.light(at: Date()).from == .day)
    settings.sky = .city
    weather.refreshSky()
    await pause()
    precondition(requests.count == 1 && requests[0].absoluteString.contains("Roma") && place.asked == 0, "the city, never the location")
    settings.sky = .location
    place.here = Position.Here(key: "1,2", latitude: 1, longitude: 2, name: "Here")
    weather.refreshSky()
    await pause()
    precondition(requests.count == 2 && requests[1].absoluteString.contains("latitude=1.0") && place.reading)
    settings.sky = .estimated
    weather.refreshSky(at: Date().addingTimeInterval(3600))
    await pause()
    precondition(requests.count == 2 && !place.reading, "back offline: the location is let go")
    // Access refused: the time zone's city.
    place.here = nil
    settings.sky = .location
    weather.refreshSky()
    await pause()
    precondition(requests.count == 3 && !requests[2].absoluteString.contains("Roma"))
    print("Sky sources ok")
}

/// Check that nothing is read for a service that is off, and that turning it off stops and forgets it.
@MainActor
func testAIConsent() async {
    let settings = Settings()
    let before = settings.aiServices
    defer { for service in AIService.allCases { settings.setAI(service, before.contains(service.rawValue)) } }
    for service in AIService.allCases { settings.setAI(service, false) }
    var asked: [AIService] = []
    var answer = Outcome(problem: "changed", wait: 1000)
    var slow: CheckedContinuation<Void, Never>?
    var waits = false
    let limits = Limits(settings: settings) { service in
        await MainActor.run { asked.append(service) }
        if waits { await withCheckedContinuation { slow = $0 } }
        return answer
    }
    let start = Date()
    limits.refresh(at: start)
    await pause()
    precondition(asked.isEmpty && limits.outcomes.isEmpty, "nothing before consent")
    settings.setAI(.codex, true)
    for second in stride(from: 0.0, to: 900, by: 100) { limits.refresh(at: start.addingTimeInterval(second)); await pause(5) }
    precondition(asked == [.codex] && limits.outcomes[.codex]?.problem == "changed", "only that service, and once after a failure")
    answer = Outcome()
    waits = true
    limits.refresh(at: start.addingTimeInterval(1001))
    await pause()
    settings.setAI(.codex, false)
    precondition(limits.outcomes.isEmpty)
    slow!.resume()
    await pause()
    precondition(limits.outcomes.isEmpty, "an answer after it was turned off is ignored")
    print("AI consent ok")
}

/// Check what the clipboard records, on a pasteboard of its own: exclusions, pauses, expiry, space, and an image that ends after a clear.
@MainActor
func testClipboardRecording() async {
    let settings = Settings()
    let saved = (settings.clipExcluded, settings.clipDays, settings.clipMegabytes)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notchdeck-recording-\(getpid())")
    let board = NSPasteboard(name: .init("notchdeck-test-\(getpid())"))
    defer {
        settings.resumeClips()
        (settings.clipExcluded, settings.clipDays, settings.clipMegabytes) = saved
        try? FileManager.default.removeItem(at: folder)
        board.releaseGlobally()
    }
    settings.resumeClips()
    (settings.clipExcluded, settings.clipDays, settings.clipMegabytes) = (["secret.app"], 0, 0)
    var front = "an.app"
    func open() -> Clipboard { Clipboard(settings: settings, folder: folder, board: board, front: { front }) }
    func copy(_ text: String) {
        board.clearContents()
        board.setString(text, forType: .string)
    }
    let clipboard = open()
    var texts: [String] { clipboard.history.clips.map(\.text) }
    let start = Date()
    clipboard.check(at: start)
    copy("one")
    clipboard.check(at: start)
    precondition(texts == ["one"] && clipboard.history.clips[0].bytes == 3)

    front = "secret.app"
    copy("password")
    clipboard.check(at: start)
    copy("password 2")
    front = "an.app"
    clipboard.check(at: start)
    precondition(texts == ["one"], "not from an excluded app, even if left at once")
    clipboard.check(at: start)

    settings.clipPauseEnd = start.addingTimeInterval(300)
    copy("paused")
    clipboard.check(at: start.addingTimeInterval(10))
    // The last copy of the pause is seen only after its end.
    copy("just before the end")
    clipboard.check(at: start.addingTimeInterval(301))
    precondition(!settings.clipOff && texts == ["one"], "resumed by itself, with nothing of the pause: \(texts)")
    copy("two")
    clipboard.check(at: start.addingTimeInterval(302))
    precondition(texts == ["two", "one"])

    // An image still being converted when the history is cleared.
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                 isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.tiffRepresentation!
    func copyImage() {
        board.clearContents()
        board.setData(image, forType: .tiff)
        clipboard.check(at: start.addingTimeInterval(303))
    }
    copyImage()
    clipboard.clear()
    await pause(500)
    precondition(texts.isEmpty, "cleared: it does not come back")
    copyImage()
    await pause(500)
    precondition(clipboard.history.clips.map(\.kind) == [.image])

    // Expired while the app was closed; pinned entries stay.
    clipboard.togglePin(clipboard.history.clips[0])
    copy("old")
    clipboard.check(at: start.addingTimeInterval(304))
    precondition(texts.count == 2)
    settings.clipDays = 1
    clipboard.check(at: start.addingTimeInterval(2 * 86400))
    precondition(clipboard.history.clips.map(\.kind) == [.image])
    _ = clipboard.store.content(UUID()) // waits for the last save
    precondition(open().history.clips.map(\.kind) == [.image], "gone from the disk too")

    var history = ClipHistory(limit: 10)
    _ = history.setLimit(10, bytes: 100)
    for (name, pinned) in [("a", true), ("b", false), ("c", false), ("d", false)] {
        _ = history.add(Clip(kind: .text, text: name, digest: name, pinned: pinned, bytes: 45))
    }
    precondition(history.clips.map(\.text) == ["d", "c", "a"], "the oldest go; pinned ones use no room")
    // Saved before 0.46.
    let old = #"[{"id":"\#(UUID())","kind":"text","text":"a","digest":"a","count":1,"copied":0,"pinned":false}]"#
    precondition((try? JSONDecoder().decode([Clip].self, from: Data(old.utf8)))?.count == 1)
    print("Clipboard recording ok")
}

/// Check that a tool is trusted only when nobody but its owner can change it, its folders and what it links to.
func testRootOnly() {
    let fm = FileManager.default
    precondition(changeableWithoutRoot("/bin/bash") == nil && changeableWithoutRoot("/etc/hosts") == nil)
    let folder = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("notchdeck-root-\(getpid())")
    try! fm.createDirectory(at: folder.appendingPathComponent("bin"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
    defer { try? fm.removeItem(at: folder) }
    let tool = folder.appendingPathComponent("tool"), link = folder.appendingPathComponent("bin/tool")
    try! Data().write(to: tool)
    try! fm.createSymbolicLink(atPath: link.path, withDestinationPath: "../tool")
    precondition(changeableWithoutRoot(link.path) != nil, "not root's")
    let us: Set<uid_t> = [0, getuid()]
    precondition(changeableWithoutRoot(link.path, trusted: us) == nil, changeableWithoutRoot(link.path, trusted: us) ?? "")
    chmod(tool.path, 0o666)
    precondition(changeableWithoutRoot(link.path, trusted: us)?.hasSuffix("/tool") == true, "through the link")
    chmod(tool.path, 0o644)
    chmod(folder.path, 0o777)
    precondition(changeableWithoutRoot(link.path, trusted: us)?.hasSuffix(folder.lastPathComponent) == true, "a folder above")
    precondition(changeableWithoutRoot(folder.path + "/missing", trusted: us) != nil)
    print("Root only ok")
}

/// Check the administrator process with the real script, without root and on a copy of the hosts file.
func testAdministrator() {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("notchdeck-admin-\(getpid())")
    try! fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    let hosts = folder.appendingPathComponent("hosts")
    try! Data("127.0.0.1 localhost\n".utf8).write(to: hosts)
    var script = Privileged.script
    for (real, copy) in [("/private/etc/hosts", hosts.path), ("\"$EUID\" = 0", "1 = 1"), ("/usr/sbin/chown", "/usr/bin/true"),
                         ("/usr/bin/dscacheutil", "/usr/bin/true"), ("kill -HUP", "/usr/bin/true"),
                         ("/Library/LaunchDaemons/", folder.path + "/")] {
        precondition(script.contains(real), real)
        script = script.replacingOccurrences(of: real, with: copy)
    }
    var launches = 0
    func start(_ script: String) throws -> Channel {
        launches += 1
        var ends: [Int32] = [0, 0]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        // Not inherited, or the process would keep its own pipe open.
        for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script]
        let theirs = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
        (process.standardInput, process.standardOutput) = (theirs, theirs)
        try process.run()
        try? theirs.close()
        let ours = ends[0]
        return Channel(ours) { close(ours) }
    }
    func read() -> Data { try! Data(contentsOf: hosts) }
    func fails(_ work: () throws -> Void) -> String? { do { try work(); return nil } catch { return error.localizedDescription } }

    let admin = Privileged(limit: 5, idle: 0.3) { try start(script) }
    // Longer than a pipe holds.
    let long = "127.0.0.1 localhost\n" + (0..<20_000).map { "10.0.0.1 host\($0).test\n" }.joined()
    precondition(fails { try admin.writeHosts(long, expected: read()) } == nil && read() == Data(long.utf8))
    precondition(fails { try admin.flushDNS() } == nil && launches == 1, "one process for both")
    let seen = read()
    try! Data("changed\n".utf8).write(to: hosts)
    precondition(fails { try admin.writeHosts("mine\n", expected: seen) } != nil && read() == Data("changed\n".utf8), "changed meanwhile: not overwritten")
    Thread.sleep(forTimeInterval: 0.8)
    precondition(fails { try admin.flushDNS() } == nil && launches == 2, "ended after a while without use")

    var cancelled = true
    let asks = Privileged(limit: 5) {
        if cancelled { throw Privileged.Failure.cancelled }
        return try start(script)
    }
    precondition(fails { try asks.writeHosts("x\n", expected: read()) } != nil && read() == Data("changed\n".utf8), "password cancelled")
    cancelled = false
    precondition(fails { try asks.writeHosts("x\n", expected: read()) } == nil && read() == Data("x\n".utf8), "and tried again")

    for (name, broken) in [("hangs", "echo READY; exec sleep 5"), ("quits", "echo READY"), ("never ready", "exec sleep 5")] {
        let begin = Date()
        let stuck = Privileged(limit: 0.5) { try start(broken) }
        precondition(fails { try stuck.writeHosts(long, expected: read()) } != nil && Date().timeIntervalSince(begin) < 2, name)
    }
    precondition(read() == Data("x\n".utf8))
    print("Administrator ok")
}

/// Check that the report names failures, once each, and never what they were about.
@MainActor
func testLog() {
    for _ in 0..<3 { Log.failed(.sync, "Test failure", "code 7", detail: "my private note") }
    let entry = Log.recent.last!
    precondition(entry.text == "Test failure (code 7)" && entry.count == 3)
    let report = diagnosticReport(Settings())
    precondition(report.contains("sync: Test failure (code 7) ×3") && !report.contains("private") && report.contains("macOS"), report)
    precondition(!report.contains(NSUserName()), "no paths of the user: \(report)")
    print("Log ok")
}
