import AppKit
import QuartzCore

/// The menu bar item: the app icon, followed by what NotchDeck is doing.
/// When several things are going on (tasks and connected VPNs) they take turns, sliding up one after another.
/// It stays because it is the only way to reach Quit, Open at login and updates from outside the panel.
@MainActor
final class StatusItem {
    /// One thing to show. The id stays the same while the text changes (a countdown), so only a new id slides.
    struct Line: Equatable {
        let id: String
        let text: String
    }

    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let model: Model
    // Plain views on purpose: see StatusIconView.
    private let icon = StatusIconView()
    private let label = StatusTextView(font: StatusItem.font)
    private var iconLeading: NSLayoutConstraint!
    private var timer: Timer?
    private var ticks = 0
    private var currentID: String?
    private var shownText: String?
    private var shownWidth: CGFloat = -1
    /// The reminder the icon breathes for, if any.
    private var attention: Nudge?
    private let badge = CALayer()

    /// Seconds each line stays on screen before the next one, when there is more than one.
    private static let turnSeconds = 3
    /// The VPN list is otherwise read only while the panel is open, so it is read again this often.
    private static let vpnRefreshSeconds = 30
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    private static let iconSize: CGFloat = 18
    private static let gap: CGFloat = 4
    private static let margin: CGFloat = 3

    init(model: Model, menu: NSMenu) {
        self.model = model
        item.menu = menu
        if let button = item.button {
            button.setAccessibilityLabel("NotchDeck")
            icon.image = Self.appIcon()
            // The slide happens inside the label's own layer, so nothing spills outside it.
            label.layer?.masksToBounds = true
            for view in [icon, label] as [NSView] {
                view.translatesAutoresizingMaskIntoConstraints = false
                button.addSubview(view)
            }
            iconLeading = icon.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: Self.margin)
            NSLayoutConstraint.activate([
                iconLeading,
                icon.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: Self.iconSize),
                icon.heightAnchor.constraint(equalToConstant: Self.iconSize),
                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Self.gap),
                label.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -Self.margin),
                label.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            ])
        }
        model.vpn.refresh()
        update()
        run(true)
        onDisplaySleep { [weak self] asleep in self?.run(!asleep) }
    }

    /// Once a second is enough for the countdowns and costs nothing when the text does not change.
    private func run(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The official app icon.
    private static func appIcon() -> NSImage? {
        guard let source = NSImage(named: "AppIcon") ?? NSApp.applicationIconImage,
              let image = source.copy() as? NSImage else { return nil }
        image.size = NSSize(width: iconSize, height: iconSize)
        image.isTemplate = false
        return image
    }

    /// Everything going on, the most pressing first: tasks in progress, then connected VPNs.
    var lines: [Line] {
        let now = Date()
        var lines: [Line] = []
        if let activity = model.health.activity {
            lines.append(Line(id: "health", text: "\(activity.kind.title) \(Self.clock(activity.end.timeIntervalSince(now)))"))
        } else if model.settings.nudgeMenuBar, let nudge = model.health.signal {
            lines.append(Line(id: "nudge", text: nudge.name))
        }
        if model.updater.status == .installing { lines.append(Line(id: "update", text: L("Aggiornamento…", "Updating…"))) }
        for vpn in model.vpn.connections where vpn.state == .changing {
            lines.append(Line(id: "vpn:\(vpn.id)", text: "VPN \(vpn.name)…"))
        }
        if model.focus.running { lines.append(Line(id: "focus", text: "Focus \(model.focus.text)")) }
        if model.shelf.busy { lines.append(Line(id: "shelf", text: L("Condivisione…", "Sharing…"))) }
        if let end = model.quickActions.timerEnd {
            let minutes = Int((end.timeIntervalSince(now) / 60).rounded(.up))
            lines.append(Line(id: "sleep", text: model.quickActions.ending == .sleep
                ? L("Stop tra \(minutes) min", "Sleep in \(minutes) min")
                : L("Spegnimento tra \(minutes) min", "Shut down in \(minutes) min")))
        }
        for vpn in model.vpn.connections where vpn.state == .on {
            lines.append(Line(id: "vpn:\(vpn.id)", text: "VPN \(vpn.name)"))
        }
        return lines
    }

    private func update() {
        ticks += 1
        if ticks % Self.vpnRefreshSeconds == 0 { model.vpn.refresh() }
        let lines = self.lines
        // Keep the line on screen while it is still there; move to the next one when its turn is over.
        var index = lines.firstIndex { $0.id == currentID } ?? 0
        if lines.count > 1, ticks % Self.turnSeconds == 0, lines.contains(where: { $0.id == currentID }) {
            index = (index + 1) % lines.count
        }
        breathe(for: model.settings.nudgeMenuBar ? model.health.signal : nil, dimmed: model.health.focus == .on)
        let line = lines.isEmpty ? nil : lines[index]
        let slides = line != nil && currentID != nil && line?.id != currentID
        currentID = line?.id
        show(line?.text, width: lines.map { Self.width(of: $0.text) }.max() ?? 0, slide: slides)
    }

    private func show(_ text: String?, width: CGFloat, slide: Bool) {
        guard let button = item.button else { return }
        // The item is as wide as the longest line, so the menu bar does not jump at every turn.
        if width != shownWidth {
            shownWidth = width
            item.length = text == nil ? NSStatusItem.squareLength : Self.margin * 2 + Self.iconSize + Self.gap + ceil(width)
            iconLeading.constant = text == nil ? (NSStatusBar.system.thickness - Self.iconSize) / 2 : Self.margin
        }
        guard text != shownText else { return }
        shownText = text
        if slide, let layer = label.layer {
            let transition = CATransition()
            transition.duration = 0.35
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                transition.type = .fade
            } else {
                transition.type = .push
                transition.subtype = .fromBottom
            }
            layer.add(transition, forKey: "turn")
        }
        label.text = text ?? ""
        label.isHidden = text == nil
        button.toolTip = text.map { "NotchDeck: \($0)" } ?? "NotchDeck"
        button.setAccessibilityValue(text)
    }

    /// A waiting reminder: the icon breathes slowly, with a dot in the reminder's colour. Do Not Disturb dims it and keeps it still.
    private func breathe(for nudge: Nudge?, dimmed: Bool) {
        let alpha: CGFloat = dimmed ? 0.5 : 1
        if icon.alphaValue != alpha { icon.alphaValue = alpha }
        guard nudge != attention, let layer = icon.layer else { return }
        attention = nudge
        layer.removeAnimation(forKey: "breathe")
        badge.removeAllAnimations()
        badge.removeFromSuperlayer()
        guard let nudge else { return }
        let size: CGFloat = 6
        badge.frame = CGRect(x: Self.iconSize - size, y: Self.iconSize - size, width: size, height: size)
        badge.cornerRadius = size / 2
        badge.backgroundColor = nudge.nsColor.cgColor
        layer.addSublayer(badge)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0.45
        fade.duration = 1.2
        fade.autoreverses = true
        fade.repeatCount = .infinity
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "breathe")
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.8
        grow.toValue = 1.3
        grow.duration = 1.2
        grow.autoreverses = true
        grow.repeatCount = .infinity
        grow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        badge.add(grow, forKey: "grow")
    }

    private static func width(of text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The icon, drawn by a plain layer.
/// Not an NSImageView, nor an NSTextField for the text: macOS mirrors the status item by drawing its views, and on macOS 27
/// drawing those two marks the item as changed again, so it is redrawn without end and keeps a CPU core busy.
final class StatusIconView: NSView {
    var image: NSImage? { didSet { updateContents() } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Sharp on every display: the image is picked again when the scale changes.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateContents()
    }

    private func updateContents() {
        let scale = window?.backingScaleFactor ?? 2
        layer?.contentsScale = scale
        layer?.contents = image?.layerContents(forContentsScale: scale)
    }

    /// Lets clicks through to the status bar button underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// One line of text in the menu bar colour. A plain view for the same reason as StatusIconView.
final class StatusTextView: NSView {
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    private let font: NSFont

    init(font: NSFont) {
        self.font = font
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Full strength, as a label shows it: labelColor drawn by hand is slightly see-through. Resolved while drawing, so it follows the menu bar.
    private var line: NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor.withAlphaComponent(1)])
    }

    /// Only the height: the width comes from the status item.
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: ceil(font.ascender - font.descender + font.leading))
    }

    override func draw(_ dirtyRect: NSRect) {
        line.draw(at: NSPoint(x: 0, y: (bounds.height - line.size().height) / 2))
    }

    /// Lets clicks through to the status bar button underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
