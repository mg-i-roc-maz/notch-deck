import AppKit
import Combine

/// When each source was last read: the panel looks every two seconds, but not every source is worth it.
struct Rhythm {
    private var last: [String: Date] = [:]

    mutating func due(_ source: String, every seconds: TimeInterval, at now: Date = Date()) -> Bool {
        // Half a second of slack, so a timer that fires a little early does not lose a whole turn.
        if let date = last[source], now.timeIntervalSince(date) < seconds - 0.5, now >= date { return false }
        last[source] = now
        return true
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var module = Module(rawValue: UserDefaults.standard.string(forKey: "module") ?? "") ?? (UserDefaults.standard.string(forKey: "tab") == "dev" ? .dev : .today) {
        didSet {
            UserDefaults.standard.set(module.rawValue, forKey: "module")
            if let tab = module.tab { UserDefaults.standard.set(module.rawValue, forKey: "section." + tab.rawValue) }
            refresh()
        }
    }
    @Published var draft = ""
    /// What is being written in the To do tile; nil while its field is closed.
    @Published var todoDraft: String?
    @Published var dropTargeted = false
    /// Drives the spring out of the notch: false while collapsed, true once open.
    @Published var shown = false
    /// While the edge of a tile is pulled, which can take the pointer out of the panel.
    let pull = PullHold()
    /// Only while its field can be on screen: a small tile, or another section, has none.
    private var writingTodo: Bool {
        !(todoDraft ?? "").isEmpty && current == .today && dashboard.current.slots.contains(.reminders) && dashboard.size(.reminders) != .small
    }
    /// The quick note is not here: the panel stays open while its field is focused, and what was written is there on return.
    /// Keeps the panel open while a task, a VPN login or a hosts change is being written, files are being shared or a translation is on its way.
    var keepOpen: Bool { writingTodo || pull.on || shelf.busy || languageTools.busy || vpn.loginDraft || hosts.draft || hosts.busy || hosts.flushing || (capture.open && !capture.text.isEmpty) }

    /// First, before the others save anything: it looks for traces of an earlier version.
    let settings = Settings(firstRun: Settings.isFirstRun())
    /// The introduction, in place of the sections.
    @Published var introducing = false
    let capture = Capture()
    let agenda = Agenda()
    let focus = FocusTimer()
    let system = SystemStats()
    let disk = DiskUsage()
    let memory = MemoryUsage()
    let notes = Notes()
    let shelf = Shelf()
    let terminals = Terminals()
    let hosts = Hosts()
    lazy var limits = Limits(settings: settings)
    let vpn = VPN()
    let updater = Updater()
    let dashboard = Dashboard()
    let media = Media()
    let languageTools = LanguageTools()
    /// Created at launch so Keep awake comes back after a restart.
    let quickActions = QuickActions()
    let mail = Mail()
    let backup = TimeMachine()
    let shortcuts = Shortcuts()
    lazy var weather = Weather(settings: settings)
    lazy var tasks = Tasks(agenda: agenda, settings: settings)
    lazy var health = Health(settings: settings, agenda: agenda)
    lazy var preparation = Preparation(agenda: agenda, notes: notes, mail: mail)
    lazy var clipboard = Clipboard(settings: settings)
    lazy var screenTime = ScreenTime(settings: settings)

    private var timer: Timer?
    private var rhythm = Rhythm()
    private var watch: AnyCancellable?
    private var profileWatch: AnyCancellable?
    private var hourly: Timer?

    init() {
        introducing = settings.firstRun
        // Starts the break and eye timers at launch. A focus session keeps the reminders for its end.
        health.quiet = { [weak self] in self?.focus.running ?? false }
        _ = screenTime
        _ = clipboard // records what is copied from launch
        // Settings changes redraw the panel, which observes the model.
        watch = settings.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        // The calendar and Mail accounts follow the current profile.
        profileWatch = dashboard.$currentID.combineLatest(dashboard.$profiles).sink { [weak self] id, profiles in
            guard let self, let profile = profiles.first(where: { $0.id == id }) ?? profiles.first else { return }
            agenda.setAccount(profile.calendarAccount)
            mail.setAccount(profile.mailAccount)
        }
        // Also with the panel closed: the menu bar shows the next meeting of the profile's account.
        dashboard.autoSwitch()
        let next = Calendar.current.nextDate(after: Date(), matching: DateComponents(minute: 0), matchingPolicy: .nextTime)
        let hourly = Timer(fire: next ?? Date(), interval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.dashboard.autoSwitch() }
        }
        RunLoop.main.add(hourly, forMode: .common)
        self.hourly = hourly
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dashboard.autoSwitch() }
        }
    }

    /// The module on screen: the saved one, or the first enabled one if it was turned off.
    var current: Module { settings.isOn(module) ? module : settings.enabled.first ?? .settings }

    /// Where a tab opens: the section used last in it, or its first one.
    func section(of tab: PanelTab) -> Module? {
        let on = settings.sections(tab)
        let last = UserDefaults.standard.string(forKey: "section." + tab.rawValue).flatMap { Module(rawValue: $0) }
        return last.flatMap { on.contains($0) ? $0 : nil } ?? on.first
    }

    func endIntroduction() {
        if settings.firstRun {
            dashboard.leaveOut(Set(Module.allCases.filter { !settings.isOn($0) }))
            settings.endFirstRun()
        }
        introducing = false
        refresh()
    }

    /// Data is refreshed only while the panel is on screen.
    func opened() {
        // A new reminder waiting: the notch opens on it, once.
        if settings.isOn(.health), health.takeUnseen() { module = .health }
        settings.syncGlass()
        // The sheet of a meeting long over does not wait for the next opening.
        if let item = preparation.item, (item.end ?? .distantPast) < Date().addingTimeInterval(-1800) { preparation.close() }
        updater.dismissMessage()
        rhythm = Rhythm()
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func closed() {
        timer?.invalidate()
        timer = nil
        clipboard.reset()
        if todoDraft?.isEmpty == true { todoDraft = nil }
        notes.save()
        if current == .notes { notes.sync() }
    }

    func refresh() {
        // Before anything is read: every section follows the accounts of the profile.
        dashboard.autoSwitch()
        // The sections are chosen before any of them asks for something.
        guard !introducing else { return }
        switch current {
        case .today:
            let slots = dashboard.current.slots
            // The tiles offer to ask for what they miss.
            agenda.refresh(reminders: needsReminders)
            system.refresh()
            if slots.contains(.weather) { weather.refresh() } else { weather.refreshSky() }
            if slots.contains(.nowPlaying) { media.refresh() }
            if slots.contains(.mail) { mail.refresh() }
            if slots.contains(.timeMachine), rhythm.due("backup", every: backup.busy ? 2 : 10) { backup.refresh() }
            if slots.contains(.limits) { limits.refresh() }
            if slots.contains(.quickActions) { quickActions.refresh() }
            if slots.contains(.dev) {
                refreshDev()
            }
        case .calendar:
            agenda.refresh(ask: [.event])
        case .day:
            agenda.refresh(ask: Set((settings.dayEvents ? [.event] : []) + (settings.dayReminders ? [.reminder] : [])))
        case .todo:
            agenda.refresh(ask: [.reminder])
            tasks.expire()
        case .system:
            system.refresh()
            memory.refresh()
        case .dev:
            refreshDev()
            limits.refresh()
        case .notes:
            notes.syncIfDue()
        case .shelf, .clipboard, .language, .health, .screenTime, .settings:
            break
        }
    }

    /// Terminals and VPNs start several processes each time; a VPN on its way is followed closely.
    private func refreshDev() {
        hosts.refresh()
        if rhythm.due("terminals", every: 4) { terminals.refresh() }
        if rhythm.due("vpn", every: vpn.connections.contains { $0.state == .changing } ? 2 : 4) { vpn.refresh() }
    }

    /// Reads Reminders only when a module that shows them is on.
    private var needsReminders: Bool {
        [.calendar, .todo, .day].contains { settings.isOn($0) } || dashboard.current.slots.contains(.reminders)
    }

    /// Files what was written in the quick tip; it stays there if Reminders refuses it.
    func saveCapture() {
        let text = capture.text
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        switch capture.kind {
        case .todo:
            guard tasks.add(text, due: nil) else {
                capture.problem = tasks.problem
                return
            }
        case .note:
            guard notes.add(text) != nil else {
                capture.problem = notes.fileProblem?.text
                return
            }
            notes.sync()
        case .jot:
            guard notes.jot(text) else {
                capture.problem = notes.fileProblem?.text
                return
            }
            notes.sync()
        }
        capture.saved()
    }

    func saveNote() {
        if notes.add(draft) != nil { draft = "" }
    }
}
