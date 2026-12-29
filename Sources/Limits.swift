import Foundation

// Claude and Codex usage readers, taken from AI Limits. Credentials are only read, never written.

struct Limit: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let percent: Double
    let reset: Date?
    let duration: TimeInterval
}

struct Outcome: Sendable {
    var limits: [Limit] = []
    var problem: String?
    /// The sign-in is there but no longer valid.
    var expired = false
}

let fiveHours: TimeInterval = 5 * 3600
let sevenDays: TimeInterval = 7 * 24 * 3600

struct HTTPResult {
    let status: Int
    let json: Any?
    let retryAfter: Double
    let error: String?
}

private let session = URLSession(configuration: .ephemeral)
/// Ignores the system proxy: a proxy auto-config file on an unreachable company server stalls every request for its whole timeout.
private let direct: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    return URLSession(configuration: configuration)
}()

/// Tries a direct connection first, then the system proxy, which networks that block direct traffic need.
func send(_ request: URLRequest) async -> HTTPResult {
    var quick = request
    quick.timeoutInterval = 6
    let first = await send(quick, on: direct)
    if first.status != 0 { return first }
    var slow = request
    slow.timeoutInterval = 15
    return await send(slow, on: session)
}

private func send(_ request: URLRequest, on session: URLSession) async -> HTTPResult {
    do {
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let json = try? JSONSerialization.jsonObject(with: data)
        let retry = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0
        return HTTPResult(status: http?.statusCode ?? 0, json: json, retryAfter: retry, error: nil)
    } catch {
        return HTTPResult(status: 0, json: nil, retryAfter: 0, error: error.localizedDescription)
    }
}

private func problem(_ result: HTTPResult) -> Outcome? {
    switch result.status {
    case 200: return nil
    case 0: return Outcome(problem: result.error ?? L("Rete assente", "No network"))
    case 401, 403: return Outcome(problem: L("Accesso scaduto", "Sign-in expired"), expired: true)
    default: return Outcome(problem: L("Errore HTTP", "HTTP error") + " \(result.status)")
    }
}

private func num(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

private func readJSONFile(_ path: String) -> [String: Any]? {
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    guard let data = try? Data(contentsOf: url) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

struct Credentials {
    let token: String
    let expiry: Date?
}

enum Reading {
    case found(Credentials)
    case missing
    case failure(String)
}

/// Reads (never writes) the credentials stored by Claude Code.
func readCredentials() -> Reading {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return .failure(L("Portachiavi non leggibile", "Cannot read the Keychain")) }
    let payload = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let status = process.terminationStatus

    if status == 0, let found = decode(payload) { return .found(found) }

    let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/.credentials.json")
    if let saved = try? Data(contentsOf: file), let found = decode(saved) { return .found(found) }

    // 44 = item not found in the Keychain
    if status == 44 || status == 0 { return .missing }
    return .failure(L("Accesso al Portachiavi negato", "Keychain access denied") + " (\(status))")
}

private func decode(_ payload: Data) -> Credentials? {
    guard let root = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
          let oauth = root["claudeAiOauth"] as? [String: Any],
          let token = oauth["accessToken"] as? String, !token.isEmpty else { return nil }
    let milliseconds = (oauth["expiresAt"] as? NSNumber)?.doubleValue
    return Credentials(token: token, expiry: milliseconds.map { Date(timeIntervalSince1970: $0 / 1000) })
}

func parseDate(_ raw: Any?) -> Date? {
    if let number = raw as? NSNumber { return Date(timeIntervalSince1970: number.doubleValue) }
    guard let text = raw as? String else { return nil }
    let cleaned = text.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression)
    if let date = ISO8601DateFormatter().date(from: cleaned) { return date }
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX")
    day.timeZone = TimeZone(identifier: "UTC")
    day.dateFormat = "yyyy-MM-dd"
    return day.date(from: String(text.prefix(10)))
}

func windowName(_ seconds: TimeInterval) -> String {
    if abs(seconds - fiveHours) < 60 { return L("Finestra 5 ore", "5-hour window") }
    if abs(seconds - sevenDays) < 3600 { return L("Settimana", "Weekly") }
    if seconds >= 28 * 86400 { return L("Mese", "Monthly") }
    if seconds >= 86400 { return "\(Int(seconds / 86400)) " + L("giorni", "days") }
    return "\(Int(seconds / 3600)) h"
}

func parseLimits(_ root: [String: Any]) -> [Limit] {
    var list: [Limit] = []
    func window(_ key: String, _ name: String, _ duration: TimeInterval) {
        guard let object = root[key] as? [String: Any],
              let used = (object["utilization"] as? NSNumber)?.doubleValue else { return }
        list.append(Limit(name: name, percent: used, reset: parseDate(object["resets_at"]), duration: duration))
    }
    window("five_hour", windowName(fiveHours), fiveHours)
    window("seven_day", windowName(sevenDays), sevenDays)

    // Per-model weekly limits (e.g. Fable), only if present
    for entry in root["limits"] as? [[String: Any]] ?? [] {
        guard entry["kind"] as? String == "weekly_scoped",
              let scope = entry["scope"] as? [String: Any],
              let model = scope["model"] as? [String: Any],
              let name = model["display_name"] as? String else { continue }
        let used = (entry["percent"] as? NSNumber)?.doubleValue ?? 0
        list.append(Limit(name: "\(name) (\(L("settimana", "weekly")))", percent: used,
                          reset: parseDate(entry["resets_at"]), duration: sevenDays))
    }
    return list
}

// MARK: - Claude

func fetchClaude() async -> Outcome {
    switch readCredentials() {
    case .missing:
        return Outcome(problem: L("Non connesso", "Not signed in"))
    case .failure(let text):
        return Outcome(problem: text)
    case .found(let credentials):
        if let expiry = credentials.expiry, expiry < Date() { return Outcome(problem: L("Accesso scaduto", "Sign-in expired"), expired: true) }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("NotchDeck/0.8", forHTTPHeaderField: "User-Agent")
        let result = await send(request)
        if let failed = problem(result) { return failed }
        guard let root = result.json as? [String: Any] else {
            return Outcome(problem: L("Risposta non valida", "Invalid response"))
        }
        let limits = parseLimits(root)
        if limits.isEmpty {
            return Outcome(problem: L("Formato dei limiti cambiato", "The usage format has changed"))
        }
        return Outcome(limits: limits)
    }
}

// MARK: - Codex (ChatGPT sign-in used by the Codex CLI)

func fetchCodex() async -> Outcome {
    let home = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? "~/.codex"
    guard let auth = readJSONFile(home + "/auth.json") else { return Outcome(problem: L("Non connesso", "Not signed in")) }
    guard let tokens = auth["tokens"] as? [String: Any],
          let token = tokens["access_token"] as? String, !token.isEmpty else {
        return Outcome(problem: L("Codex usa una chiave API: i limiti richiedono l'accesso con ChatGPT", "Codex uses an API key: limits need a ChatGPT sign-in"))
    }
    var request = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if let account = tokens["account_id"] as? String, !account.isEmpty {
        request.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id")
    }
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("NotchDeck/0.8", forHTTPHeaderField: "User-Agent")
    let result = await send(request)
    if let failed = problem(result) { return failed }
    guard let root = result.json as? [String: Any] else {
        return Outcome(problem: L("Risposta non valida", "Invalid response"))
    }
    let limits = parseCodex(root)
    if limits.isEmpty {
        return Outcome(problem: L("Nessun limite Codex nella risposta", "No Codex limit in the response"))
    }
    return Outcome(limits: limits)
}

private func parseCodex(_ root: [String: Any]) -> [Limit] {
    guard let rateLimit = root["rate_limit"] as? [String: Any] else { return [] }
    var list: [Limit] = []
    for key in ["primary_window", "secondary_window"] {
        guard let window = rateLimit[key] as? [String: Any], let used = num(window["used_percent"]) else { continue }
        let seconds = num(window["limit_window_seconds"]) ?? (key == "primary_window" ? fiveHours : sevenDays)
        var reset: Date?
        if let at = num(window["reset_at"]), at > 0 {
            reset = Date(timeIntervalSince1970: at)
        } else if let after = num(window["reset_after_seconds"]) {
            reset = Date().addingTimeInterval(after)
        }
        list.append(Limit(name: windowName(seconds), percent: used, reset: reset, duration: seconds))
    }
    return list
}

@MainActor
final class Limits: ObservableObject {
    @Published private(set) var claude = Outcome()
    @Published private(set) var codex = Outcome()
    private var lastRead = Date.distantPast
    private var loading = false

    func refresh() {
        guard !loading, Date().timeIntervalSince(lastRead) > 60 else { return }
        loading = true
        lastRead = Date()
        Task { @MainActor in
            claude = await Task.detached { await fetchClaude() }.value
            codex = await Task.detached { await fetchCodex() }.value
            loading = false
        }
    }
}
