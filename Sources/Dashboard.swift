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

    /// The section the tile opens.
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
                BannerCard(icon: left <= 0 ? "video" : "bell.badge", color: Module.today.color, pulse: left > 0 && left < 300,
                           title: left <= 0 ? L("Adesso: ", "Now: ") + next.title : "\(countdown(to: start).capitalizedFirst) · \(next.title)",
                           detail: "\(timeText(start))–\(next.end.map(timeText) ?? "")" + (next.location.isEmpty ? "" : " · \(next.location)")) {
                    if let link = next.link { Chip(title: L("Entra", "Join"), color: .blue) { NSWorkspace.shared.open(link) } }
                }
            }
        } else if let nudge = health.signal {
            BannerSlot(key: "nudge-" + nudge.rawValue) {
                BannerCard(icon: nudge.icon, color: Module.health.color, pulse: true, title: nudge.title, detail: nudge.detail) {
                    Chip(title: L("Fatto", "Done"), color: .blue) { health.complete(nudge) }
                    Chip(title: L("Dopo", "Later")) { health.later(nudge) }
                }
            }
        } else if let next = agenda.meetings.first, let start = next.start {
            BannerSlot(key: "next-" + next.id) {
                BannerCard(icon: "calendar", color: Module.today.color, title: "\(timeText(start)) · \(next.title)",
                           detail: countdown(to: start).capitalizedFirst + (next.location.isEmpty ? "" : " · \(next.location)")) {
                    EmptyView()
                }
            }
        } else {
            BannerSlot(key: "day") {
                BannerCard(icon: "sun.max", color: Module.today.color, title: greeting(now),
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
                        // Red, as in Calendar.
                        Capsule().fill(Color.red).frame(width: 2, height: bar + 6).offset(x: x(context.date) - 1, y: -3)
                    }
                    ForEach(hours, id: \.self) { hour in
                        Text("\(hour)").font(.system(size: 11)).foregroundStyle(.secondary)
                            .position(x: min(max(width * CGFloat(hour - from) / CGFloat(to - from), 6), width - 6), y: bar + 10)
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
            .frame(height: bar + 18)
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
            // Too many overlaps leave no room to read a title: the pointer opens the details.
            if height >= 14 { Text(item.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1) }
            if width > 150, height >= 16, let start = item.start {
                Text("\(timeText(start))–\(timeText(item.end ?? start))").font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.8)).lineLimit(1).fixedSize()
            }
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .leading)
        .background(item.color.opacity(on ? 0.5 : 0.3))
        .clipShape(RoundedRectangle(cornerRadius: radius))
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
                    Circle().fill(item.color).frame(width: 7, height: 7)
                    Text(status).font(.system(size: 11, weight: .semibold)).foregroundStyle(item.color)
                        .lineLimit(1)
                }
                Text(item.title).font(.system(size: 14, weight: .bold)).lineLimit(2)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(item.color.opacity(0.16))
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
        if now >= end { return L("Concluso", "Ended") }
        if now >= start { return L("In corso · finisce tra \(minutes(end)) min", "Now · ends in \(minutes(end)) min") }
        return countdown(to: start).capitalizedFirst
    }

    private func duration(from start: Date, to end: Date) -> String {
        let minutes = Int((end.timeIntervalSince(start) / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    private func row(_ symbol: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 14)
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
    /// The camera shows below the tiles, and runs, only once its tile is clicked.
    @State private var mirror = false

    var body: some View {
        let slots = dashboard.current.slots
        let adding = dashboard.editing && slots.count < Dashboard.maxTiles
        let count = slots.count + (adding ? 1 : 0)
        let twoRows = count > 5
        let columns = twoRows ? (count + 1) / 2 : max(count, 1)
        let height: CGFloat = settings.hideWidgetHeaders ? 46 : 64
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(Array(slots.enumerated()), id: \.element) { index, kind in
                TileCard(kind: kind, index: index, model: model, dashboard: dashboard, settings: settings, mirror: $mirror)
                    .frame(height: height)
                    .arrive(index)
            }
            if adding { AddTile(dashboard: dashboard).frame(height: height) }
        }
        if mirror, !dashboard.editing, slots.contains(.mirror) {
            MirrorView().frame(maxWidth: .infinity).frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}

/// A slim tile: its icon and name, then on one line its value, a short note and a round button for its quick action where it has one.
/// The whole tile opens its section.
/// In Customize it wobbles, can be dragged to another place, and takes the tiles let go on it.
private struct TileCard: View {
    let kind: WidgetKind
    let index: Int
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings
    @Binding var mirror: Bool
    @State private var hovering = false
    @State private var targeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: Bool { dashboard.editing && dashboard.selection == .tile(index) }
    private var opens: Module? { kind.module.flatMap { settings.isOn($0) ? $0 : nil } }
    private var open: (() -> Void)? {
        if kind == .mirror { return { mirror.toggle() } }
        return openAction(kind, opens: opens, model: model)
    }
    private var lit: Bool { hovering && !dashboard.editing && open != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if !settings.hideWidgetHeaders {
                TileHeader(kind: kind, named: true, open: dashboard.editing ? nil : open)
            }
            HStack(spacing: 5) {
                // Without the names, the icon keeps the tile reachable from the keyboard and VoiceOver.
                if settings.hideWidgetHeaders { TileHeader(kind: kind, named: false, open: dashboard.editing ? nil : open) }
                TileContent(kind: kind, model: model, dashboard: dashboard)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                TileButtons(kind: kind, model: model, media: model.media, focus: model.focus)
            }
            .allowsHitTesting(!dashboard.editing)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Content sits on a plain fill: glass is only for the tab bar and the panel.
        .background(lit ? Color.white.opacity(0.13) : cardColor, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            if selected || targeted {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(targeted ? Color.white : Color.blue, style: StrokeStyle(lineWidth: 2, dash: targeted ? [6, 4] : []))
            }
        }
        .overlay(alignment: .topTrailing) { if dashboard.editing { editBadges } }
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture {
            if dashboard.editing { dashboard.selection = .tile(index) } else { open?() }
        }
        .modifier(Wobble(active: dashboard.editing && !selected && !targeted && !reduceMotion, seed: index))
        .scaleEffect(targeted ? 1.03 : 1)
        .offset(y: lit && !reduceMotion ? -2 : 0)
        .animation(.spring(duration: 0.25), value: hovering)
        .animation(.spring(duration: 0.25), value: targeted)
        .onHover { hovering = $0 }
        .modifier(TileDrop(enabled: dashboard.editing, targeted: $targeted) { dashboard.drop($0, at: index) })
        .modifier(TileDrag(enabled: dashboard.editing, payload: "tile:" + kind.rawValue, kind: kind))
        .help(dashboard.editing || open == nil ? "" : L("Apri \(kind.title)", "Open \(kind.title)"))
        .accessibilityAddTraits(dashboard.editing ? .isButton : [])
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
                        .frame(width: 20, height: 20)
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

/// What opening a tile does: its section, or the app it shows.
@MainActor private func openAction(_ kind: WidgetKind, opens: Module?, model: Model) -> (() -> Void)? {
    if let opens { return { model.module = opens } }
    switch kind {
    case .weather: return { openApp("com.apple.weather") }
    case .nowPlaying: return { if model.media.track != nil { model.media.openPlayer() } }
    case .mail: return { model.mail.open() }
    default: return nil
    }
}

/// The icon and name of a tile; a button where the tile opens something, so the keyboard reaches it too.
private struct TileHeader: View {
    let kind: WidgetKind
    let named: Bool
    let open: (() -> Void)?

    var body: some View {
        if let open {
            Button(action: open) { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Apri \(kind.title)", "Open \(kind.title)"))
        } else {
            label.accessibilityElement(children: .ignore).accessibilityLabel(kind.title)
        }
    }

    private var label: some View {
        HStack(spacing: 5) {
            Image(systemName: kind.icon).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(kind == .water ? .cyan : kind.module?.color ?? .white).frame(width: 14)
            if named {
                Text(kind.title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .frame(height: 14)
    }
}

/// The quick action at the end of a tile that has one.
private struct TileButtons: View {
    let kind: WidgetKind
    @ObservedObject var model: Model
    @ObservedObject var media: Media
    @ObservedObject var focus: FocusTimer

    private struct Act {
        let title: String
        let symbol: String
        let run: () -> Void
    }

    private var quick: Act? {
        let model = self.model, media = self.media, focus = self.focus
        switch kind {
        case .weather: return Act(title: L("Aggiorna", "Refresh"), symbol: "arrow.clockwise") { model.weather.refresh() }
        case .water: return Act(title: L("Aggiungi", "Add"), symbol: "plus") { model.health.water(1) }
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
        if let quick {
            HStack(spacing: 4) {
                TileButton(symbol: quick.symbol, help: kind == .water ? L("+1 bicchiere", "+1 glass") : quick.title, action: quick.run)
                    .contextMenu {
                        if kind == .water { Button(L("Togli un bicchiere", "Remove a glass")) { model.health.water(-1) } }
                        if kind == .nowPlaying {
                            Button(L("Precedente", "Previous")) { media.command(.previous) }
                            Button(L("Successivo", "Next")) { media.command(.next) }
                        }
                    }
                if kind == .pomodoro, focus.running || focus.remaining < FocusTimer.length {
                    TileButton(symbol: "arrow.counterclockwise", help: L("Azzera", "Reset")) { focus.reset() }
                }
            }
        }
    }
}

/// A round button at the end of a tile: lighter under the pointer.
private struct TileButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color.white.opacity(hovering ? 0.24 : 0.14), in: Circle())
                .contentShape(Circle())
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
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10))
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
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
                Text(L("Aggiungi o\ntrascina qui", "Add, or\ndrop a tile here")).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(on ? Color.white : Color.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(targeted ? 0.1 : 0.03), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(on ? Color.white : Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
            .contentShape(RoundedRectangle(cornerRadius: 14))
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
                        Image(systemName: kind.icon).font(.system(size: 12)).foregroundStyle(Color.accentColor)
                            .frame(width: 18, height: 18)
                        Text(kind.title).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 32)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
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
                                Text(hint.action + " ›").fontWeight(.semibold).foregroundStyle(Color.accentColor)
                            }
                            .font(.system(size: 12)).lineLimit(1)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.white.opacity(0.08), in: Capsule())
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

/// The content of one tile, on one line.
private struct TileContent: View {
    let kind: WidgetKind
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard

    var body: some View {
        switch kind {
        case .events: EventsTile(agenda: model.agenda)
        case .reminders: TodoTile(agenda: model.agenda)
        case .weather: WeatherTile(weather: model.weather)
        case .water: WaterTile(health: model.health, settings: model.settings)
        case .limits: LimitsTile(limits: model.limits)
        case .dev: DevTile(vpn: model.vpn, hosts: model.hosts, terminals: model.terminals)
        case .screenTime: ScreenTimeTile(screenTime: model.screenTime)
        case .system: SystemTile(system: model.system)
        case .nowPlaying: MusicTile(media: model.media)
        case .shelf: ShelfTile(shelf: model.shelf)
        case .pomodoro: FocusTile(focus: model.focus)
        case .note: NoteTile(model: model)
        case .launcher, .launcherWide: LauncherWidget(dashboard: dashboard)
        case .shortcuts: ShortcutsWidget(dashboard: dashboard)
        case .quickActions: QuickActionsWidget(actions: model.quickActions)
        case .quote: QuoteWidget()
        case .mirror: Small(L("Clic per aprire", "Click to open"))
        case .mail: MailTile(mail: model.mail)
        case .dayProgress, .empty: Color.clear
        }
    }
}

/// The value of a tile and a short note next to it.
private struct Glance: View {
    let value: String
    var note = ""
    var color = Color.white
    var noteColor = Color.secondary
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(value).font(.system(size: 18, weight: .semibold)).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
            if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(noteColor).lineLimit(1) }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Small: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2) }
}

private struct EventsTile: View {
    @ObservedObject var agenda: Agenda
    var body: some View { Glance(value: "\(agenda.meetings.count)", note: L("oggi", "today")) }
}

/// Today's reminders, the overdue ones included and pointed out.
private struct TodoTile: View {
    @ObservedObject var agenda: Agenda
    var body: some View {
        let open = agenda.reminders.filter { !$0.done }
        let overdue = open.filter(\.overdue).count
        let today = open.filter { item in item.overdue || item.start.map(Calendar.current.isDateInToday) ?? false }
        if overdue > 0 {
            Glance(value: "\(today.count)", note: L(overdue == 1 ? "1 scaduto" : "\(overdue) scaduti", "\(overdue) overdue"), noteColor: .orange)
        } else {
            Glance(value: "\(today.count)", note: L("oggi", "today"))
        }
    }
}

/// Unread mail of the profile's account.
private struct MailTile: View {
    @ObservedObject var mail: Mail
    var body: some View {
        if let unread = mail.unread {
            Glance(value: "\(unread)", note: L("non lette", "unread"))
        } else if !mail.running {
            Small(L("Mail è chiusa", "Mail is closed"))
        } else if mail.reading {
            Small(L("Lettura…", "Reading…"))
        } else {
            Small(L("Non letto: controlla Impostazioni", "Not read: check Settings"))
        }
    }
}

private struct WeatherTile: View {
    @ObservedObject var weather: Weather
    var body: some View {
        if let now = weather.now {
            HStack(spacing: 5) {
                Glance(value: "\(Int(now.temperature.rounded()))°").fixedSize()
                // The words where they fit, or else the symbol.
                ViewThatFits(in: .horizontal) {
                    Text(now.text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                    Image(systemName: now.symbol).symbolRenderingMode(.multicolor).font(.system(size: 14))
                        .accessibilityLabel(now.text)
                }
            }
            .help("\(now.text) · ↑ \(Int(now.high.rounded()))° ↓ \(Int(now.low.rounded()))° · \(weather.place)")
        } else {
            Small(weather.problem ?? L("Caricamento…", "Loading…"))
        }
    }
}

private struct WaterTile: View {
    @ObservedObject var health: Health
    @ObservedObject var settings: Settings
    var body: some View { Glance(value: "\(health.today.water)/\(max(settings.waterGoal, 1))") }
}

/// The limit closest to its end, Claude's or Codex's.
private struct LimitsTile: View {
    @ObservedObject var limits: Limits
    var body: some View {
        let known = [("Claude", limits.claude.limits.first?.percent), ("Codex", limits.codex.limits.first?.percent)]
            .compactMap { name, percent in percent.map { (name: name, percent: $0) } }
        if let top = known.max(by: { $0.percent < $1.percent }) {
            Glance(value: "\(Int(top.percent.rounded()))%", note: top.name, color: top.percent >= 90 ? .red : .white)
                .help(known.map { "\($0.name) \(Int($0.percent.rounded()))%" }.joined(separator: " · "))
        } else {
            Glance(value: "–")
        }
    }
}

/// How many VPNs, hosts profiles and commands are on.
private struct DevTile: View {
    @ObservedObject var vpn: VPN
    @ObservedObject var hosts: Hosts
    @ObservedObject var terminals: Terminals
    var body: some View {
        let networks = vpn.connections.filter { $0.state != .off }.map(\.name)
        let profiles = hosts.profiles.filter(\.active).map { "Hosts: \($0.name)" }
        let commands = terminals.sessions.filter(\.busy).map(\.command)
        let names: [String] = networks + profiles + commands
        Glance(value: "\(names.count)", note: L(names.count == 1 ? "attivo" : "attivi", "active"))
            .help(names.isEmpty ? L("Nessuna VPN, profilo o comando attivo", "No VPN, profile or command running") : names.joined(separator: "\n"))
    }
}

private struct ScreenTimeTile: View {
    @ObservedObject var screenTime: ScreenTime
    var body: some View {
        let minutes = Int(screenTime.total / 60)
        Glance(value: minutes < 60 ? "\(minutes) min" : "\(minutes / 60)h \(minutes % 60)′")
    }
}

private struct SystemTile: View {
    @ObservedObject var system: SystemStats
    var body: some View {
        Glance(value: "\(Int(system.cpu))%", note: "CPU")
            .help("RAM \(Int(system.ram))% · " + L("Disco", "Disk") + " \(Int(system.disk))%")
    }
}

private struct MusicTile: View {
    @ObservedObject var media: Media
    var body: some View {
        if let track = media.track {
            VStack(alignment: .leading, spacing: 0) {
                Text(track.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(track.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .help("\(track.title) · \(track.artist)")
        } else {
            Small(L("Niente in riproduzione", "Nothing playing"))
        }
    }
}

private struct ShelfTile: View {
    @ObservedObject var shelf: Shelf
    var body: some View { Glance(value: "\(shelf.files.count)", note: L("file", shelf.files.count == 1 ? "file" : "files")) }
}

private struct FocusTile: View {
    @ObservedObject var focus: FocusTimer
    var body: some View { Glance(value: focus.text) }
}

private struct NoteTile: View {
    @ObservedObject var model: Model
    var body: some View {
        TextField(L("Scrivi e Invio", "Type, Return"), text: $model.draft)
            .textFieldStyle(.plain).font(.system(size: 11))
            .padding(.horizontal, 7).frame(height: 24)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
            .onSubmit { model.saveNote() }
    }
}

private struct LauncherWidget: View {
    @ObservedObject var dashboard: Dashboard
    var body: some View {
        let items = dashboard.current.launcher
        // More apps than fit scroll sideways; the button to add one stays in sight.
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(items, id: \.self) { path in
                        Button { NSWorkspace.shared.open(URL(fileURLWithPath: path)) } label: {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .help(FileManager.default.displayName(atPath: path))
                        .accessibilityLabel(FileManager.default.displayName(atPath: path))
                        .contextMenu {
                            Button(L("Togli dal lanciatore", "Remove from launcher")) { dashboard.removeFromLauncher(path) }
                        }
                    }
                }
            }
            Button { dashboard.addToLauncher() } label: {
                Image(systemName: "plus").frame(width: 24, height: 24).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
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
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(chosen, id: \.self) { name in
                        Button { Task.detached { _ = runTool("/usr/bin/shortcuts", ["run", name], timeout: 120) } } label: {
                            Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                .padding(.horizontal, 8).frame(height: 24)
                                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .contextMenu { Button(L("Togli", "Remove")) { dashboard.current.shortcuts.removeAll { $0 == name } } }
                    }
                }
            }
            Menu {
                if available.isEmpty { Text(L("Nessun comando rapido", "No shortcuts")) }
                ForEach(available.filter { !chosen.contains($0) }, id: \.self) { name in
                    Button(name) { dashboard.current.shortcuts.append(name) }
                }
            } label: { Image(systemName: "plus") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(L("Aggiungi comando rapido", "Add shortcut"))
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
        Text("“\(quote.0)”").font(.system(size: 11, weight: .medium)).italic().lineLimit(2)
            .help("“\(quote.0)” — \(quote.1)")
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
