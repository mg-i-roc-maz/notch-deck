import Combine
import Foundation
import SwiftUI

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
    /// Seconds before asking again: longer after a failure that a new request would not solve.
    var wait: TimeInterval = 60
    /// The sign-in is there but no longer valid.
    var expired = false
}

/// Whose limits are shown. Each is off until the user turns it on, because its sign-in has to be read.
enum AIService: String, CaseIterable {
    case claude, codex
    var name: String { self == .claude ? "Claude" : "Codex" }
    var consent: String {
        self == .claude
            ? L("Legge l'accesso di Claude Code dal Portachiavi (o dal suo file) e lo invia solo ad api.anthropic.com",
                "Reads the Claude Code sign-in from the Keychain (or its file) and sends it only to api.anthropic.com")
            : L("Legge l'accesso di Codex da auth.json e lo invia solo a chatgpt.com",
                "Reads the Codex sign-in from auth.json and sends it only to chatgpt.com")
    }

    func fetch() async -> Outcome { self == .claude ? await fetchClaude() : await fetchCodex() }
}

let fiveHours: TimeInterval = 5 * 3600
let sevenDays: TimeInterval = 7 * 24 * 3600
private let changedWait: TimeInterval = 6 * 3600

struct HTTPResult {
    let status: Int
    let json: Any?
    let retryAfter: Double
    let error: String?
}

private let session = URLSession(configuration: .ephemeral)
private let direct: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    return URLSession(configuration: configuration)
}()

/// Follows the system proxy. Without it first only if Settings asks: a proxy auto-config file on an unreachable server stalls every request.
func send(_ request: URLRequest) async -> HTTPResult {
    if UserDefaults.standard.bool(forKey: Settings.directKey) {
        var quick = request
        quick.timeoutInterval = 6
        let first = await send(quick, on: direct)
        if first.status != 0 { return first }
    }
    var request = request
    request.timeoutInterval = 15
    return await send(request, on: session)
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
    if result.status == 200 { return nil }
    Log.failed(.network, "AI limits request failed", "HTTP \(result.status)", detail: result.error ?? "")
    switch result.status {
    case 0: return Outcome(problem: result.error ?? L("Rete assente", "No network"), wait: 120)
    case 401, 403: return Outcome(problem: L("Accesso scaduto", "Sign-in expired"), wait: 600, expired: true)
    // Moved or removed: asking every minute will not bring it back.
    case 404, 410: return Outcome(problem: L("Servizio dei limiti cambiato", "The usage service has changed"), wait: changedWait)
    default: return Outcome(problem: L("Errore HTTP", "HTTP error") + " \(result.status)", wait: max(result.retryAfter, 900))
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
    // Long enough to answer the Keychain prompt.
    let (status, payload) = runTool("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"], timeout: 120)
    if status == 0, let found = decode(Data(payload.utf8)) { return .found(found) }

    let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/.credentials.json")
    if let saved = try? Data(contentsOf: file), let found = decode(saved) { return .found(found) }

    // 44 = item not found in the Keychain
    if status == 44 || status == 0 { return .missing }
    if status == -1 { return .failure(L("Portachiavi non leggibile", "Cannot read the Keychain")) }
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
        Log.failed(.permission, "Claude Code sign-in not readable")
        // Each try can bring up the Keychain prompt again.
        return Outcome(problem: text, wait: 900)
    case .found(let credentials):
        // Turned off while the Keychain was asking.
        if Task.isCancelled { return Outcome() }
        if let expiry = credentials.expiry, expiry < Date() { return Outcome(problem: L("Accesso scaduto", "Sign-in expired"), expired: true) }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("NotchDeck/0.8", forHTTPHeaderField: "User-Agent")
        let result = await send(request)
        if let failed = problem(result) { return failed }
        guard let root = result.json as? [String: Any] else {
            return Outcome(problem: L("Risposta non valida", "Invalid response"), wait: changedWait)
        }
        let limits = parseLimits(root)
        if limits.isEmpty {
            Log.failed(.network, "AI limits format not recognised", "Claude")
            return Outcome(problem: L("Formato dei limiti cambiato", "The usage format has changed"), wait: changedWait)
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
        return Outcome(problem: L("Risposta non valida", "Invalid response"), wait: changedWait)
    }
    let limits = parseCodex(root)
    if limits.isEmpty {
        Log.failed(.network, "AI limits format not recognised", "Codex")
        return Outcome(problem: L("Nessun limite Codex nella risposta", "No Codex limit in the response"), wait: changedWait)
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
    /// Only the services turned on.
    @Published private(set) var outcomes: [AIService: Outcome] = [:]
    let settings: Settings
    private let fetch: (AIService) async -> Outcome
    private var tasks: [AIService: Task<Void, Never>] = [:]
    private var next: [AIService: Date] = [:]
    private var watch: AnyCancellable?

    init(settings: Settings, fetch: @escaping (AIService) async -> Outcome = { await $0.fetch() }) {
        self.settings = settings
        self.fetch = fetch
        watch = settings.$aiServices.sink { [weak self] on in self?.follow(on) }
    }

    /// Turned off: a request on its way is stopped, and what it said is forgotten.
    private func follow(_ on: Set<String>) {
        for service in AIService.allCases {
            if !on.contains(service.rawValue) {
                tasks.removeValue(forKey: service)?.cancel()
                next[service] = nil
                outcomes[service] = nil
            } else if outcomes[service] == nil {
                outcomes[service] = Outcome()
            }
        }
    }

    func refresh(at now: Date = Date()) {
        for service in outcomes.keys where tasks[service] == nil && now >= next[service] ?? .distantPast {
            tasks[service] = Task { [weak self, fetch] in
                let outcome = await fetch(service)
                guard let self, !Task.isCancelled else { return }
                outcomes[service] = outcome
                next[service] = now.addingTimeInterval(outcome.wait)
                tasks[service] = nil
            }
        }
    }
}

/// Turns the limits of each service on, saying what is read and where it goes.
struct AIServiceToggles: View {
    @ObservedObject var settings: Settings
    var body: some View {
        ForEach(AIService.allCases, id: \.self) { service in
            Toggle(isOn: Binding(get: { settings.aiServices.contains(service.rawValue) }, set: { settings.setAI(service, $0) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Limiti di \(service.name)", "\(service.name) limits"))
                    Text(service.consent).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }
}
