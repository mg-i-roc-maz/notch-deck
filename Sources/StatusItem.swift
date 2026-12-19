import AppKit

/// The menu bar item: the app icon, followed by what NotchDeck is doing when something is in progress.
/// It stays because it is the only way to reach Quit, Open at login and updates from outside the panel.
@MainActor
final class StatusItem {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let model: Model
    private var timer: Timer?
    private var shown: String?
    private var ticks = 0
    /// Seconds each connected VPN stays on screen before the next one, when more than one is connected.
    private static let vpnSeconds = 3
    /// The VPN list is otherwise read only while the panel is open, so it is read again this often.
    private static let vpnRefreshSeconds = 30

    init(model: Model, menu: NSMenu) {
        self.model = model
        item.menu = menu
        if let button = item.button {
            button.image = Self.icon()
            button.imagePosition = .imageLeading
            button.setAccessibilityLabel("NotchDeck")
        }
        model.vpn.refresh()
        update()
        // Once a second is enough for the countdowns and costs nothing when the text does not change.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The official app icon, sized for the menu bar.
    private static func icon() -> NSImage? {
        guard let source = NSImage(named: "AppIcon") ?? NSApp.applicationIconImage,
              let image = source.copy() as? NSImage else { return nil }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = false
        return image
    }

    /// What is next to the icon: the task in progress, otherwise the connected VPNs taking turns.
    var activity: String? {
        if let task { return task }
        let connected = connectedVPNs
        guard !connected.isEmpty else { return nil }
        let index = Int(Date().timeIntervalSince1970) / Self.vpnSeconds % connected.count
        let position = connected.count > 1 ? " \(index + 1)/\(connected.count)" : ""
        return "VPN \(connected[index])\(position)"
    }

    var connectedVPNs: [String] { model.vpn.connections.filter { $0.state == .on }.map(\.name) }

    /// What is in progress right now, the most pressing first; nil when nothing is.
    var task: String? {
        let now = Date()
        if let activity = model.health.activity {
            return "\(activity.kind.title) \(Self.clock(activity.end.timeIntervalSince(now)))"
        }
        if model.updater.status == .installing { return L("Aggiornamento…", "Updating…") }
        if let vpn = model.vpn.connections.first(where: { $0.state == .changing }) {
            return "VPN \(vpn.name)…"
        }
        if model.focus.running { return "Focus \(model.focus.text)" }
        if model.shelf.busy { return L("Condivisione…", "Sharing…") }
        if let end = model.quickActions.timerEnd {
            let minutes = Int((end.timeIntervalSince(now) / 60).rounded(.up))
            return model.quickActions.ending == .sleep
                ? L("Stop tra \(minutes) min", "Sleep in \(minutes) min")
                : L("Spegnimento tra \(minutes) min", "Shut down in \(minutes) min")
        }
        return nil
    }

    private func update() {
        ticks += 1
        if ticks % Self.vpnRefreshSeconds == 0 { model.vpn.refresh() }
        let text = activity
        guard text != shown, let button = item.button else { return }
        shown = text
        if let text {
            button.attributedTitle = NSAttributedString(string: " " + text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            ])
            button.toolTip = "NotchDeck: \(text)"
            button.setAccessibilityValue(text)
        } else {
            button.title = ""
            button.toolTip = "NotchDeck"
            button.setAccessibilityValue(nil)
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
