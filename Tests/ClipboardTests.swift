import Foundation

/// Check the clipboard history: no doubles, pinned entries kept, search, private copies, and what stays on disk.
func testClipboard() {
    func clip(_ text: String, pinned: Bool = false) -> Clip { Clip(kind: .text, text: text, digest: text, pinned: pinned) }
    var history = ClipHistory(limit: 3)
    let first = clip("Perché no")
    precondition(history.add(first).isEmpty)
    _ = history.add(clip("second line"))
    precondition(history.add(clip("Perché no")) == [first.id], "copied again: one entry, the old content dropped")
    precondition(history.clips.map(\.text) == ["Perché no", "second line"])
    let second = history.clips[1].id
    precondition(history.togglePin(second).isEmpty)
    for text in ["a", "b", "c"] { _ = history.add(clip(text)) }
    precondition(history.clips.map(\.text) == ["c", "b", "a", "second line"], "a pinned entry does not count and stays")
    _ = history.add(clip("second line"))
    precondition(history.clips.first?.pinned == true, "still pinned when copied again")
    history.touch(history.clips[2].id)
    precondition(history.matching("").map(\.text) == ["second line", "b", "c", "a"], "pinned first")
    precondition(history.setLimit(1).count == 2)
    precondition(history.matching("LINE sec").count == 1 && history.matching("line x").isEmpty)
    precondition(ClipHistory([first], limit: 3).matching("perche").count == 1, "accents ignored")
    precondition(history.clear().count == 1 && history.clips.map(\.text) == ["second line"])
    precondition(ClipHistory.isPrivate(["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))
    precondition(!ClipHistory.isPrivate(["public.utf8-plain-text"]))
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notchdeck-clips-\(getpid())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = ClipStore(folder: folder)
    precondition(store.load().isEmpty)
    let kept = clip("kept"), gone = clip("gone")
    store.save([kept], adding: ["a": Data([1])], for: kept.id)
    store.save([gone, kept], adding: ["a": Data([2])], for: gone.id)
    precondition(store.content(gone.id) == ["a": Data([2])])
    store.save([kept], dropping: [gone.id])
    precondition(store.content(gone.id) == nil && store.content(kept.id) == ["a": Data([1])])
    precondition(ClipStore(folder: folder).load().map(\.id) == [kept.id])
    store.save([])
    precondition(store.content(kept.id) != nil, "also waits for the list to be written, before another store reads it")
    precondition(ClipStore(folder: folder).load().isEmpty && store.content(kept.id) == nil, "a content without its entry is deleted")
    print("Clipboard history ok")
}

/// Check that a list that cannot be read costs nothing: the second copy first, then the contents themselves.
func testClipboardUnreadableList() {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("notchdeck-clips-broken-\(getpid())")
    defer { try? fm.removeItem(at: folder) }
    let list = folder.appendingPathComponent("list.json"), copy = folder.appendingPathComponent("list.json.bak")
    let words = Data("pinned words".utf8)
    let pinned = Clip(kind: .text, text: "pinned words", digest: Clip.digest(words), app: "an.app", count: 12, pinned: true)
    let content = [ClipPart.text: words]
    let store = ClipStore(folder: folder)
    precondition(store.load().isEmpty && store.problem == nil)
    store.save([pinned], adding: content, for: pinned.id)
    precondition(store.content(pinned.id) == content)

    try! Data("broken".utf8).write(to: list)
    let second = ClipStore(folder: folder)
    precondition(second.load() == [pinned] && second.problem == .rebuilt, "back from the copy")
    precondition(second.content(pinned.id) == content)

    try! Data("broken".utf8).write(to: list)
    try! fm.removeItem(at: copy)
    let third = ClipStore(folder: folder)
    let found = third.load()
    precondition(found.map(\.id) == [pinned.id] && found[0].pinned && found[0].digest == pinned.digest && found[0].text == pinned.text, "\(found)")
    precondition(third.content(pinned.id) == content)

    // Exists but cannot be read.
    try! fm.removeItem(at: list)
    try! fm.createDirectory(at: list, withIntermediateDirectories: false)
    let fourth = ClipStore(folder: folder)
    precondition(fourth.load().map(\.id) == [pinned.id] && fourth.content(pinned.id) == content)
    try! fm.removeItem(at: list)
    precondition(ClipStore(folder: folder).load().map(\.id) == [pinned.id])

    // A valid empty list is empty, and what it does not know goes.
    try! Data("[]".utf8).write(to: list)
    let fifth = ClipStore(folder: folder)
    precondition(fifth.load().isEmpty && fifth.problem == nil && fifth.content(pinned.id) == nil)
    print("Damaged clipboard list ok")
}
