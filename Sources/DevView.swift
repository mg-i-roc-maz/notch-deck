import SwiftUI

/// Terminals, hosts profiles, VPNs and AI limits on one screen; the banner follows the VPN that is changing.
struct DevView: View {
    @ObservedObject var terminals: Terminals
    @ObservedObject var hosts: Hosts
    @ObservedObject var vpn: VPN
    @ObservedObject var limits: Limits
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let color = Module.dev.color

    var body: some View {
        let connected = vpn.connections.filter { $0.state == .on }
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.dev.title,
                         detail: L("\(terminals.sessions.count) terminali", "\(terminals.sessions.count) terminals")) {
                StatusPill(text: connected.isEmpty ? L("Nessuna VPN", "No VPN")
                                                   : L("\(connected.count) VPN connesse", "\(connected.count) VPN connected"),
                           icon: "lock.shield", color: connected.isEmpty ? .secondary : color)
                    .help(vpn.summary)
            }
            banner(connected)
            if let name = vpn.editingLogin {
                LoginPane(name: name, color: color, typed: { vpn.loginDraft = $0 }) { vpn.editingLogin = nil }
                    .id(name)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else if let edit = hosts.editing {
                HostsPane(hosts: hosts, edit: edit, color: color) { hosts.editing = nil }
                    .id(edit)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                lists
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.4), value: vpn.editingLogin)
        .animation(reduceMotion ? nil : .spring(duration: 0.4), value: hosts.editing)
        // Taller than the other modules: two VPNs and five limits fit without scrolling.
        .frame(height: 400, alignment: .top)
    }

    private var lists: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SectionLabel(L("TERMINALI", "TERMINALS"))
                    Spacer()
                    SmallButton(title: L("Nuovo", "New"), icon: "plus", color: color, help: L("Nuovo terminale", "New terminal")) { terminals.openNew() }
                }
                ScrollView {
                    LeadingStack(spacing: 2) {
                        if terminals.sessions.isEmpty { Muted(L("Nessun terminale aperto", "No open terminal")) }
                        ForEach(Array(terminals.sessions.enumerated()), id: \.element.id) { index, session in
                            terminalRow(session).arrive(index)
                        }
                    }
                }
                .frame(height: 102)
                if let notice = terminals.notice { Text(notice).font(.system(size: 12)).foregroundStyle(.orange).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                hostsSection
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("VPN")
                ScrollView {
                    LeadingStack(spacing: 6) {
                        if vpn.connections.isEmpty { Muted(L("Nessuna VPN trovata", "No VPN found")) }
                        ForEach(Array(vpn.connections.enumerated()), id: \.element.id) { index, connection in
                            VPNTile(connection: connection, color: color, editLogin: { vpn.editingLogin = connection.target }) {
                                vpn.toggle(connection)
                            }
                            .arrive(index)
                        }
                        if vpn.wireGuardEmpty {
                            Button { vpn.openWireGuard() } label: {
                                Muted(L("WireGuard: macOS non elenca nessun tunnel. Apri WireGuard", "WireGuard: macOS lists no tunnel. Open WireGuard"))
                                    .multilineTextAlignment(.leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 104)
                SectionLabel(L("LIMITI AI", "AI LIMITS"))
                ScrollView { AILimits(limits: limits) }
            }
            .frame(width: 260)
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.4), value: vpn.connections.map { "\($0.id)\($0.state)" })
    }

    @ViewBuilder private var hostsSection: some View {
        HStack(spacing: 6) {
            SectionLabel("HOSTS")
            Spacer()
            SmallButton(title: L("Voce", "Entry"), icon: "plus", color: color,
                        help: L("Aggiungi un indirizzo e un nome host", "Add an address and a host name")) { hosts.editing = .entry }
            SmallButton(title: L("Profilo", "Profile"), icon: "plus", color: color,
                        help: L("Nuovo profilo hosts", "New hosts profile")) { hosts.editing = .newProfile }
        }
        .padding(.top, 2)
        ScrollView {
            LeadingStack(spacing: 2) {
                if hosts.profiles.isEmpty { Muted(L("Nessun profilo", "No profile")) }
                ForEach(hosts.profiles) { hostsRow($0) }
            }
        }
        .frame(maxHeight: .infinity)
        if let problem = hosts.problem {
            Text(problem).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(2).help(problem)
        } else if let notice = hosts.notice {
            Text(notice).font(.system(size: 11)).foregroundStyle(color).lineLimit(1)
        }
        HStack(spacing: 6) {
            SmallButton(title: L("Modifica file", "Edit file"), icon: "doc.text",
                        help: L("Modifica le righe di sistema di /etc/hosts", "Edit the system lines of /etc/hosts")) { hosts.editing = .system }
            SmallButton(title: L("Svuota DNS", "Flush DNS"), icon: "arrow.clockwise",
                        help: L("Svuota la cache DNS del Mac", "Flush the Mac's DNS cache")) { hosts.flushDNS() }
                .disabled(hosts.flushing).opacity(hosts.flushing ? 0.5 : 1)
            Spacer()
            if hosts.appInstalled {
                SmallButton(title: "HostsSwap", icon: "arrow.up.forward.app", help: L("Apri HostsSwap", "Open HostsSwap")) { hosts.openApp() }
            }
        }
    }

    private func hostsRow(_ profile: HostProfile) -> some View {
        HStack(spacing: 8) {
            Circle().fill(profile.active ? color : Color.white.opacity(0.3)).frame(width: 7, height: 7).frame(width: 11, height: 11)
            Text(profile.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 4)
            Button { hosts.editing = .profile(profile.id) } label: {
                Image(systemName: "pencil").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Modifica o elimina", "Edit or delete"))
            .accessibilityLabel(L("Modifica \(profile.name)", "Edit \(profile.name)"))
            Toggle("", isOn: Binding(get: { profile.active }, set: { _ in hosts.toggle(profile) })).disabled(hosts.busy)
                .toggleStyle(.switch).controlSize(.mini).labelsHidden().tint(color)
                .accessibilityLabel(profile.name)
        }
        .frame(height: 24)
    }

    /// A VPN changing, a missing permission, the VPNs connected, or the command running.
    @ViewBuilder private func banner(_ connected: [Connection]) -> some View {
        if let name = vpn.editingLogin {
            BannerSlot(key: "login" + name) {
                BannerCard(icon: "key.fill", color: color,
                           title: L("Accesso automatico: \(name)", "Automatic login: \(name)"),
                           detail: !Login.passwordSet
                               ? L("Imposta una password del Mac per salvare", "Set a Mac password to save")
                               : Login.configured.contains(name)
                               ? L("Già configurato: Modifica carica i valori salvati", "Already set up: Edit loads the saved values")
                               : L("Un clic, Touch ID, e la VPN si connette da sola", "One click, Touch ID, and the VPN connects on its own")) {
                    RoundButton(symbol: "xmark", help: L("Chiudi", "Close")) { vpn.editingLogin = nil }
                }
            }
        } else if let changing = vpn.connections.first(where: { $0.state == .changing }) {
            BannerSlot(key: "changing" + changing.id) {
                BannerCard(icon: "lock.shield", color: color, pulse: true,
                           title: L("In corso: \(changing.name)…", "Working: \(changing.name)…"), detail: changing.detail) { EmptyView() }
            }
        } else if terminals.needsPermission {
            BannerCard(icon: "hand.raised", color: .orange, title: L("Terminale: manca il permesso di Automazione", "Terminal: Automation permission missing"),
                       detail: L("Serve al ▶ per scegliere la scheda giusta", "The ▶ needs it to pick the right tab")) {
                Chip(title: L("Consenti", "Allow")) { terminals.openAutomationSettings() }
            }
            .frame(height: 52)
        } else if vpn.needsPermission {
            BannerCard(icon: "hand.raised", color: .orange, title: L("Tunnelblick: manca il permesso di Automazione", "Tunnelblick: Automation permission missing"),
                       detail: L("Serve per connettere e disconnettere", "Needed to connect and disconnect")) {
                Chip(title: L("Consenti", "Allow")) { vpn.openAutomationSettings() }
            }
            .frame(height: 52)
        } else if let problem = vpn.problem {
            BannerCard(icon: "exclamationmark.triangle", color: .orange, title: "VPN", detail: problem) { EmptyView() }
                .frame(height: 52)
        } else if let first = connected.first {
            BannerSlot(key: "on" + connected.map(\.id).joined()) {
                BannerCard(icon: "lock.shield.fill", color: color,
                           title: connected.count == 1 ? L("VPN connessa: \(first.name)", "VPN connected: \(first.name)")
                                                       : L("VPN connesse: ", "VPNs connected: ") + connected.map(\.name).joined(separator: ", "),
                           detail: first.detail) {
                    Chip(title: L("Disconnetti", "Disconnect")) { vpn.toggle(first) }
                }
            }
        } else if let running = terminals.sessions.first(where: \.busy) {
            BannerSlot(key: "run" + running.id) {
                BannerCard(icon: "terminal", color: color, title: L("In esecuzione: ", "Running: ") + running.command,
                           detail: L("Nessuna VPN connessa", "No VPN connected")) {
                    Chip(title: L("Mostra", "Show")) { terminals.focus(running) }
                }
            }
        } else {
            BannerSlot(key: "idle") {
                BannerCard(icon: "chevron.left.forwardslash.chevron.right", color: color, title: L("Nessuna VPN connessa", "No VPN connected"),
                           detail: L("Nessun comando in esecuzione", "No command running")) { EmptyView() }
            }
        }
    }

    private func terminalRow(_ session: Session) -> some View {
        Button { terminals.focus(session) } label: {
            HStack(spacing: 8) {
                if session.busy { NowDot(color: .green, size: 7) } else {
                    Circle().fill(Color.gray).frame(width: 7, height: 7).frame(width: 11, height: 11)
                }
                Text(session.command).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(session.busy ? L("in esecuzione", "running") : L("pronto", "idle"))
                    .font(.system(size: 11)).foregroundStyle(session.busy ? .green : .secondary)
                // Play: go to this terminal.
                Image(systemName: "play.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(color)
                    .frame(width: 22, height: 22)
                    .background(color.opacity(0.2), in: Circle())
            }
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(L("Vai a questo terminale", "Go to this terminal"))
        .accessibilityLabel(L("Vai a \(session.command)", "Go to \(session.command)"))
    }
}

/// One VPN: its state, the automatic login key for Tunnelblick, a switch.
private struct VPNTile: View {
    let connection: Connection
    let color: Color
    let editLogin: () -> Void
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                switch connection.state {
                case .on: NowDot(color: color, size: 7)
                case .changing: Circle().fill(Color.orange).frame(width: 7, height: 7).frame(width: 11, height: 11)
                case .off: Circle().fill(Color.white.opacity(0.3)).frame(width: 7, height: 7).frame(width: 11, height: 11)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(connection.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(connection.detail + " · " + status).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if connection.kind == .tunnelblick {
                Button(action: editLogin) {
                    Image(systemName: Login.configured.contains(connection.target) ? "key.fill" : "key").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L("Accesso automatico", "Automatic login"))
                .accessibilityLabel(L("Accesso automatico", "Automatic login"))
            }
            Toggle("", isOn: Binding(get: { connection.state != .off }, set: { _ in toggle() }))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden().tint(color)
                .disabled(connection.state == .changing)
                .accessibilityLabel(connection.name)
        }
        .padding(8)
        .background(connection.state == .on ? color.opacity(0.14) : Color.white.opacity(hovering ? 0.1 : 0.06), in: RoundedRectangle(cornerRadius: 12))
        .onHover { hovering = $0 }
        .animation(.spring(duration: 0.3), value: connection.state)
    }

    private var status: String {
        switch connection.state {
        case .on: return L("connessa", "connected")
        case .off: return L("disconnessa", "disconnected")
        case .changing: return L("in corso…", "working…")
        }
    }
}

/// The Claude and Codex limits: how much is used of each window and when it starts again.
private struct AILimits: View {
    @ObservedObject var limits: Limits

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(AIService.allCases, id: \.self) { item in
                if let outcome = limits.outcomes[item] {
                    service(item.name, outcome)
                } else {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).font(.system(size: 11, weight: .semibold))
                            Text(item.consent).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        SmallButton(title: L("Attiva", "Turn on"), icon: "power", color: Module.dev.color,
                                    help: L("Mostra i limiti di \(item.name)", "Show the \(item.name) limits")) { limits.settings.setAI(item, true) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func service(_ name: String, _ outcome: Outcome) -> some View {
        if outcome.limits.isEmpty {
            HStack(spacing: 6) {
                Text(name).font(.system(size: 11, weight: .semibold))
                Text(outcome.problem ?? L("Caricamento…", "Loading…")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        } else {
            ForEach(outcome.limits) { limit in
                LimitRow(service: name, limit: limit)
            }
        }
    }
}

private struct LimitRow: View {
    let service: String
    let limit: Limit

    var body: some View {
        let color: Color = limit.percent >= 90 ? .red : limit.percent >= 70 ? .orange : Module.dev.color
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Text("\(service) · \(limit.name)").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                if let reset = limit.reset {
                    Text(L("riparte ", "resets ") + resetText(reset)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Text("\(Int(limit.percent.rounded()))%").font(.system(size: 11, weight: .bold)).monospacedDigit()
            }
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(color).frame(width: space.size.width * min(max(limit.percent, 0), 100) / 100)
                }
            }
            .frame(height: 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(service) \(limit.name): \(Int(limit.percent.rounded()))%")
    }

    private func resetText(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? timeText(date) : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}
