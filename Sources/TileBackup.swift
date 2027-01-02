import SwiftUI

/// How old the last backup is, or what stops the backups, with the button that helps; the backup under way while there is one.
struct TimeMachineTile: View {
    @ObservedObject var backup: TimeMachine
    let size: TileSize
    @Environment(\.tileNamed) private var named
    private let ink = WidgetKind.timeMachine.fillColor

    private var disk: BackupDisks.Disk? {
        if case .known(let disk) = backup.disks { return disk }
        return nil
    }

    var body: some View {
        switch size {
        case .small:
            TileRow(kind: .timeMachine) { value() }.help(line)
        case .medium:
            HStack(spacing: 10) {
                TileRow(kind: .timeMachine) { value() }.frame(width: 104)
                VStack(alignment: .leading, spacing: 4) {
                    if named { Small(line, lines: 1).padding(.trailing, 22) }
                    action(low: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        case .large:
            VStack(alignment: .leading, spacing: 0) {
                if named { TileHead(kind: .timeMachine).padding(.bottom, 4) }
                value(long: true)
                Spacer(minLength: 0)
                meter
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    action()
                    if disk?.last != nil { browse(L("Apri", "Open")) }
                }
            }
        case .extra:
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 0) {
                    if named { TileHead(kind: .timeMachine).padding(.bottom, 4) }
                    value(long: true)
                    Small(detail, lines: 1)
                    Spacer(minLength: 0)
                    action()
                }
                .frame(width: 190, alignment: .leading)
                VStack(alignment: .leading, spacing: 5) {
                    if let disk, !disk.dates.isEmpty {
                        ColumnTitle(L("Ultimi 7 giorni", "Last 7 days"))
                        Spacer(minLength: 0)
                        BackupWeek(days: BackupDay.week(disk.dates))
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 5) {
                    if let disk {
                        ColumnTitle(L("Disco", "Disk"))
                        room(disk)
                        if let first = disk.dates.first {
                            Small(L("Il più vecchio: ", "Oldest: ") + first.formatted(.dateTime.day().month(.abbreviated).year()), lines: 1)
                        }
                        Spacer(minLength: 0)
                        if disk.last != nil { browse(L("Apri Time Machine", "Open Time Machine")) }
                    }
                }
                .frame(width: 172, alignment: .leading).padding(.trailing, 36)
            }
        }
    }

    // MARK: Words

    private func value(long: Bool = false) -> Glance {
        if backup.status.running {
            guard let share = backup.status.share else { return Glance(value: L("In corso", "Running")) }
            return Glance(value: "\(Int(share * 100))%", note: backup.status.secondsLeft.map { durationText(max($0, 60)) } ?? "")
        }
        switch backup.disks {
        case .unread: return Glance(value: "…")
        case .off: return Glance(value: L("Spento", "Off"))
        case .denied: return Glance(value: "?", note: L("permesso", "permission"))
        case .known(let disk):
            guard let last = disk.last else { return Glance(value: L("Mai", "Never"), color: alertColor) }
            let age = backupAge(last), ago = L("fa", "ago")
            if disk.failed { return Glance(value: L("Errore", "Failed"), note: long ? L("ultimo riuscito \(age) fa", "last good one \(age) ago") : "", color: alertColor) }
            let color = disk.late() ? alertColor : .white
            return long ? Glance(value: "\(age) \(ago)", note: L("ultimo backup", "last backup"), color: color) : Glance(value: age, note: ago, color: color)
        }
    }

    /// What goes with the value: the room left, or why there is no backup.
    private var line: String {
        if backup.refused { return L("macOS non ha accettato", "macOS refused") }
        if backup.stopping { return L("Interruzione…", "Stopping…") }
        if backup.status.running {
            guard let bytes = backup.status.bytes, let total = backup.status.totalBytes else { return L("Preparazione…", "Getting ready…") }
            return L("\(Self.size(bytes)) di \(Self.size(total))", "\(Self.size(bytes)) of \(Self.size(total))")
        }
        switch backup.disks {
        case .unread: return L("Lettura…", "Reading…")
        case .off: return L("Backup non attivi", "No backups")
        case .denied: return L("Accesso al disco", "Full Disk Access")
        case .known(let disk):
            if disk.failed { return L("Ultimo non riuscito", "Last one failed") }
            if away { return L("Collega il disco", "Connect the disk") }
            return disk.free.map { L("\(Self.size($0)) liberi", "\(Self.size($0)) free") } ?? disk.name
        }
    }

    /// In XL the room left has its own column, so here goes the time.
    private var detail: String {
        guard !backup.busy, !backup.refused, let disk, !disk.failed, !away, let last = disk.last else { return line }
        return last.formatted(.dateTime.weekday(.wide).hour().minute())
    }

    /// The backup is due and its disk is not here.
    private var away: Bool {
        guard let disk else { return false }
        return !disk.connected && !disk.network && (disk.last == nil || disk.late())
    }

    private static func size(_ bytes: Double) -> String { Int64(bytes).formatted(.byteCount(style: .file)) }

    // MARK: Parts

    @ViewBuilder private func action(low: Bool = false) -> some View {
        if backup.status.running {
            Pill(title: L("Interrompi", "Stop"), low: low) { backup.stop() }.disabled(backup.stopping)
        } else {
            switch backup.disks {
            case .unread: EmptyView()
            case .off: Pill(title: L("Scegli un disco", "Choose a disk"), main: true, ink: ink, low: low) { backup.openSettings() }
            case .denied: Pill(title: L("Consenti accesso", "Allow access"), main: true, ink: ink, low: low) { backup.openAccess() }
            case .known(let disk):
                if away {
                    Pill(title: L("Apri impostazioni", "Open settings"), low: low) { backup.openSettings() }
                } else {
                    Pill(title: backup.starting ? L("Avvio…", "Starting…") : disk.failed ? L("Riprova", "Try again") : L("Esegui backup", "Back up now"),
                         main: true, ink: ink, low: low) { backup.start() }
                        .disabled(backup.starting)
                }
            }
        }
    }

    private func browse(_ title: String) -> some View {
        Pill(title: title) { backup.openApp() }.help(L("Sfoglia i backup per recuperare un file", "Browse the backups to bring a file back"))
    }

    @ViewBuilder private var meter: some View {
        if backup.status.running {
            Meter(name: disk?.name ?? "Backup", value: line, share: backup.status.share ?? 0)
        } else if let disk, !disk.failed, !away, !backup.refused {
            room(disk)
        } else {
            Small(line, lines: 1)
        }
    }

    @ViewBuilder private func room(_ disk: BackupDisks.Disk) -> some View {
        if let free = disk.free, let share = disk.share {
            Meter(name: disk.name, value: L("\(Self.size(free)) liberi", "\(Self.size(free)) free"), share: share)
        } else {
            Small(disk.name, lines: 1)
        }
    }
}

/// A tick for each day with a backup, a warning for the days without.
private struct BackupWeek: View {
    let days: [BackupDay]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(days) { day in
                VStack(spacing: 5) {
                    Image(systemName: symbol(day.state)).font(.system(size: 20, weight: .medium))
                        .foregroundStyle(day.state == .missed ? alertColor : .white.opacity(day.state == .blank ? 0.35 : day.today ? 1 : 0.75))
                        .frame(height: 24)
                    Text(day.id.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 11, weight: day.today ? .bold : .regular))
                        .foregroundStyle(.white.opacity(day.today ? 1 : 0.85)).lineLimit(1).fixedSize()
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(day.id.formatted(.dateTime.weekday(.wide)) + ": " + words(day.state))
                .help(words(day.state))
            }
        }
    }

    private func symbol(_ state: BackupDay.State) -> String {
        switch state {
        case .done: return "checkmark.circle.fill"
        case .missed: return "exclamationmark.circle"
        case .blank: return "circle"
        }
    }

    private func words(_ state: BackupDay.State) -> String {
        state == .done ? L("backup fatto", "backed up") : L("nessun backup", "no backup")
    }
}
