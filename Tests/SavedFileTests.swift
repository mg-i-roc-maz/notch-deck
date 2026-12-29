import Foundation

/// Check the saved files: second copy, damaged ones kept, failed writes reported; and the profiles and notes that use them.
@MainActor
func testSavedFiles() {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("notchdeck-saved-\(getpid())")
    try! fm.createDirectory(at: root, withIntermediateDirectories: true)
    let suite = "notchdeck-saved-\(getpid())"
    let defaults = UserDefaults(suiteName: suite)!
    defer {
        try? fm.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }
    func damaged(_ folder: URL) -> [String] {
        (try! fm.contentsOfDirectory(atPath: folder.path)).filter { $0.contains("-damaged-") }
    }

    let folder = root.appendingPathComponent("plain")
    let url = folder.appendingPathComponent("list.json")
    let file = SavedFile<[Int]>(url)
    guard case .missing = file.load() else { preconditionFailure("missing") }
    precondition(file.save([1, 2]) && file.problem == nil)
    guard case .found([1, 2]) = SavedFile<[Int]>(url).load() else { preconditionFailure("found") }
    try! Data("broken".utf8).write(to: url)
    let second = SavedFile<[Int]>(url)
    guard case .recovered([1, 2]) = second.load(), case .recovered(let kept)? = second.problem else { preconditionFailure("recovered") }
    precondition(try! Data(contentsOf: kept) == Data("broken".utf8), "the damaged file is kept as it was")
    precondition(second.save([3]) && second.problem == .recovered(kept), "said until dismissed")
    try! Data("broken".utf8).write(to: url)
    try! Data("broken".utf8).write(to: url.appendingPathExtension("bak"))
    let third = SavedFile<[Int]>(url)
    guard case .lost = third.load() else { preconditionFailure("lost") }
    precondition(third.save([]) && damaged(folder).count == 2, "both damaged files are still there")

    // A folder that cannot be made: a file is in its place.
    let wall = root.appendingPathComponent("wall")
    let refusing = Notes(folder: wall, defaults: defaults) { _ in (nil, .noAnswer) }
    try! Data().write(to: wall)
    let stuck = SavedFile<[Int]>(wall.appendingPathComponent("list.json"))
    precondition(!stuck.save([1]))
    guard case .unsaved? = stuck.problem else { preconditionFailure("unsaved") }
    precondition(refusing.add("kept by the caller") == nil && refusing.all.isEmpty && refusing.fileProblem != nil)
    try! fm.removeItem(at: wall)
    precondition(refusing.add("now it works") != nil && refusing.fileProblem == nil && refusing.all.count == 1)

    // Notes: the old notes.md only when there is no notes.json, never in place of a damaged one.
    let notes = root.appendingPathComponent("notes")
    try! fm.createDirectory(at: notes, withIntermediateDirectories: true)
    try! Data("old text".utf8).write(to: notes.appendingPathComponent("notes.md"))
    precondition(Notes(folder: notes, defaults: defaults) { _ in (nil, .noAnswer) }.all.map(\.body) == [L("Note rapide", "Quick notes") + "\nold text"])
    try! Data("broken".utf8).write(to: notes.appendingPathComponent("notes.json"))
    let back = Notes(folder: notes, defaults: defaults) { _ in (nil, .noAnswer) }
    precondition(back.all.count == 1 && back.fileProblem != nil && damaged(notes).count == 1)

    // Profiles: an empty list is no list; a damaged one comes back.
    let profiles = root.appendingPathComponent("profiles")
    try! fm.createDirectory(at: profiles, withIntermediateDirectories: true)
    try! Data("[]".utf8).write(to: profiles.appendingPathComponent("dashboard.json"))
    let dashboard = Dashboard(folder: profiles, defaults: defaults)
    precondition(dashboard.profiles.count == 2 && dashboard.fileProblem == nil)
    dashboard.addProfile()
    let ids = dashboard.profiles.map(\.id)
    try! Data("broken".utf8).write(to: profiles.appendingPathComponent("dashboard.json"))
    let again = Dashboard(folder: profiles, defaults: defaults)
    precondition(again.profiles.map(\.id) == ids && again.currentID == dashboard.currentID && again.fileProblem != nil)
    let restarted = Dashboard(folder: profiles, defaults: defaults)
    precondition(restarted.profiles.map(\.id) == ids && restarted.fileProblem == nil)
    // Saved by the four-slot dashboard: moved to five tiles, once.
    defaults.removeObject(forKey: "dashboardTiles")
    let old = [Profile(name: "old", slots: [.weather, .empty, .launcherWide, .water])]
    try! JSONEncoder().encode(old).write(to: profiles.appendingPathComponent("dashboard.json"))
    precondition(Dashboard(folder: profiles, defaults: defaults).profiles[0].slots.count == 5)
    precondition(Dashboard(folder: profiles, defaults: defaults).profiles[0].slots.count == 5)
    print("Saved files ok")
}
