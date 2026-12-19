import SwiftUI

/// CPU, memory and storage as three rings, live; the heaviest caches to move to the Trash;
/// Docker's images, containers, volumes and build cache to prune, when Docker is installed.
struct SystemView: View {
    @ObservedObject var system: SystemStats
    @ObservedObject var disk: DiskUsage
    /// Which confirmation the banner is asking.
    @State private var confirming: Confirm?
    /// Caches or Docker, in the middle column.
    @State private var pane: Pane = .caches
    /// The row whose ⓘ is open (a cache path, or "docker:" and the kind): its details show under it.
    @State private var info: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Confirm { case move, empty, docker }
    private enum Pane { case caches, docker }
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
                VStack(alignment: .leading, spacing: 6) {
                    paneSwitch
                    if pane == .docker && disk.docker != nil { dockerPane } else { caches }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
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
            BannerSlot(key: "\(confirming)") {
                BannerCard(icon: "trash", color: .orange, pulse: true, title: confirmTitle(confirming), detail: confirmDetail(confirming)) {
                    Chip(title: L("Annulla", "Cancel")) { self.confirming = nil }
                    Chip(title: confirmAction(confirming), color: .red.opacity(0.7)) {
                        self.confirming = nil
                        switch confirming {
                        case .move: disk.trashSelected()
                        case .empty: disk.emptyTrash()
                        case .docker: disk.pruneDocker()
                        }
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

    private func confirmTitle(_ confirm: Confirm) -> String {
        switch confirm {
        case .move: return L("Spostare \(disk.selected.count) elementi (\(gigabytes(disk.selectedBytes))) nel Cestino?",
                      "Move \(disk.selected.count) items (\(gigabytes(disk.selectedBytes))) to the Trash?")
        case .empty: return L("Svuotare il Cestino?", "Empty the Trash?")
        case .docker: return L("Liberare \(gigabytes(disk.dockerReclaimable)) con Docker?", "Free \(gigabytes(disk.dockerReclaimable)) with Docker?")
        }
    }

    private func confirmDetail(_ confirm: Confirm) -> String {
        switch confirm {
        case .move: return L("Le cache si ricreano quando servono", "Caches are rebuilt when needed")
        case .empty: return L("Non si può annullare", "This cannot be undone")
        case .docker:
            let what = disk.dockerSelectedItems.map { dockerPruned($0.kind) }.joined(separator: ", ")
            let sentence = what.prefix(1).uppercased() + what.dropFirst()
            return L("\(sentence). Non si può annullare", "\(sentence). This cannot be undone")
        }
    }

    private func confirmAction(_ confirm: Confirm) -> String {
        switch confirm {
        case .move: return L("Sposta", "Move")
        case .empty: return L("Svuota", "Empty")
        case .docker: return L("Libera", "Free")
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
            if !disk.scanned {
                Muted(disk.scanning ? L("Analisi delle cache…", "Scanning the caches…") : L("Tocca Analizza per cercare le cache più pesanti", "Tap Scan to find the heaviest caches"))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    LeadingStack(spacing: 4) {
                        if disk.entries.isEmpty { Muted(L("Nessuna cache pesante", "No heavy caches")) }
                        ForEach(Array(disk.entries.enumerated()), id: \.element.id) { index, entry in
                    VStack(alignment: .leading, spacing: 4) {
                        row(entry)
                        if info == entry.id {
                            InfoCard(info: DiskInfo.cache(DiskScan.relative(entry.url, home: FileManager.default.homeDirectoryForCurrentUser), italian: isItalian),
                                     color: color)
                        }
                    }
                    .arrive(index)
                }
                    }
                }
                if !disk.selected.isEmpty {
                    GrowBar(value: Double(disk.selectedBytes) / Double(max(disk.entries.reduce(Int64(0)) { $0 + $1.size }, 1)), color: color)
                    Muted(L("\(gigabytes(disk.selectedBytes)) selezionati", "\(gigabytes(disk.selectedBytes)) selected"))
                }
            }
        }
    }

    /// CACHE, and DOCKER next to it when Docker is installed: the selected one is in the module colour.
    private var paneSwitch: some View {
        HStack(spacing: 10) {
            paneLabel(L("CACHE", "CACHES"), .caches)
            if disk.docker != nil { paneLabel("DOCKER", .docker) }
            if disk.scanning || disk.dockerBusy { ProgressView().controlSize(.mini) }
        }
    }

    private func paneLabel(_ text: String, _ target: Pane) -> some View {
        let on = pane == target || disk.docker == nil
        return Button {
            pane = target
            confirming = nil
            if target == .docker && disk.dockerRunning != true { disk.scanDocker() }
        } label: {
            Text(text).font(.system(size: 11, weight: .semibold)).tracking(0.6)
                .foregroundStyle(on ? color : Color.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Images, containers, volumes and build cache: size, what prune can free, and the button to free it.
    @ViewBuilder private var dockerPane: some View {
        if disk.dockerRunning == nil {
            Muted(L("Lettura di Docker…", "Reading Docker…"))
        } else if disk.dockerRunning == false {
            Muted(L("Docker non è avviato", "Docker is not running")).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if ["Docker", "OrbStack"].contains(where: { FileManager.default.fileExists(atPath: "/Applications/\($0).app") }) {
                    Chip(title: L("Avvia", "Start")) { disk.startDocker() }
                }
                Chip(title: L("Riprova", "Retry")) { disk.scanDocker() }
            }
        } else {
            ScrollView {
                LeadingStack(spacing: 5) {
                    ForEach(Array(disk.dockerItems.enumerated()), id: \.element.id) { index, item in
                        VStack(alignment: .leading, spacing: 4) {
                            dockerRow(item, index)
                            if info == "docker:" + item.id { InfoCard(info: DiskInfo.docker(item.kind, italian: isItalian), color: color) }
                        }
                        .arrive(index)
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Chip(title: disk.dockerSelected.isEmpty ? L("Libera", "Free")
                                                        : L("Libera \(gigabytes(disk.dockerReclaimable))", "Free \(gigabytes(disk.dockerReclaimable))"),
                     color: confirming == .docker ? color.opacity(0.5) : chipColor) {
                    if !disk.dockerSelected.isEmpty { confirming = .docker }
                }
                .disabled(disk.dockerSelected.isEmpty || disk.dockerBusy)
                let freeable = disk.dockerItems.filter { $0.reclaimable > 0 }.map(\.id)
                if !freeable.isEmpty {
                    let all = Set(freeable).isSubset(of: disk.dockerSelected)
                    Chip(title: all ? L("Nessuno", "None") : L("Tutto", "All")) {
                        disk.dockerSelected = all ? [] : Set(freeable)
                        confirming = nil
                    }
                    .disabled(disk.dockerBusy)
                }
                Muted(disk.dockerSelected.isEmpty ? L("Scegli cosa liberare", "Choose what to free")
                                                  : L("\(gigabytes(disk.dockerSize)) in uso", "\(gigabytes(disk.dockerSize)) used"))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    /// A checkbox to choose the kind, its name, what can be freed of what it takes, and a bar.
    private func dockerRow(_ item: DockerItem, _ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { disk.dockerSelected.contains(item.id) },
                    set: { on in disk.setDocker(item.id, on); confirming = nil }))
                    .toggleStyle(.checkbox).labelsHidden().tint(color)
                    .disabled(item.reclaimable == 0 || disk.dockerBusy || (item.id == "Containers" && disk.dockerContainersRequired))
                    .accessibilityLabel(dockerName(item.kind))
                Text(dockerName(item.kind)).font(.system(size: 12))
                Spacer()
                Text(L("\(gigabytes(item.reclaimable)) di \(gigabytes(item.size))", "\(gigabytes(item.reclaimable)) of \(gigabytes(item.size))"))
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                infoButton("docker:" + item.id, dockerName(item.kind))
            }
            GrowBar(value: Double(item.reclaimable) / Double(max(item.size, 1)), color: color, delay: Double(index) * 0.08)
        }
        .help(item.reclaimable == 0 ? L("Niente da liberare", "Nothing to free")
              : item.id == "Containers" && disk.dockerContainersRequired
                  ? L("Prima si cancellano i container fermi, poi le immagini e i volumi che usavano",
                      "Stopped containers go first, then the images and volumes they used")
                  : dockerPruned(item.kind))
    }

    /// What pruning a kind deletes, for the confirmation and the tooltip.
    private func dockerPruned(_ kind: String) -> String {
        switch kind {
        case "Images": return L("immagini non usate", "unused images")
        case "Containers": return L("container fermi e reti non usate", "stopped containers and unused networks")
        case "Local Volumes": return L("volumi non usati, con i loro dati", "unused volumes, with their data")
        case "Build Cache": return "build cache"
        default: return kind
        }
    }

    /// ⓘ at the end of a row: opens or closes its details under it, one row at a time.
    private func infoButton(_ id: String, _ name: String) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { info = info == id ? nil : id }
        } label: {
            Image(systemName: info == id ? "info.circle.fill" : "info.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(info == id ? color : Color.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("Cos'è e cosa succede se lo cancelli", "What it is and what deleting it does"))
        .accessibilityLabel(L("Informazioni su \(name)", "About \(name)"))
    }

    private func dockerName(_ kind: String) -> String {
        switch kind {
        case "Images": return L("Immagini", "Images")
        case "Containers": return "Container"
        case "Local Volumes": return L("Volumi", "Volumes")
        case "Build Cache": return "Build cache"
        default: return kind
        }
    }

    private func row(_ entry: DiskEntry) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { disk.selected.contains(entry.id) },
                set: { on in if on { disk.selected.insert(entry.id) } else { disk.selected.remove(entry.id) }; confirming = nil }))
                .toggleStyle(.checkbox).labelsHidden().tint(color)
                .accessibilityLabel(path(entry))
            Text(path(entry)).font(.system(size: 12)).lineLimit(1).truncationMode(.middle).help(entry.url.path)
            Spacer()
            Text(gigabytes(entry.size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            infoButton(entry.id, path(entry))
        }
    }

    private func path(_ entry: DiskEntry) -> String {
        "~/" + DiskScan.relative(entry.url, home: FileManager.default.homeDirectoryForCurrentUser)
    }
}

/// The details behind a row's ⓘ: what it is, and what deleting it does.
private struct InfoCard: View {
    let info: ItemInfo
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(info.what).font(.system(size: 11))
            if !info.ifDeleted.isEmpty {
                Label(info.ifDeleted, systemImage: "trash").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
        .transition(.opacity)
    }
}
