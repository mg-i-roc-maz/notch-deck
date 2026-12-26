import SwiftUI

/// CPU, memory and storage as three rings, live; the heaviest caches and the unused apps to move to the Trash;
/// Docker's images, containers, volumes and build cache to prune, when Docker is installed.
struct SystemView: View {
    @ObservedObject var system: SystemStats
    @ObservedObject var disk: DiskUsage
    /// Which confirmation the banner is asking.
    @State private var confirming: Confirm?
    /// Caches, unused apps or Docker, in the middle column.
    @State private var pane: Pane = .caches
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Confirm { case move, apps, empty, docker }
    private enum Pane { case caches, apps, docker }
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
                    switch pane {
                    case .docker where disk.docker != nil: dockerPane
                    case .apps: appsPane
                    default: caches
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                    StatTile(value: busy ? "…" : "↻", title: L("Analizza", "Scan"), color: .white) { disk.scan() }
                        .frame(height: 60).disabled(busy)
                    if pane == .apps {
                        StatTile(value: disk.appsSelected.isEmpty ? "—" : gigabytes(disk.appsSelectedBytes), title: L("Sposta", "Move"), color: color,
                                 selected: confirming == .apps) { if !disk.appsSelected.isEmpty { confirming = .apps } }
                            .frame(height: 60).disabled(disk.appsSelected.isEmpty || busy)
                    } else {
                        StatTile(value: disk.selected.isEmpty ? "—" : gigabytes(disk.selectedBytes), title: L("Sposta", "Move"), color: color,
                                 selected: confirming == .move) { if !disk.selected.isEmpty { confirming = .move } }
                            .frame(height: 60).disabled(disk.selected.isEmpty || busy)
                    }
                    StatTile(value: disk.trashCount.map { "\($0)" } ?? "—", title: L("Svuota Cestino", "Empty Trash"), color: .orange,
                             selected: confirming == .empty) { if (disk.trashCount ?? 0) > 0 { confirming = .empty } }
                        .frame(height: 60).disabled(disk.trashCount == 0 || busy)
                    StatTile(value: String(format: "%.2f", system.load), title: L("Carico", "Load"), color: .green).frame(height: 60)
                }
                .frame(width: 150)
            }
        }
        .frame(height: 300, alignment: .top)
    }

    private var busy: Bool { disk.scanning || disk.appsBusy }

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
                        case .apps: disk.trashApps()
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
        case .apps: return L("Spostare \(disk.appsSelected.count) app (\(gigabytes(disk.appsSelectedBytes))) nel Cestino?",
                      "Move \(disk.appsSelected.count) apps (\(gigabytes(disk.appsSelectedBytes))) to the Trash?")
        case .empty: return L("Svuotare il Cestino?", "Empty the Trash?")
        case .docker: return L("Liberare \(gigabytes(disk.dockerReclaimable)) con Docker?", "Free \(gigabytes(disk.dockerReclaimable)) with Docker?")
        }
    }

    private func confirmDetail(_ confirm: Confirm) -> String {
        switch confirm {
        case .move: return L("Le cache si ricreano quando servono", "Caches are rebuilt when needed")
        case .apps: return L("Documenti e impostazioni restano sul Mac", "Documents and settings stay on the Mac")
        case .empty: return L("Non si può annullare", "This cannot be undone")
        case .docker:
            let what = disk.dockerSelectedItems.map { dockerPruned($0.kind) }.joined(separator: ", ")
            let sentence = what.prefix(1).uppercased() + what.dropFirst()
            return L("\(sentence). Non si può annullare", "\(sentence). This cannot be undone")
        }
    }

    private func confirmAction(_ confirm: Confirm) -> String {
        switch confirm {
        case .move, .apps: return L("Sposta", "Move")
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

    /// The apps not opened for the chosen months, the longest unused first.
    @ViewBuilder private var appsPane: some View {
        HStack(spacing: 6) {
            Muted(L("Non aperte da mesi:", "Months unopened:")).lineLimit(1)
            ForEach(UnusedApps.months, id: \.self) { months in
                Button { disk.appMonths = months; confirming = nil } label: {
                    Text("\(months)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(disk.appMonths == months ? color.opacity(0.3) : chipColor, in: Capsule())
                }
                .buttonStyle(.plain).disabled(disk.appsBusy)
                .accessibilityLabel(L("\(months) mesi", "\(months) months"))
                .accessibilityAddTraits(disk.appMonths == months ? .isSelected : [])
            }
        }
        if !disk.appsScanned {
            Muted(L("Ricerca delle app non usate…", "Looking for unused apps…"))
        } else {
            let apps = disk.unusedApps
            ScrollView {
                LeadingStack(spacing: 4) {
                    if apps.isEmpty { Muted(L("Nessuna app inutilizzata", "No unused apps")) }
                    ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in appRow(app).arrive(index) }
                }
            }
            if !disk.appsSelected.isEmpty {
                GrowBar(value: Double(disk.appsSelectedBytes) / Double(max(apps.reduce(Int64(0)) { $0 + $1.size }, 1)), color: color)
                Muted(L("\(gigabytes(disk.appsSelectedBytes)) selezionati", "\(gigabytes(disk.appsSelectedBytes)) selected"))
            }
        }
    }

    private func appRow(_ app: UnusedApp) -> some View {
        let date = app.since.formatted(date: .abbreviated, time: .omitted)
        let used = app.opened ? L("Aperta l'ultima volta il \(date)", "Last opened \(date)")
                              : L("Nessuna apertura registrata, installata il \(date)", "No record of it being opened, installed \(date)")
        return HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { disk.appsSelected.contains(app.id) },
                set: { on in if on { disk.appsSelected.insert(app.id) } else { disk.appsSelected.remove(app.id) }; confirming = nil }))
                .toggleStyle(.checkbox).labelsHidden().tint(color).disabled(disk.appsBusy)
                .accessibilityLabel("\(app.name). \(used)")
            Text(app.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text((app.opened ? "" : "? ") + app.since.formatted(.dateTime.month(.abbreviated).year()))
                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Text(gigabytes(app.size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
        }
        .help("\(used)\n\(app.url.path)")
    }

    /// CACHE and APP, and DOCKER next to them when Docker is installed: the selected one is in the module colour.
    private var paneSwitch: some View {
        HStack(spacing: 10) {
            paneLabel(L("CACHE", "CACHES"), .caches)
            paneLabel(L("APP", "APPS"), .apps)
            if disk.docker != nil { paneLabel("DOCKER", .docker) }
            if busy || disk.dockerBusy { ProgressView().controlSize(.mini) }
        }
    }

    private func paneLabel(_ text: String, _ target: Pane) -> some View {
        let on = pane == target
        return Button {
            pane = target
            confirming = nil
            if target == .docker && disk.dockerRunning != true { disk.scanDocker() }
            if target == .apps && !disk.appsScanned { disk.scanApps() }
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
            LeadingStack(spacing: 5) {
                ForEach(Array(disk.dockerItems.enumerated()), id: \.element.id) { index, item in dockerRow(item, index).arrive(index) }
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
