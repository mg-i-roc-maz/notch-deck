import AppKit
import Charts
import SwiftUI

struct Usage: Codable {
    /// Seconds in the foreground, by bundle identifier.
    var apps: [String: Double] = [:]
    var switches = 0
}

enum AppCategory: String, CaseIterable {
    case development, productivity, communication, browsing, other
    var title: String {
        switch self {
        case .development: return L("Sviluppo", "Development")
        case .productivity: return L("Produttività", "Productivity")
        case .communication: return L("Comunicazione", "Communication")
        case .browsing: return L("Navigazione", "Browsing")
        case .other: return L("Altro", "Other")
        }
    }
    var color: Color {
        switch self {
        case .development: return .orange
        case .productivity: return .cyan
        case .communication: return .green
        case .browsing: return .blue
        case .other: return .purple
        }
    }
}

/// Time spent in the foreground app. Counts only while someone is at the keyboard, and stays on this Mac.
@MainActor
final class ScreenTime: ObservableObject {
    @Published private(set) var usage = Usage()
    @Published private(set) var current: String?
    @Published private(set) var currentSince = Date()
    private var day = dayKey()
    private var lastTick = Date()
    private var timer: Timer?
    private var categories: [String: AppCategory] = [:]
    private var names: [String: String] = [:]
    private let folder = supportFolder.appendingPathComponent("NotchDeck/ScreenTime")

    private let settings: Settings

    init(settings: Settings) {
        self.settings = settings
        usage = load(day)
        current = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.activated(app?.bundleIdentifier) }
        }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.account() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    var total: Double { usage.apps.values.reduce(0, +) }

    private var yesterdayCache: (day: String, total: Double?)?

    /// Yesterday's total from its saved day, read once a day; nil when nothing was saved.
    var yesterdayTotal: Double? {
        let key = dayKey(Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date())
        if let cached = yesterdayCache, cached.day == key { return cached.total }
        let saved = try? JSONDecoder().decode(Usage.self, from: Data(contentsOf: folder.appendingPathComponent("\(key).json")))
        let total = saved.map { $0.apps.values.reduce(0, +) }
        yesterdayCache = (key, total)
        return total
    }

    var byCategory: [(category: AppCategory, seconds: Double)] {
        var sums: [AppCategory: Double] = [:]
        for (bundle, seconds) in usage.apps { sums[category(bundle), default: 0] += seconds }
        return sums.map { (category: $0.key, seconds: $0.value) }.sorted { $0.seconds > $1.seconds }
    }

    var topApps: [(bundle: String, seconds: Double)] {
        usage.apps.map { (bundle: $0.key, seconds: $0.value) }.sorted { $0.seconds > $1.seconds }.prefix(5).map { $0 }
    }

    func name(_ bundle: String) -> String {
        if let name = names[bundle] { return name }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
        let name = url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundle
        names[bundle] = name
        return name
    }

    func icon(_ bundle: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    func category(_ bundle: String) -> AppCategory {
        if let known = categories[bundle] { return known }
        let browsers = ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "company.thebrowser.Browser",
                        "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi"]
        let talk = ["com.microsoft.teams2", "com.microsoft.teams", "com.tinyspeck.slackmacgap", "com.apple.mail",
                    "com.apple.MobileSMS", "us.zoom.xos", "com.microsoft.Outlook", "net.whatsapp.WhatsApp",
                    "ru.keepcoder.Telegram", "com.hnc.Discord", "com.apple.FaceTime"]
        let type = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            .flatMap { Bundle(url: $0)?.infoDictionary?["LSApplicationCategoryType"] as? String } ?? ""
        let result: AppCategory
        if browsers.contains(bundle) { result = .browsing }
        else if talk.contains(bundle) || type.hasSuffix("social-networking") { result = .communication }
        else if type.hasSuffix("developer-tools") || bundle == "com.apple.Terminal" || bundle == "com.googlecode.iterm2" { result = .development }
        else if type.hasSuffix("productivity") || type.hasSuffix("business") { result = .productivity }
        else { result = .other }
        categories[bundle] = result
        return result
    }

    private func activated(_ bundle: String?) {
        guard settings.isOn(.screenTime) else { return }
        account()
        guard bundle != current else { return }
        current = bundle
        currentSince = Date()
        usage.switches += 1
    }

    /// Adds the time since the last call to the foreground app, unless the Mac was idle.
    private func account() {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastTick)
        lastTick = now
        if dayKey(now) != day {
            save()
            day = dayKey(now)
            usage = Usage()
        }
        guard settings.isOn(.screenTime), let current, idleSeconds() < 120, elapsed < 120 else { return }
        usage.apps[current, default: 0] += elapsed
        save()
    }

    private func load(_ day: String) -> Usage {
        (try? JSONDecoder().decode(Usage.self, from: Data(contentsOf: folder.appendingPathComponent("\(day).json")))) ?? Usage()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(usage).write(to: folder.appendingPathComponent("\(day).json"), options: .atomic)
    }
}

func durationText(_ seconds: Double) -> String {
    let minutes = Int(seconds / 60)
    if minutes < 1 { return "\(Int(seconds)) s" }
    return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
}

struct ScreenTimeView: View {
    @ObservedObject var screenTime: ScreenTime
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let color = Module.screenTime.color

    var body: some View {
        let categories = screenTime.byCategory
        let top = screenTime.topApps
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 10) {
                ModuleHeader(title: Module.screenTime.title, detail: Date().formatted(.dateTime.weekday(.wide).day().month())) {
                    StatusPill(text: durationText(screenTime.total), icon: "clock", color: color)
                    StatusPill(text: "\(screenTime.usage.switches)", icon: "arrow.left.arrow.right", color: .white)
                        .help(L("Cambi di app", "App switches"))
                }
                banner(context.date)
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 8) {
                        ZStack {
                            Chart(categories, id: \.category) { item in
                                SectorMark(angle: .value("Time", item.seconds), innerRadius: .ratio(0.7), angularInset: 1.5)
                                    .cornerRadius(3)
                                    .foregroundStyle(item.category.color)
                            }
                            .chartLegend(.hidden)
                            .rotationEffect(.degrees(drawn || reduceMotion ? 0 : -90))
                            .scaleEffect(drawn || reduceMotion ? 1 : 0.6)
                            .opacity(drawn ? 1 : 0)
                            if categories.isEmpty { Circle().stroke(color.opacity(0.2), lineWidth: 14).padding(7) }
                            VStack(spacing: 0) {
                                Text(durationText(screenTime.total)).font(.system(size: 13, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                                Muted(L("oggi", "today"))
                            }
                            .frame(width: 70)
                        }
                        .frame(width: 112, height: 112)
                        .accessibilityElement()
                        .accessibilityLabel(L("Totale di oggi \(durationText(screenTime.total))", "Today's total \(durationText(screenTime.total))"))
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible())], alignment: .leading, spacing: 2) {
                            ForEach(categories.prefix(4), id: \.category) { item in
                                Text(item.category.title).font(.system(size: 10, weight: .semibold)).foregroundStyle(item.category.color)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                    }
                    .frame(width: 130)
                    VStack(alignment: .leading, spacing: 7) {
                        SectionLabel(L("APP PIÙ USATE", "TOP APPS"))
                        if top.isEmpty { Muted(L("Ancora nessun dato", "No data yet")) }
                        ForEach(Array(top.prefix(4).enumerated()), id: \.element.bundle) { index, app in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    appIcon(app.bundle).frame(width: 16, height: 16)
                                    Text(screenTime.name(app.bundle)).font(.system(size: 12)).lineLimit(1)
                                    Spacer()
                                    Muted(durationText(app.seconds))
                                }
                                GrowBar(value: app.seconds / max(top.first?.seconds ?? 1, 1),
                                        color: screenTime.category(app.bundle).color, delay: Double(index) * 0.08)
                            }
                            .arrive(index)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                        StatTile(value: "\(screenTime.usage.switches)", title: L("Cambi app", "App switches"), color: .white).frame(height: 60)
                        StatTile(value: "\(screenTime.usage.apps.count)", title: L("App usate", "Apps used"), color: color).frame(height: 60)
                        StatTile(value: comparison, title: L("Vs ieri", "Vs yesterday"), color: comparisonColor).frame(height: 60)
                        StatTile(value: screenTime.usage.switches > 0 ? shortDuration(screenTime.total / Double(screenTime.usage.switches)) : "—",
                                 title: L("Per cambio", "Per switch"), color: .cyan).frame(height: 60)
                    }
                    .frame(width: 150)
                }
            }
        }
        .frame(height: 300, alignment: .top)
        .onAppear { withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.9, bounce: 0.25)) { drawn = true } }
        .onDisappear { drawn = false }
    }

    /// The app in front, with its icon and how long it has been there.
    @ViewBuilder private func banner(_ now: Date) -> some View {
        if let current = screenTime.current {
            BannerSlot(key: current) {
                HStack(spacing: 12) {
                    appIcon(current).frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Adesso: ", "Now: ") + screenTime.name(current) + " · " + L("da ", "for ") + durationText(now.timeIntervalSince(screenTime.currentSince)))
                            .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(screenTime.category(current).title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    NowDot(color: screenTime.category(current).color, size: 9)
                }
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)
                .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
            }
        } else {
            BannerCard(icon: "hourglass", color: color, title: L("Nessuna app in primo piano", "No app in front"),
                       detail: L("Il tempo da inattivo non viene contato", "Idle time is not counted")) { EmptyView() }
                .frame(height: 52)
        }
    }

    private var comparison: String {
        guard let yesterday = screenTime.yesterdayTotal, yesterday > 60 else { return "—" }
        let change = Int(((screenTime.total - yesterday) / yesterday * 100).rounded())
        return change > 0 ? "+\(change)%" : "\(change)%"
    }

    private var comparisonColor: Color {
        guard let yesterday = screenTime.yesterdayTotal, yesterday > 60 else { return .secondary }
        return screenTime.total <= yesterday ? .green : .orange
    }

    private func appIcon(_ bundle: String) -> some View {
        Group {
            if let image = screenTime.icon(bundle) { Image(nsImage: image).resizable() } else { Image(systemName: "app").resizable() }
        }
        .aspectRatio(contentMode: .fit)
    }
}

func durationText(_ seconds: Double) -> String {
    let minutes = Int(seconds / 60)
    if minutes < 1 { return "\(Int(seconds)) s" }
    return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
}

struct ScreenTimeView: View {
    @ObservedObject var screenTime: ScreenTime

    var body: some View {
        let categories = screenTime.byCategory
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 10) {
                ModuleHeader(title: Module.screenTime.title, detail: Date().formatted(.dateTime.weekday(.wide).day().month())) {
                    Label(durationText(screenTime.total), systemImage: "clock").font(.system(size: 12))
                    Label("\(screenTime.usage.switches)", systemImage: "arrow.left.arrow.right").font(.system(size: 12))
                        .help(L("Cambi di app", "App switches"))
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Muted(L("CATEGORIE", "CATEGORIES"))
                        if categories.isEmpty { Muted(L("Ancora nessun dato", "No data yet")) }
                        ForEach(categories, id: \.category) { item in
                            HStack {
                                Circle().fill(item.category.color).frame(width: 7, height: 7)
                                Text(item.category.title).font(.system(size: 12))
                                Spacer()
                                Muted(durationText(item.seconds))
                            }
                        }
                    }
                    .frame(width: 170, alignment: .leading)
                    ZStack {
                        Chart(categories, id: \.category) { item in
                            SectorMark(angle: .value("Time", item.seconds), innerRadius: .ratio(0.68), angularInset: 1.5)
                                .foregroundStyle(item.category.color)
                        }
                        VStack(spacing: 0) {
                            Text(durationText(screenTime.total)).font(.system(size: 14, weight: .bold))
                            Muted(L("oggi", "today"))
                        }
                    }
                    .frame(width: 130, height: 130)
                    .accessibilityElement()
                    .accessibilityLabel(L("Totale di oggi \(durationText(screenTime.total))", "Today's total \(durationText(screenTime.total))"))
                    VStack(alignment: .leading, spacing: 6) {
                        if let current = screenTime.current {
                            HStack(spacing: 8) {
                                appIcon(current)
                                VStack(alignment: .leading, spacing: 0) {
                                    Muted(L("Adesso", "Now"))
                                    Text(screenTime.name(current)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                }
                                Spacer()
                                Muted(durationText(context.date.timeIntervalSince(screenTime.currentSince)))
                            }
                            .padding(8).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        }
                        Muted(L("APP PIÙ USATE", "TOP APPS"))
                        ForEach(screenTime.topApps, id: \.bundle) { app in
                            HStack(spacing: 8) {
                                appIcon(app.bundle)
                                Text(screenTime.name(app.bundle)).font(.system(size: 12)).lineLimit(1)
                                Spacer()
                                Muted(durationText(app.seconds))
                            }
                        }
                    }
                }
            }
        }
        .frame(height: 300, alignment: .top)
    }

    private func appIcon(_ bundle: String) -> some View {
        Group {
            if let image = screenTime.icon(bundle) { Image(nsImage: image).resizable() } else { Image(systemName: "app") }
        }
        .frame(width: 20, height: 20)
    }
}
