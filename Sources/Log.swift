import AppKit
import CoreLocation
import EventKit
import OSLog
import SwiftUI

/// Failures, in the system log and in the report of Settings. What was being handled (notes, copies, titles, tokens, paths) never goes in either.
enum Log {
    enum Area: String, CaseIterable { case storage, sync, process, network, update, permission }

    struct Entry: Equatable {
        var date: Date
        let area: Area
        let text: String
        var count = 1
    }

    private static let loggers = Dictionary(uniqueKeysWithValues: Area.allCases.map {
        ($0, Logger(subsystem: Bundle.main.bundleIdentifier ?? "it.rocco.notchdeck", category: $0.rawValue))
    })
    private static let lock = NSLock()
    private static var entries: [Entry] = []
    static var recent: [Entry] { lock.withLock { entries } }

    /// - what: a StaticString, so nothing the user wrote can end up in it.
    /// - fact: a code or the name of a tool, shown in the report. Never a content or a path.
    /// - detail: may name personal things: hidden in the system log, and not in the report.
    static func failed(_ area: Area, _ what: StaticString, _ fact: String = "", detail: String = "") {
        let text = fact.isEmpty ? "\(what)" : "\(what) (\(fact))"
        loggers[area]?.error("\(text, privacy: .public) \(detail, privacy: .private)")
        lock.withLock {
            // The panel tries again every two seconds: the same failure is one line.
            if let index = entries.firstIndex(where: { $0.area == area && $0.text == text }) {
                var entry = entries.remove(at: index)
                entry.count += 1
                entry.date = Date()
                entries.append(entry)
            } else {
                entries.append(Entry(date: Date(), area: area, text: text))
                if entries.count > 50 { entries.removeFirst() }
            }
        }
    }

    static func failed(_ area: Area, _ what: StaticString, _ error: Error) {
        let error = error as NSError
        failed(area, what, "\(error.domain) \(error.code)", detail: error.localizedDescription)
    }
}

/// What to attach to a bug report, to be read first. Nothing sends it.
@MainActor
func diagnosticReport(_ settings: Settings) -> String {
    func state(_ type: EKEntityType) -> String {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: return "allowed"
        case .notDetermined: return "not asked"
        default: return "denied"
        }
    }
    let place: String
    switch CLLocationManager().authorizationStatus {
    case .authorizedAlways: place = "allowed"
    case .notDetermined: place = "not asked"
    default: place = "denied"
    }
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    var lines = ["NotchDeck \(version)", "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
                 "Sections: " + settings.enabled.map(\.rawValue).joined(separator: ", "),
                 "Calendar: \(state(.event)) · Reminders: \(state(.reminder)) · Location: \(place) · Accessibility: \(CGPreflightPostEventAccess() ? "allowed" : "not allowed")",
                 "", "Failures since launch:"]
    let recent = Log.recent
    lines += recent.isEmpty ? ["none"] : recent.map {
        "\($0.date.formatted(.iso8601)) \($0.area.rawValue): \($0.text)" + ($0.count > 1 ? " ×\($0.count)" : "")
    }
    return lines.joined(separator: "\n")
}

struct DiagnosticsCard: View {
    let settings: Settings

    var body: some View {
        Card(title: L("Diagnostica", "Diagnostics"), icon: "stethoscope") {
            HStack {
                Muted(L("Versione, sezioni attive, permessi ed errori recenti. Lo leggi prima, e non viene inviato a nessuno.",
                        "Version, active sections, permissions and recent failures. You read it first, and it is sent to no one."))
                Spacer()
                Chip(title: L("Mostra rapporto", "Show report")) {
                    Windows.toggle("report", L("Diagnostica", "Diagnostics"), size: NSSize(width: 620, height: 380)) { ReportView(settings: settings) }
                }
            }
        }
    }
}

private struct ReportView: View {
    let settings: Settings
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                Text(text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Chip(title: L("Aggiorna", "Refresh")) { text = diagnosticReport(settings) }
                Spacer()
                Chip(title: L("Copia", "Copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            }
        }
        .onAppear { text = diagnosticReport(settings) }
    }
}
