import AppKit
import SwiftUI

enum WidgetKind: String, Codable, CaseIterable, Identifiable {
    case events, reminders, weather, nowPlaying, launcher, launcherWide, shortcuts, quote, dayProgress, screenTime,
         quickActions, pomodoro, system, mirror, note, limits, empty
    var id: String { rawValue }

    var title: String {
        switch self {
        case .events: return L("Eventi", "Events")
        case .reminders: return L("Promemoria", "Reminders")
        case .weather: return L("Meteo", "Weather")
        case .nowPlaying: return L("In riproduzione", "Now playing")
        case .launcher: return L("Lanciatore", "Launcher")
        case .launcherWide: return L("Lanciatore (due slot)", "Launcher (two slots)")
        case .shortcuts: return L("Comandi Rapidi", "Shortcuts")
        case .quote: return L("Citazione", "Quote")
        case .dayProgress: return L("Avanzamento giornata", "Day progress")
        case .screenTime: return L("Tempo di utilizzo", "Screen time")
        case .quickActions: return L("Azioni rapide", "Quick actions")
        case .pomodoro: return "Pomodoro"
        case .system: return L("Sistema", "System")
        case .mirror: return L("Specchio", "Mirror")
        case .note: return L("Nota rapida", "Quick note")
        case .limits: return L("Limiti AI", "AI limits")
        case .empty: return L("Vuoto", "Empty")
        }
    }

    var icon: String {
        switch self {
        case .events: return "calendar"
        case .reminders: return "checklist"
        case .weather: return "cloud.sun"
        case .nowPlaying: return "music.note"
        case .launcher, .launcherWide: return "square.grid.3x3.fill"
        case .shortcuts: return "square.stack.3d.up"
        case .quote: return "quote.opening"
        case .dayProgress: return "sun.max"
        case .screenTime: return "hourglass"
        case .quickActions: return "switch.2"
        case .pomodoro: return "timer"
        case .system: return "cpu"
        case .mirror: return "person.crop.square"
        case .note: return "note.text"
        case .limits: return "gauge.medium"
        case .empty: return "square.dashed"
        }
    }
}

/// A set of four widgets, chosen by hand or by time of day.
struct Profile: Codable, Identifiable {
    var id = UUID()
    var name: String
    var slots: [WidgetKind]
    var launcher: [String] = []
    var shortcuts: [String] = []
    var auto = false
    var from = 9
    var to = 18

    func covers(hour: Int) -> Bool { from <= to ? (from..<to).contains(hour) : (hour >= from || hour < to) }
}

@MainActor
final class Dashboard: ObservableObject {
    @Published var profiles: [Profile] = [] { didSet { save() } }
    @Published var currentID = UUID() { didSet { UserDefaults.standard.set(currentID.uuidString, forKey: "dashboardProfile") } }
    @Published var editing = false
    private let file = supportFolder.appendingPathComponent("NotchDeck/dashboard.json")
    private var lastAutoHour = -1

    init() {
        profiles = (try? JSONDecoder().decode([Profile].self, from: Data(contentsOf: file))) ?? [
            Profile(name: L("Lavoro", "Work"), slots: [.weather, .limits, .dayProgress, .pomodoro], auto: true, from: 9, to: 18),
            Profile(name: L("Personale", "Personal"), slots: [.nowPlaying, .weather, .launcherWide, .empty]),
        ]
        currentID = UserDefaults.standard.string(forKey: "dashboardProfile").flatMap(UUID.init) ?? profiles[0].id
        if !profiles.contains(where: { $0.id == currentID }) { currentID = profiles[0].id }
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
        let profile = Profile(name: L("Profilo \(profiles.count + 1)", "Profile \(profiles.count + 1)"),
                              slots: [.events, .weather, .quickActions, .pomodoro])
        profiles.append(profile)
        currentID = profile.id
    }

    func deleteCurrent() {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == currentID }
        currentID = profiles[0].id
    }

    func set(_ slot: Int, _ kind: WidgetKind) { current.slots[slot] = kind }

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

/// The first module: four widget slots from the current profile.
struct DashboardView: View {
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings

    var body: some View {
        let slots = dashboard.current.slots
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Dashboard").font(.system(size: 16, weight: .bold))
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
                    Label(dashboard.current.name, systemImage: "briefcase").font(.system(size: 12, weight: .semibold))
                }
                .menuStyle(.borderlessButton).fixedSize()
                .tint(Module.today.color)
                .padding(.horizontal, 8).padding(.vertical, 4).background(Module.today.color.opacity(0.18), in: Capsule())
                Spacer()
                IconButton(symbol: dashboard.editing ? "checkmark" : "square.and.pencil",
                           help: dashboard.editing ? L("Fine", "Done") : L("Scegli i widget", "Choose widgets"),
                           active: dashboard.editing) { dashboard.editing.toggle() }
            }
            MeetingBanner(agenda: model.agenda)
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 8) {
                    if slots[row * 2] == .launcherWide {
                        slot(row * 2)
                    } else {
                        slot(row * 2)
                        slot(row * 2 + 1)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .frame(height: 300, alignment: .top)
    }

    @ViewBuilder
    private func slot(_ index: Int) -> some View {
        let kind = dashboard.current.slots[index]
        VStack(alignment: .leading, spacing: 6) {
            if dashboard.editing {
                Picker("", selection: Binding(get: { kind }, set: { dashboard.set(index, $0) })) {
                    ForEach(WidgetKind.allCases.filter { $0 != .launcherWide || index % 2 == 0 }) { item in
                        Label(item.title, systemImage: item.icon).tag(item)
                    }
                }
                .labelsHidden()
                .accessibilityLabel(L("Widget dello slot \(index + 1)", "Widget for slot \(index + 1)"))
            } else if !settings.hideWidgetHeaders && kind != .empty {
                HStack(spacing: 6) {
                    Image(systemName: kind.icon).font(.system(size: 10, weight: .bold)).foregroundStyle(kind.tint)
                        .frame(width: 20, height: 20)
                        .background(kind.tint.opacity(0.2), in: RoundedRectangle(cornerRadius: 6))
                    Text(kind == .launcherWide ? WidgetKind.launcher.title : kind.title)
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            WidgetView(kind: kind, model: model, dashboard: dashboard)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .opacity(dashboard.editing ? 0.4 : 1)
                .allowsHitTesting(!dashboard.editing)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(WidgetCard(empty: kind == .empty && !dashboard.editing))
        .arrive(index)
    }
}

/// A widget's card: lifts a little under the pointer, like the tiles of the other modules.
private struct WidgetCard: ViewModifier {
    let empty: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background(empty ? Color.clear : Color.white.opacity(hovering ? 0.11 : 0.08), in: RoundedRectangle(cornerRadius: 16))
            .offset(y: hovering && !empty && !reduceMotion ? -1 : 0)
            .animation(.spring(duration: 0.25), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// The next meeting, over the widgets, only when it is close: from fifteen minutes before until it ends.
private struct MeetingBanner: View {
    @ObservedObject var agenda: Agenda

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let next = agenda.meetings.first, let start = next.start, start.timeIntervalSince(context.date) < 15 * 60 {
                let left = start.timeIntervalSince(context.date)
                BannerSlot(key: next.id + (left <= 0 ? "now" : "")) {
                    BannerCard(icon: left <= 0 ? "video" : "bell.badge", color: Module.today.color, pulse: left > 0 && left < 300,
                               title: left <= 0 ? L("Adesso: ", "Now: ") + next.title : "\(countdown(to: start).capitalizedFirst): \(next.title)",
                               detail: "\(timeText(start))–\(next.end.map(timeText) ?? "")" + (next.location.isEmpty ? "" : " · \(next.location)")) {
                        if let link = next.link { Chip(title: L("Entra", "Join"), color: .blue) { NSWorkspace.shared.open(link) } }
                    }
                }
                .frame(height: 46)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }
}

extension WidgetKind {
    /// The colour of the widget's icon: the colour of the module it comes from, where there is one.
    var tint: Color {
        switch self {
        case .events: return Module.calendar.color
        case .reminders: return Module.todo.color
        case .weather: return .yellow
        case .nowPlaying: return .pink
        case .launcher, .launcherWide: return .blue
        case .shortcuts: return .indigo
        case .quote: return .mint
        case .dayProgress: return Module.day.color
        case .screenTime: return Module.screenTime.color
        case .quickActions: return .cyan
        case .pomodoro: return .orange
        case .system: return Module.system.color
        case .mirror: return .gray
        case .note: return Module.notes.color
        case .limits: return .orange
        case .empty: return .clear
        }
    }
}

/// The content of one widget.
struct WidgetView: View {
    let kind: WidgetKind
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard

    var body: some View {
        switch kind {
        case .events: EventsWidget(agenda: model.agenda)
        case .reminders: RemindersWidget(agenda: model.agenda, tasks: model.tasks)
        case .weather: WeatherWidget(weather: model.weather, settings: model.settings)
        case .nowPlaying: NowPlayingWidget(media: model.media)
        case .launcher, .launcherWide: LauncherWidget(dashboard: dashboard, perRow: kind == .launcherWide ? 10 : 6)
        case .shortcuts: ShortcutsWidget(dashboard: dashboard)
        case .quote: QuoteWidget()
        case .dayProgress: WorkdayWidget(agenda: model.agenda, settings: model.settings)
        case .screenTime: ScreenTimeWidget(screenTime: model.screenTime)
        case .quickActions: QuickActionsWidget(actions: model.quickActions)
        case .pomodoro: PomodoroWidget(focus: model.focus)
        case .system: SystemWidget(system: model.system)
        case .mirror: MirrorView().clipShape(RoundedRectangle(cornerRadius: 10))
        case .note: NoteWidget(model: model)
        case .limits: LimitsWidget(limits: model.limits)
        case .empty: Color.clear
        }
    }
}

private struct EventsWidget: View {
    @ObservedObject var agenda: Agenda
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if agenda.meetings.isEmpty { Muted(L("Nient'altro oggi", "Nothing else today")) }
            ForEach(agenda.meetings.prefix(2)) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Muted("\(timeText(item.start ?? Date())) – \(timeText(item.end ?? Date())) · \(countdown(to: item.start ?? Date()))")
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if let link = item.link {
                        IconButton(symbol: "video.fill", help: L("Entra", "Join")) { NSWorkspace.shared.open(link) }
                    }
                }
            }
        }
    }
}

private struct RemindersWidget: View {
    @ObservedObject var agenda: Agenda
    let tasks: Tasks
    var body: some View {
        let open = agenda.reminders.filter { !$0.done }.sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
        VStack(alignment: .leading, spacing: 6) {
            if open.isEmpty { Muted(L("Nessun promemoria", "No reminders")) }
            ForEach(open.prefix(2)) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        if let start = item.start { Muted(dayText(start)).foregroundStyle(item.overdue ? .red : .secondary) }
                    }
                    Spacer(minLength: 4)
                    Button { tasks.toggle(item) } label: { Image(systemName: "circle").font(.system(size: 16)) }
                        .buttonStyle(.plain).accessibilityLabel(L("Completa", "Complete"))
                }
            }
        }
    }
}

private struct WeatherWidget: View {
    @ObservedObject var weather: Weather
    @ObservedObject var settings: Settings
    var body: some View {
        if let now = weather.now {
            HStack(spacing: 10) {
                Image(systemName: now.symbol).symbolRenderingMode(.multicolor).font(.system(size: 30))
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(Int(now.temperature.rounded()))°").font(.system(size: 26, weight: .bold))
                    Text(weather.place).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Muted(now.text)
                }
                Spacer(minLength: 4)
                VStack(alignment: .leading, spacing: 3) {
                    Label("\(Int(now.wind)) km/h", systemImage: "wind")
                    Label("\(now.humidity)%", systemImage: "humidity")
                    Label("\(Int(now.high.rounded()))° / \(Int(now.low.rounded()))°", systemImage: "thermometer.medium")
                }
                .font(.system(size: 11))
            }
        } else {
            Muted(weather.problem ?? L("Caricamento…", "Loading…"))
        }
    }
}

private struct NowPlayingWidget: View {
    @ObservedObject var media: Media
    var body: some View {
        if let track = media.track {
            HStack(spacing: 10) {
                Group {
                    if let art = track.artwork {
                        AsyncImage(url: art) { $0.resizable() } placeholder: { Color.white.opacity(0.1) }
                    } else if let icon = media.icon {
                        Image(nsImage: icon).resizable()
                    }
                }
                .frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Muted(track.artist).lineLimit(1)
                    HStack(spacing: 14) {
                        Button { media.command(.previous) } label: { Image(systemName: "backward.fill") }
                            .accessibilityLabel(L("Precedente", "Previous"))
                        Button { media.command(.toggle) } label: { Image(systemName: track.playing ? "pause.fill" : "play.fill") }
                            .accessibilityLabel(track.playing ? L("Pausa", "Pause") : L("Riproduci", "Play"))
                        Button { media.command(.next) } label: { Image(systemName: "forward.fill") }
                            .accessibilityLabel(L("Successivo", "Next"))
                    }
                    .buttonStyle(.plain).font(.system(size: 14)).padding(.top, 2)
                }
            }
        } else {
            Muted(L("Niente in riproduzione in Musica, Spotify o VLC", "Nothing playing in Music, Spotify or VLC"))
        }
    }
}

private struct LauncherWidget: View {
    @ObservedObject var dashboard: Dashboard
    let perRow: Int
    var body: some View {
        let items = dashboard.current.launcher
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 8), count: perRow), alignment: .leading, spacing: 8) {
            ForEach(items, id: \.self) { path in
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: path)) } label: {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .help(FileManager.default.displayName(atPath: path))
                .accessibilityLabel(FileManager.default.displayName(atPath: path))
                .contextMenu {
                    Button(L("Togli dal lanciatore", "Remove from launcher")) { dashboard.removeFromLauncher(path) }
                }
            }
            Button { dashboard.addToLauncher() } label: {
                Image(systemName: "plus").frame(width: 36, height: 36).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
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
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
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
            Text("“\(quote.0)”").font(.system(size: 12, weight: .medium)).italic().lineLimit(4)
            Muted("— \(quote.1)")
        }
    }
}

private struct WorkdayWidget: View {
    @ObservedObject var agenda: Agenda
    @ObservedObject var settings: Settings
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let calendar = Calendar.current
            let start = calendar.date(bySettingHour: settings.workStart, minute: 0, second: 0, of: context.date)!
            let end = calendar.date(bySettingHour: settings.workEnd, minute: 0, second: 0, of: context.date)!
            let total = max(end.timeIntervalSince(start), 1)
            let done = min(max(context.date.timeIntervalSince(start), 0), total)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(done >= total ? L("Giornata finita", "Day done") : L("\(durationText(total - done)) rimaste", "\(durationText(total - done)) left"))
                        .font(.system(size: 16, weight: .bold))
                    Spacer()
                    Muted("\(settings.workStart):00 – \(settings.workEnd):00")
                }
                ProgressView(value: done, total: total).tint(.blue)
                if let next = agenda.meetings.first { Muted(L("Prossimo: \(next.title)", "Next: \(next.title)")).lineLimit(1) }
            }
        }
    }
}

private struct ScreenTimeWidget: View {
    @ObservedObject var screenTime: ScreenTime
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(durationText(screenTime.total)).font(.system(size: 20, weight: .bold))
                Muted(L("oggi", "today"))
            }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(screenTime.topApps.prefix(3), id: \.bundle) { app in
                    HStack {
                        Text(screenTime.name(app.bundle)).font(.system(size: 11)).lineLimit(1)
                        Spacer()
                        Muted(durationText(app.seconds))
                    }
                }
            }
        }
    }
}

private struct PomodoroWidget: View {
    @ObservedObject var focus: FocusTimer
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(focus.text).font(.system(size: 24, weight: .bold)).monospacedDigit()
                Muted(focus.running ? L("In corso", "Running") : L("In pausa", "Paused"))
            }
            Spacer()
            IconButton(symbol: "arrow.counterclockwise", help: L("Azzera", "Reset")) { focus.reset() }
            IconButton(symbol: focus.running ? "pause.fill" : "play.fill", help: focus.running ? L("Pausa", "Pause") : L("Avvia", "Start"),
                       active: true) { focus.toggle() }
        }
    }
}

private struct SystemWidget: View {
    @ObservedObject var system: SystemStats
    var body: some View {
        VStack(spacing: 6) {
            Bar(label: "CPU", detail: "\(Int(system.cpu))%", percent: system.cpu, color: .green)
            Bar(label: "RAM", detail: "\(Int(system.ram))%", percent: system.ram, color: .blue)
            Bar(label: L("Disco", "Disk"), detail: "\(Int(system.disk))%", percent: system.disk, color: .purple)
        }
    }
}

private struct NoteWidget: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(L("Scrivi e premi Invio", "Type and press Return"), text: $model.draft)
                .textFieldStyle(.plain).font(.system(size: 12))
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(chipColor, in: RoundedRectangle(cornerRadius: 8))
                .onSubmit { model.saveNote() }
            ForEach(Array(model.notes.latest.enumerated()), id: \.offset) { _, title in
                Button { model.module = .notes } label: { Muted(title).lineLimit(1) }.buttonStyle(.plain)
            }
        }
    }
}

/// Claude and Codex side by side: an animated mark, then each usage window with its reset time.
private struct LimitsWidget: View {
    @ObservedObject var limits: Limits
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            column("Claude", limits.claude, Color(red: 0.85, green: 0.47, blue: 0.34)) { ClaudeMark(color: $0) }
            column("Codex", limits.codex, Color(white: 0.92)) { CodexMark(color: $0) }
        }
    }

    private func column<Mark: View>(_ name: String, _ outcome: Outcome, _ color: Color,
                                    @ViewBuilder mark: (Color) -> Mark) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                mark(color).frame(width: 18, height: 18)
                Text(name).font(.system(size: 12, weight: .semibold))
            }
            if let problem = outcome.problem { Muted(problem).lineLimit(2) }
            ForEach(outcome.limits.prefix(2)) { limit in
                bar(limit, color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func bar(_ limit: Limit, _ color: Color) -> Bar {
        let label: String = limit.duration == fiveHours ? "5 h" : limit.name
        var detail: String = "\(Int(limit.percent.rounded()))%"
        if let reset = limit.reset { detail += " · " + countdown(to: reset) }
        var tint: Color = color
        if limit.percent >= 90 { tint = .red }
        else if limit.percent >= 70 { tint = .orange }
        return Bar(label: label, detail: detail, percent: limit.percent, color: tint)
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
