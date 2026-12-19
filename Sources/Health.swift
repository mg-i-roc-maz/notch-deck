import AppKit
import EventKit
import SwiftUI
import UserNotifications

/// Seconds since the last key press, click or mouse move.
func idleSeconds() -> Double {
    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
}

func dayKey(_ date: Date = Date()) -> String {
    let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

struct HealthDay: Codable {
    var breaks = 0
    var water = 0
    var mindful = 0
}

enum Activity: String {
    case move, breathe, stretch
    var title: String {
        switch self {
        case .move: return L("Muoviti", "Move")
        case .breathe: return L("Respira", "Breathe")
        case .stretch: return L("Allungamento", "Stretch")
        }
    }
    var icon: String {
        switch self {
        case .move: return "figure.walk"
        case .breathe: return "wind"
        case .stretch: return "figure.flexibility"
        }
    }
    var seconds: Double {
        switch self {
        case .move: return 180
        case .breathe: return 60
        case .stretch: return 120
        }
    }
    /// The reminders a break of this kind answers.
    var answers: [Nudge] {
        switch self {
        case .move: return [.legs, .rest]
        case .breathe: return [.breathe]
        case .stretch: return [.legs, .posture]
        }
    }
}

/// Desk wellbeing: a program of reminders (water, legs, screen breaks, eyes, posture, breathing), rings and guided breaks.
/// Everything stays on this Mac.
@MainActor
final class Health: ObservableObject {
    @Published private(set) var history: [String: HealthDay] = [:]
    @Published private(set) var lastBreak = Date()
    @Published private(set) var activity: (kind: Activity, end: Date)?
    /// Reminders that came due and wait for Done or Later, oldest first, one per kind.
    @Published private(set) var pending: [Nudge] = []
    /// Reminders answered today, oldest first, for the program list.
    @Published private(set) var answered: [(nudge: Nudge, at: Date)] = []
    @Published private(set) var focus = FocusStatus.read()
    @Published private(set) var notifications: UNAuthorizationStatus = .notDetermined
    /// Opens the panel on Health, when a notification is clicked.
    var onOpen: (() -> Void)?
    let notifier = NudgeNotifier()
    private let settings: Settings
    private let agenda: Agenda
    private let file = supportFolder.appendingPathComponent("NotchDeck/health.json")
    private var timers: [Timer] = []
    private var wasIdle = false
    /// When each reminder last came due or was answered: the next one is its interval later.
    private var marks: [Nudge: Date] = [:]
    private var snoozed: [Nudge: Date] = [:]
    /// Reminders the panel already opened on, so it does so once for each.
    private var seen: Set<Nudge> = []
    private var answeredDay = dayKey()

    struct ProgramItem: Identifiable {
        enum State { case done, now, next }
        let nudge: Nudge
        let at: Date
        let state: State
        var id: String { "\(state)-\(nudge.rawValue)-\(Int(at.timeIntervalSince1970))" }
    }

    init(settings: Settings, agenda: Agenda) {
        self.settings = settings
        self.agenda = agenda
        history = (try? JSONDecoder().decode([String: HealthDay].self, from: Data(contentsOf: file))) ?? [:]
        let now = Date()
        for nudge in Nudge.allCases { marks[nudge] = now }
        notifier.onStatus = { [weak self] in self?.notifications = $0 }
        notifier.onAnswer = { [weak self] nudge, answer in
            switch answer {
            case .done: self?.complete(nudge)
            case .later: self?.later(nudge)
            case .open: self?.onOpen?()
            }
        }
        add(every: 15) { $0.tick() }
        // Often enough that the dot and the menu bar icon go quiet soon after Do Not Disturb turns on.
        add(every: 3) { $0.checkFocus() }
    }

    private func add(every seconds: TimeInterval, _ work: @escaping (Health) -> Void) {
        let timer = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self { work(self) } }
        }
        RunLoop.main.add(timer, forMode: .common)
        timers.append(timer)
    }

    var today: HealthDay { history[dayKey()] ?? HealthDay() }

    /// Days in a row, up to today, with the break goal met.
    var streak: Int {
        var count = 0
        var date = Date()
        if (history[dayKey(date)]?.breaks ?? 0) < settings.breakGoal {
            date = Calendar.current.date(byAdding: .day, value: -1, to: date)!
        }
        while (history[dayKey(date)]?.breaks ?? 0) >= settings.breakGoal {
            count += 1
            date = Calendar.current.date(byAdding: .day, value: -1, to: date)!
        }
        return count
    }

    /// The reminder to show outside the panel (menu bar, dot), unless a Focus is on.
    var signal: Nudge? { settings.isOn(.health) && focus != .on ? pending.first : nil }

    /// The reminder the dot next to the notch shows.
    var dotNudge: Nudge? { settings.nudgeDelivery == .notch && settings.nudgeDot ? signal : nil }

    /// True once for each new reminder, so opening the notch shows it on Health.
    func takeUnseen() -> Bool {
        guard let nudge = signal, !seen.contains(nudge) else { return false }
        seen.insert(nudge)
        return true
    }

    func water(_ change: Int) {
        edit { $0.water = max(0, $0.water + change) }
        if change > 0 { resolve(.water) }
    }

    func start(_ kind: Activity) {
        activity = (kind, Date().addingTimeInterval(kind.seconds))
        kind.answers.forEach(resolve)
    }

    func stop() { activity = nil }

    func eyeBreak() {
        resolve(.eyes)
        EyeOverlay.show(seconds: 20)
    }

    /// The main button of a reminder, in the panel or in its notification.
    func complete(_ nudge: Nudge) {
        answered.append((nudge, Date()))
        switch nudge {
        case .water: water(1)
        case .legs: start(.move)
        case .rest: tookBreak()
        case .eyes: eyeBreak()
        case .breathe: start(.breathe)
        case .posture: resolve(.posture)
        }
    }

    /// Asks again in ten minutes.
    func later(_ nudge: Nudge) {
        resolve(nudge)
        snoozed[nudge] = Date().addingTimeInterval(600)
    }

    /// Today's reminders: the last answered, the waiting ones, then the next ones by time.
    func program(now: Date, count: Int = 6) -> [ProgramItem] {
        let done = answered.suffix(2).map { ProgramItem(nudge: $0.nudge, at: $0.at, state: .done) }
        let waiting = pending.map { ProgramItem(nudge: $0, at: marks[$0] ?? now, state: .now) }
        let next = Nudge.allCases.filter { settings.minutes(for: $0) > 0 && !pending.contains($0) }
            .map { ProgramItem(nudge: $0, at: max(due($0), now), state: .next) }
            .sorted { $0.at < $1.at }
        return Array((done + waiting + next).prefix(count))
    }

    private func due(_ nudge: Nudge) -> Date {
        snoozed[nudge] ?? (marks[nudge] ?? Date()).addingTimeInterval(Double(settings.minutes(for: nudge)) * 60)
    }

    private func resolve(_ nudge: Nudge) {
        pending.removeAll { $0 == nudge }
        seen.remove(nudge)
        marks[nudge] = Date()
        snoozed[nudge] = nil
        notifier.remove(nudge)
    }

    private func finish(_ kind: Activity) {
        activity = nil
        NSSound(named: "Glass")?.play()
        if kind == .breathe { edit { $0.mindful += Int(kind.seconds / 60) } } else { tookBreak() }
    }

    private func tookBreak() {
        lastBreak = Date()
        edit { $0.breaks += 1 }
        [Nudge.legs, .rest, .posture].forEach(resolve)
    }

    private func checkFocus() {
        let state = FocusStatus.read()
        guard state != focus else { return }
        let ended = focus == .on
        focus = state
        // Back from Do Not Disturb: one notification for what waited, not one for each.
        if ended, settings.nudgeDelivery == .notify, let nudge = pending.first { notifier.post(nudge, sound: settings.nudgeSound) }
    }

    private func tick() {
        guard settings.isOn(.health) else { return }
        let now = Date()
        if let activity, activity.end <= now { finish(activity.kind) }
        if dayKey(now) != answeredDay {
            answeredDay = dayKey(now)
            answered = []
        }
        if settings.nudgeDelivery == .notify, notifications == .notDetermined { notifier.authorize() }
        // Five minutes away from the keyboard count as a break.
        let idle = idleSeconds()
        if idle >= 300, !wasIdle {
            wasIdle = true
            tookBreak()
        } else if idle < 300, wasIdle {
            wasIdle = false
            lastBreak = now
            [Nudge.legs, .rest, .eyes, .posture].forEach(resolve)
        }
        for nudge in pending where settings.minutes(for: nudge) == 0 { resolve(nudge) }
        // Reminders come only while you are at the Mac, during the workday and outside guided breaks.
        let hour = Calendar.current.component(.hour, from: now)
        guard idle < 60, activity == nil, hour >= settings.workStart, hour < settings.workEnd else { return }
        let ready = Nudge.allCases.filter { settings.minutes(for: $0) > 0 && !pending.contains($0) && due($0) <= now }
        guard let nudge = ready.min(by: { due($0) < due($1) }) else { return }
        if settings.nudgeQuietInMeetings {
            if EKEventStore.authorizationStatus(for: .event) == .fullAccess { agenda.refresh(ask: false, reminders: false) }
            if agenda.inMeeting { return }
        }
        // One at a time: the others follow on the next ticks.
        marks[nudge] = now
        snoozed[nudge] = nil
        pending.append(nudge)
        // During Do Not Disturb it waits in the panel, without a notification.
        if focus != .on, settings.nudgeDelivery == .notify { notifier.post(nudge, sound: settings.nudgeSound) }
    }

    private func edit(_ change: (inout HealthDay) -> Void) {
        var day = today
        change(&day)
        history[dayKey()] = day
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(history).write(to: file, options: .atomic)
    }
}

/// Covers every screen for an eye break; Skip closes it at any time.
@MainActor
enum EyeOverlay {
    private static var windows: [NSWindow] = []

    static func show(seconds: Int) {
        guard windows.isEmpty else { return }
        for screen in NSScreen.screens {
            let window = NotchPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.contentView = FirstClickHostingView(rootView: EyeBreakView(end: Date().addingTimeInterval(Double(seconds))) { hide() })
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            if windows.isEmpty { window.makeKey() }
            windows.append(window)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) { MainActor.assumeIsolated { hide() } }
    }

    static func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }
}

private struct EyeBreakView: View {
    let end: Date
    let skip: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.85)
            VStack(spacing: 16) {
                Image(systemName: "eye").font(.system(size: 48))
                Text(L("Pausa per gli occhi", "Eye break")).font(.system(size: 28, weight: .bold))
                Text(L("Guarda qualcosa a 6 metri per 20 secondi", "Look at something 20 feet away for 20 seconds"))
                    .font(.system(size: 16)).foregroundStyle(.secondary)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text("\(max(0, Int(end.timeIntervalSince(context.date).rounded(.up))))")
                        .font(.system(size: 40, weight: .semibold)).monospacedDigit()
                }
                Button(L("Salta", "Skip"), action: skip).keyboardShortcut(.cancelAction).controlSize(.large)
            }
            .foregroundStyle(.white)
        }
        .environment(\.colorScheme, .dark)
    }
}


struct HealthView: View {
    @ObservedObject var health: Health
    @ObservedObject var settings: Settings
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let day = health.today
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 10) {
                ModuleHeader(title: Module.health.title,
                             detail: L("Seduto da \(minutes(since: health.lastBreak, now: context.date))",
                                       "Sitting for \(minutes(since: health.lastBreak, now: context.date))")) {
                    if health.focus == .on {
                        Label(L("Non disturbare", "Do Not Disturb"), systemImage: "moon.fill")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.purple)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Color.purple.opacity(0.16), in: Capsule())
                    }
                    IconButton(symbol: "eye", help: L("Riposa gli occhi, 20 secondi", "Rest your eyes, 20 seconds")) { health.eyeBreak() }
                    Label(L("Serie \(health.streak)", "Streak \(health.streak)"), systemImage: "flame")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                        .symbolEffect(.pulse, options: .repeating, isActive: health.streak > 0 && !reduceMotion)
                }
                banner(context.date)
                    .frame(height: 52)
                    .animation(reduceMotion ? nil : .spring(duration: 0.4), value: health.pending)
                    .animation(reduceMotion ? nil : .spring(duration: 0.4), value: health.focus)
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 10) {
                        ZStack {
                            ring(Double(day.breaks) / Double(settings.breakGoal), .green, 120, delay: 0)
                            ring(Double(day.water) / Double(settings.waterGoal), .cyan, 92, delay: 0.12)
                            ring(Double(day.mindful) / Double(settings.mindfulGoal), .purple, 64, delay: 0.24)
                        }
                        .frame(width: 124, height: 124)
                        .accessibilityElement()
                        .accessibilityLabel(L("Pause \(day.breaks) di \(settings.breakGoal), acqua \(day.water) di \(settings.waterGoal), calma \(day.mindful) di \(settings.mindfulGoal) minuti",
                                              "Breaks \(day.breaks) of \(settings.breakGoal), water \(day.water) of \(settings.waterGoal), mindful \(day.mindful) of \(settings.mindfulGoal) minutes"))
                        VStack(spacing: 3) {
                            stat(L("Pause", "Breaks"), "\(day.breaks)/\(settings.breakGoal)", .green)
                            stat(L("Acqua", "Water"), "\(day.water)/\(settings.waterGoal)", .cyan)
                            stat(L("Calma", "Mindful"), "\(day.mindful)/\(settings.mindfulGoal) min", .purple)
                        }
                    }
                    .frame(width: 150)
                    ProgramList(items: health.program(now: context.date), now: context.date)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 10) {
                        if let activity = health.activity {
                            ActivityView(kind: activity.kind, end: activity.end, now: context.date) { health.stop() }
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                                Tile(icon: "drop", title: L("+1 bicchiere", "+1 glass"), color: .cyan) { health.water(1) }
                                    .contextMenu { Button(L("Togli un bicchiere", "Remove a glass")) { health.water(-1) } }
                                ForEach([Activity.move, .stretch, .breathe], id: \.self) { kind in
                                    Tile(icon: kind.icon, title: "\(kind.title) \(Int(kind.seconds / 60)) min", color: tint(kind)) { health.start(kind) }
                                }
                            }
                        }
                        delivery
                    }
                    .frame(width: 216, alignment: .topLeading)
                }
            }
        }
        .frame(height: 300, alignment: .top)
        .onAppear { drawn = true }
        .onDisappear { drawn = false }
    }

    private func tint(_ kind: Activity) -> Color {
        switch kind {
        case .move: return .green
        case .stretch: return .orange
        case .breathe: return .purple
        }
    }

    /// The waiting reminder, what Do Not Disturb holds back, or the next one.
    @ViewBuilder private func banner(_ now: Date) -> some View {
        if health.focus == .on {
            BannerCard(icon: "moon.fill", color: .purple, dashed: true,
                       title: L("Non disturbare è attivo", "Do Not Disturb is on"),
                       detail: health.pending.isEmpty
                           ? L("Nessuna notifica e nessun segnale finché non lo spegni.", "No notifications and no signals until you turn it off.")
                           : L("Nessuna notifica. \(health.pending.count) promemoria ti aspettano qui.", "No notifications. \(health.pending.count) reminders wait here.")) {
                if let nudge = health.pending.first { reminderButtons(nudge) }
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        } else if let nudge = health.pending.first {
            BannerCard(icon: nudge.icon, color: nudge.color, pulse: true,
                       title: L("Ora: ", "Now: ") + nudge.title.lowercasedFirst,
                       detail: nudge == .water ? "\(nudge.detail) \(health.today.water)/\(settings.waterGoal) " + L("oggi", "today") : nudge.detail) {
                if health.pending.count > 1 { Muted("+\(health.pending.count - 1)") }
                reminderButtons(nudge)
            }
            .id(nudge)
            .transition(.move(edge: .top).combined(with: .opacity))
        } else if let next = health.program(now: now).first(where: { $0.state == .next }) {
            BannerCard(icon: settings.nudgeDelivery == .notify ? "bell" : "rectangle.topthird.inset.filled", color: .white,
                       title: L("Prossimo: \(next.nudge.name.lowercasedFirst) \(Self.until(next.at, now: now))",
                                "Next: \(next.nudge.name.lowercasedFirst) \(Self.until(next.at, now: now))"),
                       detail: settings.nudgeDelivery == .notify
                           ? L("Arriverà come notifica di macOS.", "It will come as a macOS notification.")
                           : L("Ti aspetterà qui nel notch, senza notifiche.", "It will wait here in the notch, without notifications.")) {
                EmptyView()
            }
            .transition(.opacity)
        } else {
            BannerCard(icon: "checkmark", color: .green, title: L("Nessun promemoria attivo", "No reminders on"),
                       detail: L("Scegli un ritmo in Impostazioni > Salute.", "Pick a rhythm in Settings > Health.")) { EmptyView() }
        }
    }

    @ViewBuilder private func reminderButtons(_ nudge: Nudge) -> some View {
        Chip(title: nudge.action, color: .blue) { health.complete(nudge) }
        Chip(title: L("Tra 10 min", "In 10 min")) { health.later(nudge) }
    }

    private var delivery: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(L("COME AVVISARMI", "HOW TO REMIND ME"))
            Picker(L("Come avvisarmi", "How to remind me"), selection: $settings.nudgeDelivery) {
                Text(L("Notifica", "Notification")).tag(NudgeDelivery.notify)
                Text(L("Nel notch", "In the notch")).tag(NudgeDelivery.notch)
            }
            .pickerStyle(.segmented).labelsHidden()
            if settings.nudgeDelivery == .notify && health.notifications == .denied {
                NotificationsLink()
            }
        }
    }

    static func until(_ date: Date, now: Date) -> String {
        let total = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        if total <= 0 { return L("a breve", "soon") }
        return total < 60 ? L("tra \(total) min", "in \(total) min") : L("tra \(total / 60) h \(total % 60) min", "in \(total / 60) h \(total % 60) min")
    }

    private func minutes(since date: Date, now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(date) / 60))
        return total < 60 ? "\(total) min" : "\(total / 60) h \(total % 60) min"
    }

    /// Draws itself in when the module appears, then follows the value.
    private func ring(_ value: Double, _ color: Color, _ size: CGFloat, delay: Double) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: 10)
            Circle().trim(from: 0, to: drawn ? min(value, 1) : 0)
                .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .smooth(duration: 1.1).delay(delay), value: drawn)
                .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: value)
        }
        .frame(width: size, height: size)
    }

    private func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        HStack {
            Text(title).foregroundStyle(color)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.system(size: 12))
    }
}

/// Opens the Notifications page of System Settings when NotchDeck is not allowed to notify.
struct NotificationsLink: View {
    var body: some View {
        Button {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
        } label: {
            Label(L("Notifiche disattivate: apri le impostazioni", "Notifications are off: open the settings"), systemImage: "bell.slash")
                .font(.system(size: 11)).foregroundStyle(.orange)
        }
        .buttonStyle(.plain)
    }
}

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
    }
}

/// The row at the top of Health.
private struct BannerCard<Trailing: View>: View {
    let icon: String
    let color: Color
    var pulse = false
    var dashed = false
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing
    @State private var beat = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.2), in: RoundedRectangle(cornerRadius: 11))
                .scaleEffect(beat ? 1.07 : 1)
                .shadow(color: color.opacity(beat ? 0.5 : 0), radius: beat ? 8 : 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(color.opacity(pulse ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(color.opacity(pulse || dashed ? 0.3 : 0), style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 3] : []))
        }
        .onAppear {
            guard pulse, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { beat = true }
        }
    }
}

/// A quick action: lifts on hover, gives under the click.
private struct Tile: View {
    let icon: String
    let title: String
    let color: Color
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(color)
                    .symbolEffect(.bounce, value: hovering)
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(hovering ? 0.13 : 0.07), in: RoundedRectangle(cornerRadius: 13))
            .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(PressStyle())
        .offset(y: hovering && !reduceMotion ? -2 : 0)
        .animation(.spring(duration: 0.25), value: hovering)
        .onHover { hovering = $0 }
    }
}

private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// Today's program: done, now, next, on a line.
private struct ProgramList: View {
    let items: [Health.ProgramItem]
    let now: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(L("PROGRAMMA DI OGGI", "TODAY'S PROGRAM"))
            if items.isEmpty { Muted(L("Nessun promemoria attivo", "No reminders on")) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    row(item).transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .background(alignment: .leading) {
                if items.count > 1 {
                    Rectangle().fill(Color.white.opacity(0.1)).frame(width: 2).padding(.vertical, 13).padding(.leading, 7)
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.4), value: items.map(\.id))
        }
    }

    private func row(_ item: Health.ProgramItem) -> some View {
        HStack(spacing: 8) {
            Group {
                switch item.state {
                case .done:
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.black)
                        .frame(width: 16, height: 16).background(Color.green, in: Circle())
                case .now:
                    NowDot(color: item.nudge.color)
                case .next:
                    Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 2)
                        .background(Circle().fill(Color(white: 0.17)))
                        .frame(width: 16, height: 16)
                }
            }
            .frame(width: 16)
            Text(item.at.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 12, weight: item.state == .now ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(item.state == .now ? AnyShapeStyle(item.nudge.color) : AnyShapeStyle(.secondary))
                .frame(width: 42, alignment: .leading)
            Text(item.nudge.name)
                .font(.system(size: 13, weight: item.state == .now ? .semibold : .regular))
                .strikethrough(item.state == .done)
                .foregroundStyle(item.state == .done ? .secondary : .primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            switch item.state {
            case .done: EmptyView()
            case .now: Text(L("ora", "now")).font(.system(size: 11, weight: .semibold)).foregroundStyle(item.nudge.color)
            case .next: Text(HealthView.until(item.at, now: now)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(height: 27)
    }
}

/// The reminder due now: a dot with a ring that keeps spreading out.
private struct NowDot: View {
    let color: Color
    @State private var spread = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().fill(color).frame(width: 12, height: 12)
            .background(Circle().fill(color.opacity(0.4)).scaleEffect(spread ? 2 : 1).opacity(spread ? 0 : 1))
            .frame(width: 16, height: 16)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { spread = true }
            }
    }
}

extension String {
    /// "Drink a glass" → "drink a glass", to follow "Now: ".
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

/// Guidance while a break is running.
private struct ActivityView: View {
    let kind: Activity
    let end: Date
    let now: Date
    let stop: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, end.timeIntervalSince(context.date))
            let elapsed = kind.seconds - left
            VStack(alignment: .leading, spacing: 8) {
                Label(kind.title, systemImage: kind.icon).font(.system(size: 14, weight: .bold))
                Text(guidance(elapsed)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                if kind == .breathe {
                    // Box breathing: 4 s in, hold, out, hold.
                    let phase = Int(elapsed) / 4 % 4
                    Circle().fill(Color.purple.opacity(0.5))
                        .frame(width: phase == 0 || phase == 1 ? 60 : 28, height: phase == 0 || phase == 1 ? 60 : 28)
                        .animation(.easeInOut(duration: 4), value: phase)
                        .frame(width: 64, height: 64)
                }
                HStack {
                    Text(String(format: "%d:%02d", Int(left) / 60, Int(left) % 60)).monospacedDigit()
                        .font(.system(size: 18, weight: .semibold))
                    Spacer()
                    Chip(title: L("Ferma", "Stop"), action: stop)
                }
            }
        }
    }

    private func guidance(_ elapsed: Double) -> String {
        switch kind {
        case .move:
            return L("Alzati e cammina un po', lontano dallo schermo.", "Stand up and walk around, away from the screen.")
        case .breathe:
            let steps = [L("Inspira", "Breathe in"), L("Trattieni", "Hold"), L("Espira", "Breathe out"), L("Trattieni", "Hold")]
            return steps[Int(elapsed) / 4 % 4]
        case .stretch:
            let steps = [L("Ruota lentamente il collo", "Roll your neck slowly"),
                         L("Alza e abbassa le spalle", "Raise and drop your shoulders"),
                         L("Allunga polsi e dita", "Stretch your wrists and fingers"),
                         L("In piedi, piegati in avanti", "Stand and bend forward"),
                         L("Ruota il busto a destra e a sinistra", "Twist your torso left and right"),
                         L("Allunga le braccia sopra la testa", "Reach your arms overhead")]
            return steps[min(Int(elapsed) / 20, steps.count - 1)]
        }
    }
}

/// The Health card in Settings: goals, the program of reminders and how they arrive.
struct HealthSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var health: Health

    var body: some View {
        Card(title: L("Salute", "Health"), icon: "heart") {
            Stepper(L("Pause al giorno: \(settings.breakGoal)", "Breaks a day: \(settings.breakGoal)"),
                    value: $settings.breakGoal, in: 1...20)
            Stepper(L("Bicchieri d'acqua: \(settings.waterGoal)", "Glasses of water: \(settings.waterGoal)"),
                    value: $settings.waterGoal, in: 1...16)
            Stepper(L("Minuti di calma: \(settings.mindfulGoal)", "Mindful minutes: \(settings.mindfulGoal)"),
                    value: $settings.mindfulGoal, in: 1...30)
            Divider()
            HStack(spacing: 6) {
                Text(L("Programma", "Program")).font(.system(size: 12, weight: .semibold))
                Spacer()
                ForEach(HealthPreset.allCases) { preset in
                    Chip(title: preset.title, color: settings.nudgePreset == preset.rawValue ? .blue : chipColor) { settings.apply(preset) }
                }
            }
            if settings.nudgePreset == "custom" { Muted(L("Ritmo personalizzato", "Custom rhythm")) }
            ForEach(Nudge.allCases) { nudge in
                Picker(selection: Binding(get: { settings.minutes(for: nudge) }, set: { settings.setMinutes($0, for: nudge) })) {
                    Text(L("Spento", "Off")).tag(0)
                    ForEach(Nudge.intervals, id: \.self) { Text(Nudge.every($0)).tag($0) }
                } label: {
                    Label(nudge.name, systemImage: nudge.icon)
                }
            }
            Divider()
            Picker(L("Come avvisarmi", "How to remind me"), selection: $settings.nudgeDelivery) {
                Text(L("Notifica", "Notification")).tag(NudgeDelivery.notify)
                Text(L("Solo nel notch", "Only in the notch")).tag(NudgeDelivery.notch)
            }
            if settings.nudgeDelivery == .notify {
                Toggle(L("Suono", "Sound"), isOn: $settings.nudgeSound)
                if health.notifications == .denied { NotificationsLink() }
            } else {
                Toggle(L("Puntino accanto al notch", "Dot next to the notch"), isOn: $settings.nudgeDot)
            }
            Toggle(L("Icona animata nella barra dei menu", "Animated menu bar icon"), isOn: $settings.nudgeMenuBar)
            Toggle(L("Silenzio durante le riunioni del calendario", "Quiet during calendar meetings"), isOn: $settings.nudgeQuietInMeetings)
            focusRow
            Muted(L("Solo durante la giornata \(settings.workStart):00–\(settings.workEnd):00 (Dashboard). Cinque minuti lontano dalla tastiera contano come pausa.",
                    "Only during the workday \(settings.workStart):00–\(settings.workEnd):00 (Dashboard). Five minutes away from the keyboard count as a break."))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
    }

    @ViewBuilder private var focusRow: some View {
        switch health.focus {
        case .on:
            Label(L("Non disturbare è attivo: nessuna notifica e nessun segnale", "Do Not Disturb is on: no notifications and no signals"), systemImage: "moon.fill")
                .foregroundStyle(.purple)
        case .off:
            Label(L("Con Non disturbare attivo NotchDeck tace", "With Do Not Disturb on, NotchDeck stays quiet"), systemImage: "moon")
                .foregroundStyle(.secondary)
        case .unknown:
            Button {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            } label: {
                Label(L("Per riconoscere Non disturbare serve l'Accesso completo al disco: apri le impostazioni",
                        "To recognise Do Not Disturb NotchDeck needs Full Disk Access: open the settings"), systemImage: "moon")
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.plain)
        }
    }
}
