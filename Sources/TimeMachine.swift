import AppKit

/// The backups of Time Machine, for its tile. `tmutil` says what is happening now; the dates of the backups are in the system's
/// preferences of Time Machine, which macOS opens only to apps with Full Disk Access.
@MainActor
final class TimeMachine: ObservableObject {
    @Published private(set) var status = BackupStatus()
    @Published private(set) var disks = BackupDisks.unread
    /// Asked for, but not seen running yet.
    @Published private(set) var starting = false
    @Published private(set) var stopping = false
    /// macOS refused to start or stop a backup.
    @Published private(set) var refused = false
    private var reading = false

    /// Followed closely while something moves.
    var busy: Bool { status.running || starting || stopping }

    func refresh() {
        guard !reading else { return }
        reading = true
        Task {
            let read = await Task.detached { (BackupStatus.read(), BackupDisks.read()) }.value
            reading = false
            if let status = read.0, status != self.status { self.status = status }
            if read.1 != disks { disks = read.1 }
            if status.running { starting = false } else { stopping = false }
        }
    }

    func start() {
        guard !busy else { return }
        starting = true
        Task {
            await run("startbackup")
            // tmutil returns before the backup is under way.
            try? await Task.sleep(for: .seconds(15))
            starting = false
        }
    }

    func stop() {
        guard status.running, !stopping else { return }
        stopping = true
        Task {
            await run("stopbackup")
            if refused { stopping = false }
        }
    }

    private func run(_ verb: String) async {
        refused = false
        let result = await Task.detached { runTool("/usr/bin/tmutil", [verb]) }.value
        refused = result.status != 0
        if refused {
            starting = false
            Log.failed(.process, "Time Machine refused", "tmutil \(verb) \(result.status)")
            // Long enough to read it.
            Task {
                try? await Task.sleep(for: .seconds(10))
                refused = false
            }
        }
        refresh()
    }

    func openSettings() { Self.open("x-apple.systempreferences:com.apple.Time-Machine-Settings.extension") }
    func openAccess() { Self.open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") }
    /// The app that browses the backups, to bring files back.
    func openApp() { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Time Machine.app")) }

    private static func open(_ address: String) {
        guard let url = URL(string: address) else { return }
        NSWorkspace.shared.open(url)
    }
}

/// What Time Machine is doing now, from `tmutil status`.
struct BackupStatus: Equatable, Sendable {
    var running = false
    /// From 0 to 1; nil while it gets ready.
    var share: Double?
    var secondsLeft: Double?
    var bytes: Double?
    var totalBytes: Double?

    static func read() -> BackupStatus? {
        let result = runTool("/usr/bin/tmutil", ["status"])
        return result.status == 0 ? parse(result.output) : nil
    }

    /// A line of words, then a property list of the old kind, where every value is text.
    static func parse(_ text: String) -> BackupStatus? {
        guard let start = text.firstIndex(of: "{"),
              let list = try? PropertyListSerialization.propertyList(from: Data(text[start...].utf8), format: nil) as? [String: Any] else { return nil }
        func number(_ value: Any?) -> Double? { (value as? String).flatMap(Double.init) ?? (value as? NSNumber)?.doubleValue }
        var status = BackupStatus()
        status.running = number(list["Running"]) == 1
        guard status.running else { return status }
        let progress = list["Progress"] as? [String: Any] ?? [:]
        // -1 until it knows how much there is to copy; it can also go a little past the end.
        if let share = number(progress["Percent"]) ?? number(list["Percent"]), share >= 0 { status.share = min(share, 1) }
        if let left = number(progress["TimeRemaining"]), left > 0 { status.secondsLeft = left }
        if let total = number(progress["totalBytes"]), total > 0, let bytes = number(progress["bytes"]) {
            (status.bytes, status.totalBytes) = (min(bytes, total), total)
        }
        return status
    }
}

/// The disks Time Machine copies to, and the backups on the one used last.
enum BackupDisks: Equatable, Sendable {
    case unread
    /// No disk chosen: there are no backups.
    case off
    /// No Full Disk Access.
    case denied
    case known(Disk)

    struct Disk: Equatable, Sendable {
        var name: String
        /// The backups still on the disk, oldest first.
        var dates: [Date] = []
        var free: Double?
        var used: Double?
        /// On the network, where Time Machine connects by itself.
        var network = false
        var connected = false
        /// How the last attempt ended; 0 when it went well.
        var result = 0

        var last: Date? { dates.last }
        /// The disk was there and the backup still failed: away from its disk, a Mac that cannot back up is no failure.
        var failed: Bool { connected && result != 0 }
        func late(now: Date = Date()) -> Bool { last.map { now.timeIntervalSince($0) > BackupDisks.patience } ?? false }
        var share: Double? {
            guard let free, let used, free + used > 0 else { return nil }
            return used / (free + used)
        }
    }

    /// How long without backups before the tile says so.
    static let patience: TimeInterval = 3 * 86400

    static func read() -> BackupDisks {
        let info = runTool("/usr/bin/tmutil", ["destinationinfo", "-X"], errors: true).output
        let file = URL(fileURLWithPath: "/Library/Preferences/com.apple.TimeMachine.plist")
        do {
            return parse(preferences: try Data(contentsOf: file), info: info)
        } catch CocoaError.fileReadNoSuchFile {
            return .off // Time Machine never used on this Mac
        } catch {
            return info.contains("No destinations") ? .off : .denied
        }
    }

    /// - info: what `tmutil destinationinfo -X` says, which adds the name and whether the disk is there.
    static func parse(preferences: Data, info: String) -> BackupDisks {
        guard let list = try? PropertyListSerialization.propertyList(from: preferences, format: nil) as? [String: Any] else { return .unread }
        let disks = list["Destinations"] as? [[String: Any]] ?? []
        guard !disks.isEmpty else { return .off }
        func dates(_ disk: [String: Any]) -> [Date] { (disk["SnapshotDates"] as? [Date] ?? []).sorted() }
        // With more disks, the one with the newest backup.
        let disk = disks.max { (dates($0).last ?? .distantPast) < (dates($1).last ?? .distantPast) } ?? disks[0]
        let start = info.range(of: "<?xml")?.lowerBound ?? info.startIndex
        let seen = ((try? PropertyListSerialization.propertyList(from: Data(info[start...].utf8), format: nil)) as? [String: Any])?["Destinations"] as? [[String: Any]] ?? []
        let now = seen.first { $0["ID"] as? String == disk["DestinationID"] as? String }
        return .known(Disk(name: now?["Name"] as? String ?? disk["LastKnownVolumeName"] as? String ?? L("Backup", "Backup"),
                           dates: dates(disk),
                           free: (disk["BytesAvailable"] as? NSNumber)?.doubleValue,
                           used: (disk["BytesUsed"] as? NSNumber)?.doubleValue,
                           network: now?["Kind"] as? String == "Network",
                           connected: now?["MountPoint"] != nil,
                           result: (disk["RESULT"] as? NSNumber)?.intValue ?? 0))
    }
}

/// One of the last seven days. Time Machine keeps a single backup for the days past, so they are not counted.
struct BackupDay: Identifiable, Equatable {
    enum State { case done, missed, blank }
    let id: Date
    let state: State
    let today: Bool

    /// Today still has time, and before the first backup there was nothing to miss.
    static func week(_ dates: [Date], now: Date = Date(), calendar: Calendar = .current) -> [BackupDay] {
        let today = calendar.startOfDay(for: now)
        let done = Set(dates.map { calendar.startOfDay(for: $0) })
        return (0..<7).reversed().compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let missed = back > 0 && dates.min().map { day > $0 } ?? false
            return BackupDay(id: day, state: done.contains(day) ? .done : missed ? .missed : .blank, today: back == 0)
        }
    }
}

/// How long ago, for the large value of the tile: "10 min", "2 h", "9 giorni".
func backupAge(_ date: Date, now: Date = Date()) -> String {
    let minutes = max(Int(now.timeIntervalSince(date) / 60), 1)
    if minutes < 60 { return "\(minutes) min" }
    if minutes < 48 * 60 { return "\(minutes / 60) h" }
    return L("\(minutes / 1440) giorni", "\(minutes / 1440) days")
}
