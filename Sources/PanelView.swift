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
                if let tab = model.settings.tabs.first(where: { $0.modules.contains(model.current) }), tab.group != nil {
                    GroupTabs(model: model, modules: tab.modules)
                }
                content.frame(minHeight: 300, alignment: .top) // short modules would shrink the panel away from under the pointer and close it
                UpdateRow(updater: model.updater, capture: model.capture)
            }
            .padding(16)
            .overlay(alignment: .bottomLeading) { CaptureTip(model: model, capture: model.capture).padding(12) }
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
        case .clipboard: ClipboardView(clipboard: model.clipboard, settings: model.settings, capture: model.capture)
        case .day: DayProgressView(agenda: model.agenda, tasks: model.tasks, settings: model.settings)
        case .health: HealthView(health: model.health, settings: model.settings)
        case .screenTime: ScreenTimeView(screenTime: model.screenTime)
        case .system: SystemView(system: model.system, disk: model.disk, memory: model.memory)
        case .dev: DevView(terminals: model.terminals, hosts: model.hosts, vpn: model.vpn, limits: model.limits)
        case .settings: SettingsView(settings: model.settings, dashboard: model.dashboard, agenda: model.agenda, health: model.health, mail: model.mail)
        }
    }
}

/// Navigation between the enabled modules: a glass bar with a selection drop that slides and stretches like liquid,
/// tinted with the colour of the open module. Hovering a tab shows its name; a tab can carry a signal of what waits inside.
struct IconBar: View {
    @ObservedObject var model: Model
    @Namespace private var glass
    @State private var stretch = false
    @State private var hovered: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            Spacer(minLength: 0)
            ForEach(model.settings.tabs) { tab in
                let selected = tab.modules.contains(model.current)
                let module = selected ? model.current : model.target(tab)
                let hovering = hovered == tab.id && !selected
                Button { if !selected { pick(module) } } label: {
                    Image(systemName: tab.icon).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(selected ? module.color : Color.white.opacity(hovering ? 1 : 0.6))
                        .scaleEffect(reduceMotion ? 1 : selected ? 1.12 : hovering ? 1.06 : 1)
                        .offset(y: hovering && !reduceMotion ? -2 : 0)
                        // Fixed slots: with few modules the icons stay together in the middle instead of stretching.
                        .frame(width: 56, height: 34)
                        .background {
                            if selected {
                                GlassShape(strong: true, tint: module.color)
                                    .scaleEffect(x: stretch ? 1.3 : 1, y: stretch ? 0.82 : 1)
                                    .matchedGeometryEffect(id: "selection", in: glass)
                            } else if hovering {
                                Capsule().fill(Color.white.opacity(0.1))
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if !selected {
                                HStack(spacing: 1) { ForEach(tab.modules) { TabSignal(module: $0, model: model) } }.offset(x: -12, y: 4)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) {
                    if hovering {
                        Text(tab.title)
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(module.color)
                            .fixedSize()
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color(white: 0.12).opacity(0.95), in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.18)))
                            .offset(y: -34)
                            .transition(.opacity.combined(with: .offset(y: 4)))
                            .allowsHitTesting(false)
                    }
                }
                .onHover { inside in
                    withAnimation(.spring(duration: 0.25)) {
                        if inside { hovered = tab.id } else if hovered == tab.id { hovered = nil }
                    }
                }
                .accessibilityLabel(tab.title)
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

/// The tabs over a section that shares its icon with others.
private struct GroupTabs: View {
    @ObservedObject var model: Model
    let modules: [Module]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            ForEach(modules) { module in
                let selected = model.current == module
                Button {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.3)) { model.module = module }
                } label: {
                    Label(module == .day ? L("Giornata", "Day") : module.title, systemImage: module.icon).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? module.color : .secondary)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(selected ? module.color.opacity(0.2) : Color.white.opacity(0.07), in: Capsule())
                        .overlay(alignment: .topTrailing) { if !selected { TabSignal(module: module, model: model) } }
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }
}

/// What a tab shows of the module behind it, without opening it.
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
