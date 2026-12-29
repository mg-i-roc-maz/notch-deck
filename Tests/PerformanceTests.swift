import AppKit

/// Check how often the pointer is looked at, and when each source is due.
@MainActor
func testPace() {
    let start = Date()
    var pointer = Pointer()
    pointer.see(CGPoint(x: 10, y: 10), at: start)
    precondition(pointer.interval == 0.08, "closely while it moves")
    pointer.see(CGPoint(x: 10, y: 10), at: start.addingTimeInterval(1))
    precondition(pointer.interval == 0.08, "and for a moment after")
    pointer.see(CGPoint(x: 10, y: 10), at: start.addingTimeInterval(3))
    precondition(pointer.interval == 0.25, "seldom while it rests")
    pointer.asleep = true
    precondition(pointer.interval == 0, "never while the display sleeps")
    pointer.asleep = false
    pointer.see(CGPoint(x: 11, y: 10), at: start.addingTimeInterval(4))
    precondition(pointer.interval == 0.08)

    var rhythm = Rhythm()
    precondition(rhythm.due("vpn", every: 4, at: start))
    precondition(!rhythm.due("vpn", every: 4, at: start.addingTimeInterval(2)))
    precondition(rhythm.due("terminals", every: 4, at: start.addingTimeInterval(2)), "each source has its own")
    precondition(rhythm.due("vpn", every: 2, at: start.addingTimeInterval(2)), "sooner while a VPN connects")
    precondition(rhythm.due("vpn", every: 4, at: start.addingTimeInterval(5.9)), "a timer a little early does not lose a turn")
    precondition(rhythm.due("vpn", every: 4, at: start), "the clock was set back")
    print("Pace ok")
}

/// Check that the clipboard timer slows down and comes back with the settings, and that what is copied in a pause stays out.
@MainActor
func testClipboardPace() async {
    let settings = Settings()
    let excluded = settings.clipExcluded
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notchdeck-pace-\(getpid())")
    let board = NSPasteboard(name: .init("notchdeck-pace-\(getpid())"))
    defer {
        settings.resumeClips()
        settings.clipExcluded = excluded
        try? FileManager.default.removeItem(at: folder)
        board.releaseGlobally()
    }
    settings.resumeClips()
    settings.clipExcluded = []
    func copy(_ text: String) {
        board.clearContents()
        board.setString(text, forType: .string)
    }
    let clipboard = Clipboard(settings: settings, folder: folder, board: board, front: { "an.app" })
    var texts: [String] { clipboard.history.clips.map(\.text) }
    func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    await wait(0.8)
    copy("before")
    await wait(0.8)
    precondition(texts == ["before"], "\(texts)")
    settings.clipPaused = true
    await wait(0.1)
    copy("in the pause")
    await wait(0.1)
    settings.resumeClips()
    await wait(0.8)
    precondition(texts == ["before"], "copied in the pause: \(texts)")
    copy("after")
    await wait(0.8)
    precondition(texts == ["after", "before"], "recording again: \(texts)")
    // A pause that ends by itself does so on time, not at the next slow look.
    settings.clipPauseEnd = Date().addingTimeInterval(1)
    await wait(2.5)
    precondition(!settings.clipOff)
    copy("later")
    await wait(0.8)
    precondition(texts.first == "later")
    print("Clipboard pace ok")
}
