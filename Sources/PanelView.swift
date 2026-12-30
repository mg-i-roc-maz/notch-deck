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
                if model.introducing {
                    WelcomeView(settings: model.settings, finish: model.endIntroduction)
                } else {
                    SectionBar(model: model)
                    content.environment(\.titleAbove, true)
                        .frame(minHeight: model.current == .today ? nil : 300, alignment: .top) // short modules would shrink the panel away from under the pointer and close it
                    UpdateRow(updater: model.updater, capture: model.capture)
                }
            }
            .padding(16)
            .overlay(alignment: .bottomLeading) { CaptureTip(model: model, capture: model.capture).padding(12) }
            .background {
                if model.current == .today {
                    DashboardSky(dashboard: model.dashboard, weather: model.weather, transparency: model.settings.transparency)
                        .clipShape(RoundedRectangle(cornerRadius: 28))
                        .transition(.opacity)
                }
            }
            // The panel opens under the notch or menu bar, so it is a card with all corners rounded.
            .background(GlassShape(shape: RoundedRectangle(cornerRadius: 28), transparency: model.settings.transparency))
            // Dropping files anywhere on the panel puts them on the shelf.
            .dropDestination(for: URL.self) { urls, _ in
                guard !model.introducing, model.settings.isOn(.shelf), urls.contains(where: \.isFileURL) else { return false }
                model.shelf.add(urls)
                model.module = .shelf
                return true
            } isTargeted: { model.dropTargeted = $0 && model.settings.isOn(.shelf) }
            // Above the tab bar, so the details of an event can open over it.
            .zIndex(1)
            // Floats under the panel, over the desktop, so the glass has something to refract.
            if !model.introducing { TabBar(model: model) }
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
        case .today: DashboardView(model: model, dashboard: model.dashboard, settings: model.settings, preparation: model.preparation)
        case .calendar: CalendarModuleView(agenda: model.agenda)
        case .todo: TodoView(tasks: model.tasks, agenda: model.agenda)
        case .notes: NotesView(notes: model.notes)
        case .language: LanguageView(tools: model.languageTools)
        case .shelf: ShelfView(shelf: model.shelf, targeted: model.dropTargeted)
        case .clipboard: ClipboardView(clipboard: model.clipboard, settings: model.settings, capture: model.capture)
        case .day: DayProgressView(agenda: model.agenda, tasks: model.tasks, settings: model.settings)
        case .health: HealthView(health: model.health, settings: model.settings)
        case .screenTime: ScreenTimeView(screenTime: model.screenTime)
        case .system: SystemView(system: model.system, disk: model.disk, memory: model.memory)
        case .dev: DevView(terminals: model.terminals, hosts: model.hosts, vpn: model.vpn, limits: model.limits)
        case .settings: SettingsView(settings: model.settings, dashboard: model.dashboard, agenda: model.agenda, health: model.health, mail: model.mail, clipboard: model.clipboard) { model.introducing = true }
        }
    }
}

/// The top of the panel: the sections of the open tab, and the gear for Settings.
private struct SectionBar: View {
    @ObservedObject var model: Model
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let current = model.current
        let sections = current.tab.map { model.settings.sections($0) } ?? []
        ZStack {
            if sections.count > 1 {
                HStack(spacing: 0) {
                    ForEach(sections) { segment($0, selected: $0 == current) }
                }
                .padding(2)
                .background(Color.white.opacity(0.1), in: Capsule())
            } else {
                Text(current.title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            }
            HStack {
                Spacer()
                IconButton(symbol: "gearshape", help: Module.settings.title, active: current == .settings) { model.module = .settings }
                    .accessibilityAddTraits(current == .settings ? .isSelected : [])
            }
        }
        .frame(height: 30)
    }

    private func segment(_ section: Module, selected: Bool) -> some View {
        Button {
            guard !selected else { return }
            withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.3)) { model.module = section }
        } label: {
            HStack(spacing: 8) {
                Text(section.shortTitle).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1)
                if !selected { TabSignal(module: section, model: model) }
            }
            .padding(.horizontal, 14).frame(height: 26)
            .background {
                if selected { Capsule().fill(Color.white.opacity(0.22)).matchedGeometryEffect(id: "segment", in: space) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Navigation between the tabs: a glass bar with an icon and a name for each, and a selection drop that slides and stretches
/// like liquid in the Mac's accent colour. A tab can carry the signals of what waits in its sections.
struct TabBar: View {
    @ObservedObject var model: Model
    @Namespace private var glass
    @State private var stretch = false
    @State private var hovered: PanelTab?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(model.settings.tabs) { tab in
                let selected = model.current.tab == tab
                let hovering = hovered == tab && !selected
                Button { pick(tab) } label: {
                    VStack(spacing: 2) {
                        Image(systemName: tab.icon).font(.system(size: 16, weight: .medium))
                            .symbolVariant(selected ? .fill : .none)
                            .frame(height: 20)
                        Text(tab.title).font(.system(size: 11, weight: selected ? .semibold : .medium)).lineLimit(1)
                    }
                    .foregroundStyle(Color.white.opacity(selected || hovering ? 1 : 0.8))
                    .frame(width: 92, height: 46)
                    .background {
                        if selected {
                            // Not tinted glass: it loses its colour until the panel is clicked.
                            Capsule().fill(Color.accentColor.opacity(0.6))
                                .scaleEffect(x: stretch ? 1.15 : 1, y: stretch ? 0.88 : 1)
                                .matchedGeometryEffect(id: "selection", in: glass)
                        } else if hovering {
                            Capsule().fill(Color.white.opacity(0.1))
                        }
                    }
                    // The open tab shows its signals next to the names of its sections.
                    .overlay(alignment: .topTrailing) {
                        if !selected {
                            HStack(spacing: 4) {
                                ForEach(model.settings.sections(tab)) { TabSignal(module: $0, model: model) }
                            }
                            .offset(x: -18, y: 6)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    withAnimation(.easeOut(duration: 0.15)) {
                        if inside { hovered = tab } else if hovered == tab { hovered = nil }
                    }
                }
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background { GlassShape(strong: false, transparency: model.settings.transparency) }
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
    }

    private func pick(_ tab: PanelTab) {
        guard tab != model.current.tab, let section = model.section(of: tab) else { return }
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.2)) { model.module = section }
            return
        }
        // The drop stretches while it travels, then settles with a bounce.
        withAnimation(.spring(response: 0.42, dampingFraction: 0.7)) { model.module = section }
        withAnimation(.easeOut(duration: 0.12)) { stretch = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.5)) { stretch = false }
        }
    }
}

/// What waits in a section, shown on its tab or next to its name without opening it.
private struct TabSignal: View {
    let module: Module
    @ObservedObject var model: Model

    var body: some View {
        switch module {
        case .calendar: MeetingSignal(agenda: model.agenda)
        case .todo: OverdueSignal(agenda: model.agenda)
        case .health: HealthSignal(health: model.health)
        case .shelf: ShelfSignal(shelf: model.shelf)
        case .dev: VPNSignal(vpn: model.vpn)
        case .language: LanguageSignal(tools: model.languageTools)
        default: EmptyView()
        }
    }
}

/// A small number in the module's colour.
private struct CountBadge: View {
    let count: Int
    let color: Color

    var body: some View {
        Text(count > 9 ? "9+" : "\(count)")
            .font(.system(size: 9, weight: .heavy)).foregroundStyle(.black)
            .padding(.horizontal, 3)
            .frame(minWidth: 14, minHeight: 14)
            .background(color, in: Capsule())
            .offset(x: 3, y: -3)
            .transition(.scale.combined(with: .opacity))
    }
}

private struct SignalDot: View {
    let color: Color
    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.4), lineWidth: 1))
            .transition(.scale.combined(with: .opacity))
    }
}

/// Red dot when a meeting starts within five minutes or is on.
private struct MeetingSignal: View {
    @ObservedObject var agenda: Agenda

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let next = agenda.meetings.first, let start = next.start, start.timeIntervalSince(context.date) < 300 {
                SignalDot(color: Module.calendar.color)
            }
        }
    }
}

private struct OverdueSignal: View {
    @ObservedObject var agenda: Agenda
    var body: some View {
        let count = agenda.reminders.filter(\.overdue).count
        if count > 0 { CountBadge(count: count, color: Module.todo.color) }
    }
}

/// A reminder waiting; quiet with Do Not Disturb, like the dot next to the notch.
private struct HealthSignal: View {
    @ObservedObject var health: Health
    var body: some View {
        if health.signal != nil { NowDot(color: Module.health.color, size: 7) }
    }
}

private struct ShelfSignal: View {
    @ObservedObject var shelf: Shelf
    var body: some View {
        if !shelf.files.isEmpty { CountBadge(count: shelf.files.count, color: Module.shelf.color) }
    }
}

/// A turning ring while a VPN connects or disconnects.
private struct VPNSignal: View {
    @ObservedObject var vpn: VPN
    @State private var turn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if vpn.connections.contains(where: { $0.state == .changing }) {
            Circle().trim(from: 0, to: 0.7)
                .stroke(Module.dev.color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .frame(width: 9, height: 9)
                .rotationEffect(.degrees(turn ? 360 : 0))
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { turn = true }
                }
        }
    }
}

private struct LanguageSignal: View {
    @ObservedObject var tools: LanguageTools
    var body: some View {
        if tools.busy { NowDot(color: Module.language.color, size: 6) }
    }
}

/// Glass: Apple's Liquid Glass on macOS 26 and later, its amount set by the system or Settings; a frosted material before, darkened as Settings asks.
struct GlassShape<S: InsettableShape>: View {
    var shape: S
    var strong = false
    var transparency = 0.45
    /// The colour of the open module, on the selection drop.
    var tint: Color?

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            Color.clear.glassEffect(strong ? .regular.tint((tint ?? .white).opacity(tint == nil ? 0.22 : 0.4)).interactive() : .regular, in: shape)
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
            if let colour = self.tint { shape.fill(colour.opacity(0.3)) }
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
    init(strong: Bool, transparency: Double = 0.45, tint: Color? = nil) {
        self.init(shape: Capsule(), strong: strong, transparency: transparency, tint: tint)
    }
}

struct UpdateRow: View {
    @ObservedObject var updater: Updater
    let capture: Capture

    var body: some View {
        HStack(spacing: 10) {
            Button { capture.show() } label: {
                Label(L("Aggiungi al volo", "Quick add"), systemImage: "plus.circle.fill").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(L("Attività, nota o appunto", "Task, note or jotting") + " (\(HotKey.label))")
            switch updater.status {
            case .checking: Muted(L("Controllo aggiornamenti…", "Checking for updates…"))
            case .installing: Muted(L("Installazione dell'aggiornamento…", "Installing the update…"))
            case .upToDate: Muted(L("Sei aggiornato", "You are up to date"))
            case .failed(let text): Muted(text)
            case .idle:
                if let version = updater.undone { Muted(L("La \(version) non si è avviata: è tornata la versione di prima", "\(version) did not start: the previous version is back")) }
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
