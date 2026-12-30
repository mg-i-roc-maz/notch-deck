import SwiftUI

struct Note: Codable, Identifiable {
    var id = UUID()
    var body: String
    var updated = Date()
    /// The note in the "NotchDeck" folder of the Notes app, once it has been created there.
    var appleID: String?
    /// The text both sides agreed on at the last sync, to tell which side changed since.
    var synced: String?
    var title: String {
        body.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
    }
}

struct RemoteNote: Decodable {
    let id: String
    /// Nil when the Notes app lists the note but does not give its text (a locked note).
    let text: String?
}

/// Why the last sync did not go through.
enum NotesProblem: Equatable {
    /// macOS refused the Automation permission (-1743).
    case denied
    case noAnswer
    case failed(String)

    init(code: Int, message: String) {
        // The number is not always there, and the text follows the system language.
        self = code == -1743 || message.contains("-1743") ? .denied : code == -1712 ? .noAnswer
            : .failed(code == 0 ? message : "\(message) (\(code))")
    }

    var text: String {
        switch self {
        case .denied: return L("macOS non consente a NotchDeck di usare Note", "macOS does not let NotchDeck use Notes")
        case .noAnswer: return L("Note non ha risposto in tempo", "Notes did not answer in time")
        case .failed(let message): return message
        }
    }
}

/// Notes kept in a JSON file in Application Support and synced with the "NotchDeck" folder of the Notes app.
@MainActor
final class Notes: ObservableObject {
    @Published private(set) var all: [Note] = []
    @Published var selected: UUID?
    @Published private(set) var problem: NotesProblem?
    @Published private(set) var syncing = false
    @Published private(set) var fileProblem: FileProblem?
    private let file: SavedFile<[Note]>
    private let defaults: UserDefaults
    /// Sends a request to the Notes app; the tests answer in its place.
    private let service: Service
    typealias Service = ([String: Any]) async -> (reply: Reply?, failure: NotesProblem?)
    private var pending: DispatchWorkItem?
    private var lastSync = Date.distantPast
    /// Something was added while a sync was running: run another one after it.
    private var again = false
    /// Notes deleted here, still to be deleted in the Notes app.
    private var deletes: [String] {
        didSet { defaults.set(deletes, forKey: "notesDeletes") }
    }
    /// The text of the notes sent to be created and not confirmed yet, by local id. One that is no longer in `all` was deleted
    /// meanwhile: it goes to `deletes` as soon as its id in the Notes app is known, even after a restart.
    private var sent: [String: String] {
        didSet { defaults.set(sent, forKey: "notesSent") }
    }

    init(folder: URL = supportFolder.appendingPathComponent("NotchDeck"), defaults: UserDefaults = .standard,
         service: @escaping Service = Notes.run) {
        file = SavedFile(folder.appendingPathComponent("notes.json"))
        self.defaults = defaults
        self.service = service
        deletes = defaults.stringArray(forKey: "notesDeletes") ?? []
        sent = defaults.dictionary(forKey: "notesSent") as? [String: String] ?? [:]
        switch file.load() {
        case .found(let notes): all = notes
        case .recovered(let notes):
            all = notes
            save()
        case .lost: break
        case .missing:
            // Quick notes from version 0.4 and earlier become the first note.
            if let old = try? String(contentsOf: folder.appendingPathComponent("notes.md"), encoding: .utf8), !old.isEmpty {
                all = [Note(body: L("Note rapide", "Quick notes") + "\n" + old)]
                save()
            }
        }
        fileProblem = file.problem
        selected = all.first?.id
    }

    var latest: [String] { all.prefix(2).map(\.title) }

    /// A note written from the Today card, and its id. Nil when it could not be saved: it is not added, and stays where it was written.
    @discardableResult func add(_ text: String) -> UUID? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        let note = Note(body: line)
        return keep { all.insert(note, at: 0) } ? note.id : nil
    }

    /// A line at the end of the "Jottings" note, which is created the first time. False when it could not be saved.
    @discardableResult func jot(_ text: String) -> Bool {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return true }
        let title = L("Appunti", "Jottings")
        guard let index = all.firstIndex(where: { $0.title == title }) else { return add(title + "\n" + line) != nil }
        return keep {
            all[index].body += (all[index].body.hasSuffix("\n") ? "" : "\n") + line
            all[index].updated = Date()
        }
    }

    /// A change that stays only if it reaches the disk.
    private func keep(_ change: () -> Void) -> Bool {
        let before = all
        change()
        if save() { return true }
        all = before
        return false
    }

    func create() {
        let note = Note(body: "")
        all.insert(note, at: 0)
        selected = note.id
        save()
    }

    func delete(_ id: UUID) {
        if let appleID = all.first(where: { $0.id == id })?.appleID { deletes.append(appleID) }
        all.removeAll { $0.id == id }
        if selected == id { selected = all.first?.id }
        save()
    }

    func body(_ id: UUID) -> String { all.first { $0.id == id }?.body ?? "" }

    func update(_ id: UUID, _ body: String) {
        guard let index = all.firstIndex(where: { $0.id == id }), all[index].body != body else { return }
        all[index].body = body
        all[index].updated = Date()
        // Saved shortly after typing stops, not on every key.
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { _ = self?.save() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    @discardableResult func save() -> Bool {
        let saved = file.save(all)
        if fileProblem != file.problem { fileProblem = file.problem }
        return saved
    }

    func dismissFileProblem() {
        file.problem = nil
        fileProblem = nil
    }

    func syncIfDue() {
        if !syncing, Date().timeIntervalSince(lastSync) > 10 { sync() }
    }

    /// Two passes: send deletions and new notes and read the folder, then send the edits made only here.
    func sync() {
        guard !syncing else { again = true; return }
        again = false
        syncing = true
        lastSync = Date()
        let new = all.filter { $0.appleID == nil && !Notes.clean($0.body).isEmpty }
        let creates = new.map { ["key": $0.id.uuidString, "html": Notes.html($0.body)] }
        let first: [String: Any] = ["creates": creates, "deletes": deletes]
        for note in new { sent[note.id.uuidString] = Notes.clean(note.body) }
        Task {
            let (answer, failure) = await service(first)
            guard let reply = answer else { return fail(failure) }
            // Notes created before an error keep their id, or the next sync would create them again.
            defer { save() }
            deletes.removeAll { reply.deleted.contains($0) }
            for (key, appleID) in reply.created {
                if let index = all.firstIndex(where: { $0.id.uuidString == key }) {
                    all[index].appleID = appleID
                    // The text that was sent: the note may have changed meanwhile.
                    all[index].synced = sent[key]
                } else {
                    // Deleted here while it was being created there.
                    deletes.append(appleID)
                    again = true
                }
                sent[key] = nil
            }
            guard let remote = reply.notes, failure == nil else { return fail(failure) }
            // Deleted here after a creation whose answer never came: found again by the text that was sent.
            for (key, text) in sent where !all.contains(where: { $0.id.uuidString == key }) {
                let known = Set(all.compactMap(\.appleID) + deletes)
                if let lost = remote.first(where: { !known.contains($0.id) && $0.text.map(Notes.clean) == text }) {
                    deletes.append(lost.id)
                    again = true
                }
            }
            sent = [:]
            // What is still to be deleted there must not come back here.
            let merged = Notes.merge(all, remote.filter { !deletes.contains($0.id) })
            all = merged.notes
            if selected.map({ id in !all.contains { $0.id == id } }) ?? true { selected = all.first?.id }
            var refused = reply.failed
            let updates = all.filter { merged.push.contains($0.id) }
            if !updates.isEmpty {
                let second: [String: Any] = ["updates": updates.map { ["id": $0.appleID ?? "", "html": Notes.html($0.body)] }]
                let (answer, failure) = await service(second)
                for note in updates where answer?.updated.contains(note.appleID ?? "") == true {
                    if let index = all.firstIndex(where: { $0.id == note.id }) { all[index].synced = Notes.clean(note.body) }
                }
                guard let answer, failure == nil else { return fail(failure) }
                refused += answer.failed
            }
            let locked = Set(remote.filter { $0.text == nil }.map(\.id))
            if let first = refused.first {
                return fail(NotesProblem(code: first.code, message: first.message))
            } else if all.contains(where: { $0.appleID.map(locked.contains) == true && Notes.clean($0.body) != $0.synced }) {
                return fail(.failed(L("Una nota è bloccata in Note: le modifiche restano qui", "A note is locked in Notes: its edits stay here")))
            }
            problem = nil
            syncing = false
            if again { sync() }
        }
    }

    private func fail(_ failure: NotesProblem?) {
        problem = failure ?? .noAnswer
        Log.failed(.sync, "Notes not synced")
        syncing = false
        if again { sync() }
    }

    /// Decides, note by note, which side changed since the last sync. Notes edited on both sides keep the Notes app
    /// version, and the local text survives as a new note.
    nonisolated static func merge(_ local: [Note], _ remote: [RemoteNote]) -> (notes: [Note], push: Set<UUID>) {
        let byID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var notes: [Note] = []
        var push = Set<UUID>()
        for var note in local {
            guard let appleID = note.appleID else { notes.append(note); continue }
            let mine = clean(note.body)
            guard let other = byID[appleID] else {
                // Deleted in the Notes app: follow it, unless it was edited here meanwhile.
                if mine != note.synced {
                    note.appleID = nil
                    note.synced = nil
                    notes.append(note)
                }
                continue
            }
            // Its text cannot be read: leave it as it is here.
            guard let text = other.text else { notes.append(note); continue }
            let theirs = clean(text)
            if theirs == mine {
                note.synced = mine
            } else if mine == note.synced {
                note.body = theirs
                note.synced = theirs
                note.updated = Date()
            } else if theirs == note.synced {
                push.insert(note.id)
            } else {
                notes.append(Note(body: note.body))
                note.body = theirs
                note.synced = theirs
            }
            notes.append(note)
        }
        let known = Set(local.compactMap(\.appleID))
        for other in remote where !known.contains(other.id) {
            guard let text = other.text.map(clean) else { continue }
            notes.insert(Note(body: text, appleID: other.id, synced: text), at: 0)
        }
        return (notes, push)
    }

    /// The Notes app adds non-breaking spaces and trailing blanks; compare without them.
    nonisolated static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in String(line.reversed().drop { $0 == " " || $0 == "\t" }.reversed()) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)
    }

    nonisolated static func html(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let escaped = line.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            return escaped.isEmpty ? "<div><br></div>" : "<div>\(escaped)</div>"
        }.joined()
    }

    /// What the Notes app did, item by item: only what is listed here was done.
    struct Reply: Decodable {
        struct Failure: Decodable {
            let code: Int
            let message: String
        }
        var created: [String: String] = [:]
        var updated: [String] = []
        var deleted: [String] = []
        var failed: [Failure] = []
        var notes: [RemoteNote]?
        var error: String?
        var code: Int?
    }

    /// Runs the JavaScript for Automation script below in a background thread; the request goes on standard input.
    nonisolated static func run(_ request: [String: Any]) async -> (reply: Reply?, failure: NotesProblem?) {
        guard let data = try? JSONSerialization.data(withJSONObject: request),
              let input = String(data: data, encoding: .utf8) else { return (nil, .failed("JSON")) }
        return await Task.detached {
            let result = runTool("/usr/bin/osascript", ["-l", "JavaScript", "-e", script], timeout: 60, input: input, errors: true)
            // The answer is one line; warnings from osascript may come before it.
            let line = result.output.split(separator: "\n").last { $0.hasPrefix("{") }
            if result.status == 0, let line, let reply = try? JSONDecoder().decode(Reply.self, from: Data(line.utf8)) {
                return (reply, reply.error.map { NotesProblem(code: reply.code ?? 0, message: $0) })
            }
            let message = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return (nil, message.isEmpty ? .noAnswer : NotesProblem(code: 0, message: message))
        }.value
    }

    nonisolated private static let script = """
    ObjC.import('Foundation')
    function run() {
      const data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile
      const input = JSON.parse($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding).js || '{}')
      const created = {}, updated = [], deleted = [], failed = []
      const attempt = (work) => { try { work() } catch (e) { failed.push({code: e.errorNumber || 0, message: String(e.message || e)}) } }
      try {
      const app = Application('Notes')
      const account = app.defaultAccount()
      let folder = account.folders.whose({name: 'NotchDeck'})()[0]
      if (!folder) folder = app.make({new: 'folder', at: account, withProperties: {name: 'NotchDeck'}})
      for (const c of input.creates || []) {
        attempt(() => { created[c.key] = app.make({new: 'note', at: folder, withProperties: {body: c.html}}).id() })
      }
      for (const u of input.updates || []) { attempt(() => { app.notes.byId(u.id).body = u.html; updated.push(u.id) }) }
      for (const id of input.deletes || []) {
        attempt(() => {
          // -1728: no such note, so it is already gone.
          try { app.delete(app.notes.byId(id)) } catch (e) { if (e.errorNumber !== -1728) throw e }
          deleted.push(id)
        })
      }
      const ids = folder.notes.id()
      let texts = []
      // One note that cannot be read must not stop the others.
      try { texts = folder.notes.plaintext() } catch (e) {
        texts = ids.map(id => { try { return app.notes.byId(id).plaintext() } catch (e) { return null } })
      }
      return JSON.stringify({created: created, updated: updated, deleted: deleted, failed: failed, notes: ids.map((id, i) => ({id: id, text: texts[i]}))})
      } catch (e) {
        return JSON.stringify({created: created, updated: updated, deleted: deleted, failed: failed, error: String(e.message || e), code: e.errorNumber || 0})
      }
    }
    """
}

struct NotesView: View {
    @ObservedObject var notes: Notes
    var inWindow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let color = Module.notes.color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.notes.title, detail: "\(notes.all.count)") {
                if notes.syncing {
                    StatusPill(text: L("Sincronizzazione con Note…", "Syncing with Notes…"), icon: "arrow.triangle.2.circlepath", color: color, pulse: true)
                } else {
                    StatusPill(text: L("Salvate sul Mac", "Saved on this Mac"), icon: "checkmark", color: color)
                }
                IconButton(symbol: "plus", help: L("Nuova nota", "New note")) { withAnimation(.spring(duration: 0.35)) { notes.create() } }
                if let id = notes.selected {
                    IconButton(symbol: "trash", help: L("Elimina nota", "Delete note")) { withAnimation(.spring(duration: 0.35)) { notes.delete(id) } }
                }
                if !inWindow {
                    IconButton(symbol: "macwindow", help: L("Apri la finestra Note", "Open the Notes window")) {
                        Windows.toggle("notes", Module.notes.title, size: NSSize(width: 760, height: 520)) {
                            NotesView(notes: notes, inWindow: true)
                        }
                    }
                }
            }
            banner
            HStack(alignment: .top, spacing: 12) {
                ScrollView {
                    LeadingStack(spacing: 6) {
                        if notes.all.isEmpty { Muted(L("Nessuna nota", "No notes")) }
                        ForEach(Array(notes.all.enumerated()), id: \.element.id) { index, note in
                            NoteCard(note: note, selected: notes.selected == note.id, color: color) { notes.selected = note.id }
                                .arrive(index)
                        }
                    }
                    .animation(reduceMotion ? nil : .spring(duration: 0.35), value: notes.all.map(\.id))
                }
                .frame(width: inWindow ? 240 : 210)
                if let id = notes.selected {
                    TextEditor(text: Binding(get: { notes.body(id) }, set: { notes.update(id, $0) }))
                        .font(.system(size: 13))
                        .tint(color)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityLabel(L("Testo della nota", "Note text"))
                        .id(id)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "square.and.pencil").font(.system(size: 26)).foregroundStyle(color)
                        Muted(L("Crea una nota con +", "Create a note with +"))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.35), value: notes.selected)
        }
        .frame(height: inWindow ? nil : 300, alignment: .top)
        .frame(minHeight: inWindow ? 440 : nil)
        .onDisappear { notes.save() }
    }

    /// The note being written, how long it is and when it was saved.
    @ViewBuilder private var banner: some View {
        if let problem = notes.fileProblem {
            FileProblemBanner(problem: problem, retry: { notes.save() }, dismiss: notes.dismissFileProblem)
        } else if let problem = notes.problem {
            BannerCard(icon: "exclamationmark.triangle", color: .orange, title: L("Sincronizzazione con Note", "Syncing with Notes"), detail: problem.text) {
                if problem == .denied {
                    Chip(title: L("Consenti", "Allow")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                    }
                }
                Chip(title: L("Riprova", "Try again")) { notes.sync() }.disabled(notes.syncing)
            }
            .help(problem.text)
                .frame(height: 52)
        } else if let id = notes.selected, let note = notes.all.first(where: { $0.id == id }) {
            let words = note.body.split { $0.isWhitespace || $0.isNewline }.count
            BannerSlot(key: id.uuidString) {
                BannerCard(icon: "pencil.line", color: color,
                           title: L("Stai scrivendo: ", "Writing: ") + (note.title.isEmpty ? L("Nuova nota", "New note") : note.title),
                           detail: L("\(words) parole · modificata ", "\(words) words · edited ") + note.updated.formatted(.relative(presentation: .named))) {
                    Chip(title: L("Copia", "Copy")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(note.body, forType: .string)
                    }
                }
            }
        } else {
            BannerSlot(key: "none") {
                BannerCard(icon: "note.text", color: color, title: L("Nessuna nota aperta", "No note open"),
                           detail: L("Scegline una o creane una nuova con +", "Pick one, or create a new one with +")) {
                    Chip(title: L("Nuova nota", "New note"), color: color.opacity(0.35)) { notes.create() }
                }
            }
        }
    }
}

/// A note in the list: its initial in a square, the title, when it changed and how it starts.
private struct NoteCard: View {
    let note: Note
    let selected: Bool
    let color: Color
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let title = note.title.isEmpty ? L("Nuova nota", "New note") : note.title
        let preview = note.body.split(separator: "\n").dropFirst().first.map(String.init) ?? ""
        Button(action: action) {
            HStack(spacing: 10) {
                Text(String(title.prefix(1)).uppercased())
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(selected ? color : .white)
                    .frame(width: 28, height: 28)
                    .background((selected ? color : Color.white).opacity(selected ? 0.25 : 0.1), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(note.updated.formatted(date: .abbreviated, time: .shortened) + (preview.isEmpty ? "" : " · " + preview))
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? color.opacity(0.16) : Color.white.opacity(hovering ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(PressStyle())
        .offset(y: hovering && !reduceMotion ? -1 : 0)
        .animation(.spring(duration: 0.25), value: hovering)
        .animation(.spring(duration: 0.3), value: selected)
        .onHover { hovering = $0 }
    }
}
