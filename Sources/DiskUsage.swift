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
