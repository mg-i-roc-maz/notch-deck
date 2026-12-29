import AppKit
import SwiftUI

/// What a medium or large tile adds to its value: the next hours, the first reminders, the bars behind a percentage.
struct TileDetails: View {
    let kind: WidgetKind
    let size: TileSize
    @ObservedObject var model: Model

    /// The kinds whose content is already a row of controls or a text: with more room they spread out instead of adding a second part.
    static func spreads(_ kind: WidgetKind) -> Bool {
        [.launcher, .launcherWide, .shortcuts, .quickActions, .note].contains(kind)
    }

    var body: some View {
        switch kind {
        case .reminders: TodoDetails(model: model, agenda: model.agenda, settings: model.settings, size: size)
        case .weather: WeatherDetails(weather: model.weather, size: size)
        case .water: WaterDetails(health: model.health, settings: model.settings, size: size)
        case .limits: LimitsDetails(limits: model.limits, size: size)
        case .dev: DevDetails(vpn: model.vpn, hosts: model.hosts, terminals: model.terminals, size: size)
        case .screenTime: ScreenTimeDetails(screenTime: model.screenTime, size: size)
        case .system: SystemDetails(system: model.system, size: size)
        case .nowPlaying: MusicDetails(media: model.media, size: size)
        case .shelf: ShelfDetails(shelf: model.shelf, size: size)
        case .pomodoro: FocusDetails(focus: model.focus)
        case .mail: MailDetails(mail: model.mail, size: size)
        default: EmptyView()
        }
    }
}

private extension TileSize {
    /// How many lines of a list fit.
    var lines: Int { self == .extra ? 6 : self == .large ? 4 : 2 }
}

/// A line of a list in a tile: a ring or a dot, the text and, in a large tile, a note at the end.
private struct Line: View {
    let text: String
    var note = ""
    var color: Color?
    let large: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let color { Circle().fill(color).frame(width: 7, height: 7) } else { Circle().strokeBorder(.white, lineWidth: 1.5).frame(width: 9, height: 9) }
            Text(text).font(.system(size: large ? 12 : 11, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
            if large, !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).fixedSize() }
        }
        .frame(height: large ? 16 : 15)
        .accessibilityElement(children: .combine)
    }
}

/// The lines of a list, or what to say when there are none.
private struct Lines<Content: View>: View {
    let empty: String?
    let large: Bool
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let empty { Text(empty).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8)).lineLimit(2) } else { content }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Meter: View {
    let name: String
    let value: String
    let share: Double
    var color = Color.white

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
                Text(value).monospacedDigit().fixedSize()
            }
            .font(.system(size: 11, weight: .medium))
            GrowBar(value: share, color: color).frame(height: 5)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The meetings that follow, each with its calendar's colour and its time; the last line counts those left out.
struct MeetingLines: View {
    let items: [Item]
    /// How many lines fit.
    let room: Int

    var body: some View {
        let shown = items.count > room ? max(room - 1, 1) : items.count
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(items.prefix(shown))) { item in
                Line(text: item.title, note: item.start.map(timeText) ?? "", color: item.color, large: true)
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
private struct TodoDetails: View {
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

private struct WeatherDetails: View {
    @ObservedObject var weather: Weather
    let size: TileSize
    private var large: Bool { size.tall }

    /// Every hour across the panel; in less room every other one.
    private func shown(_ hours: [Conditions.Hour]) -> [Conditions.Hour] {
        if size == .extra { return Array(hours.prefix(8)) }
        return hours.enumerated().filter { $0.offset % 2 == 1 }.prefix(large ? 5 : 3).map(\.element)
    }

    var body: some View {
        if let now = weather.now {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(shown(now.hours)) { hour in
                        VStack(spacing: large ? 4 : 3) {
                            Text(hour.name).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
                            if large { Image(systemName: hour.symbol).symbolRenderingMode(.multicolor).font(.system(size: size == .extra ? 18 : 13)).frame(height: size == .extra ? 22 : 15) }
                            Text("\(Int(hour.temperature.rounded()))°").font(.system(size: size == .extra ? 18 : 13, weight: .semibold)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                }
                if large, let tomorrow = now.tomorrow {
                    HStack(spacing: 5) {
                        Text(L("Domani", "Tomorrow"))
                        if size != .extra { Spacer(minLength: 0) }
                        Text("\(Int(tomorrow.low.rounded()))° / \(Int(tomorrow.high.rounded()))°").monospacedDigit()
                        if size == .extra, !now.sunset.isEmpty { Text("· " + L("Tramonto", "Sunset") + " \(now.sunset)") }
                    }
                    .font(.system(size: 11, weight: .medium))
                }
            }
        }
    }
}

private struct WaterDetails: View {
    @ObservedObject var health: Health
    @ObservedObject var settings: Settings
    let size: TileSize
    private var large: Bool { size.tall }
    var body: some View {
        let goal = max(settings.waterGoal, 1), had = health.today.water
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: min(goal, 8)), alignment: .leading, spacing: 5) {
                ForEach(0..<goal, id: \.self) { glass in
                    Image(systemName: "drop.fill").font(.system(size: size == .extra ? 26 : large ? 15 : 9)).foregroundStyle(.white.opacity(glass < had ? 1 : 0.35))
                }
            }
            if large {
                Text(had >= goal ? L("Obiettivo raggiunto", "Goal reached")
                     : L(goal - had == 1 ? "Ne manca 1 all'obiettivo" : "Ne mancano \(goal - had) all'obiettivo", "\(goal - had) to go"))
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("\(had) bicchieri su \(goal)", "\(had) of \(goal) glasses"))
    }
}

private struct LimitsDetails: View {
    @ObservedObject var limits: Limits
    let size: TileSize
    private var large: Bool { size.tall }
    var body: some View {
        // Across the panel, the weekly limits too.
        let count = size == .extra ? 2 : 1
        let known = AIService.allCases.flatMap { service in
            (limits.outcomes[service]?.limits ?? []).prefix(count).map { (name: service.name, limit: $0) }
        }
        VStack(spacing: large ? 8 : 6) {
            ForEach(Array(known.enumerated()), id: \.offset) { _, item in
                Meter(name: item.name + (size == .extra ? " · " + item.limit.name : "") + (large ? reset(item.limit) : ""),
                      value: "\(Int(item.limit.percent.rounded()))%", share: item.limit.percent / 100,
                      color: item.limit.percent >= 90 ? .red : .white)
            }
        }
    }

    private func reset(_ limit: Limit) -> String {
        guard let date = limit.reset else { return "" }
        let today = Calendar.current.isDateInToday(date)
        return L(" · si azzera ", " · resets ") + (today ? L("alle ", "at ") + timeText(date) : dayText(date).lowercased())
    }
}

private struct DevDetails: View {
    @ObservedObject var vpn: VPN
    @ObservedObject var hosts: Hosts
    @ObservedObject var terminals: Terminals
    let size: TileSize
    private var large: Bool { size.tall }
    var body: some View {
        let networks = vpn.connections.filter { $0.state != .off }.map { ($0.name, "VPN") }
        let profiles = hosts.profiles.filter(\.active).map { ($0.name, "Hosts") }
        let commands = terminals.sessions.filter(\.busy).map { ($0.command, L("Terminale", "Terminal")) }
        let names: [(String, String)] = networks + profiles + commands
        Lines(empty: names.isEmpty ? L("Nessuna VPN o comando attivo", "No VPN or command running") : nil, large: large) {
            ForEach(Array(names.prefix(size.lines).enumerated()), id: \.offset) { _, item in
                Line(text: item.0, note: item.1, color: .green, large: large)
            }
        }
    }
}

private struct ScreenTimeDetails: View {
    @ObservedObject var screenTime: ScreenTime
    let size: TileSize
    private var large: Bool { size.tall }
    var body: some View {
        let total = max(screenTime.total, 1)
        VStack(spacing: 6) {
            ForEach(screenTime.topApps.prefix(size == .extra ? 4 : large ? 3 : 2), id: \.bundle) { app in
                Meter(name: screenTime.name(app.bundle), value: large ? durationText(app.seconds) : "\(Int((app.seconds / total * 100).rounded()))%",
                      share: app.seconds / total)
            }
        }
    }
}

private struct SystemDetails: View {
    @ObservedObject var system: SystemStats
    let size: TileSize
    private var large: Bool { size.tall }
    var body: some View {
        VStack(spacing: 6) {
            if large { Meter(name: "CPU", value: "\(Int(system.cpu))%", share: system.cpu / 100) }
            Meter(name: "RAM", value: "\(Int(system.ram))%", share: system.ram / 100)
            Meter(name: L("Disco", "Disk"), value: "\(Int(system.disk))%", share: system.disk / 100, color: system.disk >= 85 ? .orange : .white)
        }
    }
}

private struct MusicDetails: View {
    @ObservedObject var media: Media
    let size: TileSize
    private var large: Bool { size.tall }
    var body: some View {
        if let track = media.track {
            HStack(spacing: large ? 14 : 6) {
                TileButton(symbol: "backward.fill", help: L("Precedente", "Previous"), side: large ? 34 : 24) { media.command(.previous) }
                if large {
                    TileButton(symbol: track.playing ? "pause.fill" : "play.fill", help: track.playing ? L("Pausa", "Pause") : L("Riproduci", "Play"), side: 42) {
                        media.command(.toggle)
                    }
                }
                TileButton(symbol: "forward.fill", help: L("Successivo", "Next"), side: large ? 34 : 24) { media.command(.next) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: large ? .center : .bottomTrailing)
        }
    }
}

private struct ShelfDetails: View {
    @ObservedObject var shelf: Shelf
    let size: TileSize
    private var large: Bool { size.tall }
    var body: some View {
        Lines(empty: shelf.files.isEmpty ? L("Trascina qui i file", "Drop files here") : nil, large: large) {
            ForEach(Array(shelf.files.prefix(size.lines)), id: \.self) { Line(text: $0.lastPathComponent, color: .white, large: large) }
        }
    }
}

private struct FocusDetails: View {
    @ObservedObject var focus: FocusTimer
    var body: some View {
        let share = 1 - focus.remaining / FocusTimer.length
        Meter(name: focus.running ? L("In corso", "Running") : L("In pausa", "Paused"), value: "\(Int((share * 100).rounded()))%", share: share)
    }
}

private struct MailDetails: View {
    @ObservedObject var mail: Mail
    let size: TileSize
    private var large: Bool { size.tall }
    var body: some View {
        Lines(empty: mail.messages.isEmpty ? "" : nil, large: large) {
            ForEach(mail.messages.prefix(size.lines)) { message in
                Line(text: large ? message.subject : message.sender, note: large ? String(message.sender.prefix(16)) : "", color: .white, large: large)
            }
        }
    }
}
