import AppKit
import SwiftUI

/// What a medium or large tile adds to its value: the next hours, the first reminders, the bars behind a percentage.
struct TileDetails: View {
    let kind: WidgetKind
    let size: TileSize
    @ObservedObject var model: Model
    /// Leaves out the next meeting, when it is already beside the list.
    var later = false

    /// The kinds whose content is already a row of controls or a text: with more room they spread out instead of adding a second part.
    static func spreads(_ kind: WidgetKind) -> Bool {
        [.launcher, .launcherWide, .shortcuts, .quickActions, .quote, .note, .mirror].contains(kind)
    }

    var body: some View {
        switch kind {
        case .events: EventsDetails(agenda: model.agenda, size: size, later: later)
        case .reminders: TodoDetails(agenda: model.agenda, size: size)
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

private struct EventsDetails: View {
    @ObservedObject var agenda: Agenda
    let size: TileSize
    let later: Bool
    private var large: Bool { size.tall }
    var body: some View {
        let list = agenda.meetings.dropFirst(later ? 1 : 0).prefix(size.lines)
        Lines(empty: list.isEmpty ? L("Nessun altro evento oggi", "Nothing else today") : nil, large: large) {
            ForEach(Array(list)) { item in
                Line(text: item.title, note: item.start.map(timeText) ?? "", color: item.color, large: large)
            }
        }
    }
}

private struct TodoDetails: View {
    @ObservedObject var agenda: Agenda
    let size: TileSize
    private var large: Bool { size.tall }
    var body: some View {
        // Dated ones first, the oldest on top, as they are due.
        let open = agenda.reminders.filter { !$0.done }.sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }.prefix(size.lines)
        Lines(empty: open.isEmpty ? L("Niente da fare", "Nothing to do") : nil, large: large) {
            ForEach(Array(open)) { item in
                Line(text: item.title, note: item.start.map { dayText($0).lowercased() } ?? "", large: large)
            }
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
        let known = [("Claude", limits.claude.limits), ("Codex", limits.codex.limits)]
            .flatMap { name, list in list.prefix(count).map { (name: name, limit: $0) } }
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
