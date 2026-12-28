import AppKit
import AVFoundation
import IOKit.pwr_mgt
import ServiceManagement
import SwiftUI

struct Track {
    let title: String
    let artist: String
    let playing: Bool
    let artwork: URL?
}

/// What Music, Spotify or VLC is playing, read with AppleScript. Only players already running are asked,
/// so nothing gets launched and no "Where is…?" dialog appears for apps that are not installed.
@MainActor
final class Media: ObservableObject {
    enum Command { case toggle, next, previous }

    @Published private(set) var track: Track?
    @Published private(set) var icon: NSImage?
    private var player: (name: String, bundle: String)?
    private var lastRead = Date.distantPast
    private static let players = [("Spotify", "com.spotify.client"), ("Music", "com.apple.Music"), ("VLC", "org.videolan.vlc")]

    func refresh() {
        guard Date().timeIntervalSince(lastRead) > 3 else { return }
        lastRead = Date()
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let candidates = Self.players.filter { running.contains($0.1) }
        Task {
            let found = await Task.detached { () -> (String, String, [String])? in
                for (name, bundle) in candidates {
                    let lines = runTool("/usr/bin/osascript", ["-e", Media.readScript(name)], timeout: 5).output
                        .trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\t")
                    if lines.count >= 3, !lines[1].isEmpty { return (name, bundle, lines) }
                }
                return nil
            }.value
            guard let (name, bundle, fields) = found else {
                track = nil
                player = nil
                return
            }
            player = (name, bundle)
            icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map { NSWorkspace.shared.icon(forFile: $0.path) }
            track = Track(title: fields[1], artist: fields[2], playing: fields[0] == "playing",
                          artwork: fields.count > 3 ? URL(string: fields[3]) : nil)
        }
    }

    /// Brings the player that is playing to the front.
    func openPlayer() {
        guard let player, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundle) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func command(_ command: Command) {
        guard let player else { return }
        let verb: String
        switch (command, player.name) {
        case (.toggle, "VLC"): verb = "play"
        case (.toggle, _): verb = "playpause"
        case (.next, "VLC"): verb = "next"
        case (.next, _): verb = "next track"
        case (.previous, "VLC"): verb = "previous"
        case (.previous, _): verb = "previous track"
        }
        let script = "tell application \"\(player.name)\" to \(verb)"
        Task.detached { _ = runTool("/usr/bin/osascript", ["-e", script]) }
        lastRead = .distantPast
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
    }

    /// state, title, artist and, for Spotify, the artwork address, separated by tabs.
    nonisolated static func readScript(_ name: String) -> String {
        switch name {
        case "VLC":
            return """
            tell application "VLC"
              if name of current item is missing value then return ""
              set state to "paused"
              if playing then set state to "playing"
              return state & tab & (name of current item) & tab & ""
            end tell
            """
        case "Spotify":
            return """
            tell application "Spotify"
              if player state is stopped then return ""
              return (player state as text) & tab & (name of current track) & tab & (artist of current track) & tab & (artwork url of current track)
            end tell
            """
        default:
            return """
            tell application "Music"
              if player state is stopped then return ""
              return (player state as text) & tab & (name of current track) & tab & (artist of current track)
            end tell
            """
        }
    }
}

/// Keep awake, open at login and the sleep timer.
@MainActor
final class QuickActions: ObservableObject {
    enum Ending: String { case sleep, shutDown }

    @Published private(set) var awake = false
    @Published private(set) var timerEnd: Date?
    @Published private(set) var ending = Ending.sleep
    private var assertion: IOPMAssertionID = 0
    private var timer: Timer?

    init() {
        // Keep awake comes back after a restart, so with Open at login it lasts across sessions.
        if UserDefaults.standard.bool(forKey: "keepAwake") { setAwake(true) }
    }

    var openAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setAwake(_ on: Bool) {
        if on, !awake {
            awake = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                "NotchDeck: keep awake" as CFString, &assertion) == kIOReturnSuccess
        } else if !on, awake {
            IOPMAssertionRelease(assertion)
            awake = false
        }
        UserDefaults.standard.set(awake, forKey: "keepAwake")
    }

    func toggleOpenAtLogin() {
        if openAtLogin { try? SMAppService.mainApp.unregister() } else { try? SMAppService.mainApp.register() }
        objectWillChange.send()
    }

    /// Puts the Mac to sleep or shuts it down after the given minutes (15 to 120).
    func startTimer(minutes: Int, _ ending: Ending) {
        self.ending = ending
        timerEnd = Date().addingTimeInterval(Double(minutes) * 60)
        timer?.invalidate()
        let timer = Timer(timeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func cancelTimer() {
        timer?.invalidate()
        timer = nil
        timerEnd = nil
    }

    private func fire() {
        let ending = self.ending
        cancelTimer()
        Task.detached {
            if ending == .sleep { _ = runTool("/usr/bin/pmset", ["sleepnow"]) }
            else { _ = runTool("/usr/bin/osascript", ["-e", "tell application \"System Events\" to shut down"]) }
        }
    }
}

struct QuickActionsWidget: View {
    @ObservedObject var actions: QuickActions
    /// One under the other, with their names.
    var large = false

    var body: some View {
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            toggle("cup.and.saucer.fill", L("Mantieni sveglio", "Keep awake"), actions.awake) { actions.setAwake(!actions.awake) }
            toggle("power", L("Apri all'accesso", "Open at login"), actions.openAtLogin) { actions.toggleOpenAtLogin() }
            HStack(spacing: 8) {
                Menu {
                    Section(L("Stop dopo", "Sleep after")) {
                        ForEach([15, 30, 60, 90, 120], id: \.self) { minutes in
                            Button(L("\(minutes) min", "\(minutes) min")) { actions.startTimer(minutes: minutes, .sleep) }
                        }
                    }
                    Section(L("Spegni dopo", "Shut down after")) {
                        ForEach([15, 30, 60, 90, 120], id: \.self) { minutes in
                            Button(L("\(minutes) min", "\(minutes) min")) { actions.startTimer(minutes: minutes, .shutDown) }
                        }
                    }
                    if actions.timerEnd != nil { Button(L("Annulla il timer", "Cancel the timer")) { actions.cancelTimer() } }
                } label: {
                    Image(systemName: "moon.zzz.fill").font(.system(size: 11))
                        .frame(width: 24, height: 24)
                        .background(actions.timerEnd != nil ? Color.indigo : Color.white.opacity(0.1), in: Circle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(timerHelp)
                .accessibilityLabel(L("Timer di stop", "Sleep timer"))
                if large { Text(timerHelp).font(.system(size: 12)).lineLimit(1) }
            }
        }
    }

    /// When the timer ends, if one is on.
    private var timerHelp: String {
        guard let end = actions.timerEnd else { return L("Timer di stop", "Sleep timer") }
        return (actions.ending == .sleep ? L("Stop alle ", "Sleep at ") : L("Spegnimento alle ", "Shut down at ")) + timeText(end)
    }

    private func toggle(_ symbol: String, _ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 11))
                    .frame(width: 24, height: 24)
                    .background(on ? Color.blue : Color.white.opacity(0.1), in: Circle())
                if large { Text(title).font(.system(size: 12)).lineLimit(1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The front camera, flipped like a mirror. Runs only while the widget is on screen.
struct MirrorView: NSViewRepresentable {
    func makeNSView(context: Context) -> MirrorNSView { MirrorNSView() }
    func updateNSView(_ view: MirrorNSView, context: Context) {}
    static func dismantleNSView(_ view: MirrorNSView, coordinator: ()) { view.stop() }
}

final class MirrorNSView: NSView {
    private let session = AVCaptureSession()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        AVCaptureDevice.requestAccess(for: .video) { granted in
            guard granted else { return }
            DispatchQueue.main.async { self.start() }
        }
    }

    required init?(coder: NSCoder) { nil }

    private func start() {
        guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input) else { return }
        session.addInput(input)
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = bounds
        preview.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        preview.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        layer?.addSublayer(preview)
        let session = session
        DispatchQueue.global().async { session.startRunning() }
    }

    func stop() {
        let session = session
        DispatchQueue.global().async { session.stopRunning() }
    }
}
