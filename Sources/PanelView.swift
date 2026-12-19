import SwiftUI

let cardColor = Color.white.opacity(0.08)
let chipColor = Color.white.opacity(0.16)

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct Card<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            content
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct Chip: View {
    let title: String
    var color = chipColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(color, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }
}

struct Bar: View {
    let label: String
    let detail: String
    let percent: Double
    let color: Color

    var body: some View {
        VStack(spacing: 5) {
            HStack { Text(label); Spacer(); Text(detail).foregroundStyle(.secondary) }.font(.system(size: 12))
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16))
                    Capsule().fill(color).frame(width: space.size.width * min(max(percent, 0), 100) / 100)
                }
            }
            .frame(height: 6)
        }
    }
}

struct Muted: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(.secondary) }
}

struct PanelView: View {
    @ObservedObject var model: Model
    let onHeight: (CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var collapsed: Bool { !model.shown && !reduceMotion }

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 10) {
                content.frame(minHeight: 300, alignment: .top) // short modules would shrink the panel away from under the pointer and close it
                UpdateRow(updater: model.updater)
            }
            .padding(16)
            // The panel opens under the notch or menu bar, so it is a card with all corners rounded.
            .background(GlassShape(shape: RoundedRectangle(cornerRadius: 28), transparency: model.settings.transparency))
            // Dropping files anywhere on the panel puts them on the shelf.
            .dropDestination(for: URL.self) { urls, _ in
                model.shelf.add(urls)
                if model.settings.isOn(.shelf) { model.module = .shelf }
                return true
            } isTargeted: { model.dropTargeted = $0 }
            // Floats under the panel, over the desktop, so the glass has something to refract.
            IconBar(model: model)
        }
        .padding(.bottom, 14)
        .frame(width: PanelController.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
        .onPreferenceChange(HeightKey.self, perform: onHeight)
        // Springs out of the notch and collapses back into it; only a fade with Reduce Motion.
        .scaleEffect(x: collapsed ? 0.3 : 1, y: collapsed ? 0.08 : 1, anchor: .top)
        .opacity(model.shown ? 1 : 0)
        .animation(reduceMotion ? .easeOut(duration: 0.15)
                   : model.shown ? .bouncy(duration: 0.45, extraBounce: 0.12) : .smooth(duration: 0.25),
                   value: model.shown)
        // Room for the overshoot and the bar's shadow.
        .padding(.horizontal, PanelController.margin).padding(.bottom, PanelController.margin)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        switch model.current {
        case .today: DashboardView(model: model, dashboard: model.dashboard, settings: model.settings)
        case .calendar: CalendarModuleView(agenda: model.agenda)
        case .todo: TodoView(tasks: model.tasks, agenda: model.agenda)
        case .notes: NotesView(notes: model.notes)
        case .language: LanguageView(tools: model.languageTools)
        case .shelf: ShelfView(shelf: model.shelf, targeted: model.dropTargeted)
        case .day: DayProgressView(agenda: model.agenda, tasks: model.tasks, settings: model.settings)
        case .health: HealthView(health: model.health, settings: model.settings)
        case .screenTime: ScreenTimeView(screenTime: model.screenTime)
        case .system: SystemView(system: model.system, disk: model.disk)
        case .dev: DevView(terminals: model.terminals, hosts: model.hosts, vpn: model.vpn)
        case .settings: SettingsView(settings: model.settings, dashboard: model.dashboard, agenda: model.agenda, health: model.health)
        }
    }
}

/// Navigation between the enabled modules: a glass bar with a selection drop that slides and stretches like liquid.
struct IconBar: View {
    @ObservedObject var model: Model
    @Namespace private var glass
    @State private var stretch = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            Spacer(minLength: 0)
            ForEach(model.settings.enabled) { module in
                let selected = model.current == module
                Button { pick(module) } label: {
                    Image(systemName: module.icon).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.6))
                        .scaleEffect(selected && !reduceMotion ? 1.12 : 1)
                        // Fixed slots: with few modules the icons stay together in the middle instead of stretching.
                        .frame(width: 56, height: 34)
                        .background {
                            if selected {
                                GlassShape(strong: true)
                                    .scaleEffect(x: stretch ? 1.3 : 1, y: stretch ? 0.82 : 1)
                                    .matchedGeometryEffect(id: "selection", in: glass)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(module.title)
                .accessibilityLabel(module.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(5)
        .background { GlassShape(strong: false, transparency: model.settings.transparency) }
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
    }

    private func pick(_ module: Module) {
        guard module != model.current else { return }
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.2)) { model.module = module }
            return
        }
        // The drop stretches while it travels, then settles with a bounce.
        withAnimation(.spring(response: 0.42, dampingFraction: 0.62)) { model.module = module }
        withAnimation(.easeOut(duration: 0.12)) { stretch = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.45)) { stretch = false }
        }
    }
}

/// Glass: Apple's Liquid Glass on macOS 26 and later, its amount set by the system or Settings; a frosted material before, darkened as Settings asks.
struct GlassShape<S: InsettableShape>: View {
    var shape: S
    var strong = false
    var transparency = 0.45

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            Color.clear.glassEffect(strong ? .regular.tint(.white.opacity(0.22)).interactive() : .regular, in: shape)
        } else {
            fallback
        }
        #else
        fallback
        #endif
    }

    private var fallback: some View {
        // Frosted material reads poorly over busy wallpapers; the tint keeps text legible as transparency goes down.
        let tint = Color.black.opacity(strong ? 0 : 0.85 * (1 - transparency))
        return ZStack {
            shape.fill(strong ? .thinMaterial : .ultraThinMaterial)
            shape.fill(tint)
            // Light catching the top edge, fading towards the bottom.
            shape.fill(LinearGradient(colors: [.white.opacity(strong ? 0.28 : 0.12), .clear], startPoint: .top, endPoint: .center))
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.08), .white.opacity(0.35)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing),
                               lineWidth: strong ? 1.2 : 1)
        }
        .compositingGroup()
    }
}

extension GlassShape where S == Capsule {
    init(strong: Bool, transparency: Double = 0.45) { self.init(shape: Capsule(), strong: strong, transparency: transparency) }
}

struct SystemView: View {
    @ObservedObject var system: SystemStats
    let disk: DiskUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.system.title, detail: L("dal vivo", "live")) { EmptyView() }
            HStack(alignment: .top, spacing: 10) {
                Card(title: "CPU", icon: "cpu") {
                    Text("\(Int(system.cpu))%").font(.system(size: 22, weight: .bold)).monospacedDigit()
                    Bar(label: L("Carico", "Load"), detail: String(format: "%.2f", system.load), percent: system.cpu, color: .green)
                }
                Card(title: L("Memoria", "Memory"), icon: "memorychip") {
                    Text("\(Int(system.ram))%").font(.system(size: 22, weight: .bold)).monospacedDigit()
                    Bar(label: L("In uso", "Used"), detail: "\(gb(system.ramUsed)) / \(gb(system.ramTotal))",
                        percent: system.ram, color: .blue)
                }
                Card(title: L("Archiviazione", "Storage"), icon: "internaldrive") {
                    Text("\(Int(system.disk))%").font(.system(size: 22, weight: .bold)).monospacedDigit()
                    Bar(label: L("In uso", "Used"), detail: "\(gb(system.diskTotal - system.diskFree)) / \(gb(system.diskTotal))",
                        percent: system.disk, color: system.disk > 90 ? .red : .purple)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            DiskUsageView(disk: disk)
        }
    }

    private func gb(_ bytes: Double) -> String { String(format: "%.1f GB", bytes / 1_000_000_000) }
}

struct UpdateRow: View {
    @ObservedObject var updater: Updater

    var body: some View {
        HStack(spacing: 10) {
            switch updater.status {
            case .checking: Muted(L("Controllo aggiornamenti…", "Checking for updates…"))
            case .installing: Muted(L("Installazione dell'aggiornamento…", "Installing the update…"))
            case .upToDate: Muted(L("Sei aggiornato", "You are up to date"))
            case .failed(let text): Muted(text)
            case .idle:
                if let release = updater.available {
                    Muted(L("Disponibile la versione \(release.version)", "Version \(release.version) is available"))
                    Chip(title: L("Aggiorna e riavvia", "Update and restart"), color: .blue) { updater.install() }
                }
            }
            Spacer()
            Button { updater.check(manual: true) } label: { Muted("v" + updater.current) }
                .buttonStyle(.plain)
                .help(L("Controlla aggiornamenti", "Check for updates"))
        }
        .padding(.horizontal, 4)
    }
}

struct DevView: View {
    @ObservedObject var terminals: Terminals
    @ObservedObject var hosts: Hosts
    @ObservedObject var vpn: VPN

    var body: some View {
        VStack(spacing: 10) {
            Card(title: L("Terminali", "Terminals"), icon: "terminal") {
                if terminals.sessions.isEmpty { Muted(L("Nessun terminale aperto", "No open terminal")) }
                ForEach(terminals.sessions.prefix(5)) { session in
                    Button { terminals.focus(session) } label: {
                        HStack(spacing: 10) {
                            Circle().fill(session.busy ? Color.green : Color.gray).frame(width: 8, height: 8)
                            Text(session.command).font(.system(size: 12, design: .monospaced))
                                .lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Muted(session.busy ? L("in esecuzione", "running") : L("pronto", "idle"))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Porta in primo piano", "Bring to front"))
                }
                Chip(title: L("Nuovo terminale", "New terminal")) { terminals.openNew() }
            }
            HStack(alignment: .top, spacing: 10) {
                Card(title: "HostsSwap", icon: "server.rack") {
                    if hosts.profiles.isEmpty { Muted(L("Nessun profilo", "No profile")) }
                    ForEach(hosts.profiles.prefix(8)) { profile in
                        HStack {
                            Text(profile.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Toggle("", isOn: Binding(get: { profile.active }, set: { _ in hosts.toggle(profile) }))
                                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                        }
                    }
                    if let problem = hosts.problem { Muted(problem) }
                    Chip(title: L("Apri HostsSwap", "Open HostsSwap")) { hosts.openApp() }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Card(title: "VPN", icon: "lock.shield") {
                if vpn.connections.isEmpty { Muted(L("Nessuna VPN trovata", "No VPN found")) }
                ForEach(vpn.connections.prefix(8)) { connection in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(connection.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Muted("\(connection.detail) · \(status(connection.state))")
                        }
                        Spacer()
                        if connection.kind == .tunnelblick {
                            Button { LoginWindow.show(connection.target) } label: {
                                Image(systemName: Login.configured.contains(connection.target) ? "key.fill" : "key")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(L("Accesso automatico", "Automatic login"))
                        }
                        Chip(title: connection.state == .off ? L("Connetti", "Connect") : L("Disconnetti", "Disconnect"),
                             color: connection.state == .off ? .blue : chipColor) { vpn.toggle(connection) }
                    }
                }
                if let problem = vpn.problem { Muted(problem) }
                if vpn.needsPermission {
                    HStack {
                        Muted(L("Tunnelblick: manca il permesso di Automazione", "Tunnelblick: Automation permission missing"))
                        Spacer()
                        Chip(title: L("Consenti", "Allow")) { vpn.openAutomationSettings() }
                    }
                }
                if vpn.wireGuardEmpty {
                    HStack {
                        Muted(L("WireGuard: macOS non elenca nessun tunnel", "WireGuard: macOS lists no tunnel"))
                        Spacer()
                        Chip(title: L("Apri WireGuard", "Open WireGuard")) { vpn.openWireGuard() }
                    }
                }
                Muted(vpn.summary).opacity(0.6)
            }
        }
    }

    private func status(_ state: VPNState) -> String {
        switch state {
        case .on: return L("connessa", "connected")
        case .off: return L("disconnessa", "disconnected")
        case .changing: return L("in corso…", "working…")
        }
    }
}
