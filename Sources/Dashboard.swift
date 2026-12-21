import AppKit
import SwiftUI

enum WidgetKind: String, Codable, CaseIterable, Identifiable {
    case events, reminders, weather, water, limits, dev, screenTime, system, nowPlaying, shelf, pomodoro, note,
         launcher, shortcuts, quickActions, quote, mirror, mail,
         // Saved by earlier versions, which had four fixed slots: still read, no longer offered.
         launcherWide, dayProgress, empty
    var id: String { rawValue }

    /// The tiles offered in Customize.
    static var catalog: [WidgetKind] { allCases.filter { ![.launcherWide, .dayProgress, .empty].contains($0) } }

    var title: String {
        switch self {
        case .events: return L("Calendario", "Calendar")
        case .reminders: return L("Da fare", "To do")
        case .weather: return L("Meteo", "Weather")
        case .water: return L("Acqua", "Water")
        case .limits: return L("Limiti AI", "AI limits")
        case .dev: return L("Sviluppo", "Develop")
        case .screenTime: return L("Tempo schermo", "Screen time")
        case .system: return L("Sistema", "System")
        case .nowPlaying: return L("Musica", "Music")
        case .shelf: return L("Scaffale", "Shelf")
        case .pomodoro: return "Focus"
        case .note: return L("Nota rapida", "Quick note")
        case .launcher, .launcherWide: return L("Lanciatore", "Launcher")
        case .shortcuts: return L("Comandi Rapidi", "Shortcuts")
        case .quickActions: return L("Azioni rapide", "Quick actions")
        case .quote: return L("Citazione", "Quote")
        case .mirror: return L("Specchio", "Mirror")
        case .mail: return "Mail"
        case .dayProgress: return L("Avanzamento giornata", "Day progress")
        case .empty: return L("Vuoto", "Empty")
        }
    }

    /// The small capitals at the top of the tile.
    var label: String {
        switch self {
        case .screenTime: return L("SCHERMO", "SCREEN")
        case .nowPlaying: return L("MUSICA", "MUSIC")
        case .note: return L("NOTA", "NOTE")
        case .shortcuts: return L("COMANDI", "SHORTCUTS")
        case .quickActions: return L("AZIONI", "ACTIONS")
        default: return title.uppercased()
        }
    }

    var icon: String {
        switch self {
        case .events: return "calendar"
        case .reminders: return "checklist"
        case .weather: return "cloud.sun"
        case .water: return "drop.fill"
        case .limits: return "gauge.medium"
        case .dev: return "chevron.left.forwardslash.chevron.right"
        case .screenTime: return "hourglass"
        case .system: return "cpu"
        case .nowPlaying: return "music.note"
        case .shelf: return "tray.and.arrow.down"
        case .pomodoro: return "timer"
        case .note: return "note.text"
        case .launcher, .launcherWide: return "square.grid.3x3.fill"
        case .shortcuts: return "square.stack.3d.up"
        case .quickActions: return "switch.2"
        case .quote: return "quote.opening"
        case .mirror: return "person.crop.square"
        case .mail: return "envelope.fill"
        case .dayProgress: return "sun.max"
        case .empty: return "square.dashed"
        }
    }

    /// The colour of the tile: the colour of the section it comes from, where there is one.
    var tint: Color {
        switch self {
        case .events: return Module.calendar.color
        case .reminders: return Module.todo.color
        case .weather: return .yellow
        case .water: return .cyan
        case .limits: return .orange
        case .dev: return Module.dev.color
        case .screenTime: return Module.screenTime.color
        case .system: return Module.system.color
        case .nowPlaying: return .pink
        case .shelf: return Module.shelf.color
        case .pomodoro: return .orange
        case .note: return Module.notes.color
        case .launcher, .launcherWide: return .blue
        case .shortcuts: return .indigo
        case .quickActions: return .cyan
        case .quote: return .mint
        case .mail: return Color(red: 0.2, green: 0.55, blue: 1)
        case .mirror, .dayProgress, .empty: return .gray
        }
    }

    /// The section the tile's arrow opens.
    var module: Module? {
        switch self {
        case .events: return .calendar
        case .reminders: return .todo
        case .water: return .health
        case .limits, .dev: return .dev
        case .screenTime: return .screenTime
        case .system: return .system
        case .shelf: return .shelf
        case .note: return .notes
        default: return nil
        }
    }
}

/// A set of tiles, chosen by hand or by time of day.
struct Profile: Codable, Identifiable {
    var id = UUID()
    var name: String
    var slots: [WidgetKind]
    var launcher: [String] = []
    var shortcuts: [String] = []
    var auto = false
    var from = 9
    var to = 18
    /// The Internet Account whose calendars show while the profile is on; nil shows every account.
    /// Optional, like the next one, so the profiles saved before them still decode.
    var calendarAccount: String?
    /// The Mail account the Mail tile reads; nil reads every inbox.
    var mailAccount: String?

    func covers(hour: Int) -> Bool { from <= to ? (from..<to).contains(hour) : (hour >= from || hour < to) }
}

@MainActor
final class Dashboard: ObservableObject {
    static let minTiles = 3
    static let maxTiles = 8
    /// The first five are a new profile's tiles; the rest fill an old profile up to five.
    static let defaults: [WidgetKind] = [.weather, .reminders, .water, .limits, .dev, .screenTime, .events, .nowPlaying]

    /// What Customize is changing: a tile, or the place of a new one.
    enum Selection: Equatable { case tile(Int), add }

    @Published var profiles: [Profile] = [] { didSet { save() } }
    @Published var currentID = UUID() { didSet { UserDefaults.standard.set(currentID.uuidString, forKey: "dashboardProfile") } }
    @Published var editing = false { didSet { selection = nil } }
    @Published var selection: Selection?
    private let file = supportFolder.appendingPathComponent("NotchDeck/dashboard.json")
    private var lastAutoHour = -1

    init() {
        let saved = try? JSONDecoder().decode([Profile].self, from: Data(contentsOf: file))
        var loaded = saved ?? [
            Profile(name: L("Lavoro", "Work"), slots: [.weather, .reminders, .water, .limits, .dev], auto: true, from: 9, to: 18),
            Profile(name: L("Personale", "Personal"), slots: [.weather, .nowPlaying, .events, .water, .launcher]),
        ]
        // Profiles from the four-slot dashboard become five tiles or more, once.
        let migrate = saved != nil && !UserDefaults.standard.bool(forKey: "dashboardTiles")
        if migrate { loaded = loaded.map(Self.migrated) }
        UserDefaults.standard.set(true, forKey: "dashboardTiles")
        profiles = loaded
        currentID = UserDefaults.standard.string(forKey: "dashboardProfile").flatMap(UUID.init) ?? profiles[0].id
        if !profiles.contains(where: { $0.id == currentID }) { currentID = profiles[0].id }
        if migrate { save() }
    }

    private static func migrated(_ profile: Profile) -> Profile {
        var copy = profile
        var slots: [WidgetKind] = []
        for kind in profile.slots {
            let tile = kind == .launcherWide ? WidgetKind.launcher : kind
            if tile != .empty, tile != .dayProgress, !slots.contains(tile) { slots.append(tile) }
        }
        for kind in defaults where slots.count < 5 && !slots.contains(kind) { slots.append(kind) }
        copy.slots = Array(slots.prefix(maxTiles))
        return copy
    }

    var current: Profile {
        get { profiles.first { $0.id == currentID } ?? profiles[0] }
        set { if let index = profiles.firstIndex(where: { $0.id == newValue.id }) { profiles[index] = newValue } }
    }

    /// Switches to the profile whose hours include now, once per hour so a manual choice is kept meanwhile.
    func autoSwitch() {
        let hour = Calendar.current.component(.hour, from: Date())
        guard hour != lastAutoHour else { return }
        lastAutoHour = hour
        if let match = profiles.first(where: { $0.auto && $0.covers(hour: hour) }) { currentID = match.id }
    }

    func addProfile() {
        let profile = Profile(name: L("Profilo \(profiles.count + 1)", "Profile \(profiles.count + 1)"), slots: Array(Self.defaults.prefix(5)))
        profiles.append(profile)
        currentID = profile.id
    }

    func deleteCurrent() {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == currentID }
        currentID = profiles[0].id
    }

    /// The tile being changed in Customize.
    var selectedKind: WidgetKind? {
        guard case .tile(let index)? = selection, current.slots.indices.contains(index) else { return nil }
        return current.slots[index]
    }

    var canRemove: Bool { selectedKind != nil && current.slots.count > Self.minTiles }

    /// Puts the tile chosen in the catalogue in the selected place; one already shown swaps places with it.
    func choose(_ kind: WidgetKind) {
        var slots = current.slots
        switch selection {
        case .add?:
            guard !slots.contains(kind), slots.count < Self.maxTiles else { return }
            slots.append(kind)
            current.slots = slots
            selection = .tile(slots.count - 1)
        case .tile(let index)?:
            guard slots.indices.contains(index) else { return }
            if let other = slots.firstIndex(of: kind) { slots.swapAt(index, other) } else { slots[index] = kind }
            current.slots = slots
        case nil:
            break
        }
    }

    /// The tile named by a dragged payload: "tile:water" from the tiles, "kind:water" from the catalogue.
    static func kind(_ payload: String) -> WidgetKind? {
        guard let name = payload.split(separator: ":").last, let kind = WidgetKind(rawValue: String(name)),
              WidgetKind.catalog.contains(kind) else { return nil }
        return kind
    }

    /// A tile let go on the place at `index`, or on the empty place at the end when `index` is nil.
    /// One already shown moves there; a new one is put there, or takes the place when there are already eight.
    @discardableResult func drop(_ payload: String, at index: Int?) -> Bool {
        guard let kind = Self.kind(payload) else { return false }
        var slots = current.slots
        if let from = slots.firstIndex(of: kind) {
            let to = min(index ?? slots.count - 1, slots.count - 1)
            guard from != to else { return false }
            slots.remove(at: from)
            slots.insert(kind, at: to)
        } else if slots.count < Self.maxTiles {
            slots.insert(kind, at: min(index ?? slots.count, slots.count))
        } else if let index, slots.indices.contains(index) {
            slots[index] = kind
        } else {
            return false
        }
        selection = nil
        current.slots = slots
        return true
    }

    /// Takes a tile away, keeping at least three.
    @discardableResult func remove(_ kind: WidgetKind) -> Bool {
        guard current.slots.count > Self.minTiles, let index = current.slots.firstIndex(of: kind) else { return false }
        selection = nil
        current.slots.remove(at: index)
        return true
    }

    func removeSelected() {
        guard canRemove, case .tile(let index)? = selection else { return }
        current.slots.remove(at: index)
        selection = nil
    }

    /// Apps, folders or documents, chosen in a file panel.
    func addToLauncher() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        PanelController.lowered { if panel.runModal() == .OK { current.launcher += panel.urls.map(\.path) } }
    }

    func removeFromLauncher(_ path: String) { current.launcher.removeAll { $0 == path } }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(profiles).write(to: file, options: .atomic)
    }
}

/// The first module: what is happening now, the day on a line, the tiles of the current profile and a few suggestions.
struct DashboardView: View {
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ContextBanner(agenda: model.agenda, health: model.health)
            // Above the tiles, so the details of an event can open over them.
            DayTimeline(agenda: model.agenda, settings: settings).zIndex(1)
            header
            TileGrid(model: model, dashboard: dashboard, settings: settings)
            if dashboard.editing {
                Catalog(dashboard: dashboard)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                Suggestions(model: model, agenda: model.agenda, health: model.health, system: model.system,
                            shelf: model.shelf, settings: settings)
            }
        }
        .background {
            let slots = dashboard.current.slots
            GlassLights(colors: slots.isEmpty ? [] : [slots[0], slots[slots.count / 2], slots[slots.count - 1]].map(\.tint))
                .padding(-16)
                .clipShape(RoundedRectangle(cornerRadius: 28))
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.35), value: dashboard.editing)
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: dashboard.current.slots)
    }

    private var header: some View {
        HStack(spacing: 8) {
            SectionLabel(L("IN EVIDENZA", "AT A GLANCE"))
            Menu {
                ForEach(dashboard.profiles) { profile in
                    Button { dashboard.currentID = profile.id } label: {
                        if profile.id == dashboard.currentID { Label(profile.name, systemImage: "checkmark") } else { Text(profile.name) }
                    }
                }
                Divider()
                Button(L("Nuovo profilo", "New profile")) { dashboard.addProfile() }
                if dashboard.profiles.count > 1 { Button(L("Elimina questo profilo", "Delete this profile")) { dashboard.deleteCurrent() } }
            } label: {
                Label(dashboard.current.name, systemImage: "briefcase").font(.system(size: 11, weight: .semibold))
            }
            .menuStyle(.borderlessButton).fixedSize()
            .tint(.white)
            .padding(.horizontal, 8).padding(.vertical, 3).background(Color.white.opacity(0.12), in: Capsule())
            if dashboard.editing {
                Text(L("trascina per spostare o aggiungere", "drag to move or add")).font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { dashboard.editing.toggle() } label: {
                Label(dashboard.editing ? L("Fine", "Done") : L("Personalizza", "Customize"),
                      systemImage: dashboard.editing ? "checkmark" : "pencil")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(dashboard.editing ? Color.white : Color.primary)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(dashboard.editing ? Color.blue : Color.white.opacity(0.08), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .help(dashboard.editing ? L("Fine", "Done") : L("Scegli le tile", "Choose the tiles"))
        }
    }
}

/// The row at the top: a meeting about to start, a Health reminder waiting, the next meeting, or the day.
private struct ContextBanner: View {
    @ObservedObject var agenda: Agenda
    @ObservedObject var health: Health

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            banner(context.date)
        }
    }

    @ViewBuilder private func banner(_ now: Date) -> some View {
        if let next = agenda.meetings.first, let start = next.start, start.timeIntervalSince(now) < 15 * 60 {
            let left = start.timeIntervalSince(now)
            BannerSlot(key: next.id + (left <= 0 ? "now" : "")) {
                BannerCard(icon: left <= 0 ? "video" : "bell.badge", color: Module.today.color, pulse: left > 0 && left < 300, glass: true,
                           title: left <= 0 ? L("Adesso: ", "Now: ") + next.title : "\(countdown(to: start).capitalizedFirst) · \(next.title)",
                           detail: "\(timeText(start))–\(next.end.map(timeText) ?? "")" + (next.location.isEmpty ? "" : " · \(next.location)")) {
                    if let link = next.link { Chip(title: L("Entra", "Join"), color: Color.white.opacity(0.22)) { NSWorkspace.shared.open(link) } }
                }
            }
        } else if let nudge = health.signal {
            BannerSlot(key: "nudge-" + nudge.rawValue) {
                BannerCard(icon: nudge.icon, color: Module.health.color, pulse: true, glass: true, title: nudge.title, detail: nudge.detail) {
                    Chip(title: L("Fatto", "Done"), color: Module.health.color.opacity(0.5)) { health.complete(nudge) }
                    Chip(title: L("Dopo", "Later")) { health.later(nudge) }
                }
            }
        } else if let next = agenda.meetings.first, let start = next.start {
            BannerSlot(key: "next-" + next.id) {
                BannerCard(icon: "calendar", color: Module.calendar.color, glass: true, title: "\(timeText(start)) · \(next.title)",
                           detail: countdown(to: start).capitalizedFirst + (next.location.isEmpty ? "" : " · \(next.location)")) {
                    EmptyView()
                }
            }
        } else {
            BannerSlot(key: "day") {
                BannerCard(icon: "sun.max", color: Module.today.color, glass: true, title: greeting(now),
                           detail: now.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalizedFirst
                               + " · " + L("nessun altro evento oggi", "nothing else today")) {
                    EmptyView()
                }
            }
        }
    }

    private func greeting(_ now: Date) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        if hour < 12 { return L("Buongiorno", "Good morning") }
        if hour < 18 { return L("Buon pomeriggio", "Good afternoon") }
        return L("Buonasera", "Good evening")
    }
}

/// Today's workday on one line: the time gone, the events in their colours and a marker for now.
private struct DayTimeline: View {
    @ObservedObject var agenda: Agenda
    @ObservedObject var settings: Settings
    /// The event under the pointer, whose details open below the bar.
    @State private var hovered: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// An event and its row: events that overlap share the height of the bar, one row each.
    struct Placed: Identifiable {
        let item: Item
        let lane: Int
        let lanes: Int
        var id: String { item.id }
    }

    private static let gap: CGFloat = 3
    private static let cardWidth: CGFloat = 270

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let calendar = Calendar.current
            let from = min(settings.workStart, 23)
            let to = min(max(settings.workEnd, from + 1), 24)
            let start = calendar.startOfDay(for: context.date).addingTimeInterval(Double(from) * 3600)
            let total = Double(to - from) * 3600
            let items = agenda.events.filter { item in !item.allDay && item.start.map { calendar.isDateInToday($0) } == true }
            let placed = Self.place(items)
            // The bar grows with the overlaps, up to three rows high; more rows share that height.
            let rows = min(placed.map(\.lanes).max() ?? 1, 3)
            let inner: CGFloat = rows == 1 ? 24 : CGFloat(rows) * 18 + CGFloat(rows - 1) * Self.gap
            let bar = inner + 10
            let hours = Array(stride(from: from, through: to, by: to - from > 8 ? 2 : 1))
            GeometryReader { space in
                let width = space.size.width
                let x: (Date) -> CGFloat = { date in CGFloat(min(max(date.timeIntervalSince(start) / total, 0), 1)) * width }
                let nowShown = context.date > start && context.date < start.addingTimeInterval(total)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.045))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
                        .frame(width: width, height: bar)
                    // The hours already gone, filled up to now.
                    UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12)
                        .fill(LinearGradient(colors: [Module.day.color.opacity(0.06), Module.day.color.opacity(0.3)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: x(context.date), height: bar)
                    ForEach(hours, id: \.self) { hour in
                        Rectangle().fill(Color.white.opacity(0.06)).frame(width: 1, height: inner)
                            .offset(x: width * CGFloat(hour - from) / CGFloat(to - from), y: 5)
                    }
                    ForEach(placed) { place in
                        let item = place.item
                        let left = x(item.start ?? start)
                        let right = x(item.end ?? item.start ?? start)
                        let height = (inner - CGFloat(place.lanes - 1) * Self.gap) / CGFloat(place.lanes)
                        if right - left > 3 {
                            EventChip(item: item, width: max(right - left - 2, 4), height: height, on: hovered == item.id)
                                .offset(x: left + 1, y: 5 + CGFloat(place.lane) * (height + Self.gap))
                                .onHover { inside in
                                    if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
                                }
                        }
                    }
                    if nowShown {
                        Capsule().fill(Color.white).frame(width: 2, height: bar + 8).offset(x: x(context.date) - 1, y: -4)
                            .shadow(color: .white.opacity(0.8), radius: 4)
                        Text(timeText(context.date)).font(.system(size: 9, weight: .heavy)).monospacedDigit()
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.white, in: Capsule())
                            .fixedSize()
                            .position(x: min(max(x(context.date), 18), width - 18), y: -10)
                    }
                    ForEach(hours, id: \.self) { hour in
                        Text("\(hour)").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                            .position(x: min(max(width * CGFloat(hour - from) / CGFloat(to - from), 6), width - 6), y: bar + 9)
                    }
                    if let place = placed.first(where: { $0.id == hovered }), let begin = place.item.start {
                        let middle = (x(begin) + x(place.item.end ?? begin)) / 2
                        EventCard(item: place.item, now: context.date)
                            .frame(width: Self.cardWidth)
                            .offset(x: min(max(middle - Self.cardWidth / 2, 0), max(width - Self.cardWidth, 0)), y: bar + 22)
                            .allowsHitTesting(false)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                    }
                }
                .animation(reduceMotion ? nil : .spring(duration: 0.25), value: hovered)
            }
            .frame(height: bar + 16)
            .animation(reduceMotion ? nil : .spring(duration: 0.3), value: rows)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Giornata: \(items.count) eventi oggi", "Day: \(items.count) events today"))
        }
    }

    /// Puts each event in the first row free at its start. Events that overlap, directly or through another,
    /// form a group, and every event of a group takes the group's number of rows, so the rest stay full height.
    static func place(_ items: [Item]) -> [Placed] {
        var placed: [Placed] = []
        var group: [(item: Item, lane: Int)] = []
        var laneEnds: [Date] = []
        var groupEnd = Date.distantPast
        func close() {
            placed += group.map { Placed(item: $0.item, lane: $0.lane, lanes: max(laneEnds.count, 1)) }
            group = []
            laneEnds = []
        }
        for item in items.sorted(by: { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }) {
            let begin = item.start ?? .distantPast
            let finish = max(item.end ?? begin, begin)
            if !group.isEmpty, begin >= groupEnd { close() }
            let lane = laneEnds.firstIndex { $0 <= begin } ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(finish) } else { laneEnds[lane] = finish }
            group.append((item, lane))
            groupEnd = group.count == 1 ? finish : max(groupEnd, finish)
        }
        close()
        return placed
    }
}

/// An event on the day's bar: its colour as a stripe on the left, a soft wash, the title and, with room, the time.
private struct EventChip: View {
    let item: Item
    let width: CGFloat
    let height: CGFloat
    let on: Bool

    var body: some View {
        let radius: CGFloat = height < 16 ? 4 : 7
        HStack(spacing: 5) {
            Rectangle().fill(item.color).frame(width: 3)
            Text(item.title).font(.system(size: height < 16 ? 9 : 10, weight: .bold)).foregroundStyle(.white).lineLimit(1)
            if width > 150, height >= 16, let start = item.start {
                Text("\(timeText(start))–\(timeText(item.end ?? start))").font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7)).lineLimit(1).fixedSize()
            }
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .leading)
        .background(LinearGradient(colors: [item.color.opacity(on ? 0.55 : 0.4), item.color.opacity(0.15)],
                                   startPoint: .leading, endPoint: .trailing))
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(on ? Color.white.opacity(0.6) : item.color.opacity(0.45), lineWidth: 1))
        .shadow(color: item.color.opacity(on ? 0.5 : 0), radius: 8, y: 3)
        .contentShape(Rectangle())
        .help("\(item.start.map(timeText) ?? "")–\(item.end.map(timeText) ?? "") · \(item.title)")
    }
}

/// The details of the event under the pointer: what is happening with it now, then a row with an icon for each fact.
private struct EventCard: View {
    let item: Item
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Circle().fill(item.color).frame(width: 7, height: 7).shadow(color: item.color, radius: 4)
                    Text(status).font(.system(size: 9, weight: .heavy)).tracking(0.5).foregroundStyle(item.color)
                        .lineLimit(1)
                }
                Text(item.title).font(.system(size: 14, weight: .heavy)).lineLimit(2)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [item.color.opacity(0.32), item.color.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(alignment: .leading, spacing: 7) {
                if let start = item.start {
                    row("clock", L("Orario", "Time"), "\(timeText(start)) – \(timeText(item.end ?? start))")
                    row("timer", L("Durata", "Duration"), duration(from: start, to: item.end ?? start))
                }
                if !item.organizer.isEmpty { row("person", L("Organizzatore", "Organizer"), item.organizer) }
                row("calendar", L("Calendario", "Calendar"), item.calendar)
                if item.attendees > 0 { row("person.2", L("Invitati", "Invited"), L("\(item.attendees) persone", "\(item.attendees) people")) }
                if !item.location.isEmpty { row("mappin.and.ellipse", L("Luogo", "Place"), item.location) }
                if let host = item.link?.host { row("video", L("Video", "Video"), host.replacingOccurrences(of: "www.", with: "")) }
            }
            .padding(12)
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .background(Color(white: 0.11).opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 18, y: 10)
        .environment(\.colorScheme, .dark)
    }

    private var status: String {
        guard let start = item.start else { return "" }
        let end = item.end ?? start
        let minutes = { (date: Date) in max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up))) }
        if now >= end { return L("CONCLUSO", "ENDED") }
        if now >= start { return L("IN CORSO · FINISCE TRA \(minutes(end)) MIN", "NOW · ENDS IN \(minutes(end)) MIN") }
        return countdown(to: start).uppercased()
    }

    private func duration(from start: Date, to end: Date) -> String {
        let minutes = Int((end.timeIntervalSince(start) / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    private func row(_ symbol: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).frame(width: 14)
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
            Text(value).font(.system(size: 11, weight: .semibold)).lineLimit(1)
        }
    }
}

/// One row of tiles up to five, two rows from six to eight.
private struct TileGrid: View {
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings

    var body: some View {
        let slots = dashboard.current.slots
        let adding = dashboard.editing && slots.count < Dashboard.maxTiles
        let count = slots.count + (adding ? 1 : 0)
        let twoRows = count > 5
        let columns = twoRows ? (count + 1) / 2 : max(count, 1)
        let height: CGFloat = twoRows ? 152 : 174
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
            ForEach(Array(slots.enumerated()), id: \.element) { index, kind in
                TileCard(kind: kind, index: index, compact: twoRows, model: model, dashboard: dashboard, settings: settings)
                    .frame(height: height)
                    .arrive(index)
            }
            if adding { AddTile(dashboard: dashboard).frame(height: height) }
        }
    }
}

/// A tile: a coloured badge and its name, its content, and a large button at the bottom. The whole tile opens its section.
/// In Customize it wobbles, can be dragged to another place, and takes the tiles let go on it.
private struct TileCard: View {
    let kind: WidgetKind
    let index: Int
    let compact: Bool
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings
    @State private var hovering = false
    @State private var targeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: Bool { dashboard.editing && dashboard.selection == .tile(index) }
    private var opens: Module? { kind.module.flatMap { settings.isOn($0) ? $0 : nil } }
    private var lit: Bool { hovering && !dashboard.editing }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !settings.hideWidgetHeaders {
                HStack(spacing: 6) {
                    Image(systemName: kind.icon).font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(kind.tint.gradient, in: RoundedRectangle(cornerRadius: 5))
                    Text(kind.label).font(.system(size: 10, weight: .heavy)).tracking(0.6).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            TileContent(kind: kind, compact: compact, model: model, dashboard: dashboard)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .allowsHitTesting(!dashboard.editing)
            TileButtons(kind: kind, opens: opens, model: model, media: model.media, focus: model.focus)
                .allowsHitTesting(!dashboard.editing)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Glass: a pale veil over the coloured lights behind the tiles, a light edge and a highlight at the top.
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(lit ? 0.11 : 0.07))
                RoundedRectangle(cornerRadius: 18).fill(LinearGradient(colors: [.white.opacity(0.07), .clear], startPoint: .top, endPoint: .center))
            }
            .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(lit ? 0.22 : 0.13), lineWidth: 1)
        }
        .overlay {
            if selected || targeted {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(targeted ? Color.white : Color.blue, style: StrokeStyle(lineWidth: 2, dash: targeted ? [6, 4] : []))
            }
        }
        .overlay(alignment: .topTrailing) { if dashboard.editing { editBadges } }
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .onTapGesture {
            if dashboard.editing { dashboard.selection = .tile(index) } else if let opens { model.module = opens }
        }
        .modifier(Wobble(active: dashboard.editing && !selected && !targeted && !reduceMotion, seed: index))
        .scaleEffect(targeted ? 1.03 : 1)
        .offset(y: lit && !reduceMotion ? -2 : 0)
        .animation(.spring(duration: 0.25), value: hovering)
        .animation(.spring(duration: 0.25), value: targeted)
        .onHover { hovering = $0 }
        .modifier(TileDrop(enabled: dashboard.editing, targeted: $targeted) { dashboard.drop($0, at: index) })
        .modifier(TileDrag(enabled: dashboard.editing, payload: "tile:" + kind.rawValue, kind: kind))
        .help(dashboard.editing ? "" : opens.map { L("Apri \($0.title)", "Open \($0.title)") } ?? "")
        .accessibilityAddTraits(dashboard.editing || opens != nil ? .isButton : [])
        .accessibilityHint(dashboard.editing ? L("Trascinala per spostarla, o toccala per cambiarla", "Drag it to move it, or tap it to change it") : "")
    }

    /// In Customize: the grip to drag the tile, and the button that takes it away.
    private var editBadges: some View {
        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                .frame(width: 18, height: 18)
            if dashboard.current.slots.count > Dashboard.minTiles {
                Button { dashboard.remove(kind) } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Color.black.opacity(0.55), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PressStyle())
                .help(L("Togli \(kind.title)", "Remove \(kind.title)"))
                .accessibilityLabel(L("Togli \(kind.title)", "Remove \(kind.title)"))
            }
        }
        .padding(6)
    }
}

/// The buttons at the bottom of a tile: a wide «Open ›» and, where the tile has one, a square key for its quick action.
/// A tile with nothing to open (Focus) gets its action as the wide button instead.
private struct TileButtons: View {
    let kind: WidgetKind
    let opens: Module?
    @ObservedObject var model: Model
    @ObservedObject var media: Media
    @ObservedObject var focus: FocusTimer

    private struct Act {
        let title: String
        let symbol: String
        let run: () -> Void
    }

    /// What «Open» does: the tile's section, or the app it shows.
    private var open: (() -> Void)? {
        if let opens { let model = self.model; return { model.module = opens } }
        switch kind {
        case .weather: return { openApp("com.apple.weather") }
        case .nowPlaying:
            guard media.track != nil else { return nil }
            let media = self.media
            return { media.openPlayer() }
        case .mail:
            let mail = model.mail
            return { mail.open() }
        default: return nil
        }
    }

    private var quick: Act? {
        let model = self.model, media = self.media, focus = self.focus
        switch kind {
        case .weather: return Act(title: L("Aggiorna", "Refresh"), symbol: "arrow.clockwise") { model.weather.refresh() }
        case .water: return Act(title: L("+1 bicchiere", "+1 glass"), symbol: "plus") { model.health.water(1) }
        case .nowPlaying:
            guard let track = media.track else { return nil }
            if track.playing { return Act(title: L("Pausa", "Pause"), symbol: "pause.fill") { media.command(.toggle) } }
            return Act(title: L("Riproduci", "Play"), symbol: "play.fill") { media.command(.toggle) }
        case .pomodoro:
            if focus.running { return Act(title: L("Pausa", "Pause"), symbol: "pause.fill") { focus.toggle() } }
            return Act(title: L("Avvia", "Start"), symbol: "play.fill") { focus.toggle() }
        default: return nil
        }
    }

    var body: some View {
        let quick = self.quick
        HStack(spacing: 6) {
            if let open {
                GlassKey(help: L("Apri", "Open") + " \(kind.title)", action: open) {
                    HStack(spacing: 4) {
                        Text(L("Apri", "Open"))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .heavy))
                    }
                }
                if let quick {
                    GlassKey(help: quick.title, action: quick.run) { Image(systemName: quick.symbol) }.frame(width: 34)
                }
            } else if let quick {
                GlassKey(help: quick.title, action: quick.run) {
                    Label(quick.title, systemImage: quick.symbol).lineLimit(1)
                }
                if kind == .pomodoro {
                    let focus = self.focus
                    GlassKey(help: L("Azzera", "Reset"), action: { focus.reset() }) { Image(systemName: "arrow.counterclockwise") }
                        .frame(width: 34)
                }
            }
        }
    }
}

/// A glass key at the bottom of a tile: lighter under the pointer.
private struct GlassKey<Content: View>: View {
    let help: String
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content
                .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 28)
                .background(Color.white.opacity(hovering ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(hovering ? 0.3 : 0.16), lineWidth: 1) }
                .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Opens an app by its bundle identifier, if it is installed.
@MainActor private func openApp(_ bundle: String) {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
}

/// Soft coloured lights behind the glass tiles, in the colours of the tiles shown.
private struct GlassLights: View {
    let colors: [Color]

    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            ZStack {
                ForEach(Array(colors.enumerated()), id: \.offset) { index, color in
                    Ellipse().fill(color.opacity(0.32))
                        .frame(width: width * 0.34, height: 130)
                        .position(x: width * (0.15 + 0.7 * CGFloat(index) / CGFloat(max(colors.count - 1, 1))), y: space.size.height * 0.58)
                }
                Ellipse().fill(Color.blue.opacity(0.22)).frame(width: width * 0.36, height: 90).position(x: width * 0.74, y: 30)
            }
            .blur(radius: 44)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// What can be dragged in Customize: a tile, or a tile of the catalogue. The payload says which and what.
private struct TileDrag: ViewModifier {
    let enabled: Bool
    let payload: String
    let kind: WidgetKind

    func body(content: Content) -> some View {
        if enabled {
            content.draggable(payload) {
                Label(kind.title, systemImage: kind.icon).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(kind.tint.gradient, in: RoundedRectangle(cornerRadius: 10))
            }
        } else {
            content
        }
    }
}

/// Where a dragged tile can be let go in Customize.
private struct TileDrop: ViewModifier {
    let enabled: Bool
    @Binding var targeted: Bool
    let perform: (String) -> Bool

    func body(content: Content) -> some View {
        if enabled {
            content.dropDestination(for: String.self) { items, _ in
                items.first.map(perform) ?? false
            } isTargeted: { targeted = $0 }
        } else {
            content
        }
    }
}

/// The small rocking of the tiles while they can be changed.
private struct Wobble: ViewModifier {
    let active: Bool
    let seed: Int
    @State private var tilt = false

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(active ? (tilt ? 0.8 : -0.8) : 0))
            .onAppear { if active { start() } }
            .onChange(of: active) { _, on in
                if on {
                    start()
                } else {
                    var still = Transaction(animation: nil)
                    still.disablesAnimations = true
                    withTransaction(still) { tilt = false }
                }
            }
    }

    private func start() {
        tilt = false
        withAnimation(.easeInOut(duration: 0.15).repeatForever(autoreverses: true).delay(Double(seed % 4) * 0.04)) { tilt = true }
    }
}

/// The empty place for one more tile, in Customize: tap it and pick in the catalogue, or drop a tile on it.
private struct AddTile: View {
    @ObservedObject var dashboard: Dashboard
    @State private var targeted = false

    var body: some View {
        let on = dashboard.selection == .add || targeted
        Button { dashboard.selection = .add } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 18, weight: .semibold))
                Text(L("Aggiungi o\ntrascina qui", "Add, or\ndrop a tile here")).font(.system(size: 12, weight: .semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(on ? Color.white : Color.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(targeted ? 0.1 : 0.03), in: RoundedRectangle(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(on ? Color.white : Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(PressStyle())
        .dropDestination(for: String.self) { items, _ in
            items.first.map { dashboard.drop($0, at: nil) } ?? false
        } isTargeted: { targeted = $0 }
        .accessibilityLabel(L("Aggiungi una tile", "Add a tile"))
    }
}

/// Every tile, in Customize: drag one where it should go, or pick a place and tap one. A tile dropped here is taken away.
private struct Catalog: View {
    @ObservedObject var dashboard: Dashboard
    @State private var targeted = false

    var body: some View {
        let slots = dashboard.current.slots
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(hint).font(.system(size: 11)).foregroundStyle(targeted ? Color.red : Color.secondary).lineLimit(1)
                Spacer(minLength: 4)
                Text(L("\(slots.count) di \(Dashboard.maxTiles)", "\(slots.count) of \(Dashboard.maxTiles)"))
                    .font(.system(size: 11, weight: .bold)).monospacedDigit()
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.white.opacity(0.08), in: Capsule())
                if dashboard.canRemove {
                    Button { dashboard.removeSelected() } label: {
                        Text(L("Rimuovi tile", "Remove tile")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.red)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color.red.opacity(0.15), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(WidgetKind.catalog) { kind in
                    let shown = slots.contains(kind)
                    HStack(spacing: 6) {
                        Image(systemName: kind.icon).font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(kind.tint.gradient, in: RoundedRectangle(cornerRadius: 5))
                        Text(kind.title).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 32)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.12), lineWidth: 1) }
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                    .onTapGesture { dashboard.choose(kind) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .opacity(shown ? 0.4 : 1)
                    .modifier(TileDrag(enabled: true, payload: "kind:" + kind.rawValue, kind: kind))
                    .help(shown ? L("\(kind.title): già tra le tile", "\(kind.title): already shown") : kind.title)
                }
            }
        }
        .padding(10)
        .background((targeted ? Color.red.opacity(0.12) : Color.white.opacity(0.04)), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(targeted ? Color.red.opacity(0.7) : Color.white.opacity(0.14), style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: [4, 3]))
        }
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first, item.hasPrefix("tile:"), let kind = Dashboard.kind(item) else { return false }
            return dashboard.remove(kind)
        } isTargeted: { targeted = $0 }
        .animation(.easeOut(duration: 0.15), value: targeted)
    }

    private var hint: String {
        if targeted { return L("Rilascia per togliere la tile", "Let go to remove the tile") }
        if dashboard.selection == .add { return L("Scegli la tile da aggiungere", "Choose the tile to add") }
        if let kind = dashboard.selectedKind {
            return L("Sostituisci «\(kind.title)» con… (quelle già mostrate si scambiano)",
                     "Replace “\(kind.title)” with… (tiles already shown swap places)")
        }
        return L("Trascina una tile dove vuoi · sposta quelle sopra · trascinala qui per toglierla",
                 "Drag a tile where you want it · move the ones above · drop one here to remove it")
    }
}

/// A few things worth doing now, each with its button.
private struct Suggestions: View {
    @ObservedObject var model: Model
    @ObservedObject var agenda: Agenda
    @ObservedObject var health: Health
    @ObservedObject var system: SystemStats
    @ObservedObject var shelf: Shelf
    @ObservedObject var settings: Settings

    private struct Hint: Identifiable {
        let id: String
        let color: Color
        let text: String
        let action: String
        let run: () -> Void
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let list = hints(context.date)
            if !list.isEmpty {
                HStack(spacing: 6) {
                    ForEach(list) { hint in
                        Button(action: hint.run) {
                            HStack(spacing: 7) {
                                Circle().fill(hint.color).frame(width: 7, height: 7)
                                Text(hint.text).foregroundStyle(.primary)
                                Text(hint.action + " ›").fontWeight(.bold).foregroundStyle(hint.color)
                            }
                            .font(.system(size: 12)).lineLimit(1)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.white.opacity(0.08), in: Capsule())
                            .overlay { Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(PressStyle())
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func hints(_ now: Date) -> [Hint] {
        var list: [Hint] = []
        let overdue = agenda.reminders.filter(\.overdue).count
        if overdue > 0, settings.isOn(.todo) {
            list.append(Hint(id: "todo", color: Module.todo.color,
                             text: overdue == 1 ? L("1 promemoria scaduto", "1 overdue reminder") : L("\(overdue) promemoria scaduti", "\(overdue) overdue reminders"),
                             action: L("Rivedi", "Review")) { model.module = .todo })
        }
        let sitting = now.timeIntervalSince(health.lastBreak)
        if settings.isOn(.health), health.activity == nil, sitting >= 3600 {
            list.append(Hint(id: "break", color: Module.health.color,
                             text: L("Senza pausa da \(durationText(sitting))", "No break for \(durationText(sitting))"),
                             action: L("Muoviti", "Move")) { health.start(.move) })
        }
        if settings.isOn(.system), system.disk >= 85 {
            list.append(Hint(id: "disk", color: Module.system.color,
                             text: L("Disco al \(Int(system.disk))%", "Disk at \(Int(system.disk))%"),
                             action: L("Libera", "Free up")) { model.module = .system })
        }
        if settings.isOn(.shelf), !shelf.files.isEmpty {
            let count = shelf.files.count
            list.append(Hint(id: "shelf", color: Module.shelf.color,
                             text: count == 1 ? L("1 file sullo scaffale", "1 file on the shelf") : L("\(count) file sullo scaffale", "\(count) files on the shelf"),
                             action: L("Apri", "Open")) { model.module = .shelf })
        }
        return Array(list.prefix(3))
    }
}

/// The content of one tile. `compact` when the tiles are on two rows, so a little lower.
private struct TileContent: View {
    let kind: WidgetKind
    let compact: Bool
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard

    var body: some View {
        switch kind {
        case .events: EventsTile(agenda: model.agenda, compact: compact)
        case .reminders: TodoTile(agenda: model.agenda, tasks: model.tasks, compact: compact)
        case .weather: WeatherTile(weather: model.weather, compact: compact)
        case .water: WaterTile(health: model.health, settings: model.settings)
        case .limits: LimitsTile(limits: model.limits)
        case .dev: DevTile(vpn: model.vpn, hosts: model.hosts, terminals: model.terminals, compact: compact)
        case .screenTime: ScreenTimeTile(screenTime: model.screenTime, compact: compact)
        case .system: SystemTile(system: model.system)
        case .nowPlaying: MusicTile(media: model.media, compact: compact)
        case .shelf: ShelfTile(shelf: model.shelf)
        case .pomodoro: FocusTile(focus: model.focus)
        case .note: NoteTile(model: model)
        case .launcher, .launcherWide: LauncherWidget(dashboard: dashboard)
        case .shortcuts: ShortcutsWidget(dashboard: dashboard)
        case .quickActions: QuickActionsWidget(actions: model.quickActions).scaleEffect(0.8, anchor: .topLeading)
        case .quote: QuoteWidget()
        case .mirror: MirrorView().clipShape(RoundedRectangle(cornerRadius: 10))
        case .mail: MailTile(mail: model.mail, compact: compact)
        case .dayProgress, .empty: Color.clear
        }
    }
}

/// The large figure of a tile.
private struct Figure: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 28, weight: .bold)).tracking(-0.6).lineLimit(1).minimumScaleFactor(0.6)
    }
}

private struct Small: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2) }
}

private struct DotRow: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.system(size: 11, weight: .semibold)).lineLimit(1)
        }
    }
}

private struct MiniBar: View {
    let label: String
    let percent: Double?
    let color: Color
    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(label)
                Spacer(minLength: 2)
                Text(percent.map { "\(Int($0.rounded()))%" } ?? "–").monospacedDigit()
            }
            .font(.system(size: 10)).foregroundStyle(.secondary)
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(color).frame(width: space.size.width * min(max(percent ?? 0, 0), 100) / 100)
                }
            }
            .frame(height: 5)
        }
    }
}

/// A limit as a ring that fills up, with the percentage inside.
private struct LimitRing: View {
    let label: String
    let percent: Double?
    let color: Color
    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.14), lineWidth: 4)
                Circle().trim(from: 0, to: min(max((percent ?? 0) / 100, 0), 1))
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(percent.map { "\(Int($0.rounded()))" } ?? "–").font(.system(size: 9, weight: .bold)).monospacedDigit()
            }
            .frame(width: 30, height: 30)
            Text(label).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(percent.map { "\(Int($0.rounded()))%" } ?? "–")")
    }
}

private struct EventsTile: View {
    @ObservedObject var agenda: Agenda
    let compact: Bool
    var body: some View {
        let left = agenda.meetings
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Figure(text: "\(left.count)")
                Small(L("oggi", "today"))
            }
            Spacer(minLength: 0)
            if left.isEmpty { Small(L("Nient'altro oggi", "Nothing else today")) }
            ForEach(left.prefix(compact ? 2 : 3)) { item in
                DotRow(color: item.color, text: "\(timeText(item.start ?? Date())) \(item.title)")
            }
        }
    }
}

/// Today's reminders (the overdue ones first, in red), a line, then tomorrow's.
private struct TodoTile: View {
    @ObservedObject var agenda: Agenda
    let tasks: Tasks
    let compact: Bool
    var body: some View {
        let calendar = Calendar.current
        let open = agenda.reminders.filter { !$0.done }.sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
        let today = open.filter { item in item.overdue || item.start.map(calendar.isDateInToday) ?? false }
        let tomorrow = open.filter { item in !item.overdue && (item.start.map(calendar.isDateInTomorrow) ?? false) }
        // The rows that fit: today takes what it needs, leaving at least one row to tomorrow.
        let rows = compact ? 2 : 3
        let todayRows = min(max(today.count, 1), rows - 1)
        let tomorrowRows = max(1, rows - todayRows)
        VStack(alignment: .leading, spacing: 3) {
            section(L("OGGI", "TODAY"), today, rows: todayRows, empty: L("Niente per oggi", "Nothing for today"))
            Divider().overlay(Color.white.opacity(0.25)).padding(.vertical, 1)
            section(L("DOMANI", "TOMORROW"), tomorrow, rows: tomorrowRows, empty: L("Niente per domani", "Nothing for tomorrow"))
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func section(_ title: String, _ items: [Item], rows: Int, empty: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 9, weight: .heavy)).tracking(0.5).foregroundStyle(.secondary)
            Text("\(items.count)").font(.system(size: 9, weight: .heavy)).monospacedDigit()
                .foregroundStyle(items.contains(where: \.overdue) ? Color.orange : Color.secondary)
            Spacer(minLength: 0)
            if items.count > rows { Text("+\(items.count - rows)").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary) }
        }
        if items.isEmpty { Small(empty).lineLimit(1) }
        ForEach(items.prefix(rows)) { item in
            Button { tasks.toggle(item) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "circle").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(item.overdue ? Color.red : Color.orange)
                    Text(item.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Completa", "Complete"))
        }
    }
}

/// Unread mail of the profile's account, with the latest senders.
private struct MailTile: View {
    @ObservedObject var mail: Mail
    let compact: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Figure(text: mail.unread.map(String.init) ?? "–")
                Small(L("non lette", "unread"))
            }
            Text(mail.account ?? L("Tutte le caselle", "All inboxes")).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if !mail.running {
                Small(L("Mail è chiusa", "Mail is closed"))
            } else if mail.unread == nil && mail.reading {
                Small(L("Lettura…", "Reading…"))
            } else if mail.unread == nil {
                Small(L("Account non letto: controlla Impostazioni", "Account not read: check Settings"))
            } else if mail.messages.isEmpty {
                Small(L("Nessun messaggio da leggere", "Nothing to read"))
            }
            ForEach(mail.messages.prefix(compact ? 1 : 2)) { message in
                HStack(spacing: 5) {
                    Text(message.sender).font(.system(size: 11, weight: .semibold)).lineLimit(1).layoutPriority(1)
                    Text(message.subject).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

private struct WeatherTile: View {
    @ObservedObject var weather: Weather
    let compact: Bool
    var body: some View {
        if let now = weather.now {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 4) {
                    Figure(text: "\(Int(now.temperature.rounded()))°")
                    Spacer(minLength: 0)
                    Image(systemName: now.symbol).symbolRenderingMode(.multicolor).font(.system(size: 24))
                }
                Small(now.text)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Label("\(Int(now.high.rounded()))°", systemImage: "arrow.up")
                    Label("\(Int(now.low.rounded()))°", systemImage: "arrow.down")
                }
                .font(.system(size: 11, weight: .semibold))
                if !compact { Text(weather.place).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
            }
        } else {
            Small(weather.problem ?? L("Caricamento…", "Loading…"))
        }
    }
}

private struct WaterTile: View {
    @ObservedObject var health: Health
    @ObservedObject var settings: Settings
    var body: some View {
        let done = health.today.water
        let goal = max(settings.waterGoal, 1)
        let drops = min(goal, 8)
        let full = goal <= 8 ? done : Int(Double(done) / Double(goal) * 8)
        VStack(alignment: .leading, spacing: 4) {
            Figure(text: "\(done)/\(goal)")
            Spacer(minLength: 0)
            Button { health.water(1) } label: {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 3) {
                    ForEach(0..<drops, id: \.self) { index in
                        Image(systemName: "drop.fill").font(.system(size: 13))
                            .foregroundStyle(index < full ? Color(red: 0.75, green: 0.94, blue: 1) : Color.white.opacity(0.18))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .help(L("+1 bicchiere", "+1 glass"))
            .accessibilityLabel(L("Aggiungi un bicchiere d'acqua", "Add a glass of water"))
            .contextMenu { Button(L("Togli un bicchiere", "Remove a glass")) { health.water(-1) } }
        }
    }
}

private struct LimitsTile: View {
    @ObservedObject var limits: Limits
    var body: some View {
        let claude = limits.claude.limits.first
        let codex = limits.codex.limits.first
        let top = [claude?.percent, codex?.percent].compactMap { $0 }.max()
        VStack(alignment: .leading, spacing: 4) {
            Figure(text: top.map { "\(Int($0.rounded()))%" } ?? "–")
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                LimitRing(label: "Claude", percent: claude?.percent, color: tint(claude))
                LimitRing(label: "Codex", percent: codex?.percent, color: tint(codex))
            }
        }
    }

    private func tint(_ limit: Limit?) -> Color {
        guard let limit else { return .white }
        return limit.percent >= 90 ? .red : .white
    }
}

private struct DevTile: View {
    @ObservedObject var vpn: VPN
    @ObservedObject var hosts: Hosts
    @ObservedObject var terminals: Terminals
    let compact: Bool

    private struct Row: Identifiable {
        let id: String
        let color: Color
        let text: String
    }

    private var rows: [Row] {
        var rows: [Row] = []
        for connection in vpn.connections where connection.state != .off {
            rows.append(Row(id: "vpn-" + connection.id, color: connection.state == .on ? Module.dev.color : .orange, text: connection.name))
        }
        for profile in hosts.profiles where profile.active {
            rows.append(Row(id: "hosts-" + profile.id, color: .orange, text: "Hosts: \(profile.name)"))
        }
        for session in terminals.sessions where session.busy {
            rows.append(Row(id: "tty-" + session.id, color: .gray, text: session.command))
        }
        return rows
    }

    var body: some View {
        let rows = self.rows
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Figure(text: "\(rows.count)")
                Small(L("attivi", "active"))
            }
            Spacer(minLength: 0)
            if rows.isEmpty { Small(L("Nessuna VPN, profilo o comando attivo", "No VPN, profile or command running")) }
            ForEach(rows.prefix(compact ? 2 : 3)) { row in DotRow(color: row.color, text: row.text) }
        }
    }
}

private struct ScreenTimeTile: View {
    @ObservedObject var screenTime: ScreenTime
    let compact: Bool
    var body: some View {
        let apps = screenTime.topApps
        let most = max(apps.first?.seconds ?? 1, 1)
        let height: CGFloat = compact ? 34 : 46
        VStack(alignment: .leading, spacing: 4) {
            Figure(text: short(screenTime.total))
            Spacer(minLength: 0)
            if apps.isEmpty {
                Small(L("Ancora niente oggi", "Nothing yet today"))
            } else {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(apps, id: \.bundle) { app in
                        RoundedRectangle(cornerRadius: 3).fill(screenTime.category(app.bundle).color.gradient)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(4, height * app.seconds / most))
                            .help("\(screenTime.name(app.bundle)) · \(durationText(app.seconds))")
                    }
                }
                .frame(height: height, alignment: .bottom)
            }
        }
    }

    private func short(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60)h \(minutes % 60)′"
    }
}

private struct SystemTile: View {
    @ObservedObject var system: SystemStats
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Figure(text: "\(Int(system.cpu))%")
                Small("CPU")
            }
            Spacer(minLength: 0)
            MiniBar(label: "RAM", percent: system.ram, color: Module.system.color)
            MiniBar(label: L("Disco", "Disk"), percent: system.disk, color: system.disk >= 90 ? .red : Module.system.color)
        }
    }
}

private struct MusicTile: View {
    @ObservedObject var media: Media
    let compact: Bool
    var body: some View {
        if let track = media.track {
            VStack(alignment: .leading, spacing: 2) {
                if !compact {
                    Group {
                        if let art = track.artwork {
                            AsyncImage(url: art) { $0.resizable() } placeholder: { Color.white.opacity(0.1) }
                        } else if let icon = media.icon {
                            Image(nsImage: icon).resizable()
                        }
                    }
                    .frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 7))
                }
                Text(track.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(track.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 14) {
                    Button { media.command(.previous) } label: { Image(systemName: "backward.fill") }
                        .accessibilityLabel(L("Precedente", "Previous"))
                    Button { media.command(.next) } label: { Image(systemName: "forward.fill") }
                        .accessibilityLabel(L("Successivo", "Next"))
                }
                .buttonStyle(.plain).font(.system(size: 13))
            }
        } else {
            Small(L("Niente in riproduzione in Musica, Spotify o VLC", "Nothing playing in Music, Spotify or VLC"))
        }
    }
}

private struct ShelfTile: View {
    @ObservedObject var shelf: Shelf
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Figure(text: "\(shelf.files.count)")
                Small(L("file", shelf.files.count == 1 ? "file" : "files"))
            }
            Spacer(minLength: 0)
            if shelf.files.isEmpty {
                Small(L("Trascina qui i file da tenere a portata di mano", "Drop files here to keep them at hand"))
            } else {
                HStack(spacing: -6) {
                    ForEach(shelf.files.prefix(4), id: \.self) { url in
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 26, height: 26)
                    }
                }
            }
        }
    }
}

private struct FocusTile: View {
    @ObservedObject var focus: FocusTimer
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Figure(text: focus.text).monospacedDigit()
            Small(focus.running ? L("In corso", "Running") : L("Pronto", "Ready"))
            Spacer(minLength: 0)
        }
    }
}

private struct NoteTile: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextField(L("Scrivi e premi Invio", "Type and press Return"), text: $model.draft)
                .textFieldStyle(.plain).font(.system(size: 11))
                .padding(.horizontal, 7).padding(.vertical, 5)
                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
                .onSubmit { model.saveNote() }
            ForEach(Array(model.notes.latest.enumerated()), id: \.offset) { _, title in
                Button { model.module = .notes } label: {
                    Text(title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct LauncherWidget: View {
    @ObservedObject var dashboard: Dashboard
    var body: some View {
        let items = dashboard.current.launcher
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 28, maximum: 32), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { path in
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: path)) } label: {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help(FileManager.default.displayName(atPath: path))
                .accessibilityLabel(FileManager.default.displayName(atPath: path))
                .contextMenu {
                    Button(L("Togli dal lanciatore", "Remove from launcher")) { dashboard.removeFromLauncher(path) }
                }
            }
            Button { dashboard.addToLauncher() } label: {
                Image(systemName: "plus").frame(width: 28, height: 28).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help(L("Aggiungi app, cartelle o documenti", "Add apps, folders or documents"))
            .accessibilityLabel(L("Aggiungi al lanciatore", "Add to launcher"))
        }
    }
}

private struct ShortcutsWidget: View {
    @ObservedObject var dashboard: Dashboard
    @State private var available: [String] = []
    var body: some View {
        let chosen = dashboard.current.shortcuts
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6)], spacing: 6) {
                ForEach(chosen, id: \.self) { name in
                    Button { Task.detached { _ = runTool("/usr/bin/shortcuts", ["run", name], timeout: 120) } } label: {
                        Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button(L("Togli", "Remove")) { dashboard.current.shortcuts.removeAll { $0 == name } } }
                }
                Menu {
                    if available.isEmpty { Text(L("Nessun comando rapido", "No shortcuts")) }
                    ForEach(available.filter { !chosen.contains($0) }, id: \.self) { name in
                        Button(name) { dashboard.current.shortcuts.append(name) }
                    }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .accessibilityLabel(L("Aggiungi comando rapido", "Add shortcut"))
            }
        }
        .task {
            available = await Task.detached {
                runTool("/usr/bin/shortcuts", ["list"]).output.split(separator: "\n").map(String.init).sorted()
            }.value
        }
    }
}

private struct QuoteWidget: View {
    private static let quotes = [
        (L("Non è che abbiamo poco tempo, è che ne perdiamo molto.", "It is not that we have a short time to live, but that we waste a lot of it."), "Seneca"),
        (L("La felicità della tua vita dipende dalla qualità dei tuoi pensieri.", "The happiness of your life depends upon the quality of your thoughts."), "Marco Aurelio"),
        (L("Chi ha un perché per vivere può sopportare quasi ogni come.", "He who has a why to live can bear almost any how."), "Nietzsche"),
        (L("Fatti non foste a viver come bruti, ma per seguir virtute e canoscenza.", "You were not made to live like brutes, but to follow virtue and knowledge."), "Dante"),
        (L("La semplicità è la suprema sofisticazione.", "Simplicity is the ultimate sophistication."), "Leonardo"),
        (L("Il modo migliore per predire il futuro è inventarlo.", "The best way to predict the future is to invent it."), "Alan Kay"),
        (L("Prima falla funzionare, poi falla bene, poi falla veloce.", "Make it work, make it right, make it fast."), "Kent Beck"),
    ]
    var body: some View {
        let day = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 0
        let quote = Self.quotes[day % Self.quotes.count]
        VStack(alignment: .leading, spacing: 4) {
            Text("“\(quote.0)”").font(.system(size: 11, weight: .medium)).italic().lineLimit(5).minimumScaleFactor(0.85)
            Muted("— \(quote.1)")
        }
    }
}


/// A starburst of rays that slowly turns and breathes.
struct ClaudeMark: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 * 0.88 // room for the round caps
                for ray in 0..<12 {
                    let angle = Double(ray) / 12 * 2 * .pi + t * 0.4
                    // Each ray grows and shrinks a little out of step with its neighbours.
                    let length = radius * (0.72 + 0.28 * (0.5 + 0.5 * sin(t * 2.4 + Double(ray) * 1.7)))
                    var path = Path()
                    path.move(to: center)
                    path.addLine(to: CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length))
                    canvas.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: radius * 0.2, lineCap: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Six interlaced loops that rotate, in the spirit of a knot.
struct CodexMark: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, size in
                let side = min(size.width, size.height)
                canvas.translateBy(x: size.width / 2, y: size.height / 2)
                canvas.rotate(by: .radians(t * 0.8))
                let pulse = 1 + 0.06 * sin(t * 3)
                for petal in 0..<6 {
                    var layer = canvas
                    layer.rotate(by: .degrees(Double(petal) * 60))
                    let loop = Path(roundedRect: CGRect(x: -side * 0.14, y: -side * 0.44 * pulse, width: side * 0.26, height: side * 0.46),
                                    cornerRadius: side * 0.14)
                    layer.stroke(loop, with: .color(color), lineWidth: side * 0.08)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
