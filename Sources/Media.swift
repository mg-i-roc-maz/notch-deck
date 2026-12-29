import AppKit
import CoreAudio
import IOKit.pwr_mgt
import SwiftUI

struct Track: Equatable {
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
    /// The cover, or the player's icon where there is none.
    @Published private(set) var cover: NSImage?
    @Published private(set) var starting = false
    /// The song the cover belongs to.
    private var covered = ""
    private var player: (name: String, bundle: String)?
    private var lastRead = Date.distantPast
    private static let players = [("Spotify", "com.spotify.client"), ("Music", "com.apple.Music"), ("VLC", "org.videolan.vlc")]

    /// The players on this Mac that can start on their own, to offer when nothing plays.
    static var installed: [(name: String, bundle: String)] {
        [(name: "Spotify", bundle: "com.spotify.client"), (name: L("Musica", "Music"), bundle: "com.apple.Music")]
            .filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundle) != nil }
    }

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
                if track != nil { track = nil }
                player = nil
                covered = ""
                return
            }
            player = (name, bundle)
            let heard = Track(title: fields[1], artist: fields[2], playing: fields[0] == "playing",
                              artwork: fields.count > 3 ? URL(string: fields[3]) : nil)
            if track != heard { track = heard }
            await readCover()
        }
    }

    /// Once for each song: Spotify gives the address of its cover, Music the picture itself; VLC has none.
    private func readCover() async {
        guard let track, let player else { return }
        let song = [player.name, track.title, track.artist].joined(separator: "\t")
        guard song != covered else { return }
        covered = song
        var picture: NSImage?
        if let address = track.artwork, address.scheme == "https" {
            if let (data, _) = try? await URLSession.shared.data(from: address) { picture = NSImage(data: data) }
        } else if player.name == "Music" {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("notchdeck-cover-\(UUID().uuidString)")
            let data = await Task.detached { () -> Data? in
                defer { try? FileManager.default.removeItem(at: file) }
                guard runTool("/usr/bin/osascript", ["-e", Media.coverScript, file.path], timeout: 8).status == 0 else { return nil }
                return try? Data(contentsOf: file)
            }.value
            picture = data.flatMap { NSImage(data: $0) }
        }
        // Another song may have started while this one was read.
        guard song == covered else { return }
        cover = picture ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundle).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    /// Starts a player that is not playing, opening it if needed.
    func start(_ bundle: String) {
        guard !starting else { return }
        starting = true
        Task {
            _ = await Task.detached { runTool("/usr/bin/osascript", ["-e", "tell application id \"\(bundle)\" to play"], timeout: 20) }.value
            try? await Task.sleep(for: .seconds(1))
            starting = false
            lastRead = .distantPast
            refresh()
        }
    }

    /// Writes the picture of the current song to the file given.
    nonisolated static let coverScript = """
    on run argv
        tell application "Music" to set picture to raw data of artwork 1 of current track
        set target to open for access (POSIX file (item 1 of argv)) with write permission
        try
            write picture to target
        end try
        close access target
    end run
    """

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

/// Keep awake, the microphone, the sleep timer, the dark theme and the display.
@MainActor
final class QuickActions: ObservableObject {
    enum Ending: String { case sleep, shutDown }

    @Published private(set) var awake = false
    /// When Keep awake ends by itself; nil while it is on for good.
    @Published private(set) var awakeUntil: Date?
    @Published private(set) var timerEnd: Date?
    @Published private(set) var ending = Ending.sleep
    @Published private(set) var muted = false
    @Published private(set) var dark = false
    /// Why the last action did not go through, for a few seconds.
    @Published private(set) var problem: String?
    private var assertion: IOPMAssertionID = 0
    private var timer: Timer?
    private var awakeTimer: Timer?

    init() {
        // Keep awake comes back after a restart, so with Open at login it lasts across sessions.
        let saved = UserDefaults.standard
        if saved.bool(forKey: "keepAwake") {
            let end = saved.double(forKey: "keepAwakeUntil")
            if end == 0 { keepAwake(until: nil) }
            else if end > Date().timeIntervalSince1970 { keepAwake(until: Date(timeIntervalSince1970: end)) }
            else { sleepAgain() }
        }
        refresh()
    }

    /// What can also change outside the app.
    func refresh() {
        let off = Microphone.muted
        if off != muted { muted = off }
        let night = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        if night != dark { dark = night }
    }

    /// - until: when to stop; nil for good.
    func keepAwake(until end: Date?) {
        if !awake {
            awake = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                "NotchDeck: keep awake" as CFString, &assertion) == kIOReturnSuccess
        }
        awakeUntil = awake ? end : nil
        awakeTimer?.invalidate()
        awakeTimer = nil
        if awake, let end {
            let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleepAgain() }
            }
            RunLoop.main.add(timer, forMode: .common)
            awakeTimer = timer
        }
        UserDefaults.standard.set(awake, forKey: "keepAwake")
        UserDefaults.standard.set(awakeUntil?.timeIntervalSince1970 ?? 0, forKey: "keepAwakeUntil")
    }

    func sleepAgain() {
        if awake { IOPMAssertionRelease(assertion) }
        awake = false
        awakeUntil = nil
        awakeTimer?.invalidate()
        awakeTimer = nil
        UserDefaults.standard.set(false, forKey: "keepAwake")
        UserDefaults.standard.set(0, forKey: "keepAwakeUntil")
    }

    /// The microphone in use, for every app.
    func toggleMicrophone() {
        if !Microphone.setMuted(!muted) { tell(L("Questo microfono non si può spegnere", "This microphone cannot be muted")) }
        refresh()
    }

    func toggleDark() {
        let wanted = !dark
        Task {
            let result = await Task.detached {
                runTool("/usr/bin/osascript", ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to \(wanted)"], timeout: 60)
            }.value
            if result.status == 0 { dark = wanted }
            else { tell(L("Consenti System Events in Privacy > Automazione", "Allow System Events in Privacy > Automation")) }
        }
    }

    func displayOff() {
        Task.detached { _ = runTool("/usr/bin/pmset", ["displaysleepnow"]) }
    }

    private func tell(_ text: String) {
        problem = text
        Task {
            try? await Task.sleep(for: .seconds(5))
            if problem == text { problem = nil }
        }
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

/// The microphone macOS uses now, muted for every app at once.
enum Microphone {
    private static func address(_ selector: AudioObjectPropertySelector, _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeInput, mElement: element)
    }

    private static var device: AudioDeviceID? {
        var place = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &place, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    static var muted: Bool {
        guard let device else { return false }
        if canSet(device, kAudioDevicePropertyMute) {
            var place = address(kAudioDevicePropertyMute)
            var value = UInt32(0)
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(device, &place, 0, nil, &size, &value) == noErr && value != 0
        }
        return volume(device) == 0
    }

    /// Some microphones have no switch: for them the level goes to zero, and back to what it was.
    static func setMuted(_ on: Bool) -> Bool {
        guard let device else { return false }
        if canSet(device, kAudioDevicePropertyMute) {
            var place = address(kAudioDevicePropertyMute)
            var value = UInt32(on ? 1 : 0)
            return AudioObjectSetPropertyData(device, &place, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
        }
        guard canSet(device, kAudioDevicePropertyVolumeScalar), let now = volume(device) else { return false }
        if on, now > 0 { UserDefaults.standard.set(now, forKey: "microphoneLevel") }
        let before = UserDefaults.standard.float(forKey: "microphoneLevel")
        var place = address(kAudioDevicePropertyVolumeScalar)
        var value = Float32(on ? 0 : before > 0 ? before : 0.75)
        return AudioObjectSetPropertyData(device, &place, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    private static func canSet(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> Bool {
        var place = address(selector)
        var can = DarwinBoolean(false)
        return AudioObjectHasProperty(device, &place) && AudioObjectIsPropertySettable(device, &place, &can) == noErr && can.boolValue
    }

    private static func volume(_ device: AudioDeviceID) -> Float32? {
        var place = address(kAudioDevicePropertyVolumeScalar)
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &place, 0, nil, &size, &value) == noErr ? value : nil
    }
}
