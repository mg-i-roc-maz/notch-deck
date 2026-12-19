import AppKit
import SwiftUI
import UserNotifications

/// The reminders of the Health program: each comes back after its own interval.
enum Nudge: String, CaseIterable, Identifiable {
    case water, legs, rest, eyes, posture, breathe
    var id: String { rawValue }

    /// What to do, as the reminder says it.
    var title: String {
        switch self {
        case .water: return L("Bevi un bicchiere d'acqua", "Drink a glass of water")
        case .legs: return L("Sgranchisci le gambe", "Stretch your legs")
        case .rest: return L("Stacca dallo schermo", "Step away from the screen")
        case .eyes: return L("Riposa gli occhi", "Rest your eyes")
        case .posture: return L("Controlla la postura", "Check your posture")
        case .breathe: return L("Respira un minuto", "Breathe for a minute")
        }
    }

    /// Short name, for the menu bar and the program list.
    var name: String {
        switch self {
        case .water: return L("Acqua", "Water")
        case .legs: return L("Sgranchisci le gambe", "Stretch your legs")
        case .rest: return L("Pausa dallo schermo", "Screen break")
        case .eyes: return L("Occhi 20-20-20", "Eyes 20-20-20")
        case .posture: return L("Postura", "Posture")
        case .breathe: return L("Respira", "Breathe")
        }
    }

    var detail: String {
        switch self {
        case .water: return L("Un bicchiere, poi premi Fatto.", "One glass, then press Done.")
        case .legs: return L("Qualche minuto in piedi, cammina un po'.", "A few minutes on your feet, walk around.")
        case .rest: return L("Cinque minuti lontano dallo schermo.", "Five minutes away from the screen.")
        case .eyes: return L("Guarda qualcosa a 6 metri per 20 secondi.", "Look at something 20 feet away for 20 seconds.")
        case .posture: return L("Schiena dritta, spalle giù, schermo all'altezza degli occhi.", "Back straight, shoulders down, screen at eye level.")
        case .breathe: return L("Un minuto di respirazione guidata.", "One minute of guided breathing.")
        }
    }

    var icon: String {
        switch self {
        case .water: return "drop"
        case .legs: return "figure.walk"
        case .rest: return "cup.and.saucer"
        case .eyes: return "eye"
        case .posture: return "figure.stand"
        case .breathe: return "wind"
        }
    }

    var color: Color {
        switch self {
        case .water: return .cyan
        case .legs, .rest: return .green
        case .eyes, .posture: return .orange
        case .breathe: return .purple
        }
    }

    var nsColor: NSColor {
        switch self {
        case .water: return .systemCyan
        case .legs, .rest: return .systemGreen
        case .eyes, .posture: return .systemOrange
        case .breathe: return .systemPurple
        }
    }

    /// The main button: some reminders start a guided break, the others are just done.
    var action: String {
        switch self {
        case .legs, .eyes, .breathe: return L("Inizia", "Start")
        case .water, .rest, .posture: return L("Fatto", "Done")
        }
    }

    /// Intervals offered in Settings, in minutes; 0 is off.
    static let intervals = [15, 20, 25, 30, 40, 45, 60, 90, 120, 180, 240]

    static func every(_ minutes: Int) -> String {
        minutes < 60 || minutes % 60 != 0 ? L("Ogni \(minutes) min", "Every \(minutes) min")
            : minutes == 60 ? L("Ogni ora", "Every hour") : L("Ogni \(minutes / 60) ore", "Every \(minutes / 60) hours")
    }
}

/// Ready-made rhythms for the program; changing one interval makes it custom.
enum HealthPreset: String, CaseIterable, Identifiable {
    case balanced, deep, active, light
    var id: String { rawValue }

    var title: String {
        switch self {
        case .balanced: return L("Equilibrato", "Balanced")
        case .deep: return L("Focus profondo", "Deep focus")
        case .active: return L("Attivo", "Active")
        case .light: return L("Leggero", "Light")
        }
    }

    var minutes: [Nudge: Int] {
        switch self {
        case .balanced: return [.water: 45, .legs: 60, .rest: 90, .eyes: 20, .posture: 30, .breathe: 240]
        case .deep: return [.water: 60, .legs: 90, .rest: 120, .eyes: 40, .posture: 60, .breathe: 240]
        case .active: return [.water: 30, .legs: 40, .rest: 60, .eyes: 20, .posture: 25, .breathe: 180]
        case .light: return [.water: 60, .legs: 0, .rest: 120, .eyes: 0, .posture: 0, .breathe: 0]
        }
    }
}

enum NudgeDelivery: String {
    /// A macOS notification, even with the panel closed.
    case notify
    /// Nothing outside the notch: the reminder waits in the panel.
    case notch
}

/// Whether a Focus, Do Not Disturb included, is on.
/// The public API (INFocusStatusCenter) needs the Communication Notifications entitlement, which an ad-hoc signed app cannot carry,
/// so this reads the Focus database, which macOS opens only to apps with Full Disk Access.
enum FocusStatus: Equatable {
    case on, off
    /// No Full Disk Access.
    case unknown

    private static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/DoNotDisturb/DB")

    static func read(now: Date = Date()) -> FocusStatus {
        let data: Data
        do {
            data = try Data(contentsOf: folder.appendingPathComponent("Assertions.json"))
        } catch CocoaError.fileReadNoSuchFile {
            return .off // Focus never used on this Mac
        } catch {
            return .unknown
        }
        // A Focus turned on by hand, from Control Center or a shortcut, is an assertion.
        let records = (json(data)?["data"] as? [[String: Any]] ?? []).flatMap { $0["storeAssertionRecords"] as? [Any] ?? [] }
        if !records.isEmpty { return .on }
        return scheduled(now: now) ? .on : .off
    }

    private static func json(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// A Focus on a time schedule is not an assertion: compare now with each enabled schedule.
    // shortcut: weekdays are not checked, their bit order is undocumented; a schedule limited to some days counts every day.
    private static func scheduled(now: Date) -> Bool {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("ModeConfigurations.json")),
              let modes = (json(data)?["data"] as? [[String: Any]])?.first?["modeConfigurations"] as? [String: Any] else { return false }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        for case let mode as [String: Any] in modes.values {
            let triggers = (mode["triggers"] as? [String: Any])?["triggers"] as? [[String: Any]] ?? []
            for trigger in triggers where trigger["class"] as? String == "DNDModeConfigurationScheduleTrigger" && trigger["enabledSetting"] as? Int == 2 {
                let start = (trigger["timePeriodStartTimeHour"] as? Int ?? 0) * 60 + (trigger["timePeriodStartTimeMinute"] as? Int ?? 0)
                let end = (trigger["timePeriodEndTimeHour"] as? Int ?? 0) * 60 + (trigger["timePeriodEndTimeMinute"] as? Int ?? 0)
                // A schedule past midnight (22:00–7:00) wraps around.
                if start <= end ? (minute >= start && minute < end) : (minute >= start || minute < end) { return true }
            }
        }
        return false
    }
}

/// macOS notifications for the reminders, with Done and Later buttons.
@MainActor
final class NudgeNotifier: NSObject, UNUserNotificationCenterDelegate {
    enum Answer { case done, later, open }
    var onAnswer: ((Nudge, Answer) -> Void)?
    var onStatus: ((UNAuthorizationStatus) -> Void)?
    private let center = UNUserNotificationCenter.current()
    private var asked = false

    override init() {
        super.init()
        center.delegate = self
        let done = UNNotificationAction(identifier: "done", title: L("Fatto", "Done"), options: [])
        let later = UNNotificationAction(identifier: "later", title: L("Tra 10 min", "In 10 min"), options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: "nudge", actions: [done, later], intentIdentifiers: [], options: [])])
        refresh()
    }

    /// Asks for permission once per launch, the first time notifications are needed.
    func authorize() {
        guard !asked else { return }
        asked = true
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        center.getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            Task { @MainActor in self?.onStatus?(status) }
        }
    }

    /// One notification per kind: a newer one replaces the older.
    func post(_ nudge: Nudge, sound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = nudge.title
        content.body = nudge.detail
        content.categoryIdentifier = "nudge"
        if sound { content.sound = .default }
        center.add(UNNotificationRequest(identifier: Self.id(nudge), content: content, trigger: nil))
    }

    func remove(_ nudge: Nudge) {
        center.removeDeliveredNotifications(withIdentifiers: [Self.id(nudge)])
    }

    private static func id(_ nudge: Nudge) -> String { "nudge.\(nudge.rawValue)" }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let id = response.notification.request.identifier
        completionHandler()
        Task { @MainActor in
            guard let nudge = Nudge(rawValue: String(id.dropFirst("nudge.".count))) else { return }
            self.onAnswer?(nudge, action == "done" ? .done : action == "later" ? .later : .open)
        }
    }

    /// The app is always in the foreground for macOS (it has no Dock icon): show the banner anyway.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

/// A small pulsing dot next to the notch while a reminder waits in the panel.
@MainActor
final class NudgeDot {
    private var window: NSPanel?
    private var shown: Nudge?
    private static let size: CGFloat = 20

    func update(_ nudge: Nudge?, at center: NSPoint?) {
        guard let nudge, let center else {
            if window?.isVisible == true { window?.orderOut(nil) }
            return
        }
        let window = self.window ?? make()
        let frame = NSRect(x: center.x - Self.size / 2, y: center.y - Self.size / 2, width: Self.size, height: Self.size)
        if window.frame != frame { window.setFrame(frame, display: false) }
        if shown != nudge || !window.isVisible {
            shown = nudge
            window.contentView = NSHostingView(rootView: DotView(color: nudge.color))
        }
        if !window.isVisible { window.orderFrontRegardless() }
    }

    private func make() -> NSPanel {
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.size, height: Self.size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        // Above the menu bar, which the dot sits in.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.isReleasedWhenClosed = false
        self.window = window
        return window
    }
}

private struct DotView: View {
    let color: Color
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().fill(color)
            .frame(width: 8, height: 8)
            .shadow(color: color.opacity(pulse ? 0.9 : 0.4), radius: pulse ? 5 : 2)
            .scaleEffect(pulse ? 1.15 : 0.85)
            .frame(width: 20, height: 20)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { pulse = true }
            }
    }
}
