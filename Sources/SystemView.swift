import SwiftUI

/// CPU, memory and storage as three rings, live; the heaviest caches to move to the Trash.
struct SystemView: View {
    @ObservedObject var system: SystemStats
    @ObservedObject var disk: DiskUsage
    /// Which confirmation the banner is asking.
    @State private var confirming: Confirm?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Confirm { case move, empty }
    private let color = Module.system.color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.system.title, detail: "\(Int((system.ramTotal / 1_073_741_824).rounded())) GB RAM") {
                HStack(spacing: 5) {
                    NowDot(color: color, size: 6)
                    Text(L("dal vivo", "live")).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(color.opacity(0.16), in: Capsule())
            }
            banner
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 8) {
                    ZStack {
                        Ring(value: system.cpu / 100, color: .green, size: 112, width: 9)
                        Ring(value: system.ram / 100, color: .blue, size: 88, width: 9, delay: 0.12)
                        Ring(value: system.disk / 100, color: system.disk > 90 ? .red : .purple, size: 64, width: 9, delay: 0.24)
                    }
                    .frame(width: 116, height: 116)
                    .accessibilityElement()
                    .accessibilityLabel(L("CPU \(Int(system.cpu))%, memoria \(Int(system.ram))%, disco \(Int(system.disk))%",
                                          "CPU \(Int(system.cpu))%, memory \(Int(system.ram))%, storage \(Int(system.disk))%"))
                    VStack(spacing: 3) {
                        StatRow(title: "CPU", value: "\(Int(system.cpu))%", color: .green)
                        StatRow(title: L("Memoria", "Memory"), value: "\(Int(system.ram))%", color: .blue)
                        StatRow(title: L("Disco", "Storage"), value: "\(Int(system.disk))%", color: system.disk > 90 ? .red : .purple)
                    }
                }
                .frame(width: 130)
                caches.frame(maxWidth: .infinity, alignment: .topLeading)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                    StatTile(value: disk.scanning ? "…" : "↻", title: L("Analizza", "Scan"), color: .white) { disk.scan() }
                        .frame(height: 60).disabled(disk.scanning)
                    StatTile(value: disk.selected.isEmpty ? "—" : gigabytes(disk.selectedBytes), title: L("Sposta", "Move"), color: color,
                             selected: confirming == .move) { if !disk.selected.isEmpty { confirming = .move } }
                        .frame(height: 60).disabled(disk.selected.isEmpty || disk.scanning)
                    StatTile(value: disk.trashCount.map { "\($0)" } ?? "—", title: L("Svuota Cestino", "Empty Trash"), color: .orange,
                             selected: confirming == .empty) { if (disk.trashCount ?? 0) > 0 { confirming = .empty } }
                        .frame(height: 60).disabled(disk.trashCount == 0 || disk.scanning)
                    StatTile(value: String(format: "%.2f", system.load), title: L("Carico", "Load"), color: .green).frame(height: 60)
                }
                .frame(width: 150)
            }
        }
        .frame(height: 300, alignment: .top)
    }

    /// A confirmation, a warning above 90%, or all clear.
    @ViewBuilder private var banner: some View {
        if let confirming {
            BannerSlot(key: confirming == .move ? "move" : "empty") {
                BannerCard(icon: "trash", color: .orange, pulse: true,
                           title: confirming == .move
                               ? L("Spostare \(disk.selected.count) elementi (\(gigabytes(disk.selectedBytes))) nel Cestino?",
                                   "Move \(disk.selected.count) items (\(gigabytes(disk.selectedBytes))) to the Trash?")
                               : L("Svuotare il Cestino?", "Empty the Trash?"),
                           detail: confirming == .move ? L("Le cache si ricreano quando servono", "Caches are rebuilt when needed")
                                                       : L("Non si può annullare", "This cannot be undone")) {
                    Chip(title: L("Annulla", "Cancel")) { self.confirming = nil }
                    Chip(title: confirming == .move ? L("Sposta", "Move") : L("Svuota", "Empty"), color: .red.opacity(0.7)) {
                        self.confirming = nil
                        if confirming == .move { disk.trashSelected() } else { disk.emptyTrash() }
                    }
                }
            }
        } else if let warning {
            BannerSlot(key: "warning") {
                BannerCard(icon: "exclamationmark.triangle.fill", color: .orange, pulse: true, title: warning,
                           detail: L("Carico \(String(format: "%.2f", system.load)) · \(gigabytes(Int64(system.diskFree))) liberi",
                                     "Load \(String(format: "%.2f", system.load)) · \(gigabytes(Int64(system.diskFree))) free")) { EmptyView() }
            }
        } else {
            BannerSlot(key: "ok" + disk.message) {
                BannerCard(icon: "checkmark", color: color, title: disk.message.isEmpty ? L("Tutto regolare", "All good") : disk.message,
                           detail: L("Memoria \(gigabytes(Int64(system.ramUsed))) di \(gigabytes(Int64(system.ramTotal))) · \(gigabytes(Int64(system.diskFree))) liberi",
                                     "Memory \(gigabytes(Int64(system.ramUsed))) of \(gigabytes(Int64(system.ramTotal))) · \(gigabytes(Int64(system.diskFree))) free")) {
                    if !disk.scanned { Chip(title: L("Analizza le cache", "Scan caches")) { disk.scan() } }
                }
            }
        }
    }

    private var warning: String? {
        if system.disk > 90 { return L("Disco quasi pieno: \(Int(system.disk))%", "Storage almost full: \(Int(system.disk))%") }
        if system.ram > 90 { return L("Memoria al \(Int(system.ram))%", "Memory at \(Int(system.ram))%") }
        if system.cpu > 90 { return L("CPU al \(Int(system.cpu))%", "CPU at \(Int(system.cpu))%") }
        return nil
    }

    private var caches: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionLabel(L("CACHE", "CACHES"))
                if disk.scanning { ProgressView().controlSize(.mini) }
            }
            if !disk.scanned {
                Muted(disk.scanning ? L("Analisi delle cache…", "Scanning the caches…") : L("Tocca Analizza per cercare le cache più pesanti", "Tap Scan to find the heaviest caches"))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    LeadingStack(spacing: 4) {
                        if disk.entries.isEmpty { Muted(L("Nessuna cache pesante", "No heavy caches")) }
                        ForEach(Array(disk.entries.enumerated()), id: \.element.id) { index, entry in row(entry).arrive(index) }
                    }
                }
                if !disk.selected.isEmpty {
                    GrowBar(value: Double(disk.selectedBytes) / Double(max(disk.entries.reduce(Int64(0)) { $0 + $1.size }, 1)), color: color)
                    Muted(L("\(gigabytes(disk.selectedBytes)) selezionati", "\(gigabytes(disk.selectedBytes)) selected"))
                }
            }
        }
    }

    private func row(_ entry: DiskEntry) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { disk.selected.contains(entry.id) },
                set: { on in if on { disk.selected.insert(entry.id) } else { disk.selected.remove(entry.id) }; confirming = nil }))
                .toggleStyle(.checkbox).labelsHidden().tint(color)
                .accessibilityLabel(path(entry))
            Text(path(entry)).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(gigabytes(entry.size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
        }
        .help(entry.url.path)
    }

    private func path(_ entry: DiskEntry) -> String {
        "~/" + DiskScan.relative(entry.url, home: FileManager.default.homeDirectoryForCurrentUser)
    }
}
