import LocalAuthentication
import Security
import SwiftUI

/// What is needed to log in to one Tunnelblick configuration. Kept in the Keychain.
struct Login: Codable {
    var username: String
    var fixed: String
    var totp: TOTP
    var codeFirst = false

    func password(at date: Date = Date()) -> String {
        codeFirst ? totp.code(at: date) + fixed : fixed + totp.code(at: date)
    }

    private static let service = "it.rocco.notchdeck.vpn"
    private static let listKey = "autoLogin"

    /// Names only, so the panel never has to open the Keychain to draw itself.
    static var configured: [String] { UserDefaults.standard.stringArray(forKey: listKey) ?? [] }

    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: name]
    }

    /// Every way into the Keychain item goes through Touch ID or the Mac password first: reading, saving and removing.
    enum Access { case cancelled, unreadable, done }

    /// Asks for Touch ID or the Mac password, then reads the login. nil with .cancelled or .unreadable.
    static func load(_ name: String, reason: String) async -> (Login?, Access) {
        guard await confirm(reason) else { return (nil, .cancelled) }
        var request = query(name)
        request[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let login = try? JSONDecoder().decode(Login.self, from: data) else { return (nil, .unreadable) }
        return (login, .done)
    }

    /// True only when the Mac has a login password: without one, anyone at the Mac could read the Keychain item.
    static var passwordSet: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    func save(_ name: String) async -> Access {
        guard Login.passwordSet, let data = try? JSONEncoder().encode(self) else { return .unreadable }
        guard await Login.confirm(L("salvare l'accesso di \(name)", "save the login of \(name)")) else { return .cancelled }
        // Update in place, so a failed write never loses the login already stored.
        var status = SecItemUpdate(Login.query(name) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = Login.query(name)
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { return .unreadable }
        if !Login.configured.contains(name) {
            UserDefaults.standard.set(Login.configured + [name], forKey: Login.listKey)
        }
        return .done
    }

    /// Without a Mac password there is nothing to confirm with, and a login left unprotected must still be removable.
    static func remove(_ name: String, secured: Bool = passwordSet, confirm: (String) async -> Bool = confirm,
                       delete: (String) -> OSStatus = { SecItemDelete(query($0) as CFDictionary) }) async -> Access {
        if secured {
            guard await confirm(L("rimuovere l'accesso di \(name)", "remove the login of \(name)")) else { return .cancelled }
        }
        // Still in the Keychain: keep it in the list, or nobody would know it is there.
        guard [errSecSuccess, errSecItemNotFound].contains(delete(name)) else { return .unreadable }
        UserDefaults.standard.set(configured.filter { $0 != name }, forKey: listKey)
        return .done
    }

    /// Touch ID, Apple Watch or the Mac password.
    private static func confirm(_ reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// The automatic login form, drawn inside the Develop section in place of terminals and VPNs.
/// The saved values are never shown: saving again replaces them.
struct LoginPane: View {
    let name: String
    let color: Color
    /// Tells the panel that something has been typed, so it stays open until the form is saved or cancelled.
    let typed: (Bool) -> Void
    let close: () -> Void
    @State private var username = ""
    @State private var fixed = ""
    @State private var key = ""
    @State private var codeFirst = false
    @State private var failed = false
    /// The saved values, once Touch ID let them into the form for editing.
    @State private var loaded = false
    @State private var unreadable = false
    @FocusState private var focused: Bool
    private let exists: Bool

    init(name: String, color: Color, typed: @escaping (Bool) -> Void, close: @escaping () -> Void) {
        self.name = name
        self.color = color
        self.typed = typed
        self.close = close
        exists = Login.configured.contains(name)
    }

    private var totp: TOTP? { TOTP(key) }
    private var ready: Bool { secure && !username.isEmpty && !fixed.isEmpty && totp != nil }
    /// Read when the form opens: without a Mac password nothing is saved.
    private let secure = Login.passwordSet

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SectionLabel(L("CREDENZIALI", "CREDENTIALS"))
                    Spacer()
                    if exists && secure && !loaded {
                        Button(action: edit) {
                            Label(L("Modifica", "Edit"), systemImage: "pencil")
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(color.opacity(0.16), in: Capsule())
                        }
                        .buttonStyle(PressStyle())
                        .help(L("Carica i valori salvati per cambiarli, dopo Touch ID",
                                "Load the saved values to change them, after Touch ID"))
                    } else if unreadable {
                        Text(L("Portachiavi non leggibile", "Keychain not readable")).font(.system(size: 11)).foregroundStyle(.orange)
                    }
                }
                field("person") {
                    TextField(L("Nome utente", "Username"), text: $username).focused($focused)
                }
                field("lock") { SecureField(L("Parte fissa del codice", "Fixed part of the code"), text: $fixed) }
                field("key") { SecureField(L("Chiave TOTP o indirizzo otpauth://", "TOTP setup key or otpauth:// address"), text: $key) }
                HStack {
                    Text(L("Codice TOTP prima della parte fissa", "TOTP code before the fixed part")).font(.system(size: 12))
                    Spacer()
                    Toggle("", isOn: $codeFirst).toggleStyle(.switch).controlSize(.mini).labelsHidden().tint(color)
                        .accessibilityLabel(L("Codice TOTP prima della parte fissa", "TOTP code before the fixed part"))
                }
                .padding(.horizontal, 10).frame(height: 30)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                if secure {
                    Muted(L("Restano nel Portachiavi di questo Mac. Si conferma con Touch ID a ogni connessione.",
                            "Kept in this Mac's Keychain. Touch ID confirms each connection."))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(L("Password e chiave TOTP insieme indeboliscono il secondo fattore: chi apre questo accesso li ha entrambi. Verifica che la tua organizzazione lo permetta.",
                           "Password and TOTP key together weaken the second factor: whoever opens this login has both. Check that your organisation allows it."))
                        .font(.system(size: 12)).foregroundStyle(.orange)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(L("Questo Mac non ha una password: senza, i dati non sono al sicuro e non vengono salvati.",
                           "This Mac has no password: without one the values are not safe, so they are not saved."))
                        .font(.system(size: 12)).foregroundStyle(.orange)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel(L("CODICE ORA", "CODE NOW"))
                codeCard
                if failed {
                    Text(L("Il Portachiavi ha rifiutato la modifica", "The Keychain refused the change"))
                        .font(.system(size: 12)).foregroundStyle(.orange)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if exists {
                        Chip(title: L("Rimuovi", "Remove"), color: Color.red.opacity(0.35)) {
                            Task { @MainActor in finish(await Login.remove(name)) }
                        }
                    }
                    Spacer(minLength: 0)
                    Chip(title: L("Annulla", "Cancel"), action: close)
                    Chip(title: L("Salva", "Save"), color: ready ? color.opacity(0.45) : Color.white.opacity(0.06), action: save)
                        .disabled(!ready)
                        .opacity(ready ? 1 : 0.5)
                }
            }
            .frame(width: 260)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onSubmit(save)
        .onExitCommand(perform: close)
        .onAppear {
            focused = true
            // Back with the panel: what was typed is still here.
            typed(![username, fixed, key].allSatisfy(\.isEmpty))
        }
        .onChange(of: [username, fixed, key]) { _, values in typed(values.contains { !$0.isEmpty }) }
        .onDisappear { typed(false) }
    }

    /// The code the app will send, to check against the one in Passwords before saving.
    @ViewBuilder private var codeCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let totp {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(spaced(totp.code(at: context.date)))
                            .font(.system(size: 26, weight: .semibold, design: .monospaced)).foregroundStyle(color)
                            .contentTransition(.numericText())
                            .animation(.spring(duration: 0.3), value: totp.code(at: context.date))
                        GrowBar(value: totp.secondsLeft(at: context.date) / Double(totp.period), color: color)
                    }
                }
                Muted(L("Deve coincidere con quello di Password", "It must match the one in Passwords"))
            } else {
                Text(key.isEmpty ? "––– –––" : L("Chiave non valida", "Invalid key"))
                    .font(.system(size: key.isEmpty ? 26 : 14, weight: .semibold, design: key.isEmpty ? .monospaced : .default))
                    .foregroundStyle(key.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.orange))
                Muted(key.isEmpty ? L("Incolla la chiave per vedere il codice", "Paste the key to see the code")
                                  : L("Serve la chiave base32 o un indirizzo otpauth://totp", "Needs the base32 key or an otpauth://totp address"))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
    }

    private func field<Content: View>(_ icon: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(color).frame(width: 14)
            content().textFieldStyle(.plain)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10).frame(height: 30)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
    }

    /// 123 456, easier to compare at a glance.
    private func spaced(_ code: String) -> String {
        let middle = code.index(code.startIndex, offsetBy: code.count / 2)
        return String(code[..<middle]) + " " + String(code[middle...])
    }

    /// Fills the form with what is saved, so a single value can be changed and the rest kept.
    private func edit() {
        Task { @MainActor in
            let (found, access) = await Login.load(name, reason: L("modificare l'accesso di \(name)", "edit the login of \(name)"))
            guard let login = found else { unreadable = access == .unreadable; return }
            username = login.username
            fixed = login.fixed
            key = login.totp.text
            codeFirst = login.codeFirst
            loaded = true
            unreadable = false
        }
    }

    private func save() {
        guard ready, let totp else { return }
        let login = Login(username: username, fixed: fixed, totp: totp, codeFirst: codeFirst)
        Task { @MainActor in finish(await login.save(name)) }
    }

    private func finish(_ access: Login.Access) {
        switch access {
        case .done: close()
        case .unreadable: failed = true
        case .cancelled: break
        }
    }
}
