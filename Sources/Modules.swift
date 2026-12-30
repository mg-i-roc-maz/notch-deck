import ServiceManagement
import SwiftUI
import EventKit

/// The sections of the panel, grouped in the tabs of the bar at the bottom.
enum Module: String, CaseIterable, Identifiable {
    case today, calendar, todo, notes, language, shelf, clipboard, day, health, screenTime, system, dev, settings
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .today: return "square.grid.2x2"
        case .calendar: return "calendar"
        case .todo: return "checklist"
        case .notes: return "note.text"
        case .language: return "translate"
        case .shelf: return "tray.and.arrow.down"
        case .clipboard: return "list.clipboard"
        case .day: return "chart.bar.doc.horizontal"
        case .health: return "heart"
        case .screenTime: return "hourglass"
        case .system: return "cpu"
        case .dev: return "chevron.left.forwardslash.chevron.right"
        case .settings: return "gearshape"
        }
    }

    var title: String {
        switch self {
        case .today: return "Dashboard"
        case .calendar: return L("Calendario", "Calendar")
        case .todo: return L("Da fare", "To do")
        case .notes: return L("Note", "Notes")
        case .language: return L("Lingua", "Language")
        case .shelf: return "Shelf"
        // Not "Appunti" in Italian: that is the name of the Jottings note.
        case .clipboard: return "Clipboard"
        case .day: return L("Avanzamento giornata", "Day progress")
        case .health: return L("Salute", "Health")
        case .screenTime: return L("Tempo di utilizzo", "Screen time")
        case .system: return L("Sistema", "System")
        case .dev: return L("Sviluppo", "Develop")
        case .settings: return L("Impostazioni", "Settings")
        }
    }
}

/// The tabs at the bottom of the panel: six places, each with the sections that belong together.
enum PanelTab: String, CaseIterable, Identifiable {
    case dashboard, agenda, health, utility, system, dev
    var id: String { rawValue }

    var sections: [Module] {
        switch self {
        case .dashboard: return [.today]
        case .agenda: return [.calendar, .todo, .notes, .day]
        case .health: return [.health]
        case .utility: return [.clipboard, .shelf, .language]
        case .system: return [.system, .screenTime]
        case .dev: return [.dev]
        }
    }

    var icon: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .agenda: return "calendar"
        case .health: return "heart"
        case .utility: return "wrench.and.screwdriver"
        case .system: return Module.system.icon
        case .dev: return Module.dev.icon
        }
    }

    var title: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .agenda: return "Agenda"
        case .health: return L("Salute", "Health")
        case .utility: return "Utility"
        case .system: return Module.system.title
        case .dev: return Module.dev.title
        }
    }
}

extension Module {
    /// The tab the section is in; Settings has none, it opens from the gear.
    var tab: PanelTab? { PanelTab.allCases.first { $0.sections.contains(self) } }

    /// The name next to the other sections of the tab, where its own is long or the same as the tab's.
    var shortTitle: String {
        switch self {
        case .day: return L("Giornata", "Day")
        case .system: return L("Risorse", "Resources")
        default: return title
        }
    }
}

private func stored<T>(_ key: String, _ fallback: T) -> T { UserDefaults.standard.object(forKey: key) as? T ?? fallback }
private func store(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: key) }

@MainActor
final class Settings: ObservableObject {
    /// A new user who has not been through the introduction: nothing is copied into the history, and no permission is asked for.
    @Published private(set) var firstRun: Bool

    init(firstRun: Bool = false) { self.firstRun = firstRun }

    func endFirstRun() {
        firstRun = false
        store(Settings.introKey, false)
    }

    nonisolated private static let introKey = "introPending"

    /// Whoever comes from an earlier version has at least one of these. Decided once, before anything else is saved.
    nonisolated static func isFirstRun(_ defaults: UserDefaults = .standard, folder: URL = supportFolder.appendingPathComponent("NotchDeck")) -> Bool {
        if let pending = defaults.object(forKey: introKey) as? Bool { return pending }
        let new = ["lastUpdateCheck", "dashboardTiles", "module", "tab"].allSatisfy { defaults.object(forKey: $0) == nil }
            && !FileManager.default.fileExists(atPath: folder.path)
        defaults.set(new, forKey: introKey)
        return new
    }

    @Published private(set) var disabled = Set(stored("disabledModules", [String]())) {
        didSet { store("disabledModules", Array(disabled)) }
    }
    /// 0 = dark glass, 1 = clear glass.
    /// Liquid Glass amount, 0 tinted to 1 clear. Defaults to System Settings > Appearance; moving the slider overrides it for this app only.
    @Published var transparency: Double = Settings.glassFromSystem() {
        didSet {
            guard !syncingGlass else { return }
            // AppKit reads this key from the app's own domain before the global one: the app gets Apple's glass at that amount.
            UserDefaults.standard.set(1 - transparency, forKey: Settings.tintKey)
            store("glassBase", Settings.systemTint)
        }
    }
    private var syncingGlass = false
    var glassFollowsSystem: Bool { UserDefaults.standard.persistentDomain(forName: Settings.appDomain)?[Settings.tintKey] == nil }

    /// Where macOS saves the System Settings slider: 0 is the clearest glass, 1 the most tinted.
    private static let tintKey = "NSGlassTintAmount"
    private static let appDomain = Bundle.main.bundleIdentifier ?? "it.rocco.notchdeck"
    // shortcut: 0.5 when macOS has never saved the slider, its real default is undocumented; use it if Apple publishes it.
    static var systemTint: Double { UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[tintKey] as? Double ?? 0.5 }

    /// The app's own amount, unless the system slider moved since it was set: then the system one, the new default.
    private static func glassFromSystem() -> Double {
        let own = UserDefaults.standard.persistentDomain(forName: appDomain)?[tintKey] as? Double
        if let own, stored("glassBase", -1.0) == systemTint { return 1 - own }
        UserDefaults.standard.removeObject(forKey: tintKey)
        return 1 - systemTint
    }

    /// Called when the panel opens, to pick up a change made in System Settings.
    func syncGlass() {
        let value = Settings.glassFromSystem()
        guard value != transparency else { return }
        syncingGlass = true
        transparency = value
        syncingGlass = false
    }

    func useSystemGlass() {
        UserDefaults.standard.removeObject(forKey: Settings.tintKey)
        syncGlass()
        objectWillChange.send()
    }
    @Published var trashDays: Int = stored("trashDays", 30) { didSet { store("trashDays", trashDays) } }
    @Published var dayEvents: Bool = stored("dayEvents", true) { didSet { store("dayEvents", dayEvents) } }
    @Published var dayReminders: Bool = stored("dayReminders", true) { didSet { store("dayReminders", dayReminders) } }
    @Published var bedtimeOn: Bool = stored("bedtimeOn", false) { didSet { store("bedtimeOn", bedtimeOn) } }
    @Published var bedtimeHour: Int = stored("bedtimeHour", 23) { didSet { store("bedtimeHour", bedtimeHour) } }
    @Published var breakGoal: Int = stored("breakGoal", 6) { didSet { store("breakGoal", breakGoal) } }
    @Published var waterGoal: Int = stored("waterGoal", 8) { didSet { store("waterGoal", waterGoal) } }
    @Published var mindfulGoal: Int = stored("mindfulGoal", 5) { didSet { store("mindfulGoal", mindfulGoal) } }
    /// The Health program: minutes between reminders of each kind, 0 for off.
    @Published private(set) var nudgeMinutes: [String: Int] = Settings.storedNudges() { didSet { store("nudgeMinutes", nudgeMinutes) } }
    /// The ready-made rhythm the intervals come from, or "custom".
    @Published private(set) var nudgePreset: String = stored("nudgePreset", HealthPreset.balanced.rawValue) { didSet { store("nudgePreset", nudgePreset) } }
    @Published var nudgeDelivery = NudgeDelivery(rawValue: stored("nudgeDelivery", NudgeDelivery.notch.rawValue)) ?? .notch {
        didSet { store("nudgeDelivery", nudgeDelivery.rawValue) }
    }
    /// A dot next to the notch while a reminder waits in the panel.
    @Published var nudgeDot: Bool = stored("nudgeDot", true) { didSet { store("nudgeDot", nudgeDot) } }
    /// The menu bar icon breathes while a reminder waits.
    @Published var nudgeMenuBar: Bool = stored("nudgeMenuBar", true) { didSet { store("nudgeMenuBar", nudgeMenuBar) } }
    @Published var nudgeSound: Bool = stored("nudgeSound", false) { didSet { store("nudgeSound", nudgeSound) } }
    @Published var nudgeQuietInMeetings: Bool = stored("nudgeQuietInMeetings", true) { didSet { store("nudgeQuietInMeetings", nudgeQuietInMeetings) } }

    func minutes(for nudge: Nudge) -> Int { nudgeMinutes[nudge.rawValue] ?? HealthPreset.balanced.minutes[nudge] ?? 0 }

    func setMinutes(_ minutes: Int, for nudge: Nudge) {
        nudgeMinutes[nudge.rawValue] = minutes
        nudgePreset = HealthPreset.allCases.first { Settings.keyed($0.minutes) == nudgeMinutes }?.rawValue ?? "custom"
    }

    func apply(_ preset: HealthPreset) {
        nudgeMinutes = Settings.keyed(preset.minutes)
        nudgePreset = preset.rawValue
    }

    private static func keyed(_ minutes: [Nudge: Int]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: minutes.map { ($0.key.rawValue, $0.value) })
    }

    private static func storedNudges() -> [String: Int] {
        if let saved = UserDefaults.standard.dictionary(forKey: "nudgeMinutes") as? [String: Int] { return saved }
        var minutes = keyed(HealthPreset.balanced.minutes)
        // The 20-20-20 interval chosen before the program existed.
        if let eyes = UserDefaults.standard.object(forKey: "eyeMinutes") as? Int {
            minutes[Nudge.eyes.rawValue] = eyes
            if eyes != 20 { store("nudgePreset", "custom") }
        }
        return minutes
    }
    /// How many entries the clipboard history keeps, pinned ones aside.
    @Published var clipLimit: Int = stored("clipLimit", 200) { didSet { store("clipLimit", clipLimit) } }
    /// Choosing an entry also pastes it in the app in front.
    @Published var clipPaste: Bool = stored("clipPaste", false) { didSet { store("clipPaste", clipPaste) } }
    @Published var clipPaused: Bool = stored("clipPaused", false) { didSet { store("clipPaused", clipPaused) } }
    /// Set by a pause of some minutes: when it ends.
    @Published var clipPauseEnd: Date? = UserDefaults.standard.object(forKey: "clipPauseEnd") as? Date {
        didSet { UserDefaults.standard.set(clipPauseEnd, forKey: "clipPauseEnd") }
    }
    var clipOff: Bool { firstRun || clipPaused || clipPauseEnd != nil }
    func resumeClips() { (clipPaused, clipPauseEnd) = (false, nil) }
    @Published var clipDays: Int = stored("clipDays", 0) { didSet { store("clipDays", clipDays) } }
    @Published var clipMegabytes: Int = stored("clipMegabytes", 0) { didSet { store("clipMegabytes", clipMegabytes) } }
    /// Bundle identifiers.
    @Published var clipExcluded: [String] = stored("clipExcluded", []) { didSet { store("clipExcluded", clipExcluded) } }
    /// The AI services whose limits the user asked to see: none until then, for who updates too.
    @Published private(set) var aiServices = Set(stored("aiServices", [String]())) { didSet { store("aiServices", Array(aiServices)) } }
    func setAI(_ service: AIService, _ on: Bool) {
        if on { aiServices.insert(service.rawValue) } else { aiServices.remove(service.rawValue) }
    }
    nonisolated static let directKey = "directNetwork"
    @Published var directNetwork: Bool = stored(directKey, false) { didSet { store(Settings.directKey, directNetwork) } }
    @Published var sky = SkySource(rawValue: stored("sky", "")) ?? .estimated { didSet { store("sky", sky.rawValue) } }
    @Published var city: String = stored("city", "") { didSet { store("city", city) } }
    @Published var hideWidgetHeaders: Bool = stored("hideWidgetHeaders", false) { didSet { store("hideWidgetHeaders", hideWidgetHeaders) } }
    @Published var workStart: Int = stored("workStart", 9) { didSet { store("workStart", workStart) } }
    @Published var workEnd: Int = stored("workEnd", 18) { didSet { store("workEnd", workEnd) } }

    func isOn(_ module: Module) -> Bool { module == .settings || !disabled.contains(module.rawValue) }
    var enabled: [Module] { Module.allCases.filter(isOn) }
    func sections(_ tab: PanelTab) -> [Module] { tab.sections.filter(isOn) }
    /// A tab with every section turned off goes away.
    var tabs: [PanelTab] { PanelTab.allCases.filter { !sections($0).isEmpty } }

    func set(_ module: Module, _ on: Bool) {
        guard module != .settings else { return }
        // Settings alone is not a useful panel: keep at least one content module.
        if !on && enabled.count <= 2 { return }
        if on { disabled.remove(module.rawValue) } else { disabled.insert(module.rawValue) }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var agenda: Agenda
    @ObservedObject var health: Health
    @ObservedObject var mail: Mail
    let clipboard: Clipboard
    let introduce: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Card(title: "Dashboard", icon: "square.grid.2x2") {
                    HStack {
                        TextField(L("Città (vuoto: posizione)", "City (empty: location)"), text: $settings.city)
                            .textFieldStyle(.roundedBorder).frame(width: 180)
                        Spacer()
                        Stepper(L("Giornata \(settings.workStart):00–\(settings.workEnd):00", "Workday \(settings.workStart):00–\(settings.workEnd):00"),
                                value: $settings.workStart, in: 0...max(0, settings.workEnd - 1))
                        Stepper("", value: $settings.workEnd, in: (settings.workStart + 1)...24).labelsHidden()
                    }
                    HStack {
                        Text(L("Colori dell'ora", "Colours of the hour"))
                        Spacer()
                        Picker("", selection: $settings.sky) { ForEach(SkySource.allCases, id: \.self) { Text($0.title).tag($0) } }
                            .labelsHidden().frame(width: 180).accessibilityLabel(L("Colori dell'ora", "Colours of the hour"))
                    }
                    Muted(settings.sky.note + (dashboard.current.slots.contains(.weather)
                        ? L(" Il riquadro Meteo, in questo profilo, contatta comunque Open-Meteo.", " The Weather tile, in this profile, contacts Open-Meteo anyway.") : ""))
                    LoginToggle()
                    HStack {
                        Text(L("Come si apre, scorciatoie e sezioni", "How to open it, shortcuts and sections"))
                        Spacer()
                        Chip(title: L("Rivedi l'introduzione", "Show the introduction"), action: introduce)
                    }
                    Toggle(L("Nascondi le intestazioni dei widget", "Hide widget headers"), isOn: $settings.hideWidgetHeaders)
                    Divider()
                    HStack {
                        Text(L("Profilo", "Profile"))
                        TextField("", text: $dashboard.current.name).textFieldStyle(.roundedBorder).frame(width: 140)
                        Spacer()
                    }
                    Toggle(L("Attiva automaticamente in queste ore", "Turn on automatically during these hours"), isOn: $dashboard.current.auto)
                    if dashboard.current.auto {
                        HStack {
                            Stepper(L("Dalle \(dashboard.current.from):00", "From \(dashboard.current.from):00"), value: $dashboard.current.from, in: 0...23)
                            Spacer()
                            Stepper(L("alle \(dashboard.current.to):00", "to \(dashboard.current.to):00"), value: $dashboard.current.to, in: 0...23)
                        }
                    }
                    ProfileAccounts(dashboard: dashboard, agenda: agenda, mail: mail)
                }
                .font(.system(size: 12))
                Card(title: L("Moduli", "Modules"), icon: "square.grid.3x3") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                        ForEach(Module.allCases.filter { $0 != .settings }) { module in
                            Toggle(isOn: Binding(get: { settings.isOn(module) }, set: { settings.set(module, $0) })) {
                                Label(module.title, systemImage: module.icon).font(.system(size: 12))
                            }
                        }
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 10) {
                        Card(title: L("Aspetto", "Appearance"), icon: "circle.lefthalf.filled") {
                            HStack {
                                Text(L("Effetto vetro", "Glass effect")).font(.system(size: 12))
                                Spacer()
                                if settings.glassFollowsSystem {
                                    Muted(L("Sistema", "System") + " · \(Int(settings.transparency * 100))%")
                                } else {
                                    Muted("\(Int(settings.transparency * 100))%")
                                    Chip(title: L("Usa sistema", "Use system")) { settings.useSystemGlass() }
                                }
                            }
                            Slider(value: $settings.transparency, in: 0...1) {
                                Text(L("Effetto vetro", "Glass effect"))
                            } minimumValueLabel: { Image(systemName: "circle.fill") } maximumValueLabel: { Image(systemName: "circle") }
                            .labelsHidden().controlSize(.small)
                        }
                        Card(title: L("Da fare", "To do"), icon: "trash") {
                            Stepper(L("Cestino: \(settings.trashDays) giorni", "Trash: \(settings.trashDays) days"),
                                    value: $settings.trashDays, in: 1...90).font(.system(size: 12))
                        }
                    }
                    Card(title: L("Avanzamento giornata", "Day progress"), icon: "chart.bar.doc.horizontal") {
                        Toggle(L("Eventi", "Events"), isOn: $settings.dayEvents)
                        Toggle(L("Promemoria", "Reminders"), isOn: $settings.dayReminders)
                        Toggle(L("Ora di dormire", "Bedtime"), isOn: $settings.bedtimeOn)
                        if settings.bedtimeOn {
                            Stepper(L("Alle \(settings.bedtimeHour):00", "At \(settings.bedtimeHour):00"),
                                    value: $settings.bedtimeHour, in: 18...23)
                        }
                    }
                    .font(.system(size: 12))
                }
                .fixedSize(horizontal: false, vertical: true)
                ClipboardSettings(settings: settings, clipboard: clipboard)
                HealthSettings(settings: settings, health: health)
                CalendarsCard(agenda: agenda)
                Card(title: L("Limiti AI e rete", "AI limits and network"), icon: "network") {
                    AIServiceToggles(settings: settings)
                    Divider()
                    Toggle(L("Prova prima senza il proxy di sistema", "Try without the system proxy first"), isOn: $settings.directNetwork)
                    Muted(L("Per meteo e limiti AI, se il proxy dell'azienda li blocca o li rallenta. Su una rete gestita può essere vietato.",
                            "For the weather and the AI limits, if a company proxy blocks or slows them. A managed network may not allow it."))
                }
                .font(.system(size: 12))
                DiagnosticsCard(settings: settings)
            }
        }
        .toggleStyle(TrailingSwitch())
        .frame(height: Self.height, alignment: .top)
    }

    /// Taller than the other modules so the cards fit, but never past the screen under the menu bar.
    private static var height: CGFloat {
        min(560, max(300, (NSScreen.main?.visibleFrame.height ?? 900) - 250))
    }
}

/// The calendar account and the Mail account of the current profile, so Work and Personal can show different ones.
struct ProfileAccounts: View {
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var agenda: Agenda
    @ObservedObject var mail: Mail

    var body: some View {
        HStack {
            Text(L("Calendario", "Calendar"))
            Spacer()
            Picker("", selection: $dashboard.current.calendarAccount) {
                Text(L("Tutti gli account", "Every account")).tag(String?.none)
                ForEach(choices(calendarAccounts, dashboard.current.calendarAccount), id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .labelsHidden().frame(width: 200)
            .accessibilityLabel(L("Account del calendario", "Calendar account"))
        }
        HStack {
            Text("Mail")
            Spacer()
            if mail.loadingAccounts { ProgressView().controlSize(.small) }
            Button(L("Aggiorna account", "Reload accounts")) { mail.loadAccounts() }
                .controlSize(.small)
                .help(L("Chiede gli account a Mail, aprendola se è chiusa", "Asks Mail for its accounts, opening it if it is closed"))
            Picker("", selection: Binding(get: { dashboard.current.mailAccount }, set: { account in
                dashboard.current.mailAccount = account
                // Choosing an account brings the Mail tile to this profile, when there is room.
                if account != nil, !dashboard.current.slots.contains(.mail), dashboard.current.slots.count < Dashboard.maxTiles {
                    dashboard.current.slots.append(.mail)
                }
            })) {
                Text(L("Tutte le caselle", "All inboxes")).tag(String?.none)
                ForEach(choices(mail.accounts, dashboard.current.mailAccount), id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .labelsHidden().frame(width: 200)
            .accessibilityLabel(L("Account di Mail", "Mail account"))
        }
        .onAppear { if mail.accounts.isEmpty, NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.apple.mail" }) { mail.loadAccounts() } }
    }

    /// The Internet Accounts that have event calendars.
    private var calendarAccounts: [String] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        return Array(Set(agenda.store.calendars(for: .event).compactMap { $0.source?.title })).sorted()
    }

    /// The names to offer, keeping the saved one even if the account is gone, so the picker never shows a blank.
    private func choices(_ names: [String], _ saved: String?) -> [String] {
        guard let saved, !names.contains(saved) else { return names }
        return names + [saved]
    }
}

/// Accounts from Internet Accounts with their event Calendars; each toggle shows or hides a Calendar everywhere.
struct CalendarsCard: View {
    @ObservedObject var agenda: Agenda

    var body: some View {
        Card(title: L("Calendari", "Calendars"), icon: "calendar") {
            if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
                PrivacyLink(L("Calendari", "Calendars"), pane: "Privacy_Calendars")
            } else {
                // Redraws on .EKEventStoreChanged, since Agenda reloads and republishes its events.
                let calendars = agenda.store.calendars(for: .event)
                let accounts = Dictionary(grouping: calendars) { $0.source?.title ?? "" }
                ForEach(accounts.keys.sorted(), id: \.self) { account in
                    Muted(account)
                    ForEach(accounts[account]!.sorted { $0.title < $1.title }, id: \.calendarIdentifier) { calendar in
                        Toggle(isOn: Binding(get: { !agenda.hiddenCalendars.contains(calendar.calendarIdentifier) },
                                             set: { agenda.setHidden(calendar.calendarIdentifier, !$0) })) {
                            Label {
                                Text(calendar.title)
                            } icon: {
                                Circle().fill(Color(cgColor: calendar.cgColor)).frame(width: 8, height: 8)
                            }
                        }
                    }
                }
            }
            Button(L("Aggiungi account…", "Add account…")) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
            }
        }
        .font(.system(size: 12))
    }
}

/// A switch pushed to the right edge, with its label on the left.
struct TrailingSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 8)
            Toggle("", isOn: configuration.$isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Bigger windows for the modules. Clicking the same button again closes the window.
@MainActor
enum Windows {
    private static var open: [String: NSWindow] = [:]

    static func toggle<V: View>(_ id: String, _ title: String, size: NSSize, @ViewBuilder _ view: () -> V) {
        if let window = open[id], window.isVisible {
            window.close()
            return
        }
        let window = open[id] ?? NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                          backing: .buffered, defer: false)
        if open[id] == nil {
            window.title = title
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentViewController = NSHostingController(rootView: view().padding(16))
            window.setContentSize(size)
            window.center()
            window.setFrameAutosaveName("NotchDeck.\(id)")
            open[id] = window
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Small round icon button used in module headers.
/// Whether macOS opens NotchDeck at login; the same choice is in the menu of the menu bar icon.
private struct LoginToggle: View {
    @State private var on = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(L("Apri all'accesso", "Open at login"), isOn: Binding(get: { on }, set: { wanted in
                do {
                    if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    problem = nil
                } catch {
                    problem = error.localizedDescription
                }
                on = SMAppService.mainApp.status == .enabled
            }))
            if let problem { Text(problem).font(.system(size: 11)).foregroundStyle(.orange) }
        }
        .onAppear { on = SMAppService.mainApp.status == .enabled }
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(active ? Color.blue : Color.white.opacity(0.1), in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct TitleAboveKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// In the panel the section's name is already in the bar at the top; in a window of its own it is not.
    var titleAbove: Bool {
        get { self[TitleAboveKey.self] }
        set { self[TitleAboveKey.self] = newValue }
    }
}

/// Title row shared by the modules.
struct ModuleHeader<Trailing: View>: View {
    let title: String
    var detail = ""
    @ViewBuilder var trailing: Trailing
    @Environment(\.titleAbove) private var titleAbove

    var body: some View {
        HStack(spacing: 8) {
            if !titleAbove { Text(title).font(.system(size: 16, weight: .bold)) }
            if !detail.isEmpty { Muted(detail) }
            Spacer()
            trailing
        }
    }
}

/// A left-aligned column that fills the width, so lists inside a ScrollView start at the left edge.
struct LeadingStack<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Says which privacy setting is off and opens its page in System Settings.
struct PrivacyLink: View {
    let name: String
    let pane: String
    init(_ name: String, pane: String) { self.name = name; self.pane = pane }

    var body: some View {
        Button {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
        } label: {
            Label(L("NotchDeck non ha accesso a \(name): apri le impostazioni e attivalo", "NotchDeck has no access to \(name): open the settings and turn it on"),
                  systemImage: "lock.trianglebadge.exclamationmark")
                .font(.system(size: 12)).foregroundStyle(.orange)
        }
        .buttonStyle(.plain)
    }
}
