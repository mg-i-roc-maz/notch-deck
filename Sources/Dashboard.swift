import AppKit
import SwiftUI

enum WidgetKind: String, Codable, CaseIterable, Identifiable {
    case events, reminders, weather, water, limits, dev, screenTime, system, nowPlaying, shelf, pomodoro, note,
         launcher, shortcuts, quickActions, quote, mirror, mail,
         launcherWide, dayProgress, empty
    var id: String { rawValue }

    /// The tiles offered in Customize.
    static var catalog: [WidgetKind] { allCases.filter { !retired.contains($0) } }

    /// Saved by earlier versions: still read, no longer offered. The calendar is now part of the first tile.
    static let retired: Set<WidgetKind> = [.events, .quote, .mirror, .launcherWide, .dayProgress, .empty]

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
    /// The tiles that are not small, by name; and the first tile, large until changed.
    var sizes: [String: TileSize]?
    var eventSize: TileSize?
    /// Saved by 0.40, where one tile at a time could be bigger: still read, then moved to the sizes.
    var big: WidgetKind?
    var bigSize: TileSize?
    /// The colours of the hour behind the dashboard; nil is the lightest.
    var glow: Glow?
    /// Tiles in their own colours instead of glass.
    var solid: Bool?

    func covers(hour: Int) -> Bool { from <= to ? (from..<to).contains(hour) : (hour >= from || hour < to) }
}

@MainActor
final class Dashboard: ObservableObject {
    static let minTiles = 3
    static let maxTiles = 8
    /// The first five are a new profile's tiles; the rest fill an old profile up to five.
    static let usualTiles: [WidgetKind] = [.weather, .reminders, .water, .limits, .dev, .screenTime, .system, .nowPlaying]

    /// What Customize is changing: a tile, or the place of a new one.
    enum Selection: Equatable { case tile(Int), add, event }

    @Published var profiles: [Profile] = [] { didSet { save() } }
    @Published var currentID = UUID() { didSet { defaults.set(currentID.uuidString, forKey: "dashboardProfile") } }
    @Published var editing = false { didSet { selection = nil } }
    @Published var selection: Selection?
    @Published private(set) var fileProblem: FileProblem?
    private let file: SavedFile<[Profile]>
    private let defaults: UserDefaults
    /// The scheduled profile last switched to, and the day its hours began.
    private var lastWindow: (id: UUID, day: Date)?

    init(folder: URL = supportFolder.appendingPathComponent("NotchDeck"), defaults: UserDefaults = .standard) {
        file = SavedFile(folder.appendingPathComponent("dashboard.json"))
        self.defaults = defaults
        var saved: [Profile]?
        var recovered = false
        switch file.load() {
        case .found(let list): saved = list
        case .recovered(let list): (saved, recovered) = (list, true)
        case .missing, .lost: break
        }
        // There is always a profile: an empty list is as good as none.
        if saved?.isEmpty == true { saved = nil }
        var loaded = saved ?? [
            Profile(name: L("Lavoro", "Work"), slots: [.weather, .reminders, .water, .limits, .dev], auto: true, from: 9, to: 18),
            Profile(name: L("Personale", "Personal"), slots: [.weather, .nowPlaying, .reminders, .water, .launcher]),
        ]
        // Profiles from the four-slot dashboard become five tiles or more, once.
        let migrate = saved != nil && !defaults.bool(forKey: "dashboardTiles")
        if migrate { loaded = loaded.map(Self.migrated) }
        loaded = loaded.map(Self.pruned).map(Self.sized)
        defaults.set(true, forKey: "dashboardTiles")
        profiles = loaded
        currentID = defaults.string(forKey: "dashboardProfile").flatMap(UUID.init) ?? profiles[0].id
        if !profiles.contains(where: { $0.id == currentID }) { currentID = profiles[0].id }
        fileProblem = file.problem
        if migrate || recovered { save() }
    }

    private static func migrated(_ profile: Profile) -> Profile {
        var copy = profile
        var slots: [WidgetKind] = []
        for kind in profile.slots {
            let tile = kind == .launcherWide ? WidgetKind.launcher : kind
            if tile != .empty, tile != .dayProgress, !slots.contains(tile) { slots.append(tile) }
        }
        for kind in usualTiles where slots.count < 5 && !slots.contains(kind) { slots.append(kind) }
        copy.slots = Array(slots.prefix(maxTiles))
        return copy
    }

    /// Without the tiles that are no longer offered; the usual ones fill in if fewer than three are left.
    private static func pruned(_ profile: Profile) -> Profile {
        guard profile.slots.contains(where: WidgetKind.retired.contains) else { return profile }
        var copy = profile
        copy.slots.removeAll(where: WidgetKind.retired.contains)
        for kind in WidgetKind.retired { copy.sizes?[kind.rawValue] = nil }
        for kind in usualTiles where copy.slots.count < minTiles && !copy.slots.contains(kind) { copy.slots.append(kind) }
        return copy
    }

    /// The single bigger tile of 0.40, with the next event smaller to make room for it, as it was there.
    private static func sized(_ profile: Profile) -> Profile {
        guard let big = profile.big, let size = profile.bigSize else { return profile }
        var copy = profile
        (copy.big, copy.bigSize) = (nil, nil)
        guard profile.slots.contains(big), profile.sizes == nil else { return copy }
        copy.sizes = [big.rawValue: size]
        copy.eventSize = size == .large ? .small : .medium
        return copy
    }

    var current: Profile {
        get { profiles.first { $0.id == currentID } ?? profiles[0] }
        set { if let index = profiles.firstIndex(where: { $0.id == newValue.id }) { profiles[index] = newValue } }
    }

    /// Switches to the profile whose hours include now, once each time those hours begin, so a manual choice is kept until they end.
    func autoSwitch(at now: Date = Date()) {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: now)
        guard let match = profiles.first(where: { $0.auto && $0.covers(hour: hour) }) else {
            lastWindow = nil
            return
        }
        var day = calendar.startOfDay(for: now)
        // Overnight hours began yesterday.
        if match.from > match.to, hour < match.to { day = calendar.date(byAdding: .day, value: -1, to: day) ?? day }
        guard lastWindow?.id != match.id || lastWindow?.day != day else { return }
        lastWindow = (match.id, day)
        if currentID != match.id { currentID = match.id }
    }

    func addProfile() {
        let profile = Profile(name: L("Profilo \(profiles.count + 1)", "Profile \(profiles.count + 1)"), slots: Array(Self.usualTiles.prefix(5)))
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
        case .event?, nil:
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

    /// The size chosen for a tile, or for the first one when there is no kind.
    func size(_ kind: WidgetKind?) -> TileSize {
        guard let kind else { return current.eventSize ?? .large }
        return current.sizes?[kind.rawValue] ?? .small
    }

    func resize(_ kind: WidgetKind?, _ size: TileSize) {
        guard size != self.size(kind) else { return }
        var profile = current
        if let kind {
            var sizes = profile.sizes ?? [:]
            sizes[kind.rawValue] = size == .small ? nil : size
            profile.sizes = sizes
        } else {
            profile.eventSize = size
        }
        current = profile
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

    func dismissFileProblem() {
        file.problem = nil
        fileProblem = nil
    }

    func save() {
        file.save(profiles)
        if fileProblem != file.problem { fileProblem = file.problem }
    }
}

/// The first module: the day on a line, the mosaic with the next event and the tiles of the current profile, and a few suggestions.
struct DashboardView: View {
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Above the tiles, so the details of an event can open over them.
            DayTimeline(agenda: model.agenda, settings: settings).zIndex(1)
            TileGrid(model: model, dashboard: dashboard, settings: settings)
            if let problem = dashboard.fileProblem {
                FileProblemBanner(problem: problem, retry: dashboard.save, dismiss: dashboard.dismissFileProblem)
            }
            HStack(spacing: 6) {
                if dashboard.editing {
                    Text(L("Trascina per spostare o aggiungere", "Drag to move or add")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                } else {
                    Suggestions(model: model, agenda: model.agenda, health: model.health, system: model.system,
                                shelf: model.shelf, settings: settings)
                }
                ProfileButton(dashboard: dashboard)
            }
            .frame(minHeight: 28)
            if dashboard.editing {
                VStack(spacing: 10) {
                    Catalog(dashboard: dashboard)
                    LookPicker(dashboard: dashboard, weather: model.weather)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.35), value: dashboard.editing)
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: dashboard.current.slots)
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.18), value: dashboard.current.sizes)
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.18), value: dashboard.current.eventSize)
    }
}

/// The current profile and the pencil that opens Customize, at the end of the last row.
private struct ProfileButton: View {
    @ObservedObject var dashboard: Dashboard

    var body: some View {
        HStack(spacing: 6) {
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
                Text(dashboard.current.name).font(.system(size: 12, weight: .semibold))
            }
            .menuStyle(.borderlessButton).fixedSize()
            .tint(.white)
            .padding(.horizontal, 9).frame(height: 26)
            .background(Color.black.opacity(0.28), in: Capsule())
            .accessibilityLabel(L("Profilo \(dashboard.current.name)", "Profile \(dashboard.current.name)"))
            Button { dashboard.editing.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: dashboard.editing ? "checkmark" : "pencil").font(.system(size: 11, weight: .semibold))
                    if dashboard.editing { Text(L("Fine", "Done")).font(.system(size: 12, weight: .semibold)) }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, dashboard.editing ? 11 : 0)
                .frame(minWidth: 26).frame(height: 26)
                .background(dashboard.editing ? Color.blue : Color.black.opacity(0.28), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .help(dashboard.editing ? L("Fine", "Done") : L("Personalizza", "Customize"))
            .accessibilityLabel(dashboard.editing ? L("Fine", "Done") : L("Personalizza", "Customize"))
        }
        .fixedSize()
    }
}

/// In Customize: how strong the colours of the hour are, and glass or coloured tiles. Saved with the profile.
private struct LookPicker: View {
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var weather: Weather

    var body: some View {
        let chosen = dashboard.current.glow ?? .hint
        HStack(spacing: 12) {
            Text(L("Sfondo", "Background")).font(.system(size: 12, weight: .semibold))
            ForEach(Glow.allCases, id: \.self) { glow in
                Button { dashboard.current.glow = glow } label: {
                    HStack(spacing: 7) {
                        SkyView(daylight: weather.light, glow: glow)
                            .frame(width: 58, height: 30)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(glow == chosen ? Color.blue : Color.white.opacity(0.2), lineWidth: glow == chosen ? 2 : 1))
                        Text(glow.title).font(.system(size: 11, weight: glow == chosen ? .semibold : .regular))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(glow == chosen ? .isSelected : [])
            }
            Spacer(minLength: 0)
            Text(L("Tile", "Tiles")).font(.system(size: 12, weight: .semibold))
            Picker("", selection: Binding(get: { dashboard.current.solid ?? false }, set: { dashboard.current.solid = $0 })) {
                Text(L("Vetro", "Glass")).tag(false)
                Text(L("Colorate", "Coloured")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        .padding(10)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16))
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

/// The next event and the tiles, placed by the mosaic; they slide to their new places when one changes size.
private struct TileGrid: View {
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings
    private static let gap: CGFloat = 8
    private static let cell = (PanelController.width - 32 - gap * CGFloat(Mosaic.columns - 1)) / CGFloat(Mosaic.columns)

    var body: some View {
        let slots = dashboard.current.slots
        let adding = dashboard.editing && slots.count < Dashboard.maxTiles
        let map = Mosaic.places([dashboard.size(nil)] + slots.map { dashboard.size($0) } + (adding ? [.small] : []))
        // More rows than the screen has room for scroll, with a bit of the next one in sight.
        let scrolls = map.rows > most
        ScrollView(.vertical) { mosaic(slots, map, adding: adding) }
            .scrollDisabled(!scrolls)
            .scrollClipDisabled(!scrolls)
            // A bar that takes room, as with a mouse, would widen the panel.
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: scrolls ? height(most) + 26 : height(map.rows))
    }

    /// Five rows at most, fewer on a low screen or with the catalogue open below.
    private var most: Int {
        let room = (NSScreen.main?.visibleFrame.height ?? 900) - (dashboard.editing ? 540 : 290)
        return min(max(Int(room / (row + Self.gap)), 2), 5)
    }

    private func mosaic(_ slots: [WidgetKind], _ map: (tiles: [Mosaic.Place], rows: Int), adding: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: height(map.rows))
            put(EventTile(model: model, dashboard: dashboard, settings: settings, agenda: model.agenda, health: model.health, size: map.tiles[0].size), map.tiles[0])
            ForEach(Array(slots.enumerated()), id: \.element) { index, kind in
                let place = map.tiles[index + 1]
                put(TileCard(kind: kind, index: index, size: place.size, model: model, dashboard: dashboard, settings: settings)
                    .arrive(index), place)
            }
            if adding, let place = map.tiles.last { put(AddTile(dashboard: dashboard), place) }
        }
    }

    /// The height of some rows, the gaps between them included.
    private func height(_ rows: Int) -> CGFloat { CGFloat(rows) * (row + Self.gap) - Self.gap }
    private var row: CGFloat { settings.hideWidgetHeaders ? 52 : 72 }

    private func put(_ view: some View, _ place: Mosaic.Place) -> some View {
        view.frame(width: CGFloat(place.width) * (Self.cell + Self.gap) - Self.gap, height: height(place.height))
            .offset(x: CGFloat(place.x) * (Self.cell + Self.gap), y: CGFloat(place.y) * (row + Self.gap))
    }
}

/// A tile: its name, its value and a round button for its quick action where it has one, over a large faint icon in its colour.
/// The whole tile opens its section. Under the pointer it shows the icon that opens the four sizes and a grip to pull its
/// edge, and with more room it tells more.
/// In Customize it wobbles, can be dragged to another place, and takes the tiles let go on it.
private struct TileCard: View {
    let kind: WidgetKind
    let index: Int
    /// What it has room for, which can be more than the size chosen.
    let size: TileSize
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings
    @State private var hovering = false
    @State private var targeted = false
    @State private var pulled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: Bool { dashboard.editing && dashboard.selection == .tile(index) }
    private var opens: Module? { kind.module.flatMap { settings.isOn($0) ? $0 : nil } }
    private var open: (() -> Void)? { openAction(kind, opens: opens, model: model) }
    private var named: Bool { !settings.hideWidgetHeaders }
    private var active: Bool { (hovering || pulled) && !dashboard.editing }
    /// A short tile has no room for the sizes: its edge and its menu are enough.
    private var sizeable: Bool { named || size.tall }

    var body: some View {
        layout
            .allowsHitTesting(!dashboard.editing)
            .padding(.horizontal, 11).padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(alignment: .topTrailing) { logo }
            .background(TileSurface(fill: dashboard.current.solid == true ? kind.fillColor : nil, lit: active && open != nil))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay {
                if selected || targeted {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(targeted ? Color.white : Color.blue, style: StrokeStyle(lineWidth: 2, dash: targeted ? [6, 4] : []))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .onTapGesture {
                if dashboard.editing { dashboard.selection = .tile(index) } else { open?() }
            }
            .overlay(alignment: .topTrailing) {
                if dashboard.editing {
                    editBadges
                } else if sizeable {
                    SizeBar(chosen: dashboard.size(kind), shown: size, title: kind.title, visible: active) { resize($0) }
                }
            }
            .overlay(alignment: .trailing) {
                if !dashboard.editing { EdgeGrip(size: size, chosen: dashboard.size(kind), visible: active, model: model, pulled: $pulled) { resize($0) } }
            }
            .modifier(Wobble(active: dashboard.editing && !selected && !targeted && !reduceMotion, seed: index))
            .scaleEffect(targeted ? 1.03 : 1)
            .animation(.easeOut(duration: 0.18), value: active)
            .animation(.spring(duration: 0.25), value: targeted)
            .onHover { hovering = $0 }
            .modifier(TileDrop(enabled: dashboard.editing, targeted: $targeted) { dashboard.drop($0, at: index) })
            .modifier(TileDrag(enabled: dashboard.editing, payload: "tile:" + kind.rawValue, kind: kind))
            .contextMenu {
                if !dashboard.editing { SizeMenu(chosen: dashboard.size(kind), shown: size) { resize($0) } }
            }
            .help(dashboard.editing || open == nil ? "" : L("Apri \(kind.title)", "Open \(kind.title)"))
            .accessibilityAddTraits(dashboard.editing ? .isButton : [])
            .accessibilityHint(dashboard.editing ? L("Trascinala per spostarla, o toccala per cambiarla", "Drag it to move it, or tap it to change it") : "")
            .accessibilityValue([dashboard.size(kind).name, dashboard.size(kind).note(shown: size)].compactMap { $0 }.joined(separator: ". "))
            .accessibilityAdjustableAction { way in
                let step = dashboard.size(kind).step + (way == .increment ? 1 : -1)
                if TileSize.allCases.indices.contains(step) { resize(TileSize.allCases[step]) }
            }
    }

    @ViewBuilder private var layout: some View {
        let spreads = TileDetails.spreads(kind)
        if size == .extra, !spreads {
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    if named { header(true) }
                    line(buttons: true)
                    Spacer(minLength: 0)
                    if kind == .reminders { TodoField(model: model, tasks: model.tasks) }
                }
                .frame(width: 170)
                // Clear of the large icon.
                TileDetails(kind: kind, size: size, model: model).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.trailing, 40)
            }
        } else if size.tall {
            VStack(alignment: .leading, spacing: 4) {
                if named { header(true) }
                if spreads {
                    content.frame(maxHeight: .infinity)
                } else {
                    // The quick action stays clear of the button in the corner.
                    line(buttons: kind != .nowPlaying).padding(.trailing, 30)
                    TileDetails(kind: kind, size: size, model: model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
        } else if size == .medium, !spreads, !dashboard.editing {
            HStack(spacing: 10) {
                column(buttons: false).frame(width: 104)
                TileDetails(kind: kind, size: size, model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
                // Kept free without a quick action too: the button in the corner and the large icon are there.
                ZStack(alignment: .bottomTrailing) {
                    Color.clear.frame(width: 26)
                    if kind == .reminders {
                        TodoAddButton(model: model)
                    } else {
                        TileButtons(kind: kind, model: model, media: model.media, focus: model.focus)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        } else {
            column(buttons: true)
        }
    }

    private func column(buttons: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if named {
                header(true)
                Spacer(minLength: 0)
            }
            line(buttons: buttons).frame(maxHeight: named ? nil : .infinity)
        }
    }

    private func line(buttons: Bool) -> some View {
        HStack(spacing: 5) {
            // Without the names, a small icon keeps the tile reachable from the keyboard and VoiceOver.
            if !named { header(false) }
            content
            if buttons { TileButtons(kind: kind, model: model, media: model.media, focus: model.focus) }
        }
        .frame(minHeight: 24)
    }

    private var content: some View {
        TileContent(kind: kind, size: size, model: model, dashboard: dashboard).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func header(_ named: Bool) -> some View {
        TileHeader(kind: kind, named: named, open: dashboard.editing ? nil : open)
    }

    /// The large icon, cut by the corner; it steps back when the button comes over it.
    private var logo: some View {
        let solid = dashboard.current.solid == true
        return Image(systemName: kind.icon).font(.system(size: 40, weight: .medium))
            .foregroundStyle(solid ? .white : kind.iconColor)
            .opacity(active && sizeable ? 0.07 : solid ? 0.22 : 0.32)
            .frame(width: 50, height: 50)
            .offset(x: 7, y: -7)
            .accessibilityHidden(true)
    }

    private func resize(_ to: TileSize) { dashboard.resize(kind, to) }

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

/// The name of a tile, or its icon where names are hidden; a button where the tile opens something, so the keyboard reaches it too.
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
            if named {
                Text(kind.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
            } else {
                Image(systemName: kind.icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(kind.iconColor).frame(width: 14)
            }
        }
        .frame(height: 15)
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
struct TileButton: View {
    let symbol: String
    let help: String
    var side: CGFloat = 24
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: side * 0.45, weight: .semibold)).foregroundStyle(.white)
                .frame(width: side, height: side)
                .background(Color.white.opacity(hovering ? 0.34 : 0.22), in: Circle())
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
            .background(Color.white.opacity(targeted ? 0.1 : 0.03), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(on ? Color.white : Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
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
                if dashboard.selection == .event || dashboard.selectedKind != nil {
                    Picker("", selection: Binding(get: { dashboard.size(dashboard.selectedKind) }, set: { dashboard.resize(dashboard.selectedKind, $0) })) {
                        ForEach(TileSize.allCases, id: \.self) { Text($0.letter).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .accessibilityLabel(L("Misura", "Size"))
                }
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
        if dashboard.selection == .event { return L("Scegli la misura del prossimo evento", "Choose the size of the next event") }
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
            // As many as fit beside the profile.
            HStack(spacing: 0) {
                if !list.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        ForEach(Array((1...list.count).reversed()), id: \.self) { row(Array(list.prefix($0))) }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func row(_ list: [Hint]) -> some View {
        HStack(spacing: 6) {
            ForEach(list) { hint in
                Button(action: hint.run) {
                    HStack(spacing: 7) {
                        Circle().fill(hint.color).frame(width: 7, height: 7)
                        Text(hint.text).foregroundStyle(.primary)
                        Text(hint.action + " ›").fontWeight(.semibold).foregroundStyle(Color(red: 0.62, green: 0.79, blue: 1))
                    }
                    .font(.system(size: 12)).lineLimit(1).fixedSize()
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Color.black.opacity(0.28), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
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

/// The content of one tile: its value on one line, or its controls, which spread out with more room.
private struct TileContent: View {
    let kind: WidgetKind
    let size: TileSize
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard

    var body: some View {
        switch kind {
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
        case .note: NoteTile(model: model, notes: model.notes, large: size.tall)
        case .launcher, .launcherWide: LauncherWidget(dashboard: dashboard, large: size.tall)
        case .shortcuts: ShortcutsWidget(dashboard: dashboard, large: size.tall)
        case .quickActions: QuickActionsWidget(actions: model.quickActions, large: size.tall)
        case .mail: MailTile(mail: model.mail)
        case .events, .quote, .mirror, .dayProgress, .empty: Color.clear
        }
    }
}

/// The value of a tile and a short note next to it.
private struct Glance: View {
    let value: String
    var note = ""
    var color = Color.white
    var noteColor = Color.white.opacity(0.8)
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(value).font(.system(size: 20, weight: .semibold)).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
            if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(noteColor).lineLimit(1) }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Small: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8)).lineLimit(2) }
}

/// Today's reminders, the overdue ones included and pointed out, or that there are none left.
private struct TodoTile: View {
    @ObservedObject var agenda: Agenda
    var body: some View {
        let today = agenda.reminders.filter { !$0.done && $0.forToday }
        let overdue = today.filter(\.overdue).count
        if agenda.remindersDenied {
            Small(L("Promemoria non accessibili", "No access to Reminders"))
        } else if today.isEmpty {
            HStack(spacing: 5) {
                Image(systemName: "checkmark").font(.system(size: 15, weight: .bold))
                Text(L("Tutto fatto", "All done")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        } else if overdue > 0 {
            Glance(value: "\(today.count)", note: L(overdue == 1 ? "1 scaduto" : "\(overdue) scaduti", "\(overdue) overdue"), noteColor: overdueColor)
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
                if let problem = weather.problem {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 10)).foregroundStyle(.orange)
                        .help(L("Dato delle \(timeText(weather.updated)). ", "From \(timeText(weather.updated)). ") + problem)
                        .accessibilityLabel(L("Dato delle \(timeText(weather.updated)). ", "From \(timeText(weather.updated)). ") + problem)
                }
                // The words where they fit, or else the symbol.
                ViewThatFits(in: .horizontal) {
                    Text(now.text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8)).fixedSize()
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
        let known = AIService.allCases.compactMap { service in
            limits.outcomes[service]?.limits.first.map { (name: service.name, percent: $0.percent) }
        }
        if let top = known.max(by: { $0.percent < $1.percent }) {
            Glance(value: "\(Int(top.percent.rounded()))%", note: top.name, color: top.percent >= 90 ? .red : .white)
                .help(known.map { "\($0.name) \(Int($0.percent.rounded()))%" }.joined(separator: " · "))
        } else if limits.outcomes.isEmpty {
            Small(L("Da attivare in Sviluppo", "Turn on in Develop"))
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
                Text(track.artist).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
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
    @ObservedObject var notes: Notes
    let large: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextField(L("Scrivi e Invio", "Type, Return"), text: $model.draft)
                .textFieldStyle(.plain).font(.system(size: 11))
                .padding(.horizontal, 7).frame(height: 24)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                .onSubmit { model.saveNote() }
                .overlay(alignment: .trailing) {
                    if let problem = notes.fileProblem {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.orange)
                            .padding(.trailing, 7).help(problem.text).accessibilityLabel(problem.text)
                    }
                }
                // Clear of the button in the corner.
                .padding(.top, large ? 6 : 0)
            if large {
                ForEach(notes.all.sorted { $0.updated > $1.updated }.prefix(3)) { note in
                    Text(note.title).font(.system(size: 12)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct LauncherWidget: View {
    @ObservedObject var dashboard: Dashboard
    let large: Bool
    var body: some View {
        // More apps than fit scroll; the button to add one stays in sight.
        HStack(alignment: .bottom, spacing: 4) {
            if large {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 8)], alignment: .leading, spacing: 8) { apps(36) }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 4) { apps(24) } }
            }
            Button { dashboard.addToLauncher() } label: {
                Image(systemName: "plus").frame(width: 24, height: 24).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help(L("Aggiungi app, cartelle o documenti", "Add apps, folders or documents"))
            .accessibilityLabel(L("Aggiungi al lanciatore", "Add to launcher"))
        }
    }

    private func apps(_ side: CGFloat) -> some View {
        ForEach(dashboard.current.launcher, id: \.self) { path in
            Button { NSWorkspace.shared.open(URL(fileURLWithPath: path)) } label: {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: side, height: side)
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

private struct ShortcutsWidget: View {
    @ObservedObject var dashboard: Dashboard
    let large: Bool
    @State private var available: [String] = []
    var body: some View {
        let chosen = dashboard.current.shortcuts
        HStack(alignment: .bottom, spacing: 4) {
            if large {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 6)], alignment: .leading, spacing: 6) { names }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 4) { names } }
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

    private var names: some View {
        ForEach(dashboard.current.shortcuts, id: \.self) { name in
            Button { Task.detached { _ = runTool("/usr/bin/shortcuts", ["run", name], timeout: 120) } } label: {
                Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .contextMenu { Button(L("Togli", "Remove")) { dashboard.current.shortcuts.removeAll { $0 == name } } }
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
