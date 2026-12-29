import Foundation

/// A Notes app in memory, that can refuse single notes and lose its answer.
@MainActor
final class FakeNotes {
    var notes: [(id: String, text: String?)] = []
    var refused = Set<String>()
    var losesAnswer = false
    /// Runs while the request is on its way.
    var meanwhile: () -> Void = {}
    private var count = 0

    func answer(_ request: [String: Any]) -> (reply: Notes.Reply?, failure: NotesProblem?) {
        var reply = Notes.Reply()
        func attempt(_ id: String, _ work: () -> Void) {
            if refused.contains(id) { reply.failed.append(.init(code: -10000, message: "refused \(id)")) } else { work() }
        }
        for item in request["creates"] as? [[String: String]] ?? [] {
            count += 1
            notes.append((id: "remote\(count)", text: Self.text(item["html"]!)))
            reply.created[item["key"]!] = "remote\(count)"
        }
        for item in request["updates"] as? [[String: String]] ?? [] {
            attempt(item["id"]!) {
                notes[notes.firstIndex { $0.id == item["id"]! }!].text = Self.text(item["html"]!)
                reply.updated.append(item["id"]!)
            }
        }
        for id in request["deletes"] as? [String] ?? [] {
            attempt(id) {
                notes.removeAll { $0.id == id }
                reply.deleted.append(id)
            }
        }
        reply.notes = notes.map { RemoteNote(id: $0.id, text: $0.text) }
        let work = meanwhile
        meanwhile = {}
        work()
        return losesAnswer ? (nil, .noAnswer) : (reply, nil)
    }

    private static func text(_ html: String) -> String {
        html.replacingOccurrences(of: "</div><div>", with: "\n").replacingOccurrences(of: "<div>", with: "").replacingOccurrences(of: "</div>", with: "")
    }
}

/// Check the sync with the Notes app: nothing edited is lost, nothing deleted comes back, and what was refused is said and tried again.
@MainActor
func testNotes() async {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("notchdeck-notes-\(getpid())")
    var suites: [String] = []
    defer {
        try? FileManager.default.removeItem(at: root)
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
    }
    /// The same name opens the same notes again, as after a restart.
    func open(_ name: String, _ app: FakeNotes) -> Notes {
        let suite = "notchdeck-notes-\(name)-\(getpid())"
        suites.append(suite)
        return Notes(folder: root.appendingPathComponent(name), defaults: UserDefaults(suiteName: suite)!) { @MainActor in app.answer($0) }
    }
    func sync(_ notes: Notes) async {
        notes.sync()
        for _ in 0..<500 where notes.syncing { try? await Task.sleep(nanoseconds: 10_000_000) }
        precondition(!notes.syncing)
    }

    // Edited while it is being created: the edit stays, and is sent next.
    var app = FakeNotes()
    var notes = open("edit", app)
    notes.add("A")
    let edited = notes.all[0].id
    app.meanwhile = { notes.update(edited, "AB") }
    await sync(notes)
    precondition(notes.problem == nil && notes.all.map(\.body) == ["AB"] && notes.all[0].synced == "AB", "\(notes.all)")
    precondition(app.notes.map(\.text) == ["AB"] && open("edit", app).all.map(\.body) == ["AB"])

    // An edit refused stays here, is said, and goes through later; the other one is not held back.
    notes.add("B")
    await sync(notes)
    notes.update(edited, "ABC")
    notes.update(notes.all[0].id, "BC")
    app.refused = ["remote1"]
    await sync(notes)
    precondition(notes.problem == .failed("refused remote1 (-10000)"), "\(String(describing: notes.problem))")
    precondition(Set(notes.all.map(\.body)) == ["ABC", "BC"] && app.notes.map(\.text) == ["AB", "BC"], "\(app.notes)")
    await sync(notes)
    precondition(Set(notes.all.map(\.body)) == ["ABC", "BC"], "not taken back by a second sync")
    app.refused = []
    await sync(notes)
    precondition(notes.problem == nil && app.notes.map(\.text) == ["ABC", "BC"])

    // A deletion refused does not bring the note back, even after a restart.
    app.refused = ["remote1"]
    notes.delete(edited)
    await sync(notes)
    precondition(notes.problem != nil && notes.all.map(\.body) == ["BC"])
    notes = open("edit", app)
    await sync(notes)
    precondition(notes.all.map(\.body) == ["BC"] && app.notes.count == 2)
    app.refused = []
    await sync(notes)
    precondition(notes.problem == nil && notes.all.map(\.body) == ["BC"] && app.notes.map(\.text) == ["BC"])

    // Locked there, edited here.
    app.notes[0].text = nil
    notes.update(notes.all[0].id, "BCD")
    await sync(notes)
    precondition(notes.problem != nil && notes.all.map(\.body) == ["BCD"], "kept and said")

    // Deleted while it is being created: deleted there too.
    app = FakeNotes()
    notes = open("delete", app)
    notes.add("A")
    app.meanwhile = { notes.delete(notes.all[0].id) }
    await sync(notes)
    precondition(notes.all.isEmpty && app.notes.isEmpty && notes.problem == nil, "\(notes.all) \(app.notes)")

    // The same, with the answer lost and a restart in between. A note of the Notes app is not touched.
    app.notes = [(id: "mine", text: "Mine")]
    notes.add("A")
    app.meanwhile = { notes.delete(notes.all[0].id) }
    app.losesAnswer = true
    await sync(notes)
    precondition(notes.problem == .noAnswer && app.notes.count == 2)
    app.losesAnswer = false
    notes = open("delete", app)
    await sync(notes)
    precondition(notes.all.map(\.body) == ["Mine"] && app.notes.map(\.id) == ["mine"], "\(notes.all) \(app.notes)")
    print("Notes ok")
}
