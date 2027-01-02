import Foundation

/// Check what the Time Machine tile reads: the backup under way, the disks, the days without a backup.
func testTimeMachine() {
    let idle = "Backup session status:\n{\n    ClientID = \"com.apple.backupd\";\n    Running = 0;\n}\n"
    precondition(BackupStatus.parse(idle) == BackupStatus())
    let ready = "Backup session status:\n{\n    BackupPhase = FindingChanges;\n    Percent = \"-1\";\n    Running = 1;\n    Stopping = 0;\n}\n"
    precondition(BackupStatus.parse(ready) == BackupStatus(running: true), "no percentage while it gets ready")
    let copying = """
    Backup session status:
    {
        BackupPhase = Copying;
        DestinationMountPoint = "/Volumes/Time Machine Backups";
        Progress =     {
            Percent = "0.42";
            TimeRemaining = 720;
            "_raw_Percent" = "0.42";
            bytes = 18000000000;
            totalBytes = 43000000000;
        };
        Running = 1;
    }
    """
    precondition(BackupStatus.parse(copying) == BackupStatus(running: true, share: 0.42, secondsLeft: 720, bytes: 18e9, totalBytes: 43e9))
    precondition(BackupStatus.parse("tmutil: error") == nil)

    let now = Date(timeIntervalSince1970: 1_800_000_000), day = 86400.0
    func plist(_ value: Any) -> Data { try! PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0) }
    func disks(_ list: [[String: Any]], _ info: String = "") -> BackupDisks { .parse(preferences: plist(["Destinations": list]), info: info) }
    precondition(BackupDisks.parse(preferences: plist(["AutoBackup": false]), info: "") == .off)
    precondition(disks([]) == .off)
    let old: [String: Any] = ["DestinationID": "A", "LastKnownVolumeName": "Old", "SnapshotDates": [now - 9 * day]]
    let new: [String: Any] = ["DestinationID": "B", "LastKnownVolumeName": "New", "SnapshotDates": [now - 7200, now - 2 * day], "BytesAvailable": 300, "BytesUsed": 100, "RESULT": 5]
    guard case .known(let away) = disks([old, new]) else { preconditionFailure() }
    precondition(away.name == "New" && away.last == now - 7200 && away.share == 0.25 && !away.late(now: now))
    precondition(!away.failed, "a disk that is not here is not a failure")
    let info = String(decoding: plist(["Destinations": [["ID": "B", "Name": "Backup", "Kind": "Local", "MountPoint": "/Volumes/Backup"]]]), as: UTF8.self)
    guard case .known(let here) = disks([old, new], info) else { preconditionFailure() }
    precondition(here.name == "Backup" && here.connected && !here.network && here.failed)
    guard case .known(let late) = disks([old]) else { preconditionFailure() }
    precondition(late.late(now: now) && late.share == nil)
    guard case .known(let empty) = disks([["DestinationID": "C"]]) else { preconditionFailure() }
    precondition(empty.last == nil && !empty.late(now: now))

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let noon = calendar.startOfDay(for: now) + day / 2
    let week = BackupDay.week([noon - 4 * day, noon - 3 * day, noon - day], now: noon, calendar: calendar)
    precondition(week.map(\.state) == [.blank, .blank, .done, .done, .missed, .done, .blank] && week.last?.today == true)
    precondition(backupAge(now - 600, now: now) == "10 min" && backupAge(now - 7200, now: now) == "2 h")
    precondition(backupAge(now - 9 * day, now: now) == L("9 giorni", "9 days"))
    print("Time Machine ok")
}
