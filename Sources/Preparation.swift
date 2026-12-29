import AppKit
import EventKit

/// Gets ready for a meeting: collects what the Mac already knows about it and, when asked, has Claude Code or Codex make a brief of it.
/// The AI never starts by itself, and gets only the items still in the list.
@MainActor
final class Preparation: ObservableObject {
    /// Something known about the meeting. Its text is exactly what the AI would get.
    struct Source: Identifiable, Equatable {
        enum Kind: Int { case people, invite, mail, past, note, task }
        let id: String
        let kind: Kind
        let title: String
        let text: String
    }

    /// What is kept of a meeting that was prepared.
    struct Sheet: Codable {
        var goal = ""
        var notes = ""
        var brief: Brief?
        var noteID: UUID?
        var added: [String] = []
        var start = Date()
        var isEmpty: Bool { goal.isEmpty && notes.isEmpty && brief == nil && noteID == nil }
    }

    /// The meeting whose sheet is open.
    @Published private(set) var item: Item?
    @Published private(set) var sources: [Source] = []
    @Published private(set) var readingMail = false
    /// Mail could not be read.
    @Published private(set) var mailFailed = false
    @Published private(set) var working = false
    @Published private(set) var problem: String?
    @Published private(set) var tool: AITool?
    @Published private(set) var lookingForTool = false
    @Published var sheet = Sheet() { didSet { keep() } }
    @Published private var sheets: [String: Sheet] = [:]
    /// The meeting being prepared: its answer goes to its own sheet, even if another one was opened meanwhile.
    private var workingID: String?

    private let agenda: Agenda
    private let notes: Notes
    private let mail: Mail
    private let file = supportFolder.appendingPathComponent("NotchDeck/meetings.json")
    private var saving: DispatchWorkItem?

    private struct Person { let name: String; let address: String }

    init(agenda: Agenda, notes: Notes, mail: Mail) {
        self.agenda = agenda
        self.notes = notes
        self.mail = mail
        let saved = (try? JSONDecoder().decode([String: Sheet].self, from: Data(contentsOf: file))) ?? [:]
        // A month after the meeting only its note stays.
        sheets = saved.filter { $0.value.start > Date().addingTimeInterval(-30 * 86400) }
    }

    func prepared(_ item: Item) -> Bool { sheets[item.id].map { $0.brief != nil || $0.noteID != nil } ?? false }

    func open(_ item: Item) {
        problem = nil
        sources = []
        self.item = nil
        var saved = sheets[item.id] ?? Sheet()
        saved.start = item.start ?? Date()
        // A note deleted meanwhile is no longer saved.
        if let id = saved.noteID, !notes.all.contains(where: { $0.id == id }) { saved.noteID = nil }
        sheet = saved
        working = workingID == item.id
        self.item = item
        collect(item)
        if tool == nil, !lookingForTool {
            lookingForTool = true
            Task {
                tool = await Task.detached { AITool.find() }.value
                lookingForTool = false
            }
        }
    }

    func close() {
        save()
        item = nil
    }

    func drop(_ source: Source) { sources.removeAll { $0.id == source.id } }

    // MARK: What the Mac knows

    private func collect(_ item: Item) {
        let event = agenda.event(item)
        let people = Self.people(event)
        var found: [Source] = []
        if !people.isEmpty {
            let names = people.map(\.name)
            let more = people.count - 1
            found.append(Source(id: "people", kind: .people,
                                title: more > 0 ? names[0] + L(more == 1 ? " + 1 invitato" : " + \(more) invitati", " + \(more) invited") : names[0],
                                text: names.joined(separator: ", ")))
        }
        let invite = Briefing.plain(item.notes)
        if !invite.isEmpty { found.append(Source(id: "invite", kind: .invite, title: L("Invito", "Invitation"), text: invite)) }
        found += past(item, people: people)
        for note in notes.all.filter({ $0.id != sheet.noteID && Briefing.related(item.title, $0.title) }).prefix(3) {
            found.append(Source(id: "note" + note.id.uuidString, kind: .note, title: note.title, text: String(note.body.prefix(1500))))
        }
        for task in agenda.reminders.filter({ !$0.done && Briefing.related(item.title, $0.title) }).prefix(4) {
            found.append(Source(id: "task" + task.id, kind: .task, title: task.title, text: task.title + (task.start.map { " (\(dayText($0)))" } ?? "")))
        }
        sources = found
        readMail(item, people)
    }

    /// Up to four earlier meetings with the same title or with someone invited to this one, with their sheets.
    private func past(_ item: Item, people: [Person]) -> [Source] {
        let addresses = Set(people.map(\.address))
        let from = Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date()
        let begin = item.start ?? Date()
        let earlier = agenda.pastEvents(from: from, to: min(begin, Date())).compactMap { event -> (item: Item, score: Int, event: EKEvent)? in
            let other = Agenda.item(event)
            guard !other.allDay, other.id != item.id else { return nil }
            let same = other.title.localizedCaseInsensitiveCompare(item.title) == .orderedSame || Briefing.related(item.title, other.title)
            let shared = Self.people(event).filter { addresses.contains($0.address) }.count
            // In a crowd one person in common means little.
            guard same || (shared > 0 && shared * 2 >= max(addresses.count, 1)) else { return nil }
            return (other, same ? 1 : 0, event)
        }
        let best = earlier.sorted { ($0.score, $0.item.start ?? .distantPast) > ($1.score, $1.item.start ?? .distantPast) }.prefix(4)
        return best.map { found in
            var text = found.item.title + " · " + (found.item.start.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
            let invite = Briefing.plain(found.item.notes, limit: 500)
            if !invite.isEmpty { text += "\n" + invite }
            if let old = sheets[found.item.id] {
                if !old.notes.isEmpty { text += "\n" + String(old.notes.prefix(800)) }
                if let brief = old.brief { text += "\n" + ([brief.summary] + brief.points).joined(separator: "\n") }
            }
            let day = found.item.start.map { dayText($0).lowercased() } ?? ""
            return Source(id: "past" + found.item.id, kind: .past, title: found.item.title + " · " + day, text: text)
        }
    }

    private func readMail(_ item: Item, _ people: [Person]) {
        mailFailed = false
        // Only the people of the meeting: a long list would keep Mail busy for minutes.
        let addresses = Array(people.map(\.address).filter { $0.contains("@") }.prefix(6))
        guard !addresses.isEmpty else { return readingMail = false }
        readingMail = true
        Task {
            let found = await mail.exchanges(with: addresses)
            guard self.item?.id == item.id else { return }
            readingMail = false
            mailFailed = found == nil
            let letters = (found ?? []).prefix(8).enumerated().map { index, letter in
                let who = people.first { $0.address.caseInsensitiveCompare(letter.person) == .orderedSame }?.name ?? letter.person
                let way = letter.sent ? L("A \(who)", "To \(who)") : who
                return Source(id: "mail\(index)", kind: .mail, title: "\(way): \(letter.subject)",
                              text: "\(way) · \(letter.date.formatted(date: .abbreviated, time: .omitted)) · \(letter.subject)\n\(Briefing.plain(letter.text, limit: 900))")
            }
            sources = (sources.filter { $0.kind != .mail } + letters).enumerated()
                .sorted { ($0.element.kind.rawValue, $0.offset) < ($1.element.kind.rawValue, $1.offset) }.map(\.element)
        }
    }

    /// The people invited, without the user and without rooms.
    private static func people(_ event: EKEvent?) -> [Person] {
        var seen: Set<String> = []
        let all = [event?.organizer].compactMap { $0 } + (event?.attendees ?? [])
        return all.compactMap { person in
            guard !person.isCurrentUser, person.participantType != .room, person.participantType != .resource else { return nil }
            let link = person.url.absoluteString
            let address = (link.lowercased().hasPrefix("mailto:") ? String(link.dropFirst(7)) : "").removingPercentEncoding?.lowercased() ?? ""
            let name = person.name ?? address
            guard !name.isEmpty, seen.insert(address.isEmpty ? name : address).inserted else { return nil }
            return Person(name: name, address: address)
        }
    }

    // MARK: The brief

    func prepare() {
        guard let item, let tool, workingID == nil else { return }
        workingID = item.id
        working = true
        problem = nil
        let when = item.start.map { "\($0.formatted(date: .complete, time: .shortened))–\(item.end.map(timeText) ?? "")" } ?? ""
        let prompt = Briefing.prompt(title: item.title, when: when, goal: sheet.goal, notes: sheet.notes,
                                     material: sources.map { ($0.title, $0.text) }, italian: isItalian)
        Task {
            let answer = await Task.detached { tool.prepare(prompt) }.value
            workingID = nil
            let shown = self.item?.id == item.id
            if shown { working = false }
            switch answer {
            case .failure(let failure):
                if shown { problem = failure.message }
            case .success(let text):
                guard let brief = Briefing.parse(text) else {
                    if shown { problem = L("Risposta non leggibile da \(tool.name): riprova", "Unreadable answer from \(tool.name): try again") }
                    return
                }
                var done = shown ? sheet : sheets[item.id] ?? Sheet()
                done.brief = brief
                done.added = []
                done.start = item.start ?? Date()
                done.noteID = write(item, done)
                if shown, done.noteID == nil { problem = notes.fileProblem?.text }
                if shown { sheet = done } else { sheets[item.id] = done; save() }
            }
        }
    }

    /// Saves the sheet as a note, or writes it again over the one it already has.
    func saveNote() {
        guard let item else { return }
        sheet.noteID = write(item, sheet)
        problem = sheet.noteID == nil ? notes.fileProblem?.text : nil
    }

    private func write(_ item: Item, _ sheet: Sheet) -> UUID? {
        let text = Self.text(item, sheet)
        if let id = sheet.noteID, notes.all.contains(where: { $0.id == id }) {
            notes.update(id, text)
            notes.sync()
            return id
        }
        let id = notes.add(text)
        notes.sync()
        return id
    }

    /// The whole sheet as text, for the note and for Copy.
    static func text(_ item: Item, _ sheet: Sheet) -> String {
        let day = item.start.map { $0.formatted(.dateTime.day().month(.abbreviated)) } ?? ""
        var parts = [L("Riunione: ", "Meeting: ") + item.title + (day.isEmpty ? "" : ", " + day)]
        func add(_ title: String, _ text: String) { if !text.isEmpty { parts.append(title + "\n" + text) } }
        func list(_ items: [String]) -> String { items.map { "• " + $0 }.joined(separator: "\n") }
        add(L("Obiettivo", "Goal"), sheet.goal)
        if let brief = sheet.brief {
            add(L("In breve", "In short"), brief.summary)
            add(L("Punti da toccare", "Points to cover"), list(brief.points))
            add(L("Domande da fare", "Questions to ask"), list(brief.questions))
            add(L("Prima della riunione", "Before the meeting"), list(brief.before))
        }
        add(L("Appunti", "Notes"), sheet.notes)
        return parts.joined(separator: "\n\n")
    }

    func copy() {
        guard let item else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.text(item, sheet), forType: .string)
    }

    // MARK: On disk

    private func keep() {
        guard let item, !sheet.isEmpty || sheets[item.id] != nil else { return }
        sheets[item.id] = sheet
        // Shortly after typing stops, not on every key.
        saving?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        saving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(sheets).write(to: file, options: .atomic)
    }
}
