import AppKit
import SwiftUI

/// A borderless panel that can take keyboard input without activating the app.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    // Glass and materials darken when their window turns key: always report key, so clicking the panel does not change its look.
    override var isKeyWindow: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Lets the first click act on a control, even if the panel is not key yet.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Opens the panel when the pointer rests on the notch and closes it when it leaves.
@MainActor
final class PanelController {
    private let model: Model
    private let panel: NotchPanel
    /// In the window only while the panel is open: SwiftUI keeps running endless animations in a window that is ordered out.
    private let host: NSView
    private var timer: Timer?
    private var pace = Pointer()
    private var levelCheck = Date.distantPast
    private var insideSince: Date?
    private var outsideSince: Date?
    private var screen: NSScreen?
    private var height: CGFloat = 320
    /// Opened from the menu: stays open until the pointer has been over it once.
    private var waitingForPointer = false
    static let width: CGFloat = 720
    /// Transparent border around the content, for the bounce overshoot and the bar's shadow.
    static let margin: CGFloat = 32
    private var closing: Task<Void, Never>?
    private let dot = NudgeDot()

    init(model: Model) {
        self.model = model
        panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 320),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The window shadow traces the glass and draws a dark rim around it; the bar has its own SwiftUI shadow.
        panel.hasShadow = false
        // Dark like the SwiftUI content, so AppKit-drawn glass matches it.
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        // The controller is not there yet, and the view needs it.
        weak var controller: PanelController?
        host = FirstClickHostingView(rootView: PanelView(model: model) { value in
            Task { @MainActor in controller?.resize(to: value) }
        })
        controller = self
        // Ready from the start, so the first opening is as quick as the others.
        panel.contentView = host
        // AirDrop, Mail and the file chooser are normal windows: they would open under a menu-level panel.
        Self.lower = { [weak self] busy in self?.busy = busy; self?.updateLevel() }
        model.shelf.onBusy = Self.lower
        model.capture.onFinish = { [weak self] in self?.close() }
        model.clipboard.onFinish = { [weak self] paste in
            if paste { self?.close { Clipboard.paste() } } else { self?.close() }
        }
        follow(every: pace.interval)
        onDisplaySleep { [weak self] asleep in
            guard let self else { return }
            pace.asleep = asleep
            follow(every: pace.interval)
        }
    }

    /// - every: 0 stops looking.
    private func follow(every seconds: TimeInterval) {
        guard seconds != timer?.timeInterval ?? 0 else { return }
        timer?.invalidate()
        timer = nil
        guard seconds > 0 else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.track() }
        }
        timer.tolerance = seconds / 5
        self.timer = timer
    }

    private static var lower: ((Bool) -> Void)?
    private var busy = false
    /// Area the panel covered before it got shorter: the pointer resting there still counts as inside.
    private var keepArea: NSRect?

    /// Permission prompts (Privacy, Automation, Location) open at a lower level than the panel: lower it while one is on screen.
    private func updateLevel() {
        let level: NSWindow.Level = busy || Self.promptOnScreen() ? .normal : .popUpMenu
        if panel.level != level { panel.level = level }
    }

    private static func promptOnScreen() -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { ["UserNotificationCenter", "CoreLocationAgent"].contains($0[kCGWindowOwnerName as String] as? String ?? "") }
    }

    /// Runs a modal dialog (file chooser) with the panel below it, so the dialog is not hidden.
    static func lowered(_ work: () -> Void) {
        lower?(true)
        NSApp.activate(ignoringOtherApps: true)
        work()
        lower?(false)
    }

    /// Area that opens the panel: the notch, or a thin strip at the top centre of other screens.
    private func hotZone(_ screen: NSScreen) -> NSRect {
        var width: CGFloat = 200
        var height: CGFloat = 4
        var x = screen.frame.midX - width / 2
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            // The gap between the two menu bar areas: right even if the cutout is not centred (Dynamic Island MacBook Pro).
            width = right.minX - left.maxX
            x = screen.frame.minX + left.width
            height = screen.safeAreaInsets.top
        }
        return NSRect(x: x, y: screen.frame.maxY - height, width: width, height: height + 2)
    }

    /// The panel starts right under the notch, or under the menu bar, and never covers its icons.
    private func panelTop(_ screen: NSScreen) -> CGFloat {
        let notch = screen.safeAreaInsets.top
        let bar = notch > 0 ? notch : max(screen.frame.maxY - screen.visibleFrame.maxY, 24)
        return screen.frame.maxY - bar
    }

    private func track() {
        updateDot()
        let mouse = NSEvent.mouseLocation
        pace.see(mouse)
        follow(every: pace.interval)
        // While the close animation runs the window is still visible: the notch can reopen it.
        if !panel.isVisible || !model.shown {
            guard let target = NSScreen.screens.first(where: { hotZone($0).contains(mouse) }) else {
                insideSince = nil
                return
            }
            if let since = insideSince {
                if Date().timeIntervalSince(since) >= 0.12 { open(on: target) }
            } else {
                insideSince = Date()
            }
            return
        }
        // Asking for the list of windows is the slowest step here.
        if Date().timeIntervalSince(levelCheck) > 0.4 {
            levelCheck = Date()
            updateLevel()
        }
        if let area = keepArea, !area.contains(mouse) { keepArea = nil }
        // The notch sits above the panel, so resting on it counts as inside too.
        let inside = content.insetBy(dx: -12, dy: -12).contains(mouse)
            || (screen.map { hotZone($0).contains(mouse) } ?? false) || keepArea != nil
        if inside { waitingForPointer = false }
        // Keep it open while the user is typing in a field of the panel.
        // Field editors count only with text in them; note editors count while focused. Clicking another app ends both.
        let typing = NSApp.keyWindow === panel && ((panel.firstResponder as? NSTextView).map { !$0.isFieldEditor || !$0.string.isEmpty } ?? false)
        if inside || waitingForPointer || model.keepOpen || typing {
            outsideSince = nil
        } else if let since = outsideSince {
            if Date().timeIntervalSince(since) >= 0.35 { close() }
        } else {
            outsideSince = Date()
        }
    }

    /// The dot sits next to the notch, or next to the opening strip on screens without one, while the panel is closed.
    private func updateDot() {
        let target = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
        dot.update(model.shown ? nil : model.health.dotNudge, at: target.map(dotCenter))
    }

    private func dotCenter(_ screen: NSScreen) -> NSPoint {
        let zone = hotZone(screen)
        if screen.safeAreaInsets.top > 0 { return NSPoint(x: zone.maxX + 10, y: zone.midY) }
        let bar = max(screen.frame.maxY - screen.visibleFrame.maxY, 24)
        return NSPoint(x: zone.maxX + 10, y: screen.frame.maxY - bar / 2)
    }

    func openFromMenu() {
        guard let target = NSScreen.main ?? NSScreen.screens.first else { return }
        waitingForPointer = true
        open(on: target)
    }

    /// At the first launch, with the keyboard ready.
    func introduce() {
        openFromMenu()
        panel.makeKey()
    }

    /// The shortcut: opens the panel on the quick tip, ready to type; pressed again it goes away.
    func toggleCapture() {
        guard !model.introducing else { return introduce() }
        if model.shown, model.capture.open { return model.capture.dismiss() }
        let wasOpen = model.shown
        if !wasOpen {
            // The screen being worked on: the one under the pointer.
            guard let target = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
            waitingForPointer = true
            open(on: target)
        }
        panel.makeKey()
        model.agenda.refresh()
        model.capture.show(closesPanel: !wasOpen)
    }

    /// The shortcut: opens the panel on the clipboard history, ready to search; pressed again it goes away.
    func toggleClipboard() {
        guard !model.introducing else { return introduce() }
        if model.shown, model.current == .clipboard, model.clipboard.fromShortcut { return close() }
        if !model.shown {
            guard let target = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
            waitingForPointer = true
            open(on: target)
        }
        model.capture.open = false
        model.module = .clipboard
        panel.makeKey()
        model.clipboard.show()
    }

    private func open(on target: NSScreen) {
        screen = target
        insideSince = nil
        outsideSince = nil
        closing?.cancel()
        closing = nil
        model.opened()
        if panel.contentView !== host { panel.contentView = host }
        place()
        panel.orderFrontRegardless()
        // Next turn of the run loop, so the collapsed state is drawn before it springs open.
        DispatchQueue.main.async { self.model.shown = true }
    }

    /// - then: runs once the panel is gone and the keyboard is back to the app in front.
    private func close(then finish: (@MainActor () -> Void)? = nil) {
        guard model.shown else { return }
        keepArea = nil
        model.shown = false
        model.capture.open = false
        model.closed()
        closing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.panel.orderOut(nil)
            if let finish {
                try? await Task.sleep(for: .milliseconds(50))
                finish()
            }
            // A drag that started in the panel goes on after it closes: its view stays until the button is up.
            while !Task.isCancelled, NSEvent.pressedMouseButtons != 0 { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            self?.panel.contentView = NSView()
        }
    }

    /// The panel's frame without the transparent margin.
    private var content: NSRect {
        let frame = panel.frame
        return NSRect(x: frame.minX + Self.margin, y: frame.minY + Self.margin,
                      width: frame.width - 2 * Self.margin, height: frame.height - Self.margin)
    }

    private func resize(to value: CGFloat) {
        guard value > 0, abs(value - height) > 0.5 else { return }
        // Switching to a shorter module would pull the panel out from under the pointer and close it.
        if panel.isVisible && value < height { keepArea = content.insetBy(dx: -12, dy: -12) }
        height = value
        place()
    }

    private func place() {
        guard let screen else { return }
        let width = Self.width + 2 * Self.margin
        panel.setFrame(NSRect(x: screen.frame.midX - width / 2, y: panelTop(screen) - height - Self.margin,
                              width: width, height: height + Self.margin), display: true)
    }
}

/// How often to look at the pointer: closely while it moves, seldom while it rests, never while the display sleeps.
struct Pointer {
    var asleep = false
    private var last = CGPoint(x: -1, y: -1)
    private var moved = Date.distantPast
    private var now = Date()

    mutating func see(_ point: CGPoint, at date: Date = Date()) {
        now = date
        if point != last { (last, moved) = (point, date) }
    }

    var interval: TimeInterval { asleep ? 0 : now.timeIntervalSince(moved) < 2 ? 0.08 : 0.25 }
}

/// Says when the display goes to sleep, or another user takes the screen, and when it is back.
@MainActor func onDisplaySleep(_ change: @escaping @MainActor (Bool) -> Void) {
    for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.sessionDidResignActiveNotification, true),
                           (NSWorkspace.screensDidWakeNotification, false), (NSWorkspace.sessionDidBecomeActiveNotification, false)] {
        NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { change(asleep) }
        }
    }
}
