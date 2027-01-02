import AppKit
import SwiftUI

enum WidgetKind: String, Codable, CaseIterable, Identifiable {
    case events, reminders, weather, water, limits, dev, screenTime, system, nowPlaying, shelf, pomodoro, note,
         launcher, shortcuts, quickActions, quote, mirror, mail, timeMachine,
         launcherWide, dayProgress, empty
    var id: String { rawValue }

    /// The tiles offered in Customize.
    static var catalog: [WidgetKind] { allCases.filter { !retired.contains($0) } }

    /// Saved by earlier versions: still read, no longer offered. The calendar is now part of the first tile, the shortcuts of the launcher.
    static let retired: Set<WidgetKind> = [.events, .shortcuts, .quote, .mirror, .launcherWide, .dayProgress, .empty]

    var title: String {
        switch self {
        case .events: return L("Calendario", "Calendar")
        case .reminders: return L("Da fare", "To do")
        case .weather: return L("Meteo", "Weather")
        case .water: return L("Salute", "Health")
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
        case .timeMachine: return "Time Machine"
        case .dayProgress: return L("Avanzamento giornata", "Day progress")
        case .empty: return L("Vuoto", "Empty")
        }
    }

    var icon: String {
        switch self {
        case .events: return "calendar"
        case .reminders: return "checklist"
        case .weather: return "cloud.sun"
        case .water: return "heart.fill"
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
        case .timeMachine: return "clock.arrow.circlepath"
        case .dayProgress: return "sun.max"
        case .empty: return "square.dashed"
        }
    }

    /// The largest size with something more to show.
    var largest: TileSize {
        switch self {
        case .pomodoro: return .medium
        case .nowPlaying, .shelf, .note, .quickActions: return .large
        default: return .extra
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
    /// Every tile of the catalogue can be shown at once.
    static let maxTiles = WidgetKind.catalog.count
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
        // The shortcuts are now in the launcher, which takes the place and the size of their tile where there was none.
        if let index = copy.slots.firstIndex(of: .shortcuts), !copy.slots.contains(.launcher) {
            copy.slots[index] = .launcher
            let size = profile.sizes?[WidgetKind.shortcuts.rawValue]
            copy.sizes?[WidgetKind.launcher.rawValue] = size
        }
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

    /// After the introduction: the ready-made profiles lose the tiles of the sections turned off, down to the fewest a profile can have.
    func leaveOut(_ off: Set<Module>) {
        func fits(_ kind: WidgetKind) -> Bool { !(kind.module.map(off.contains) ?? false) }
        profiles = profiles.map { profile in
            var copy = profile
            copy.slots.removeAll { !fits($0) }
            for kind in WidgetKind.catalog where copy.slots.count < Self.minTiles && fits(kind) && !copy.slots.contains(kind) { copy.slots.append(kind) }
            return copy
        }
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
    /// One already shown moves there; a new one is put there, or takes the place when there is no room for more.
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
        return Self.fit(current.sizes?[kind.rawValue] ?? .small, kind)
    }

    /// No larger than the tile has something to show for.
    private static func fit(_ size: TileSize, _ kind: WidgetKind) -> TileSize { size.step > kind.largest.step ? kind.largest : size }

    /// The sizes offered for a tile, or for the first one when there is no kind.
    static func sizes(_ kind: WidgetKind?) -> [TileSize] { TileSize.allCases.filter { $0.step <= (kind?.largest ?? .extra).step } }

    func resize(_ kind: WidgetKind?, _ wanted: TileSize) {
        let size = kind.map { Self.fit(wanted, $0) } ?? wanted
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
        PanelController.lowered { if panel.runModal() == .OK { current.launcher += panel.urls.map(\.path).filter { !current.launcher.contains($0) } } }
    }

    /// An icon let go on another takes its place.
    func moveInLauncher(_ path: String, to other: String) {
        var apps = current.launcher
        guard path != other, let from = apps.firstIndex(of: path), let to = apps.firstIndex(of: other) else { return }
        apps.remove(at: from)
        apps.insert(path, at: to)
        current.launcher = apps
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
