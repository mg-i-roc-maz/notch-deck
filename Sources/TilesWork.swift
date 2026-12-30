import AppKit
import SwiftUI

// MARK: - Develop

/// The VPNs with their button, the hosts profiles with a switch and the commands running, with a way to their terminal.
struct DevTile: View {
    @ObservedObject var vpn: VPN
    @ObservedObject var hosts: Hosts
    @ObservedObject var terminals: Terminals
    let size: TileSize
    @Environment(\.tileNamed) private var named
    private let ink = WidgetKind.dev.fillColor
    private let lit = RGB(0x8ce8b4).color

    var body: some View {
        let networks = vpn.byUse
        let profiles = hosts.byUse
        let busy = terminals.sessions.filter(\.busy)
        switch size {
        case .small:
            if let first = networks.first {
                TileRow(kind: .dev, title: first.name.localizedCaseInsensitiveContains("vpn") ? first.name : "VPN \(first.name)", light: first.state == .on ? lit : nil) {
                    button(first)
                }
                .help(vpn.problem ?? "")
            } else if let first = profiles.first {
                TileRow(kind: .dev, title: "Hosts \(first.name)") { TileSwitch(on: first.active, name: first.name, ink: ink) { hosts.toggle(first) }.disabled(hosts.busy) }
                    .help(hosts.problem ?? "")
            } else {
                TileRow(kind: .dev) { Glance(value: "\(busy.count)", note: L(busy.count == 1 ? "comando" : "comandi", busy.count == 1 ? "command" : "commands")) }
            }
        case .medium:
            HStack(spacing: 14) {
                if named { TileHead(kind: .dev).frame(maxHeight: .infinity, alignment: .top) }
                VStack(spacing: 6) {
                    if let first = networks.first { network(first) }
                    if let first = profiles.first { host(first) }
                    if networks.isEmpty || profiles.isEmpty { ForEach(busy.prefix(networks.isEmpty && profiles.isEmpty ? 2 : 1)) { command($0) } }
                    if networks.isEmpty, profiles.isEmpty, busy.isEmpty { Small(L("Nessuna VPN o profilo hosts", "No VPN or hosts profile")) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.trailing, 24)
            }
        case .large:
            VStack(alignment: .leading, spacing: 0) {
                if named { head }
                Spacer(minLength: 2)
                VStack(spacing: 4) {
                    let room = named ? 4 : 3
                    // Room for a hosts profile and a command, when there are some, before the third VPN.
                    let others = min(profiles.count, 1) + min(busy.count, 1)
                    let shown = networks.prefix(room - others)
                    let left = room - shown.count
                    let shownProfiles = profiles.prefix(max(left - min(busy.count, 1), 0))
                    ForEach(shown) { network($0) }
                    ForEach(shownProfiles) { host($0) }
                    ForEach(busy.prefix(left - shownProfiles.count)) { command($0) }
                    if networks.isEmpty, profiles.isEmpty, busy.isEmpty { Small(L("Nessuna VPN, profilo o comando", "No VPN, profile or command")) }
                }
            }
        case .extra:
            VStack(alignment: .leading, spacing: 6) {
                if named { head }
                HStack(alignment: .top, spacing: 26) {
                    column("VPN", empty: networks.isEmpty) { ForEach(networks.prefix(4)) { network($0) } } action: { EmptyView() }
                    column("Hosts", empty: profiles.isEmpty) { ForEach(profiles.prefix(3)) { host($0, note: false) } } action: {
                        Pill(title: hosts.flushing ? L("Svuoto…", "Flushing…") : L("Svuota DNS", "Flush DNS"), low: true) { hosts.flushDNS() }.disabled(hosts.flushing)
                    }
                    column(L("Terminali", "Terminals"), empty: terminals.sessions.isEmpty) {
                        ForEach(terminals.sessions.sorted { $0.busy && !$1.busy }.prefix(3)) { command($0) }
                    } action: {
                        Pill(title: L("Nuovo", "New"), symbol: "plus", low: true) { terminals.openNew() }
                    }
                }
            }
        }
    }

    /// The name, or what went wrong with the last button pressed.
    private var head: some View {
        HStack(spacing: 8) {
            TileHead(kind: .dev)
            if let problem = vpn.problem ?? hosts.problem ?? terminals.notice {
                Text(problem).font(.system(size: 11)).foregroundStyle(alertColor).lineLimit(1).help(problem)
            }
            Spacer(minLength: 30)
        }
    }

    private func column(_ title: String, empty: Bool, @ViewBuilder rows: () -> some View, @ViewBuilder action: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ColumnTitle(title)
            if empty { Small("–") } else { rows() }
            Spacer(minLength: 0)
            action()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func button(_ item: Connection, low: Bool = false) -> some View {
        switch item.state {
        case .off: Pill(title: L("Connetti", "Connect"), main: true, ink: ink, low: low) { vpn.toggle(item) }.accessibilityLabel(L("Connetti ", "Connect ") + item.name)
        case .on: Pill(title: L("Disconnetti", "Disconnect"), low: low) { vpn.toggle(item) }.accessibilityLabel(L("Disconnetti ", "Disconnect ") + item.name)
        case .changing: Text(L("Connessione…", "Connecting…")).font(.system(size: low ? 11 : 12, weight: .semibold)).lineLimit(1).frame(height: low ? 19 : 25)
        }
    }

    private func row(_ name: String, mono: Bool = false, faint: Bool = false, @ViewBuilder end: () -> some View) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.system(size: 12, weight: mono ? .regular : .medium, design: mono ? .monospaced : .default)).lineLimit(1).opacity(faint ? 0.75 : 1)
            Spacer(minLength: 0)
            end()
        }
        .frame(height: 20)
    }

    private func network(_ item: Connection) -> some View { row(item.name) { button(item, low: true) } }

    private func host(_ item: HostProfile, note: Bool = true) -> some View {
        row(item.name, faint: !item.active) {
            if note { Text("Hosts").font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)) }
            TileSwitch(on: item.active, name: "Hosts \(item.name)", ink: ink) { hosts.toggle(item) }.disabled(hosts.busy)
        }
    }

    private func command(_ item: Session) -> some View {
        row(item.command, mono: true, faint: !item.busy) {
            TileButton(symbol: "play.fill", help: L("Vai al terminale", "Go to the terminal"), side: 18) { terminals.focus(item) }
        }
    }
}

/// A small switch: white with a coloured knob when it is on, so it reads on every tile.
struct TileSwitch: View {
    let on: Bool
    let name: String
    let ink: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule().fill(Color.white.opacity(on ? 1 : 0.28)).frame(width: 27, height: 16)
                .overlay(alignment: on ? .trailing : .leading) { Circle().fill(on ? ink : .white).frame(width: 12, height: 12).padding(2) }
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .animation(.easeOut(duration: 0.15), value: on)
        .accessibilityLabel(name)
        .accessibilityValue(on ? L("acceso", "on") : L("spento", "off"))
        .accessibilityAddTraits(.isToggle)
    }
}

// MARK: - Screen time

/// How the time at the Mac goes: today's total, its kinds and, in XL, the last seven days.
struct ScreenTimeTile: View {
    @ObservedObject var screenTime: ScreenTime
    let size: TileSize
    @Environment(\.tileNamed) private var named

    var body: some View {
        let total = shortTime(screenTime.total)
        let kinds = screenTime.byCategory.filter { $0.seconds > 0 }
        switch size {
        case .small:
            TileRow(kind: .screenTime) { Glance(value: total, note: L("oggi", "today")) }
        case .medium:
            HStack(spacing: 10) {
                TileRow(kind: .screenTime) { Glance(value: total) }.frame(width: 104)
                if let first = kinds.first {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(first.category.title) \(Int((first.seconds / max(screenTime.total, 1) * 100).rounded()))%").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        strip(kinds)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.trailing, 14).padding(.bottom, named ? 4 : 0)
                }
            }
        case .large:
            summary(total, kinds)
        case .extra:
            HStack(spacing: 26) {
                summary(total, kinds).frame(width: 270)
                WeekBars(days: screenTime.week).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.trailing, 44)
            }
        }
    }

    private func summary(_ total: String, _ kinds: [(category: AppCategory, seconds: Double)]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if named { TileHead(kind: .screenTime) }
            Glance(value: total, note: screenTime.yesterdayTotal.map { L("ieri ", "yesterday ") + shortTime($0) } ?? L("oggi", "today"))
            Spacer(minLength: 0)
            strip(kinds)
            VStack(spacing: 2) {
                ForEach(kinds.prefix(named ? 3 : 2), id: \.category) { kind in
                    Line(text: kind.category.title, note: durationText(kind.seconds), color: kind.category.tint)
                }
            }
            .padding(.top, 6)
        }
    }

    private func strip(_ kinds: [(category: AppCategory, seconds: Double)]) -> some View {
        GeometryReader { space in
            let all = max(kinds.reduce(0) { $0 + $1.seconds }, 1)
            let room = space.size.width - CGFloat(max(kinds.count - 1, 0)) * 2
            HStack(spacing: 2) {
                ForEach(kinds, id: \.category) { kind in
                    Rectangle().fill(kind.category.tint).frame(width: max(room * kind.seconds / all, 0))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel(kinds.map { "\($0.category.title) \(durationText($0.seconds))" }.joined(separator: ", "))
    }
}

private extension AppCategory {
    /// Its colour on the pink of the tile.
    var tint: Color {
        switch self {
        case .development: return RGB(0xffc07a).color
        case .productivity: return RGB(0xfff0a8).color
        case .communication: return RGB(0x8ce8b4).color
        case .browsing: return RGB(0x9ed0ff).color
        case .other: return RGB(0xe3d0ff).color
        }
    }
}

private struct WeekBars: View {
    let days: [ScreenTime.Day]

    var body: some View {
        let most = max(days.map(\.total).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 9) {
            ForEach(days) { day in
                VStack(spacing: 4) {
                    GeometryReader { space in
                        RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(day.today ? 1 : 0.35))
                            .frame(height: max(space.size.height * day.total / most, 3))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    Text(day.name).font(.system(size: 11, weight: day.today ? .bold : .regular)).foregroundStyle(.white.opacity(day.today ? 1 : 0.85)).lineLimit(1).fixedSize()
                }
                .frame(maxWidth: .infinity)
                .help("\(day.name): \(durationText(day.total))")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(day.name): \(durationText(day.total))")
            }
        }
    }
}

// MARK: - System

/// Whether the Mac is fine and, when it is not, what to do: quit the heaviest app or make room on the disk.
struct SystemTile: View {
    @ObservedObject var model: Model
    @ObservedObject var system: SystemStats
    @ObservedObject var memory: MemoryUsage
    @ObservedObject var disk: DiskUsage
    let size: TileSize
    @Environment(\.tileNamed) private var named
    @State private var asking: Asking?
    /// The app asked to quit, until it has gone or has refused.
    @State private var closing: String?

    private enum Asking { case quit(MemoryUser), trash }
    private let ink = WidgetKind.system.fillColor

    private var ramFull: Bool { system.ram > 90 }
    private var diskFull: Bool { system.disk > 90 }
    private var free: String { L("\(Int(system.diskFree / 1_000_000_000)) GB liberi", "\(Int(system.diskFree / 1_000_000_000)) GB free") }
    private var used: String {
        let giga = { (bytes: Double) in Int((bytes / 1_073_741_824).rounded()) }
        return L("\(giga(system.ramUsed)) di \(giga(system.ramTotal)) GB", "\(giga(system.ramUsed)) of \(giga(system.ramTotal)) GB")
    }
    /// The heaviest apps that can be quit from here.
    private var apps: [MemoryUser] { memory.users.filter(\.canQuit) }
    /// The list of processes is read only while something here shows it.
    private var lists: Bool { size.tall || (size == .medium && ramFull) }

    var body: some View {
        content
            .task(id: lists) {
                guard lists else { return }
                if size == .extra { disk.countTrashOnce() }
                while !Task.isCancelled {
                    if model.shown { memory.glance() }
                    try? await Task.sleep(for: .seconds(3))
                }
            }
            .onChange(of: size) { _, _ in asking = nil }
            .onChange(of: model.shown) { _, shown in if !shown { asking = nil } }
    }

    @ViewBuilder private var content: some View {
        switch size {
        case .small:
            TileRow(kind: .system) { state }
                .help("CPU \(Int(system.cpu))% · RAM \(Int(system.ram))% · " + L("Disco", "Disk") + " \(Int(system.disk))%")
        case .medium:
            if let asking {
                question(asking)
            } else {
                HStack(spacing: 10) {
                    TileRow(kind: .system) { state }.frame(width: 92)
                    if ramFull, let app = apps.first {
                        VStack(alignment: .leading, spacing: 4) {
                            Small(L("\(app.name) usa \(gigabytes(app.bytes))", "\(app.name) uses \(gigabytes(app.bytes))"), lines: 1)
                            quitButton(app, title: L("Chiudi \(app.name)", "Quit \(app.name)"), main: true)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    } else {
                        VStack(spacing: 6) {
                            Meter(name: "RAM", value: used, share: system.ram / 100, alert: ramFull)
                            Meter(name: L("Disco", "Disk"), value: free, share: system.disk / 100, alert: diskFull)
                        }
                        .frame(maxHeight: .infinity).padding(.trailing, 26)
                    }
                }
            }
        case .large:
            VStack(alignment: .leading, spacing: 0) {
                if named { TileHead(kind: .system).padding(.bottom, 5) }
                HStack(spacing: 10) {
                    Meter(name: "CPU", value: "\(Int(system.cpu))%", share: system.cpu / 100)
                    Meter(name: "RAM", value: "\(Int(system.ram))%", share: system.ram / 100, alert: ramFull)
                    Meter(name: L("Disco", "Disk"), value: "\(Int(system.disk))%", share: system.disk / 100, alert: diskFull)
                }
                .padding(.trailing, 30)
                Spacer(minLength: 0)
                if let asking {
                    question(asking)
                } else if diskFull {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("Disco quasi pieno", "Disk almost full")).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        if named { Small(free, lines: 1) }
                        HStack(spacing: 8) { room; trash(counted: false) }.padding(.top, 6)
                    }
                } else {
                    list(named ? 3 : 2)
                }
            }
        case .extra:
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 0) {
                    if named { TileHead(kind: .system) }
                    state
                    Spacer(minLength: 0)
                    VStack(spacing: 5) {
                        Meter(name: "CPU", value: "\(Int(system.cpu))%", share: system.cpu / 100)
                        Meter(name: "RAM", value: used, share: system.ram / 100, alert: ramFull)
                    }
                }
                .frame(width: 150)
                VStack(alignment: .leading, spacing: 5) {
                    if let asking {
                        question(asking).frame(maxHeight: .infinity)
                    } else {
                        ColumnTitle(L("App che pesano di più", "Heaviest apps"))
                        list(named ? 4 : 3)
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 5) {
                    ColumnTitle(L("Disco", "Disk"))
                    Meter(name: "\(Int(system.disk))%", value: free, share: system.disk / 100, alert: diskFull)
                    Spacer(minLength: 0)
                    room
                    trash(counted: true)
                }
                .frame(width: 172, alignment: .leading).padding(.trailing, 36)
            }
        }
    }

    @ViewBuilder private var state: some View {
        if ramFull { Glance(value: "\(Int(system.ram))%", note: "RAM", color: alertColor) }
        else if diskFull { Glance(value: "\(Int(system.diskFree / 1_000_000_000)) GB", note: L("liberi", "free"), color: alertColor) }
        else if system.cpu > 90 { Glance(value: "\(Int(system.cpu))%", note: "CPU", color: alertColor) }
        else { AllGood(text: L("Tutto ok", "All fine")) }
    }

    @ViewBuilder private func list(_ count: Int) -> some View {
        if apps.isEmpty {
            Small(memory.loaded ? L("Nessuna app pesante", "No heavy app") : L("Lettura…", "Reading…"))
        } else {
            VStack(spacing: 3) {
                ForEach(apps.prefix(count)) { app in
                    HStack(spacing: 8) {
                        Text(app.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(gigabytes(app.bytes)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.85)).fixedSize()
                        quitButton(app, title: L("Chiudi", "Quit"), main: false)
                    }
                    .frame(height: 19)
                }
            }
        }
    }

    @ViewBuilder private func quitButton(_ app: MemoryUser, title: String, main: Bool) -> some View {
        if memory.stuck.contains(app.id) {
            Text(L("Chiede di salvare", "Asks to save")).font(.system(size: 11, weight: .semibold)).foregroundStyle(alertColor).lineLimit(1)
        } else {
            Pill(title: closing == app.id ? L("Chiusura…", "Quitting…") : title, main: main, ink: ink, low: true) { asking = .quit(app) }
                .disabled(closing == app.id)
                .accessibilityLabel(L("Chiudi ", "Quit ") + app.name)
        }
    }

    private var room: some View { Pill(title: L("Libera spazio", "Free up space"), main: true, ink: ink) { model.module = .system } }

    private func trash(counted: Bool) -> some View {
        let count = disk.trashCount
        return Pill(title: disk.scanning ? L("Attendi…", "Wait…") : L("Svuota Cestino", "Empty Trash") + (counted && (count ?? 0) > 0 ? " · \(count ?? 0)" : "")) { asking = .trash }
            .disabled(disk.scanning || count == 0)
    }

    /// Before quitting an app or emptying the Trash, in the tile itself.
    private func question(_ what: Asking) -> some View {
        let words: (title: String, detail: String, action: String)
        switch what {
        case .quit(let app):
            words = (L("Chiudere \(app.name)?", "Quit \(app.name)?"),
                     L("Libera \(gigabytes(app.bytes)). Se serve, chiede di salvare", "Frees \(gigabytes(app.bytes)). It asks to save if needed"), L("Chiudi", "Quit"))
        case .trash:
            words = (L("Svuotare il Cestino?", "Empty the Trash?"), L("I file non si potranno recuperare", "The files cannot be recovered"), L("Svuota", "Empty"))
        }
        return VStack(alignment: .leading, spacing: 1) {
            Text(words.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            if size != .medium, named || size == .extra { Small(words.detail, lines: 1) }
            Spacer(minLength: 0).frame(maxHeight: 8)
            HStack(spacing: 8) {
                Pill(title: L("Annulla", "Cancel")) { asking = nil }
                Pill(title: words.action, main: true, ink: ink) { answer(what) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func answer(_ what: Asking) {
        asking = nil
        switch what {
        case .trash:
            disk.emptyTrash()
        case .quit(let app):
            closing = app.id
            memory.quit(app, force: false)
            Task {
                // As long as the app is given to quit.
                try? await Task.sleep(for: .seconds(6))
                if closing == app.id { closing = nil }
            }
        }
    }
}

// MARK: - Health

/// The three rings of the day with their buttons; the reminder that came due, or the guided break under way, in their place.
struct HealthTile: View {
    @ObservedObject var health: Health
    @ObservedObject var settings: Settings
    let size: TileSize
    @Environment(\.tileNamed) private var named
    private let ink = WidgetKind.water.fillColor
    private static let breaks = RGB(0x7ee2a0).color, water = RGB(0x8fe6ff).color, calm = RGB(0xd9c2ff).color

    private struct Goal: Identifiable {
        let name: String
        let value: Int
        let goal: Int
        let color: Color
        var id: String { name }
    }

    private var goals: [Goal] {
        let day = health.today
        return [Goal(name: L("Pause", "Breaks"), value: day.breaks, goal: settings.breakGoal, color: Self.breaks),
                Goal(name: L("Acqua", "Water"), value: day.water, goal: settings.waterGoal, color: Self.water),
                Goal(name: L("Calma", "Calm"), value: day.mindful, goal: settings.mindfulGoal, color: Self.calm)]
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: health.activity == nil ? 20 : 1)) { context in
            if let activity = health.activity {
                running(activity.kind, left: max(activity.end.timeIntervalSince(context.date), 0))
            } else if let nudge = health.waiting {
                due(nudge)
            } else {
                rings(context.date)
            }
        }
    }

    @ViewBuilder private func rings(_ now: Date) -> some View {
        switch size {
        case .small:
            TileRow(kind: .water) {
                HStack(spacing: 6) {
                    Image(systemName: "drop.fill").font(.system(size: 12)).foregroundStyle(Self.water).accessibilityLabel(L("Acqua", "Water"))
                    Glance(value: "\(health.today.water)/\(max(settings.waterGoal, 1))")
                    Spacer(minLength: 0)
                    glass
                }
            }
        case .medium:
            HStack(spacing: 10) {
                if named { TileHead(kind: .water).frame(maxHeight: .infinity, alignment: .top) }
                HStack(spacing: 0) {
                    ForEach(goals) { goal in
                        VStack(spacing: 2) {
                            ring(goal, side: 33)
                            if named { Text(goal.name).font(.system(size: 11)).lineLimit(1) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxHeight: .infinity)
                glass.frame(maxHeight: .infinity, alignment: .bottom)
            }
        case .large:
            VStack(alignment: .leading, spacing: 0) {
                if named { TileHead(kind: .water).padding(.bottom, 6) }
                HStack(spacing: 6) {
                    ForEach(goals) { goal in
                        HStack(spacing: 6) {
                            ring(goal, side: 35)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(goal.name).fontWeight(.medium)
                                Text(L("su \(goal.goal)", "of \(goal.goal)")).foregroundStyle(.white.opacity(0.85))
                            }
                            .font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Spacer(minLength: 0)
                if named, let next = upcoming(now).first {
                    Small(L("Prossimo: ", "Next: ") + next.nudge.brief.lowercased() + " " + wait(next.at, now), lines: 1).padding(.bottom, 5)
                }
                HStack(spacing: 7) {
                    water(main: true)
                    Pill(title: Activity.move.title) { health.start(.move) }
                    Pill(title: Activity.breathe.title) { health.start(.breathe) }
                }
            }
        case .extra:
            HStack(spacing: 28) {
                VStack(alignment: .leading, spacing: 0) {
                    if named { TileHead(kind: .water) }
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        ForEach(goals) { goal in
                            VStack(spacing: 3) {
                                ring(goal, side: 42)
                                Text(goal.name).font(.system(size: 11)).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    Spacer(minLength: 0)
                    if named { Small(L("Seduto da ", "Sitting for ") + durationText(max(now.timeIntervalSince(health.lastBreak), 0)), lines: 1) }
                }
                .frame(width: 210, alignment: .leading)
                VStack(alignment: .leading, spacing: 5) {
                    ColumnTitle(L("Prossimi", "Next"))
                    let next = upcoming(now)
                    if next.isEmpty { Small(L("Nessun promemoria", "No reminders")) }
                    ForEach(next.prefix(named ? 4 : 3)) { item in Line(text: item.nudge.name, note: wait(item.at, now), color: color(item.nudge)) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 6) {
                    Spacer(minLength: 0)
                    HStack(spacing: 7) {
                        water(main: true)
                        Pill(title: L("Occhi 20 s", "Eyes 20 s")) { health.eyeBreak() }
                    }
                    if named {
                        Pill(title: "\(Activity.move.title) 3 min") { health.start(.move) }
                        Pill(title: "\(Activity.breathe.title) 1 min") { health.start(.breathe) }
                    } else {
                        HStack(spacing: 7) {
                            Pill(title: Activity.move.title) { health.start(.move) }
                            Pill(title: Activity.breathe.title) { health.start(.breathe) }
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false).padding(.trailing, 8)
            }
        }
    }

    /// A reminder that came due.
    @ViewBuilder private func due(_ nudge: Nudge) -> some View {
        let done = Pill(title: nudge.action, main: true, ink: ink) { health.complete(nudge) }
        switch size {
        case .small:
            TileRow(kind: .water, title: nudge.brief) { done }.help(nudge.detail)
                .contextMenu { Button(L("Tra 10 minuti", "In 10 minutes")) { health.later(nudge) } }
        case .medium:
            TileRow(kind: .water) {
                HStack(spacing: 8) {
                    Text(nudge.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Pill(title: L("Dopo", "Later")) { health.later(nudge) }
                    done
                }
            }
            .help(nudge.detail)
        default:
            VStack(alignment: .leading, spacing: 3) {
                if named { TileHead(kind: .water) }
                Text(nudge.title).font(.system(size: 20, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Small(nudge.detail)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    done
                    Pill(title: L("Tra 10 min", "In 10 min")) { health.later(nudge) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A guided break and the time left.
    @ViewBuilder private func running(_ kind: Activity, left: Double) -> some View {
        let seconds = Int(left.rounded(.up))
        let time = String(format: "%d:%02d", seconds / 60, seconds % 60)
        let stop = Pill(title: L("Ferma", "Stop")) { health.stop() }
        if size.tall {
            VStack(alignment: .leading, spacing: 2) {
                if named { TileHead(kind: .water) }
                Text(kind.title).font(.system(size: 20, weight: .semibold)).lineLimit(1)
                Text(time).font(.system(size: 30, weight: .semibold)).monospacedDigit()
                Spacer(minLength: 0)
                stop
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            TileRow(kind: .water, title: kind.title) {
                HStack(spacing: 6) {
                    Glance(value: time)
                    Spacer(minLength: 0)
                    if size == .small { TileButton(symbol: "stop.fill", help: L("Ferma", "Stop")) { health.stop() } } else { stop }
                }
            }
        }
    }

    private func ring(_ goal: Goal, side: CGFloat) -> some View {
        Ring(value: Double(goal.value) / Double(max(goal.goal, 1)), color: goal.color, size: side, width: side > 40 ? 5 : 4)
            .overlay { Text("\(goal.value)").font(.system(size: side * 0.33, weight: .semibold)).monospacedDigit() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("\(goal.name): \(goal.value) di \(goal.goal)", "\(goal.name): \(goal.value) of \(goal.goal)"))
    }

    private var glass: some View {
        TileButton(symbol: "plus", help: L("+1 bicchiere", "+1 glass")) { health.water(1) }
            .contextMenu { Button(L("Togli un bicchiere", "Remove a glass")) { health.water(-1) } }
    }

    private func water(main: Bool) -> some View {
        Pill(title: L("+1 acqua", "+1 water"), main: main, ink: ink) { health.water(1) }
            .contextMenu { Button(L("Togli un bicchiere", "Remove a glass")) { health.water(-1) } }
    }

    private func upcoming(_ now: Date) -> [Health.ProgramItem] {
        settings.isOn(.health) ? health.program(now: now, count: 20).filter { $0.state == .next } : []
    }

    private func wait(_ date: Date, _ now: Date) -> String {
        let left = date.timeIntervalSince(now)
        return left < 60 ? L("tra poco", "soon") : L("tra ", "in ") + durationText(left)
    }

    private func color(_ nudge: Nudge) -> Color {
        switch nudge {
        case .water: return Self.water
        case .legs, .rest: return Self.breaks
        case .eyes, .posture: return RGB(0xffc07a).color
        case .breathe: return Self.calm
        }
    }
}

private extension Nudge {
    /// What to do in a couple of words, for the smallest tile.
    var brief: String {
        switch self {
        case .water: return L("Bevi acqua", "Drink water")
        case .legs: return L("Sgranchisciti", "Stretch")
        case .rest: return L("Stacca un po'", "Take a break")
        case .eyes: return L("Riposa gli occhi", "Rest your eyes")
        case .posture: return L("Postura", "Posture")
        case .breathe: return L("Respira", "Breathe")
        }
    }
}
