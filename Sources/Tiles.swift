import AppKit
import SwiftUI

/// What a tile shows, from its value in S to the whole picture in XL.
struct TileBody: View {
    let kind: WidgetKind
    let size: TileSize
    let model: Model
    @ObservedObject var dashboard: Dashboard

    var body: some View {
        switch kind {
        case .reminders: TodoTile(model: model, agenda: model.agenda, size: size)
        case .weather: WeatherTile(weather: model.weather, size: size)
        case .mail: MailTile(mail: model.mail, size: size)
        case .timeMachine: TimeMachineTile(backup: model.backup, size: size)
        case .limits: LimitsTile(limits: model.limits, size: size)
        case .dev: DevTile(vpn: model.vpn, hosts: model.hosts, terminals: model.terminals, size: size)
        case .screenTime: ScreenTimeTile(screenTime: model.screenTime, size: size)
        case .system: SystemTile(model: model, system: model.system, memory: model.memory, disk: model.disk, size: size)
        case .water: HealthTile(health: model.health, settings: model.settings, size: size)
        case .nowPlaying: MusicTile(media: model.media, size: size)
        case .pomodoro: FocusTile(focus: model.focus, health: model.health, size: size)
        case .shelf: ShelfTile(model: model, shelf: model.shelf, size: size)
        case .note: NoteTile(model: model, notes: model.notes, size: size)
        case .launcher: LauncherTile(dashboard: dashboard, runner: model.shortcuts, size: size)
        case .quickActions: QuickActionsTile(actions: model.quickActions, settings: model.settings, size: size)
        case .events, .shortcuts, .quote, .mirror, .launcherWide, .dayProgress, .empty: Color.clear
        }
    }
}

// MARK: - To do

/// Today's reminders, the overdue ones included and pointed out, or that there are none left.
private struct TodoTile: View {
    let model: Model
    @ObservedObject var agenda: Agenda
    let size: TileSize
    @Environment(\.tileNamed) private var named

    var body: some View {
        let details = TodoDetails(model: model, agenda: agenda, settings: model.settings, size: size)
        switch size {
        case .small:
            TileRow(kind: .reminders) { count }
        case .medium:
            HStack(spacing: 10) {
                TileRow(kind: .reminders) { count }.frame(width: 104)
                details.frame(maxWidth: .infinity, maxHeight: .infinity)
                TodoAddButton(model: model).frame(maxHeight: .infinity, alignment: .bottom)
            }
        case .large:
            VStack(alignment: .leading, spacing: 4) {
                if named { TileHead(kind: .reminders) }
                count
                details.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        case .extra:
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    if named { TileHead(kind: .reminders) }
                    count
                    Spacer(minLength: 0)
                    TodoField(model: model, tasks: model.tasks)
                }
                .frame(width: 170)
                // Clear of the large icon.
                details.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.trailing, 40)
            }
        }
    }

    @ViewBuilder private var count: some View {
        let today = agenda.reminders.filter { !$0.done && $0.forToday }
        let overdue = today.filter(\.overdue).count
        if agenda.remindersDenied {
            Small(L("Promemoria non accessibili", "No access to Reminders"))
        } else if agenda.unasked(.reminder) {
            Button { agenda.ask(.reminder) } label: { Small(L("Mostra i promemoria", "Show reminders")).contentShape(Rectangle()) }
                .buttonStyle(PressStyle())
                .help(L("macOS ti chiederà l'accesso ai Promemoria", "macOS will ask for access to Reminders"))
        } else if today.isEmpty {
            AllGood(text: L("Tutto fatto", "All done"))
        } else if overdue > 0 {
            Glance(value: "\(today.count)", note: L(overdue == 1 ? "1 scaduto" : "\(overdue) scaduti", "\(overdue) overdue"), noteColor: overdueColor)
        } else {
            Glance(value: "\(today.count)", note: L("oggi", "today"))
        }
    }
}

// MARK: - Weather

/// The temperature and what matters most, usually when it rains; then the hours, with the chance of rain, and tomorrow.
private struct WeatherTile: View {
    @ObservedObject var weather: Weather
    let size: TileSize
    @Environment(\.tileNamed) private var named

    var body: some View {
        if let now = weather.now {
            let glance = HStack(spacing: 5) {
                Glance(value: "\(Int(now.temperature.rounded()))°", note: now.outlook)
                if let problem = weather.problem {
                    let old = L("Dato delle \(timeText(weather.updated)). ", "From \(timeText(weather.updated)). ") + problem
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 10)).help(old).accessibilityLabel(old)
                }
                if weather.offersPlace {
                    let offer = L("Ora: \(weather.place). Usa la posizione di questo Mac", "Now: \(weather.place). Use this Mac's location")
                    Button(action: weather.usePlace) { Image(systemName: "location").font(.system(size: 10)).contentShape(Rectangle()) }
                        .buttonStyle(PressStyle()).help(offer).accessibilityLabel(offer)
                }
            }
            switch size {
            case .small:
                TileRow(kind: .weather) { glance }.help(help(now))
            case .medium:
                HStack(spacing: 10) {
                    TileRow(kind: .weather) { glance }.frame(width: 112)
                    hours(everyOther(now, 3), font: 13, icon: named ? 16 : 0).frame(maxHeight: .infinity).padding(.trailing, 24)
                }
                .help(help(now))
            case .large:
                VStack(alignment: .leading, spacing: 0) {
                    if named { TileHead(kind: .weather) }
                    glance
                    Spacer(minLength: 0)
                    hours(everyOther(now, 5), font: 13, icon: 16, chances: true)
                    if named { tomorrow(now, spread: true).padding(.top, 5) }
                }
            case .extra:
                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 0) {
                        if named { TileHead(kind: .weather) }
                        glance
                        Spacer(minLength: 0)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("Oggi", "Today") + " \(Int(now.low.rounded()))° / \(Int(now.high.rounded()))°")
                            Text(L("Vento", "Wind") + " \(Int(now.wind.rounded())) km/h")
                            if !now.sunset.isEmpty { Text(L("Tramonto", "Sunset") + " \(now.sunset)") }
                        }
                        .font(.system(size: 11, weight: .medium))
                    }
                    .frame(width: 170, alignment: .leading)
                    VStack(alignment: .leading, spacing: 5) {
                        hours(Array(now.hours.prefix(8)), font: 18, icon: 24, chances: true)
                        if named { tomorrow(now, spread: false).padding(.leading, 14) }
                    }
                    .frame(maxHeight: .infinity).padding(.trailing, 40)
                }
            }
        } else {
            TileRow(kind: .weather) { Small(weather.problem ?? L("Caricamento…", "Loading…")) }
        }
    }

    private func help(_ now: Conditions) -> String { "\(now.text) · ↑ \(Int(now.high.rounded()))° ↓ \(Int(now.low.rounded()))° · \(weather.place)" }

    private func everyOther(_ now: Conditions, _ count: Int) -> [Conditions.Hour] {
        now.hours.enumerated().filter { $0.offset % 2 == 1 }.prefix(count).map(\.element)
    }

    /// - icon: its size, 0 for none.
    private func hours(_ list: [Conditions.Hour], font: CGFloat, icon: CGFloat, chances: Bool = false) -> some View {
        HStack(spacing: 0) {
            ForEach(list) { hour in
                VStack(spacing: 2) {
                    Text(hour.name).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).frame(height: 13)
                    if icon > 0 {
                        Image(systemName: hour.symbol).symbolRenderingMode(.multicolor).font(.system(size: icon * 0.78)).frame(height: icon)
                    }
                    Text("\(Int(hour.temperature.rounded()))°").font(.system(size: font, weight: .semibold)).monospacedDigit().frame(height: font + 2)
                    if chances {
                        Text(hour.chance >= 30 ? "\(hour.chance)%" : " ").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(RGB(0xbfeaff).color).frame(height: 12)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func tomorrow(_ now: Conditions, spread: Bool) -> some View {
        if let next = now.tomorrow {
            HStack(spacing: 6) {
                Text(L("Domani", "Tomorrow"))
                if spread { Spacer(minLength: 0) }
                Image(systemName: Conditions.symbol(next.code, isDay: true)).symbolRenderingMode(.multicolor).font(.system(size: 12))
                Text("\(Int(next.low.rounded()))° / \(Int(next.high.rounded()))°").monospacedDigit()
            }
            .font(.system(size: 11, weight: .medium)).frame(height: 16)
            .accessibilityElement(children: .combine)
            .accessibilityValue(Conditions.text(next.code))
        }
    }
}

// MARK: - Mail

/// Unread mail of the profile's account, with who wrote and about what. A click opens the message, the tick marks it as read.
private struct MailTile: View {
    @ObservedObject var mail: Mail
    let size: TileSize
    @Environment(\.tileNamed) private var named

    var body: some View {
        switch size {
        case .small:
            TileRow(kind: .mail) { count }
        case .medium:
            HStack(spacing: 10) {
                TileRow(kind: .mail) { count }.frame(width: mail.messages.isEmpty ? nil : 78)
                if let last = mail.messages.first {
                    Button { mail.open(last) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(last.sender).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            Text(last.subject).font(.system(size: 11)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Apri il messaggio", "Open the message"))
                    .frame(maxHeight: .infinity, alignment: named ? .bottom : .center).padding(.trailing, 14)
                }
            }
        case .large:
            VStack(alignment: .leading, spacing: 0) {
                if named { TileHead(kind: .mail) }
                count
                Spacer(minLength: 0)
                VStack(spacing: 4) { ForEach(mail.messages.prefix(named ? 2 : 1)) { MailRow(mail: mail, message: $0, wide: false) } }
            }
        case .extra:
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 0) {
                    if named { TileHead(kind: .mail) }
                    count
                    Spacer(minLength: 0)
                }
                .frame(width: 120, alignment: .leading)
                VStack(spacing: 2) { ForEach(mail.messages.prefix(named ? 6 : 4)) { MailRow(mail: mail, message: $0, wide: true) } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.trailing, 36)
            }
        }
    }

    @ViewBuilder private var count: some View {
        if mail.denied {
            Pill(title: L("Consenti", "Allow"), main: true, ink: WidgetKind.mail.fillColor) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
            .help(L("macOS non consente a NotchDeck di usare Mail: attivalo in Automazione", "macOS does not let NotchDeck use Mail: turn it on in Automation"))
        } else if let unread = mail.unread {
            if unread == 0 { AllGood(text: L("Tutto letto", "All read")) }
            else { Glance(value: "\(unread)", note: L(unread == 1 ? "non letta" : "non lette", "unread")) }
        } else {
            Small(mail.reading ? L("Lettura…", "Reading…") : L("Mail non risponde", "Mail does not answer"))
        }
    }
}

private struct MailRow: View {
    let mail: Mail
    let message: Mail.Message
    /// On one line, across the panel.
    let wide: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Button { mail.open(message) } label: { text.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help(L("Apri il messaggio", "Open the message"))
            if hovering {
                TileButton(symbol: "checkmark", help: L("Segna come letto", "Mark as read"), side: wide ? 17 : 22) { mail.markRead(message) }
            }
        }
        .padding(.horizontal, 6).frame(height: wide ? 19 : 33)
        .background(Color.white.opacity(hovering ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 7))
        .padding(.horizontal, -6)
        .onHover { hovering = $0 }
        .accessibilityAction(named: L("Segna come letto", "Mark as read")) { mail.markRead(message) }
    }

    @ViewBuilder private var text: some View {
        if wide {
            HStack(spacing: 8) {
                Text(message.sender).fontWeight(.semibold).lineLimit(1).frame(width: 110, alignment: .leading)
                Text(message.subject).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                Spacer(minLength: 0)
                if !hovering { when }
            }
            .font(.system(size: 12))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(message.sender).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if !hovering { when }
                }
                Text(message.subject).font(.system(size: 11)).foregroundStyle(.white.opacity(0.88)).lineLimit(1)
            }
        }
    }

    private var when: some View { Text(agoText(message.date)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).fixedSize() }
}

// MARK: - AI limits

/// The limit closest to its end, the weekly ones included, and when each starts again.
private struct LimitsTile: View {
    @ObservedObject var limits: Limits
    let size: TileSize
    @Environment(\.tileNamed) private var named

    private struct Entry: Identifiable {
        let tool: String
        let limit: Limit
        var id: String { tool + limit.id }
        var week: Bool { limit.duration >= 6 * 86400 }
        /// A limit of one model has its own name.
        private var own: Bool { limit.name != windowName(limit.duration) }
        var short: String { own ? limit.name.components(separatedBy: " (").first ?? limit.name : week ? L("sett.", "week") : "\(Int(limit.duration / 3600))h" }
        var name: String { own ? limit.name.components(separatedBy: " (").first ?? limit.name : week ? L("Settimana", "Week") : L("\(Int(limit.duration / 3600)) ore", "\(Int(limit.duration / 3600)) hours") }
        var percent: Int { Int(limit.percent.rounded()) }
        var share: Double { limit.percent / 100 }
        var alert: Bool { limit.percent >= 90 }
        /// "17:00", or "gio 31" on another day.
        var reset: String { limit.reset.map { Calendar.current.isDateInToday($0) ? timeText($0) : shortDay($0) } ?? "" }
        var arrow: String { reset.isEmpty ? "" : "→ " + reset }
        var sentence: String {
            guard let date = limit.reset else { return "" }
            return L("Si azzera ", "Resets ") + (Calendar.current.isDateInToday(date) ? L("alle ", "at ") : "") + reset
        }
        var mark: Double? { limit.reset.map { Pace.elapsed(reset: $0, duration: limit.duration, now: Date()) } }
    }

    var body: some View {
        let tools = AIService.allCases.map { service in
            (name: service.name, all: (limits.outcomes[service]?.limits ?? []).map { Entry(tool: service.name, limit: $0) })
        }.filter { !$0.all.isEmpty }
        let worst = tools.flatMap(\.all).max { ($0.limit.percent, $0.limit.reset ?? .distantPast) < ($1.limit.percent, $1.limit.reset ?? .distantPast) }
        if let worst {
            let stopped = worst.limit.percent >= 100 && worst.limit.reset != nil
            let title = stopped ? L("\(worst.tool) fermo", "\(worst.tool) stopped") : nil
            let glance = stopped ? Glance(value: worst.reset, note: L("riparte", "restarts"), color: alertColor)
                : Glance(value: "\(worst.percent)%", note: "\(worst.tool) \(worst.short)", color: worst.alert ? alertColor : .white)
            switch size {
            case .small:
                TileRow(kind: .limits, title: title) { glance }.help(tools.flatMap(\.all).map { "\($0.tool) \($0.name): \($0.percent)%" }.joined(separator: "\n"))
            case .medium:
                HStack(spacing: 10) {
                    TileRow(kind: .limits, title: title) {
                        // The weekly limit in large, the shorter ones in the bars.
                        if !stopped, let week = tools.compactMap({ Self.pair($0.all).last }).filter(\.week).max(by: { $0.limit.percent < $1.limit.percent }) {
                            Glance(value: "\(week.percent)%", note: week.short, color: week.alert ? alertColor : .white)
                        } else {
                            glance
                        }
                    }
                    .frame(width: 84)
                    VStack(spacing: 6) {
                        ForEach(tools, id: \.name) { tool in
                            if let first = Self.pair(tool.all).first {
                                Meter(name: tool.name + " " + first.arrow, value: "\(first.percent)%", share: first.share, alert: first.alert)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity).padding(.trailing, 26)
                }
            case .large:
                VStack(alignment: .leading, spacing: 0) {
                    if named { TileHead(kind: .limits, title: title) }
                    Spacer(minLength: 0)
                    columns(tools, wide: false)
                }
            case .extra:
                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 0) {
                        if named { TileHead(kind: .limits, title: title) }
                        glance
                        Spacer(minLength: 0)
                        if let text = forecast(tools.flatMap { Self.pair($0.all) }) {
                            Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(alertColor).lineLimit(3)
                        }
                    }
                    .frame(width: 170, alignment: .leading)
                    columns(tools, wide: true).frame(maxHeight: .infinity).padding(.trailing, 40)
                }
            }
        } else {
            TileRow(kind: .limits) {
                let on = AIService.allCases.filter { limits.outcomes[$0] != nil }
                Small(on.isEmpty ? L("Da attivare in Sviluppo", "Turn on in Develop")
                      : on.first { limits.outcomes[$0]?.expired == true }.map { L("\($0.name): accedi", "\($0.name): sign in") }
                      ?? on.compactMap { limits.outcomes[$0]?.problem }.first ?? L("Lettura…", "Reading…"))
            }
        }
    }

    /// The short window of a tool, and the weekly limit closest to its end.
    private static func pair(_ all: [Entry]) -> [Entry] {
        [all.first { !$0.week }, all.filter(\.week).max { $0.limit.percent < $1.limit.percent }].compactMap { $0 }
    }

    @ViewBuilder private func columns(_ tools: [(name: String, all: [Entry])], wide: Bool) -> some View {
        HStack(alignment: .top, spacing: wide ? 28 : 18) {
            ForEach(tools, id: \.name) { tool in
                VStack(alignment: .leading, spacing: wide || tools.count == 1 ? 8 : 5) {
                    if tools.count > 1 { Text(tool.name).font(.system(size: 12, weight: .semibold)).frame(height: 14) }
                    ForEach(Self.pair(tool.all)) { entry in
                        Meter(name: tools.count > 1 ? entry.name : tool.name + " · " + entry.name, value: "\(entry.percent)%", share: entry.share, alert: entry.alert,
                              note: named ? (wide || tools.count == 1 ? entry.sentence : entry.arrow) : "", mark: wide ? entry.mark : nil)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    /// The first limit that would run out before its reset.
    private func forecast(_ entries: [Entry]) -> String? {
        let ends = entries.compactMap { entry -> (tool: String, end: Date)? in
            guard let reset = entry.limit.reset,
                  let end = Pace.end(percent: entry.limit.percent, reset: reset, duration: entry.limit.duration, now: Date()) else { return nil }
            return (entry.tool, end)
        }
        guard let first = ends.min(by: { $0.end < $1.end }) else { return nil }
        let today = Calendar.current.isDateInToday(first.end)
        let when = today ? L("alle ", "at ") + timeText(first.end) : shortDay(first.end)
        return L("A questo ritmo \(first.tool) finisce \(when)", "At this pace \(first.tool) runs out \(when)")
    }
}
