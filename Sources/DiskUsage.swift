import SwiftUI

/// The cache report in the System module: heaviest cache folders, moved to the Trash on request.
@MainActor
final class DiskUsage: ObservableObject {
    @Published private(set) var entries: [DiskEntry] = []
    @Published private(set) var scanning = false
    @Published private(set) var scanned = false
    @Published private(set) var trashCount: Int?
    @Published private(set) var message = ""
    @Published var selected: Set<String> = []
    private let home = FileManager.default.homeDirectoryForCurrentUser

    var selectedBytes: Int64 { entries.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.size } }

    func scan() {
        guard !scanning else { return }
        scanning = true
        message = ""
        let home = home
        Task.detached {
            let found = DiskScan.scan(home: home)
            let count = Self.countTrash()
            await MainActor.run {
                self.entries = found
                self.trashCount = count
                self.selected.formIntersection(found.map(\.id))
                self.scanning = false
                self.scanned = true
            }
        }
    }

    func trashSelected() {
        let chosen = entries.filter { selected.contains($0.id) }
        selected = []
        scanning = true
        Task.detached {
            var moved: Int64 = 0, skipped = 0
            for item in chosen {
                do { try FileManager.default.trashItem(at: item.url, resultingItemURL: nil); moved += item.size } catch { skipped += 1 }
            }
            let (freed, failed) = (moved, skipped)
            await MainActor.run {
                self.scanning = false
                self.scan()
                self.message = L("Spostati \(gigabytes(freed)) nel Cestino", "Moved \(gigabytes(freed)) to the Trash")
                    + (failed > 0 ? L(" · \(failed) elementi saltati", " · \(failed) items skipped") : "")
            }
        }
    }

    func emptyTrash() {
        let before = Self.freeBytes()
        scanning = true
        Task.detached {
            let ok = runTool("/usr/bin/osascript", ["-e", "tell application \"Finder\" to empty trash"], timeout: 300).status == 0
            let freed = max(Self.freeBytes() - before, 0)
            let count = Self.countTrash()
            await MainActor.run {
                self.scanning = false
                self.trashCount = count
                self.message = ok ? L("Liberati \(gigabytes(freed))", "Freed \(gigabytes(freed))")
                    : L("Cestino non svuotato: consenti a NotchDeck di controllare Finder in Impostazioni di Sistema > Privacy > Automazione",
                        "Trash not emptied: allow NotchDeck to control Finder in System Settings > Privacy > Automation")
            }
        }
    }

    // ~/.Trash is protected by macOS: Finder (Automation permission) counts and empties it.
    nonisolated private static func countTrash() -> Int? {
        let result = runTool("/usr/bin/osascript", ["-e", "tell application \"Finder\" to count items of trash"])
        return result.status == 0 ? Int(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
    }

    nonisolated private static func freeBytes() -> Int64 {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}

func gigabytes(_ bytes: Int64) -> String { String(format: "%.1f GB", Double(bytes) / 1_000_000_000) }

struct DiskUsageView: View {
    @ObservedObject var disk: DiskUsage
    /// Which inline confirmation is showing.
    @State private var confirming: Confirm?
    private enum Confirm { case move, empty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(L("Cache", "Caches"), systemImage: "chart.bar.doc.horizontal")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                if disk.scanning { Muted(L("Analisi…", "Scanning…")) }
                Spacer()
                IconButton(symbol: "arrow.clockwise", help: L("Analizza", "Scan")) { disk.scan() }
                    .disabled(disk.scanning)
                IconButton(symbol: "bubbles.and.sparkles",
                           help: L("Sposta nel Cestino (\(gigabytes(disk.selectedBytes)))", "Move to the Trash (\(gigabytes(disk.selectedBytes)))"),
                           active: confirming == .move) { confirming = .move }
                    .disabled(disk.selected.isEmpty || disk.scanning)
                    .opacity(disk.selected.isEmpty ? 0.4 : 1)
            }
            if let confirming { confirmRow(confirming) }
            if !disk.message.isEmpty { Muted(disk.message) }
            if !disk.scanned {
                Muted(disk.scanning ? L("Analisi delle cache…", "Scanning the caches…") : L("Tocca ↻ per analizzare", "Tap ↻ to scan"))
            } else {
                ScrollView {
                    LeadingStack(spacing: 6) {
                        trashRow
                        ForEach(disk.entries) { row($0) }
                    }
                }
                .frame(maxHeight: 210)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 18))
    }

    private func row(_ entry: DiskEntry) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { disk.selected.contains(entry.id) },
                set: { on in if on { disk.selected.insert(entry.id) } else { disk.selected.remove(entry.id) }; confirming = nil }))
                .toggleStyle(.checkbox).labelsHidden()
                .accessibilityLabel(path(entry))
            Text(path(entry)).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(gigabytes(entry.size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
        }
        .help(entry.url.path)
    }

    private var trashRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "trash").font(.system(size: 11)).frame(width: 14)
            Text(L("Cestino", "Trash")).font(.system(size: 12))
            Spacer()
            Text(disk.trashCount.map { L("\($0) elementi", "\($0) items") } ?? L("non accessibile", "not accessible"))
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            IconButton(symbol: "bubbles.and.sparkles", help: L("Svuota il Cestino", "Empty the Trash"), active: confirming == .empty) {
                confirming = .empty
            }
            .disabled(disk.trashCount == 0 || disk.scanning)
            .opacity(disk.trashCount == 0 ? 0.4 : 1)
        }
    }

    private func confirmRow(_ kind: Confirm) -> some View {
        HStack(spacing: 8) {
            Text(kind == .move
                 ? L("Spostare \(disk.selected.count) elementi (\(gigabytes(disk.selectedBytes))) nel Cestino?",
                     "Move \(disk.selected.count) items (\(gigabytes(disk.selectedBytes))) to the Trash?")
                 : L("Svuotare il Cestino? Non si può annullare.", "Empty the Trash? This cannot be undone."))
                .font(.system(size: 12, weight: .semibold))
            Spacer()
            Chip(title: L("Annulla", "Cancel")) { confirming = nil }
            Chip(title: kind == .move ? L("Sposta", "Move") : L("Svuota", "Empty"), color: .red.opacity(0.7)) {
                confirming = nil
                if kind == .move { disk.trashSelected() } else { disk.emptyTrash() }
            }
        }
    }

    private func path(_ entry: DiskEntry) -> String {
        "~/" + DiskScan.relative(entry.url, home: FileManager.default.homeDirectoryForCurrentUser)
    }
}
