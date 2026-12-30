// Copied from HostsSwap: one administrator process, password asked once.
import CryptoKit
import Darwin
import Foundation
import Security

/// One line out, one line back, never waiting past a deadline.
final class Channel {
    private let fd: Int32
    private let onClose: () -> Void

    init(_ fd: Int32, close: @escaping () -> Void) {
        self.fd = fd
        onClose = close
        // A process that stopped reading must not hold a write for ever.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
    }

    func close() { onClose() }

    private func ready(_ event: Int32, by deadline: Date) -> Bool {
        var item = pollfd(fd: fd, events: Int16(event), revents: 0)
        while true {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { return false }
            let found = poll(&item, 1, Int32(left * 1000) + 1)
            if found < 0, errno == EINTR { continue }
            return found > 0
        }
    }

    func send(_ line: String, by deadline: Date) -> Bool {
        var rest = Data(line.utf8)
        while !rest.isEmpty {
            guard ready(POLLOUT, by: deadline) else { return false }
            let sent = rest.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if sent > 0 { rest = Data(rest.dropFirst(sent)) } else if errno != EAGAIN, errno != EINTR { return false }
        }
        return true
    }

    /// nil when the process has quit or takes too long.
    func line(by deadline: Date) -> String? {
        var found: [UInt8] = []
        while ready(POLLIN, by: deadline) {
            var byte: UInt8 = 0
            let count = read(fd, &byte, 1)
            if count == 1 {
                if byte == 10 { return String(decoding: found, as: UTF8.self) }
                found.append(byte)
            } else if count == 0 || (errno != EAGAIN && errno != EINTR) { return nil }
        }
        return nil
    }
}

/// The first file or folder on the way to `path`, links included, that someone other than root can change; nil if there is none.
/// - trusted: who may own them, for the tests.
// shortcut: access control lists and the libraries a tool loads are not read; read them if a tool outside Homebrew is ever supported.
func changeableWithoutRoot(_ path: String, trusted: Set<uid_t> = [0]) -> String? {
    var waiting = [path], seen: Set<String> = []
    while let next = waiting.popLast() {
        guard seen.insert(next).inserted else { continue }
        var info = stat()
        guard lstat(next, &info) == 0, trusted.contains(info.st_uid) else { return next }
        let parent = (next as NSString).deletingLastPathComponent
        if next != "/" { waiting.append(parent) }
        if info.st_mode & S_IFMT == S_IFLNK {
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: next) else { return next }
            // By hand: Foundation would turn /private/etc back into the link /etc.
            var parts: [Substring] = []
            for part in (target.hasPrefix("/") ? target : parent + "/" + target).split(separator: "/") where part != "." {
                if part == ".." { _ = parts.popLast() } else { parts.append(part) }
            }
            waiting.append("/" + parts.joined(separator: "/"))
        } else if info.st_mode & 0o022 != 0 {
            return next
        }
    }
    return nil
}

/// Processo amministratore avviato al primo uso (password richiesta una volta) e chiuso dopo
/// qualche minuto senza richieste. Ci parla solo l'app, tramite una pipe privata:
/// quando l'app si chiude la pipe si chiude e il processo termina.
/// Le richieste aspettano: vanno fatte fuori dal thread principale.
final class Privileged {
    enum Failure: LocalizedError {
        case cancelled
        case message(String)
        var errorDescription: String? {
            switch self {
            case .cancelled: return L("Autorizzazione annullata.", "Authorization cancelled.")
            case .message(let text): return text
            }
        }
    }

    // AuthorizationExecuteWithPrivileges è deprecata e non esposta a Swift: va cercata a runtime.
    private typealias Execute = @convention(c) (
        AuthorizationRef, UnsafePointer<CChar>, UInt32,
        UnsafePointer<UnsafeMutablePointer<CChar>?>,
        UnsafeMutablePointer<UnsafeMutablePointer<FILE>?>?
    ) -> OSStatus

    private var channel: Channel?
    // Un solo dialogo alla volta sulla pipe.
    private let lock = NSLock()
    private let limit: TimeInterval
    private let idle: TimeInterval
    private let launch: () throws -> Channel
    private var lastUse = Date.distantPast

    /// - limit: secondi per rispondere a una richiesta. - idle: secondi senza richieste dopo i quali il processo si chiude.
    init(limit: TimeInterval = 20, idle: TimeInterval = 300, launch: @escaping () throws -> Channel = Privileged.launch) {
        self.limit = limit
        self.idle = idle
        self.launch = launch
        // Un processo già chiuso non deve chiudere anche l'app.
        signal(SIGPIPE, SIG_IGN)
    }

    // Riceve righe "hash_attuale hash_nuovo contenuto_base64" oppure "FLUSH".
    static let script = """
    [ "$EUID" = 0 ] || { echo NOROOT; exit 1; }
    echo READY
    plist=/Library/LaunchDaemons/local.hostsswap.cleanup.plist
    # Pulizia al prossimo avvio: toglie le righe temporanee e poi elimina se stessa.
    # Il file viene solo copiato, non caricato: launchd lo esegue al riavvio.
    install_cleanup() {
      /bin/cat > "$plist" <<'PLIST' && /bin/chmod 644 "$plist"
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
      <key>Label</key><string>local.hostsswap.cleanup</string>
      <key>RunAtLoad</key><true/>
      <key>ProgramArguments</key><array>
        <string>/bin/sh</string><string>-c</string>
        <string>/usr/bin/sed -i '' -e '/# HostsSwap-temp$/d' -e '/# HostsBar-temp$/d' /private/etc/hosts; /usr/bin/dscacheutil -flushcache; /bin/rm -f /Library/LaunchDaemons/local.hostsswap.cleanup.plist</string>
      </array>
    </dict></plist>
    PLIST
    }
    # Non usare killall: qui l'utente reale non è root e killall cercherebbe solo
    # tra i suoi processi, senza trovare mDNSResponder. kill con il PID funziona.
    flush_dns() {
      /usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || { echo "ERR dscacheutil"; return 1; }
      pid=$(/usr/bin/pgrep -x mDNSResponder) && kill -HUP $pid 2>/dev/null \\
        || { echo "ERR mDNSResponder"; return 1; }
    }
    sum() { /usr/bin/shasum -a 256 < "$1" | /usr/bin/cut -c1-64; }
    while IFS=' ' read -r old new data; do
      if [ "$old" = FLUSH ]; then
        flush_dns && echo OK
        continue
      fi
      t=$(/usr/bin/mktemp /private/etc/hosts.hostsswap.XXXXXX) || { echo ERR; continue; }
      if printf %s "$data" | /usr/bin/base64 -D > "$t" \\
        && [ "$(sum "$t")" = "$new" ] \\
        && [ "$(sum /private/etc/hosts)" = "$old" ] \\
        && /bin/cp -p /private/etc/hosts /private/etc/hosts.hostsswap.bak \\
        && /usr/sbin/chown root:wheel "$t" \\
        && /bin/chmod 644 "$t" \\
        && /bin/mv -f "$t" /private/etc/hosts
      then
        flush_dns >/dev/null
        if /usr/bin/grep -q '# HostsSwap-temp$' /private/etc/hosts && ! install_cleanup; then
          echo NOCLEAN
        else
          echo OK
        fi
      else
        /bin/rm -f "$t"
        echo ERR
      fi
    done
    """

    /// Chiede la password e avvia il processo.
    private static func launch() throws -> Channel {
        var reference: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &reference) == errAuthorizationSuccess,
              let auth = reference else {
            throw Failure.message(L("Impossibile creare l'autorizzazione.", "Could not create the authorization."))
        }
        defer { AuthorizationFree(auth, []) }

        let status: OSStatus = "system.privilege.admin".withCString { name in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &item) { items in
                var rights = AuthorizationRights(count: 1, items: items)
                return AuthorizationCopyRights(
                    auth, &rights, nil, [.interactionAllowed, .extendRights, .preAuthorize], nil)
            }
        }
        if status == errAuthorizationCanceled { throw Failure.cancelled }
        guard status == errAuthorizationSuccess else {
            throw Failure.message(L("Autorizzazione rifiutata (codice \(status)).", "Authorization denied (code \(status))."))
        }

        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
                                 "AuthorizationExecuteWithPrivileges") else {
            throw Failure.message(L("Questa versione di macOS non permette di avviare il processo amministratore.", "This version of macOS cannot start the administrator process."))
        }
        let execute = unsafeBitCast(symbol, to: Execute.self)

        // -p: senza, bash abbandona i privilegi di root.
        let arguments: [UnsafeMutablePointer<CChar>?] =
            [strdup("-p"), strdup("-c"), strdup(script), nil]
        defer { arguments.forEach { free($0) } }
        var pipe: UnsafeMutablePointer<FILE>?
        let result = arguments.withUnsafeBufferPointer {
            execute(auth, "/bin/bash", 0, $0.baseAddress!, &pipe)
        }
        guard result == errAuthorizationSuccess, let pipe else {
            throw Failure.message(L("Avvio del processo amministratore non riuscito (codice \(result)).", "Could not start the administrator process (code \(result))."))
        }
        return Channel(fileno(pipe)) { fclose(pipe) }
    }

    private func stop() {
        channel?.close()
        channel = nil
    }

    /// Una richiesta e la sua risposta, avviando il processo se serve.
    private func ask(_ line: String) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        if channel == nil {
            let fresh = try launch()
            guard fresh.line(by: Date().addingTimeInterval(limit)) == "READY" else {
                fresh.close()
                throw Failure.message(L("Il processo amministratore non ha ottenuto i privilegi.", "The administrator process did not get privileges."))
            }
            channel = fresh
        }
        let deadline = Date().addingTimeInterval(limit)
        guard let channel, channel.send(line, by: deadline), let reply = channel.line(by: deadline) else {
            stop()
            Log.failed(.process, "The administrator process did not answer")
            throw Failure.message(L("Il processo amministratore non ha risposto: riprova.", "The administrator process did not answer: try again."))
        }
        lastUse = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + idle) { [weak self] in self?.endIfIdle() }
        return reply
    }

    private func endIfIdle() {
        lock.lock()
        defer { lock.unlock() }
        if Date().timeIntervalSince(lastUse) >= idle { stop() }
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Svuota la cache DNS del Mac.
    func flushDNS() throws {
        let reply = try ask("FLUSH\n")
        guard reply == "OK" else {
            throw Failure.message(L("Svuotamento della cache DNS non riuscito (\(reply.dropFirst(4))).", "Could not flush the DNS cache (\(reply.dropFirst(4)))."))
        }
    }

    /// - expected: contenuto di /etc/hosts su cui è stata calcolata la modifica.
    func writeHosts(_ content: String, expected: Data) throws {
        let data = Data(content.utf8)
        switch try ask("\(Self.sha256(expected)) \(Self.sha256(data)) \(data.base64EncodedString())\n") {
        case "OK":
            return
        case "NOCLEAN":
            throw Failure.message(L("Host scritto, ma non è stato possibile programmare la rimozione al riavvio: toglilo a mano.", "Host written, but removal at restart could not be scheduled: remove it by hand."))
        default:
            throw Failure.message(L("Scrittura non riuscita: /etc/hosts potrebbe essere cambiato nel frattempo. Riprova.", "Write failed: /etc/hosts may have changed in the meantime. Try again."))
        }
    }
}
