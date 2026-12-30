import SwiftUI

/// A small capsule with an icon, for the actions of a section.
struct SmallButton: View {
    let title: String
    let icon: String
    var color: Color = .white
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                .lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(color.opacity(0.16), in: Capsule())
        }
        .buttonStyle(PressStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Adds an entry, or edits a profile or the system lines of /etc/hosts, inside the panel.
struct HostsPane: View {
    @ObservedObject var hosts: Hosts
    let edit: HostsEdit
    let color: Color
    let close: () -> Void
    @State private var name: String
    @State private var text: String
    @State private var address = "127.0.0.1"
    @State private var names = ""
    /// Where the new entry goes: "" for the system lines, or a profile id.
    @State private var target = ""
    @State private var failure: String?
    @State private var confirming = false
    @State private var saving = false
    @FocusState private var focused: Bool
    // State, so they keep the values from when the pane opened: the panel refreshes and makes this view again every two seconds.
    @State private var originalName: String
    @State private var originalText: String
    @State private var profile: HostProfile?
    @State private var readable: Bool

    init(hosts: Hosts, edit: HostsEdit, color: Color, close: @escaping () -> Void) {
        self.hosts = hosts
        self.edit = edit
        self.color = color
        self.close = close
        var name = "", text = "", readable = true
        var profile: HostProfile?
        switch edit {
        case .entry, .newProfile: break
        case .system:
            let lines = hosts.systemLines()
            text = lines ?? ""
            readable = lines != nil
        case .profile(let id):
            profile = hosts.profiles.first { $0.id == id }
            name = profile?.name ?? ""
            text = profile?.content ?? ""
            readable = profile != nil
        }
        _profile = State(initialValue: profile)
        _readable = State(initialValue: readable)
        _originalName = State(initialValue: name)
        _originalText = State(initialValue: text)
        _name = State(initialValue: name)
        _text = State(initialValue: text)
    }

    private var changed: Bool {
        edit == .entry ? !names.isEmpty : name != originalName || text != originalText
    }
    private var ready: Bool {
        guard readable, changed, !saving else { return false }
        switch edit {
        case .entry: return !address.isEmpty
        case .system: return true
        case .newProfile, .profile: return !name.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }
    /// Only changes to the profiles are blocked while HostsSwap is open.
    private var blocked: Bool {
        guard hosts.hostsSwapRunning else { return false }
        switch edit {
        case .entry: return !target.isEmpty
        case .system: return false
        case .newProfile, .profile: return true
        }
    }

    private var title: String {
        switch edit {
        case .entry: return L("NUOVA VOCE HOSTS", "NEW HOSTS ENTRY")
        case .system: return L("RIGHE DI SISTEMA DI /ETC/HOSTS", "SYSTEM LINES OF /ETC/HOSTS")
        case .newProfile: return L("NUOVO PROFILO HOSTS", "NEW HOSTS PROFILE")
        case .profile: return L("MODIFICA PROFILO HOSTS", "EDIT HOSTS PROFILE")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel(title)
                Spacer()
                if edit == .system {
                    SmallButton(title: L("Apri in TextEdit", "Open in TextEdit"), icon: "arrow.up.forward.app",
                                help: L("Apri il file hosts completo", "Open the whole hosts file")) { hosts.openFile() }
                }
            }
            if edit == .entry { entryForm } else { editor }
            // HostsSwap can be quit while the pane is open.
            TimelineView(.periodic(from: .now, by: 1)) { _ in message }
            buttons
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onExitCommand { if !saving { close() } }
        .onAppear {
            focused = true
            // Back with the panel: what was typed is still here.
            hosts.draft = changed
        }
        .onChange(of: changed) { _, value in hosts.draft = value }
        .onDisappear { hosts.draft = false }
    }

    @ViewBuilder private var entryForm: some View {
        field("network") {
            TextField(L("Indirizzo IP", "IP address"), text: $address).onSubmit(save)
        }
        field("globe") {
            TextField(L("Nomi host, separati da spazi", "Host names, separated by spaces"), text: $names)
                .focused($focused).onSubmit(save)
        }
        HStack {
            Text(L("Aggiungi a", "Add to")).font(.system(size: 12))
            Spacer()
            Picker("", selection: $target) {
                Text(L("File hosts (sempre attivo)", "Hosts file (always on)")).tag("")
                ForEach(hosts.profiles) { profile in
                    Text(profile.active ? L("\(profile.name) (attivo)", "\(profile.name) (on)") : profile.name).tag(profile.id)
                }
            }
            .labelsHidden().fixedSize()
            .accessibilityLabel(L("Aggiungi a", "Add to"))
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
        Spacer(minLength: 0)
    }

    @ViewBuilder private var editor: some View {
        if edit != .system {
            field("tag") {
                TextField(L("Nome del profilo", "Profile name"), text: $name).focused($focused)
            }
        }
        TextEditor(text: $text)
            .font(.system(size: 12, design: .monospaced))
            .scrollContentBackground(.hidden)
            .autocorrectionDisabled()
            .tint(color)
            .disabled(!readable)
            .padding(8)
            .frame(maxHeight: .infinity)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(verbatim: "10.0.0.1  api.example.test").font(.system(size: 12, design: .monospaced)).foregroundStyle(.tertiary)
                        .padding(.leading, 13).padding(.top, 8).allowsHitTesting(false)
                }
            }
            .accessibilityLabel(L("Righe hosts", "Hosts lines"))
    }

    @ViewBuilder private var message: some View {
        if !readable {
            warning(L("Non riesco a leggere le righe da modificare", "Cannot read the lines to edit"))
        } else if blocked {
            HStack {
                warning(L("HostsSwap è aperto e annullerebbe la modifica", "HostsSwap is open and would undo the change"))
                Spacer()
                SmallButton(title: L("Chiudi HostsSwap", "Quit HostsSwap"), icon: "power", color: .orange,
                            help: L("Chiudi HostsSwap", "Quit HostsSwap")) { hosts.quitHostsSwap() }
            }
        } else if let failure {
            warning(failure)
        } else {
            Muted(edit == .newProfile ? L("Una riga per voce: IP e nomi host. Il profilo nasce spento", "One entry per line: IP and host names. The profile starts off")
                                      : L("Se la modifica tocca /etc/hosts può servire la password di amministratore", "A change to /etc/hosts may ask for the administrator password"))
                .lineLimit(1)
        }
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.orange).lineLimit(2).help(text)
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            if let profile {
                Chip(title: confirming ? L("Conferma eliminazione", "Confirm deletion") : L("Elimina", "Delete"),
                     color: Color.red.opacity(confirming ? 0.6 : 0.35)) {
                    if confirming { attempt { try await hosts.deleteProfile(profile) } } else { confirming = true }
                }
                .disabled(saving)
            }
            Spacer(minLength: 0)
            if saving { ProgressView().controlSize(.small) }
            Chip(title: L("Annulla", "Cancel"), action: close).disabled(saving)
            Chip(title: edit == .entry ? L("Aggiungi", "Add") : L("Salva", "Save"),
                 color: ready ? color.opacity(0.45) : Color.white.opacity(0.06), action: save)
                .disabled(!ready)
                .opacity(ready ? 1 : 0.5)
        }
    }

    private func field<Content: View>(_ icon: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(color).frame(width: 14)
            content().textFieldStyle(.plain).autocorrectionDisabled()
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10).frame(height: 30)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
    }

    private func save() {
        guard ready else { return }
        attempt {
            switch edit {
            case .entry: try await hosts.addEntry(address: address, names: names, to: target.isEmpty ? nil : target)
            case .system: try await hosts.saveSystem(text, original: originalText)
            case .newProfile: try await hosts.saveProfile(nil, name: name, content: text)
            case .profile(let id): try await hosts.saveProfile(id, name: name, content: text)
            }
        }
    }

    /// Closes the pane when the change went through; otherwise says why and keeps what was typed.
    private func attempt(_ work: @escaping @MainActor () async throws -> Void) {
        saving = true
        Task { @MainActor in
            do {
                try await work()
                failure = nil
                close()
            } catch {
                failure = error.localizedDescription
                confirming = false
            }
            saving = false
        }
    }
}
