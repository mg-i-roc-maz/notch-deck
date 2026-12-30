import AppKit
import SwiftUI

/// The first tile, Today: a Health reminder waiting or the next meeting, then the ones after it. Once they are over, a word to unwind.
/// Large until another size is chosen.
struct EventTile: View {
    let model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings
    @ObservedObject var agenda: Agenda
    @ObservedObject var health: Health
    @ObservedObject var preparation: Preparation
    /// What it has room for, which can be more than the size chosen.
    let size: TileSize
    @State private var hovering = false
    @State private var pulled = false
    private let ink = Color(red: 0.09, green: 0.27, blue: 0.58)

    private struct Act {
        let title: String
        let symbol: String
        var main = false
        /// The symbol next to the words, for the button that prepares the meeting.
        var marked = false
        /// Only the symbol, beside a main button in a medium tile.
        var round = false
        let run: () -> Void
    }

    private struct Face {
        let top: String
        let title: String
        let detail: String
        var beat: Color?
        var acts: [Act] = []
        var opens: Module?
        /// The meetings after the one shown.
        var later: [Item] = []
        /// The meeting shown is the last of the day.
        var last = false
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            tile(face(context.date))
        }
    }

    private func tile(_ face: Face) -> some View {
        let open = face.opens.flatMap { settings.isOn($0) ? $0 : nil }
        let short = settings.hideWidgetHeaders && !size.tall
        let active = (hovering || pulled) && !dashboard.editing
        let selected = dashboard.editing && dashboard.selection == .event
        return HStack(spacing: 24) {
            text(face, open: open, short: short)
            if size == .extra, !face.later.isEmpty {
                MeetingLines(items: face.later, room: settings.hideWidgetHeaders ? 4 : 6, prepare: { preparation.open($0) }, prepared: { preparation.prepared($0) }).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.trailing, 40)
            } else if size == .extra, face.last {
                Text(L("Nessun altro evento oggi", "Nothing else today")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TileSurface(fill: dashboard.current.solid == true ? RGB(0x1f5fc4).color : nil, lit: active && open != nil))
        .overlay { if selected { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.blue, lineWidth: 2) } }
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture {
            if dashboard.editing { dashboard.selection = .event } else if let open { model.module = open }
        }
        .overlay(alignment: .topTrailing) {
            if !dashboard.editing, !short {
                SizeBar(chosen: dashboard.size(nil), shown: size, title: L("Oggi", "Today"), visible: active) { dashboard.resize(nil, $0) }
            }
        }
        .overlay(alignment: .trailing) {
            if !dashboard.editing { EdgeGrip(size: size, chosen: dashboard.size(nil), visible: active, model: model, pulled: $pulled) { dashboard.resize(nil, $0) } }
        }
        .opacity(dashboard.editing && !selected ? 0.7 : 1)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: active)
        .contextMenu { if !dashboard.editing { SizeMenu(chosen: dashboard.size(nil), shown: size) { dashboard.resize(nil, $0) } } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Oggi", "Today"))
    }

    private func text(_ face: Face, open: Module?, short: Bool) -> some View {
        let room = lines(face)
        return VStack(alignment: .leading, spacing: size.tall ? 3 : 1) {
            if !short {
                HStack(spacing: 5) {
                    if let beat = face.beat { NowDot(color: beat, size: 6) }
                    Text(face.top).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
            }
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: size.tall ? 3 : 1) {
                    Text(face.title).font(.system(size: size.tall ? 20 : 14, weight: .semibold)).lineLimit(size.tall && !settings.hideWidgetHeaders && (size == .extra || face.later.isEmpty) ? 2 : 1)
                        .minimumScaleFactor(size == .small ? 0.85 : 1)
                    Text(short ? face.top + " · " + face.detail : face.detail).font(.system(size: size.tall ? 12 : 11))
                        .foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if size == .medium {
                    ForEach(Array(face.acts.prefix(2).enumerated()), id: \.offset) { _, act in
                        if act.round { TileButton(symbol: act.symbol, help: act.title, action: act.run) } else { pill(act) }
                    }
                } else if size == .small, let act = face.acts.first(where: \.main) {
                    TileButton(symbol: act.symbol, help: act.title, ink: ink, action: act.run)
                }
            }
            Spacer(minLength: 0)
            if room > 0 { MeetingLines(items: face.later, room: room) }
            if size.tall, !face.acts.isEmpty {
                let left = size == .large ? face.later.count - room : 0
                HStack(spacing: 8) {
                    ForEach(Array(face.acts.enumerated()), id: \.offset) { _, act in pill(act) }
                    if left > 0 { Text(MeetingLines.more(left)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(1) }
                }
                .padding(.top, room > 0 ? 4 : 0)
            }
        }
        .frame(maxWidth: size == .extra && (!face.later.isEmpty || face.last) ? 260 : .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// How many lines of later meetings a large tile has room for, above its buttons if it has them.
    private func lines(_ face: Face) -> Int {
        guard size == .large, !face.later.isEmpty else { return 0 }
        if settings.hideWidgetHeaders { return face.acts.isEmpty ? 1 : 0 }
        return face.acts.isEmpty ? 3 : 1
    }

    private func pill(_ act: Act) -> some View {
        Button(action: act.run) {
            HStack(spacing: 5) {
                if act.marked { Image(systemName: act.symbol).font(.system(size: 11, weight: .bold)) }
                Text(act.title).lineLimit(1)
            }
            .font(.system(size: 12, weight: .semibold)).fixedSize()
                .foregroundStyle(act.main ? ink : .white)
                .padding(.horizontal, 13).frame(height: 27)
                .background(act.main ? Color.white : Color.white.opacity(0.2), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .disabled(dashboard.editing)
    }

    private func face(_ now: Date) -> Face {
        let meetings = agenda.meetings
        let next = meetings.first
        let left = next?.start?.timeIntervalSince(now) ?? .infinity
        // A meeting about to start comes before a Health reminder, and the reminder before a later one. With its own tile, Health speaks only there.
        if left >= 15 * 60, !dashboard.current.slots.contains(.water), let nudge = health.signal {
            return Face(top: L("Salute", "Health"), title: nudge.title, detail: nudge.detail, beat: Module.health.color, acts: [
                Act(title: L("Fatto", "Done"), symbol: "checkmark", main: true) { health.complete(nudge) },
                Act(title: L("Dopo", "Later"), symbol: "clock") { health.later(nudge) },
            ], opens: .health, later: meetings)
        }
        if let next, let start = next.start {
            let hours = size == .small ? timeText(start) : "\(timeText(start))–\(next.end.map(timeText) ?? "")"
            return Face(top: left <= 0 ? L("Adesso", "Now") : countdown(to: start).capitalizedFirst, title: next.title,
                        detail: hours + (next.location.isEmpty ? "" : " · \(next.location)"), beat: left < 300 ? .red : nil,
                        acts: acts(next, left: left),
                        opens: .calendar, later: Array(meetings.dropFirst()), last: meetings.count == 1)
        }
        if agenda.eventsDenied {
            return Face(top: greeting(now), title: L("Calendario non accessibile", "No access to Calendar"),
                        detail: L("Consenti l'accesso per vedere le riunioni", "Allow it to see your meetings"), opens: .calendar)
        }
        if agenda.unasked(.event), settings.isOn(.calendar) {
            return Face(top: greeting(now), title: L("Vedi qui le riunioni", "See your meetings here"),
                        detail: L("macOS ti chiederà l'accesso al Calendario", "macOS will ask for access to Calendar"),
                        acts: [Act(title: L("Mostra", "Show"), symbol: "calendar", main: true) { agenda.ask(.event) }], opens: .calendar)
        }
        let words = rest(now)
        return Face(top: greeting(now), title: words.title, detail: words.detail, opens: .calendar)
    }

    /// Preparing the meeting counts until ten minutes before, then joining it.
    private func acts(_ item: Item, left: TimeInterval) -> [Act] {
        let done = preparation.prepared(item), late = left <= 600
        let prepare = Act(title: done ? L("Apri scheda", "Open brief") : L("Prepara", "Prepare"), symbol: done ? "checkmark" : "sparkles",
                          main: item.link == nil || !late, marked: true, round: size == .medium && item.link != nil) { preparation.open(item) }
        guard let link = item.link else { return [prepare] }
        let join = Act(title: L("Entra", "Join"), symbol: "video.fill", main: late) { NSWorkspace.shared.open(link) }
        if size == .medium, !late {
            var only = prepare
            only.round = false
            return [only]
        }
        return late && size.tall ? [join, prepare] : [prepare, join]
    }

    /// No more meetings today: a word to unwind, which changes with the day.
    private func rest(_ now: Date) -> (title: String, detail: String) {
        let calendar = Calendar.current
        let small = size == .small
        if calendar.component(.hour, from: now) >= 18 {
            let words = [
                (L("Goditi la serata", "Enjoy your evening"), L("Per oggi hai finito, rilassati", "You're done for today, relax")),
                (L("Stacca la spina", "Time to unplug"), L("Niente più riunioni per oggi", "No more meetings today")),
                (L("Buon riposo", "Have a good rest"), L("Per oggi hai finito", "You're done for today")),
            ]
            let word = words[(calendar.ordinality(of: .day, in: .year, for: now) ?? 0) % words.count]
            return (word.0, small ? L("Per oggi hai finito", "Done for today") : word.1)
        }
        let had = agenda.events.contains { !$0.allDay && $0.start.map(calendar.isDateInToday) == true }
        if small { return (had ? L("Riunioni finite", "No more meetings") : L("Nessuna riunione", "No meetings"), L("La giornata è tua", "The day is yours")) }
        return had ? (L("Nessun'altra riunione", "No more meetings"), L("Il resto della giornata è tuo", "The rest of the day is yours"))
            : (L("Nessuna riunione oggi", "No meetings today"), L("La giornata è tutta tua", "The day is all yours"))
    }

    private func greeting(_ now: Date) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        if hour < 12 { return L("Buongiorno", "Good morning") }
        if hour < 18 { return L("Buon pomeriggio", "Good afternoon") }
        return L("Buonasera", "Good evening")
    }
}

/// The tile's plate: a veil of white with a thin edge, or its own colour.
struct TileSurface: View {
    let fill: Color?
    let lit: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        shape.fill(fill ?? Color.white.opacity(0.075))
            .overlay(shape.fill(Color.white.opacity(lit ? 0.07 : 0)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }
}

/// The icon for the size, in the corner of a tile under the pointer. The sizes open only from it, by pointing at it or with
/// a click, and close when the pointer leaves them: crossing the tile does not bring them up.
struct SizeBar: View {
    let chosen: TileSize
    /// What the tile has room for: outlined when it is more than the size chosen.
    let shown: TileSize
    let title: String
    var sizes = TileSize.allCases
    /// Whether the pointer is on the tile.
    let visible: Bool
    let pick: (TileSize) -> Void
    @State private var open = false

    var body: some View {
        Group {
            if open { choices } else { icon }
        }
        .padding(6)
        .contentShape(Rectangle())
        .onHover { open = $0 }
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .animation(.easeOut(duration: 0.15), value: open)
        .onChange(of: visible) { _, shown in
            if !shown { open = false }
        }
    }

    private var icon: some View {
        Button { open = true } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.black.opacity(0.35), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(title): " + L("Misura", "Size"))
    }

    private var choices: some View {
        HStack(spacing: 0) {
            ForEach(sizes, id: \.self) { size in
                Button { pick(size) } label: {
                    Text(size.letter).font(.system(size: 11, weight: .bold)).foregroundStyle(size == chosen ? .white : .black)
                        .frame(width: 23, height: 20)
                        .background(size == chosen ? Color.blue : .clear, in: Capsule())
                        .overlay { if size == shown, chosen.note(shown: shown) != nil { Capsule().strokeBorder(Color.blue, lineWidth: 1.5) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .help([size.name, size == shown ? chosen.note(shown: shown) : nil].compactMap { $0 }.joined(separator: ". "))
                .accessibilityLabel("\(title): \(size.name)")
                .accessibilityAddTraits(size == chosen ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.white, in: Capsule())
    }
}

/// The same sizes in the menu of the right click.
struct SizeMenu: View {
    let chosen: TileSize
    let shown: TileSize
    var sizes = TileSize.allCases
    let pick: (TileSize) -> Void
    var body: some View {
        Picker(L("Misura", "Size"), selection: Binding(get: { chosen }, set: pick)) {
            ForEach(sizes, id: \.self) { Text("\($0.letter) · \($0.name)").tag($0) }
        }
        .pickerStyle(.inline)
        if let note = chosen.note(shown: shown) { Text(note) }
    }
}

extension TileSize {
    /// Why a tile is bigger than the size chosen; nil when it is not.
    func note(shown: TileSize) -> String? {
        guard shown.step > step else { return nil }
        return L("Ora è \(shown.letter) per riempire lo spazio libero accanto", "Now \(shown.letter), to fill the free space beside it")
    }

    var name: String {
        switch self {
        case .small: return L("Piccola", "Small")
        case .medium: return L("Media", "Medium")
        case .large: return L("Grande", "Large")
        case .extra: return L("Molto grande", "Extra large")
        }
    }
}

/// Keeps the panel open while an edge is pulled, and a little longer: the pull can end outside the panel.
@MainActor
final class PullHold {
    private(set) var on = false
    private var ending: Task<Void, Never>?

    /// A new pull cancels the end of the one before.
    func begin() {
        ending?.cancel()
        on = true
    }

    func end(after delay: Duration = .seconds(2)) {
        ending?.cancel()
        ending = Task {
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { on = false }
        }
    }
}

/// The right edge of a tile: pulled, it goes from S to M, L and XL, and back.
struct EdgeGrip: View {
    /// What the tile shows now, where the pull starts from.
    let size: TileSize
    let chosen: TileSize
    let visible: Bool
    let model: Model
    @Binding var pulled: Bool
    let pick: (TileSize) -> Void

    var body: some View {
        Capsule().fill(Color.white).frame(width: 5, height: 24)
            .opacity(visible ? 1 : 0)
            .frame(width: 11, height: 44)
            .overlay { EdgeHandle(pressed: pull) }
            .modifier(EdgePointer())
            .accessibilityHidden(true)
    }

    /// Follows the mouse from the press to the release. The tile changes size and place under the pointer during the pull, and
    /// its views can be made again: the pull listens to the app's events and keeps what it needs, so it does not depend on them.
    private func pull() {
        let (from, shown, chosen, model, pulled, pick) = (NSEvent.mouseLocation.x, size, chosen, model, $pulled, pick)
        pulled.wrappedValue = true
        model.pull.begin()
        var monitor: Any?
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .leftMouseDown]) { event in
            if event.type == .leftMouseDragged {
                let way = NSEvent.mouseLocation.x - from
                let steps = [26.0, 110, 220].filter { abs(way) >= $0 }.count
                let step = min(max(shown.step + (way < 0 ? -steps : steps), 0), TileSize.allCases.count - 1)
                // Pulled back to where it was taken, it returns as it was.
                pick(steps == 0 ? chosen : TileSize.allCases[step])
                return event
            }
            if let current = monitor { NSEvent.removeMonitor(current) }
            monitor = nil
            pulled.wrappedValue = false
            model.pull.end()
            return event
        }
    }
}

/// Where the edge is pressed: AppKit, so that the press is neither a click on the tile nor a drag of the panel.
private struct EdgeHandle: NSViewRepresentable {
    let pressed: () -> Void

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.pressed = pressed }

    final class Handle: NSView {
        var pressed: () -> Void = {}
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { pressed() }
        override func mouseDragged(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) {}
    }
}

/// The pointer of an edge that can be pulled, where macOS lets a view choose it.
private struct EdgePointer: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.0)
        if #available(macOS 15, *) {
            content.pointerStyle(.frameResize(position: .trailing))
        } else {
            content
        }
        #else
        content
        #endif
    }
}
