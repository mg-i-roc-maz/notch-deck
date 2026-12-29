import AppKit
import SwiftUI

/// The meetings that follow, each with its calendar's colour and its time; the last line counts those left out.
struct MeetingLines: View {
    let items: [Item]
    /// How many lines fit.
    let room: Int
    /// Prepares the meeting under the pointer, where there is room for the button; `prepared` tells those already done.
    var prepare: ((Item) -> Void)?
    var prepared: (Item) -> Bool = { _ in false }
    @State private var hovered: String?

    var body: some View {
        let shown = items.count > room ? max(room - 1, 1) : items.count
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(items.prefix(shown))) { item in
                let on = hovered == item.id && prepare != nil
                HStack(spacing: 8) {
                    Line(text: item.title, note: item.start.map(timeText) ?? "", color: item.color)
                    if on, let prepare {
                        let done = prepared(item)
                        Pill(title: done ? L("Apri scheda", "Open brief") : L("Prepara", "Prepare"), symbol: done ? "checkmark" : "sparkles",
                             main: true, ink: WidgetKind.reminders.fillColor, low: true) { prepare(item) }
                            .frame(height: 16)
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.white.opacity(on ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 7))
                .padding(.horizontal, -6).padding(.vertical, -2)
                .onHover { inside in
                    if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
                }
                .accessibilityActions {
                    if let prepare { Button(L("Prepara la riunione", "Prepare the meeting")) { prepare(item) } }
                }
            }
            if room > 1, items.count > shown { Text(Self.more(items.count - shown)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8)).frame(height: 16) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func more(_ count: Int) -> String { L(count == 1 ? "+1 altro" : "+\(count) altri", "+\(count) more") }
}

/// The date of an overdue reminder, readable on the blue of the tile.
let overdueColor = RGB(0xffd9a8).color

extension Item {
    /// Due today or overdue, completed or not.
    var forToday: Bool {
        guard kind == .reminder, let start else { return false }
        return start < Calendar.current.startOfDay(for: Date()) || Calendar.current.isDateInToday(start)
    }
}

/// Today's reminders with a circle to complete them. One just completed stays a few seconds, struck through, to take it back.
struct TodoDetails: View {
    @ObservedObject var model: Model
    @ObservedObject var agenda: Agenda
    @ObservedObject var settings: Settings
    let size: TileSize
    @State private var recent: [String: Date] = [:]
    private var large: Bool { size.tall }
    private var room: Int {
        switch size {
        case .extra: return settings.hideWidgetHeaders ? 4 : 6
        case .large: return settings.hideWidgetHeaders ? 2 : 3
        default: return 2
        }
    }

    var body: some View {
        if size == .medium, model.todoDraft != nil {
            TodoField(model: model, tasks: model.tasks, focuses: true)
        } else {
            let list = agenda.reminders.filter { $0.forToday && (!$0.done || recent[$0.id] != nil) }
            VStack(alignment: .leading, spacing: 5) {
                if list.isEmpty, !agenda.remindersDenied {
                    let later = agenda.reminders.filter { !$0.done }.count
                    if later > 0 {
                        Text(L("\(later) senza data o più avanti", "\(later) later or with no date")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                    }
                }
                ForEach(Array(list.prefix(room))) { row($0) }
                if size == .large { add }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ item: Item) -> some View {
        HStack(spacing: 6) {
            Button { toggle(item) } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 13))
                    .frame(width: 16, height: large ? 16 : 15).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.done ? L("Segna da fare", "Mark as not done") : L("Completa", "Complete"))
            .accessibilityLabel((item.done ? L("Segna da fare", "Mark as not done") : L("Completa", "Complete")) + ": " + item.title)
            Text(item.title).font(.system(size: large ? 12 : 11, weight: .medium)).lineLimit(1)
                .strikethrough(item.done).opacity(item.done ? 0.6 : 1)
            Spacer(minLength: 0)
            if large, let start = item.start {
                Text(dayText(start).lowercased()).font(.system(size: 11, weight: item.overdue ? .semibold : .regular))
                    .foregroundStyle(item.overdue ? overdueColor : Color.white.opacity(0.8)).lineLimit(1).fixedSize()
            }
        }
        .frame(height: large ? 16 : 15)
    }

    /// The last line of a large tile: a button, then the field.
    @ViewBuilder private var add: some View {
        if model.todoDraft != nil {
            TodoField(model: model, tasks: model.tasks, focuses: true, height: 18)
        } else {
            Button { model.todoDraft = "" } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).frame(width: 16)
                    Text(L("Aggiungi…", "Add…")).font(.system(size: 12))
                }
                .foregroundStyle(.white.opacity(0.85)).frame(height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Aggiungi un promemoria per oggi", "Add a reminder for today"))
        }
    }

    private func toggle(_ item: Item) {
        let stamp = Date()
        recent[item.id] = stamp
        model.tasks.toggle(item)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if recent[item.id] == stamp { recent[item.id] = nil }
        }
    }
}

/// Writes a reminder due today, from the tile. Return saves it; Esc, or leaving it empty, gives it up.
struct TodoField: View {
    @ObservedObject var model: Model
    @ObservedObject var tasks: Tasks
    /// Ready to type as soon as it shows.
    var focuses = false
    var height: CGFloat = 24
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField(L("Aggiungi…", "Add…"), text: Binding(get: { model.todoDraft ?? "" }, set: {
                model.todoDraft = $0
                problem = nil
            }))
            .textFieldStyle(.plain).font(.system(size: 11))
            .focused($focused)
            .padding(.horizontal, 7).frame(height: height)
            .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 7))
            .onSubmit { save() }
            .onExitCommand { model.todoDraft = nil }
            .accessibilityLabel(L("Aggiungi un promemoria per oggi", "Add a reminder for today"))
            if let problem { Text(problem).font(.system(size: 10)).foregroundStyle(overdueColor).lineLimit(1).help(problem) }
        }
        .onAppear { if focuses { focused = true } }
        .onChange(of: focused) { _, now in
            if !now, (model.todoDraft ?? "").isEmpty { model.todoDraft = nil }
        }
    }

    private func save() {
        guard let text = model.todoDraft, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            model.todoDraft = nil
            return
        }
        // What was written stays in the field if Reminders refuses it.
        if tasks.add(text, due: Date(), allDay: true) { model.todoDraft = nil } else { problem = tasks.problem }
    }
}

/// The round button of a medium tile: opens the field in place of the list, or closes it.
struct TodoAddButton: View {
    @ObservedObject var model: Model
    var body: some View {
        if model.todoDraft == nil {
            TileButton(symbol: "plus", help: L("Aggiungi un promemoria per oggi", "Add a reminder for today")) { model.todoDraft = "" }
        } else {
            TileButton(symbol: "xmark", help: L("Annulla", "Cancel")) { model.todoDraft = nil }
        }
    }
}
