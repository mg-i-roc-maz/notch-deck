import AppKit
import SwiftUI

/// The sheet of a meeting, in place of the dashboard: on the left what the Mac knows about it, on the right the goal and the notes,
/// then the brief once the AI has made it. What is on the left is what the AI gets, and each item can be taken off first.
struct PreparationView: View {
    @ObservedObject var preparation: Preparation
    @ObservedObject var tasks: Tasks
    let item: Item
    /// The items open to read their whole text.
    @State private var opened: Set<String> = []
    @State private var hovered: String?
    @State private var chosen: Set<String> = []
    /// The goal and the notes again, over a brief already made.
    @State private var again = false
    @State private var copied = false
    @State private var saved = false
    @State private var problem: String?
    private let ink = WidgetKind.reminders.fillColor
    private let dot = RGB(0x8fbcff).color

    private var brief: Brief? { again || preparation.working ? nil : preparation.sheet.brief }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            HStack(alignment: .top, spacing: 16) {
                known.frame(width: 236)
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1)
                Group {
                    if let brief { result(brief) } else { form }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: 250)
            footer
        }
        .padding(16)
        .background(RGB(0x0d1420).color.opacity(0.82), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .onExitCommand { preparation.close() }
        .onChange(of: preparation.sheet.brief) { _, _ in
            again = false
            chosen = []
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Prepara la riunione: ", "Prepare the meeting: ") + item.title)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text(details).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let link = item.link { Pill(title: L("Entra", "Join"), symbol: "video.fill") { NSWorkspace.shared.open(link) } }
            TileButton(symbol: "xmark", help: L("Chiudi", "Close"), side: 25) { preparation.close() }
        }
    }

    private var details: String {
        var parts: [String] = []
        if let start = item.start {
            parts.append((Calendar.current.isDateInToday(start) ? "" : dayText(start) + " ") + "\(timeText(start))–\(item.end.map(timeText) ?? "")")
        }
        if !item.location.isEmpty { parts.append(item.location) }
        if let start = item.start { parts.append((item.end ?? start) < Date() ? L("conclusa", "ended") : countdown(to: start)) }
        return parts.joined(separator: " · ")
    }

    // MARK: From the Mac

    private var known: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionLabel(L("Dal tuo Mac", "From your Mac"))
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(preparation.sources) { row($0) }
                    if preparation.readingMail {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Muted(L("Leggo le mail con gli invitati…", "Reading the mail with the people invited…"))
                        }
                        .padding(.top, 3)
                    } else if preparation.mailFailed {
                        Muted(L("Mail non letta", "Mail not read")).padding(.top, 3)
                    }
                    if preparation.sources.isEmpty, !preparation.readingMail {
                        Muted(L("Nient'altro su questa riunione: scrivi tu quello che conta", "Nothing else about this meeting: write what matters"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            if brief == nil, !preparation.sources.isEmpty, let tool = preparation.tool {
                Text(L("Con Prepara, \(tool.name) riceve solo questi elementi e quello che scrivi. × li toglie.",
                       "With Prepare, \(tool.name) gets only these items and what you write. × takes them off."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(_ source: Preparation.Source) -> some View {
        let open = opened.contains(source.id)
        return HStack(alignment: .top, spacing: 7) {
            Button { if open { opened.remove(source.id) } else { opened.insert(source.id) } } label: {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: source.kind.icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(dot).frame(width: 14, height: 15)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.title).font(.system(size: 12, weight: .medium)).lineLimit(open ? 4 : 2)
                        if open { Text(source.text).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? L("Chiudi", "Close") : L("Leggi tutto", "Read it all"))
            if brief == nil {
                Button { withAnimation(.easeOut(duration: 0.15)) { preparation.drop(source) } } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .heavy)).frame(width: 16, height: 16)
                        .background(Color.white.opacity(0.16), in: Circle()).contentShape(Circle())
                }
                .buttonStyle(PressStyle())
                .opacity(hovered == source.id ? 1 : 0.35)
                .accessibilityLabel(L("Togli: ", "Take off: ") + source.title)
            }
        }
        .padding(.vertical, 3)
        .onHover { inside in
            if inside { hovered = source.id } else if hovered == source.id { hovered = nil }
        }
    }

    // MARK: Goal and notes

    private var form: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionLabel(L("Cosa vuoi ottenere? (facoltativo)", "What do you want from it? (optional)"))
            TextField(L("Es. chiudere sulle date di consegna", "E.g. agree on the delivery dates"), text: $preparation.sheet.goal)
                .textFieldStyle(.plain).font(.system(size: 13))
                .padding(.horizontal, 10).frame(height: 30)
                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
            SectionLabel(L("I tuoi appunti", "Your notes")).padding(.top, 5)
            TextEditor(text: $preparation.sheet.notes)
                .font(.system(size: 13)).scrollContentBackground(.hidden)
                .padding(6)
                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .topLeading) {
                    if preparation.sheet.notes.isEmpty {
                        Text(L("Scrivi qui…", "Write here…")).font(.system(size: 13)).foregroundStyle(.secondary)
                            .padding(.horizontal, 11).padding(.vertical, 6).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(L("I tuoi appunti", "Your notes"))
        }
        .disabled(preparation.working)
        .opacity(preparation.working ? 0.55 : 1)
    }

    // MARK: The brief

    private func result(_ brief: Brief) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                if !brief.summary.isEmpty {
                    SectionLabel(L("In breve", "In short"))
                    Text(brief.summary).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                list(L("Punti da toccare", "Points to cover"), brief.points)
                list(L("Domande da fare", "Questions to ask"), brief.questions)
                if !brief.before.isEmpty {
                    SectionLabel(L("Prima della riunione", "Before the meeting")).padding(.top, 6)
                    ForEach(brief.before, id: \.self) { task($0) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    @ViewBuilder private func list(_ title: String, _ items: [String]) -> some View {
        if !items.isEmpty {
            SectionLabel(title).padding(.top, 6)
            ForEach(items, id: \.self) { text in
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(dot).frame(width: 5, height: 5).padding(.top, 6)
                    Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
        }
    }

    private func task(_ text: String) -> some View {
        let added = preparation.sheet.added.contains(text), on = added || chosen.contains(text)
        return Button { if chosen.contains(text) { chosen.remove(text) } else { chosen.insert(text) } } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 13)).frame(height: 16)
                Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                if added { Text(L("in Da fare", "in To do")).font(.system(size: 11)).foregroundStyle(.secondary).frame(height: 16) }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(added)
        .opacity(added ? 0.7 : 1)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: The buttons

    private var footer: some View {
        HStack(spacing: 8) {
            if let brief {
                let left = brief.before.filter { !preparation.sheet.added.contains($0) }
                if !left.isEmpty {
                    let picked = left.filter(chosen.contains)
                    Pill(title: picked.isEmpty ? L("Aggiungi tutto a Da fare", "Add all to To do") : L("Aggiungi a Da fare", "Add to To do"), main: true, ink: ink) {
                        add(picked.isEmpty ? left : picked)
                    }
                }
                Pill(title: copied ? L("Copiato", "Copied") : L("Copia", "Copy")) {
                    preparation.copy()
                    copied = true
                }
                Pill(title: L("Rifai", "Again")) { again = true }
            } else {
                if preparation.working {
                    ProgressView().controlSize(.small)
                    Muted(L("Preparo la riunione, ci vuole circa un minuto…", "Preparing the meeting, it takes about a minute…"))
                } else {
                    Pill(title: preparation.tool.map { L("Prepara con \($0.name)", "Prepare with \($0.name)") } ?? L("Prepara con l'AI", "Prepare with AI"),
                         symbol: "sparkles", main: true, ink: ink) { preparation.prepare() }
                        .disabled(preparation.tool == nil || preparation.readingMail)
                    Pill(title: L("Salva in Note", "Save to Notes")) {
                        preparation.saveNote()
                        saved = true
                    }
                    if again, preparation.sheet.brief != nil { Pill(title: L("Torna alla scheda", "Back to the brief")) { again = false } }
                }
            }
            Spacer(minLength: 0)
            if let problem = problem ?? preparation.problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(alertColor).lineLimit(2).help(problem)
            } else if preparation.tool == nil, !preparation.lookingForTool, brief == nil {
                Muted(L("Per l'AI serve Claude Code o Codex sul Mac", "The AI needs Claude Code or Codex on this Mac"))
            } else if saved || brief != nil, preparation.sheet.noteID != nil {
                Label(L("Salvata in Note", "Saved to Notes"), systemImage: "checkmark").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .frame(height: 28)
    }

    /// Due on the day of the meeting.
    private func add(_ items: [String]) {
        for text in items {
            guard tasks.add(text, due: item.start ?? Date(), allDay: true) else {
                problem = tasks.problem
                return
            }
            preparation.sheet.added.append(text)
        }
        problem = nil
        chosen = []
    }
}

private extension Preparation.Source.Kind {
    var icon: String {
        switch self {
        case .people: return "person.2.fill"
        case .invite: return "envelope.open.fill"
        case .mail: return "envelope.fill"
        case .past: return "calendar"
        case .note: return "note.text"
        case .task: return "checklist"
        }
    }
}
