import AppKit
import SwiftUI

/// The next event and the tiles, placed by the mosaic; they slide to their new places when one changes size.
struct TileGrid: View {
    let model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings
    private static let gap: CGFloat = 8
    private static let cell = (PanelController.width - 32 - gap * CGFloat(Mosaic.columns - 1)) / CGFloat(Mosaic.columns)

    var body: some View {
        let slots = dashboard.current.slots
        let adding = dashboard.editing && slots.count < Dashboard.maxTiles
        let map = Mosaic.places([dashboard.size(nil)] + slots.map { dashboard.size($0) } + (adding ? [.small] : []))
        // More rows than the screen has room for scroll, with a bit of the next one in sight.
        let scrolls = map.rows > most
        ScrollView(.vertical) { mosaic(slots, map, adding: adding) }
            .scrollDisabled(!scrolls)
            .scrollClipDisabled(!scrolls)
            // A bar that takes room, as with a mouse, would widen the panel.
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: scrolls ? height(most) + 26 : height(map.rows))
    }

    /// As many rows as the screen has room for, seven at most: fewer on a low screen or with the catalogue open below.
    private var most: Int {
        let room = (NSScreen.main?.visibleFrame.height ?? 900) - (dashboard.editing ? 540 : 290)
        return min(max(Int(room / (row + Self.gap)), 2), 7)
    }

    private func mosaic(_ slots: [WidgetKind], _ map: (tiles: [Mosaic.Place], rows: Int), adding: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: height(map.rows))
            put(EventTile(model: model, dashboard: dashboard, settings: settings, agenda: model.agenda, health: model.health, preparation: model.preparation, size: map.tiles[0].size), map.tiles[0])
            ForEach(Array(slots.enumerated()), id: \.element) { index, kind in
                let place = map.tiles[index + 1]
                put(TileCard(kind: kind, index: index, size: place.size, model: model, dashboard: dashboard, settings: settings)
                    .arrive(index), place)
            }
            if adding, let place = map.tiles.last { put(AddTile(dashboard: dashboard), place) }
        }
    }

    /// The height of some rows, the gaps between them included.
    private func height(_ rows: Int) -> CGFloat { CGFloat(rows) * (row + Self.gap) - Self.gap }
    private var row: CGFloat { settings.hideWidgetHeaders ? 52 : 72 }

    private func put(_ view: some View, _ place: Mosaic.Place) -> some View {
        view.frame(width: CGFloat(place.width) * (Self.cell + Self.gap) - Self.gap, height: height(place.height))
            .offset(x: CGFloat(place.x) * (Self.cell + Self.gap), y: CGFloat(place.y) * (row + Self.gap))
    }
}

/// A tile: its name, its value and a round button for its quick action where it has one, over a large faint icon in its colour.
/// The whole tile opens its section. Under the pointer it shows the icon that opens the four sizes and a grip to pull its
/// edge, and with more room it tells more.
/// In Customize it wobbles, can be dragged to another place, and takes the tiles let go on it.
private struct TileCard: View {
    let kind: WidgetKind
    let index: Int
    /// What it has room for, which can be more than the size chosen.
    let size: TileSize
    let model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings
    @State private var hovering = false
    @State private var targeted = false
    @State private var pulled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: Bool { dashboard.editing && dashboard.selection == .tile(index) }
    private var opens: Module? { kind.module.flatMap { settings.isOn($0) ? $0 : nil } }
    private var open: (() -> Void)? { openAction(kind, opens: opens, model: model) }
    private var named: Bool { !settings.hideWidgetHeaders }
    private var active: Bool { (hovering || pulled) && !dashboard.editing }
    /// A short tile has no room for the sizes: its edge and its menu are enough.
    private var sizeable: Bool { named || size.tall }

    var body: some View {
        TileBody(kind: kind, size: size, model: model, dashboard: dashboard)
            .environment(\.tileNamed, named)
            .environment(\.tileOpen, dashboard.editing ? nil : open)
            .allowsHitTesting(!dashboard.editing)
            .padding(.horizontal, 11).padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(alignment: .topTrailing) {
                TileLogo(kind: kind, solid: dashboard.current.solid == true, faint: active && sizeable, size: size, weather: model.weather, media: model.media)
            }
            .background(TileSurface(fill: dashboard.current.solid == true ? kind.fillColor : nil, lit: active && open != nil))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay {
                if selected || targeted {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(targeted ? Color.white : Color.blue, style: StrokeStyle(lineWidth: 2, dash: targeted ? [6, 4] : []))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .onTapGesture {
                if dashboard.editing { dashboard.selection = .tile(index) } else { open?() }
            }
            .overlay(alignment: .topTrailing) {
                if dashboard.editing {
                    editBadges
                } else if sizeable {
                    SizeBar(chosen: dashboard.size(kind), shown: size, title: kind.title, sizes: Dashboard.sizes(kind), visible: active) { resize($0) }
                }
            }
            .overlay(alignment: .trailing) {
                if !dashboard.editing { EdgeGrip(size: size, chosen: dashboard.size(kind), visible: active, model: model, pulled: $pulled) { resize($0) } }
            }
            .modifier(Wobble(active: dashboard.editing && !selected && !targeted && !reduceMotion, seed: index))
            .scaleEffect(targeted ? 1.03 : 1)
            .animation(.easeOut(duration: 0.18), value: active)
            .animation(.spring(duration: 0.25), value: targeted)
            .onHover { hovering = $0 }
            .modifier(TileDrop(enabled: dashboard.editing, targeted: $targeted) { dashboard.drop($0, at: index) })
            .modifier(TileDrag(enabled: dashboard.editing, payload: "tile:" + kind.rawValue, kind: kind))
            .contextMenu {
                if !dashboard.editing {
                    TileExtras(kind: kind, dashboard: dashboard, focus: model.focus, runner: model.shortcuts)
                    SizeMenu(chosen: dashboard.size(kind), shown: size, sizes: Dashboard.sizes(kind)) { resize($0) }
                }
            }
            .help(dashboard.editing || open == nil ? "" : L("Apri \(kind.title)", "Open \(kind.title)"))
            .accessibilityAddTraits(dashboard.editing ? .isButton : [])
            .accessibilityHint(dashboard.editing ? L("Trascinala per spostarla, o toccala per cambiarla", "Drag it to move it, or tap it to change it") : "")
            .accessibilityValue([dashboard.size(kind).name, dashboard.size(kind).note(shown: size)].compactMap { $0 }.joined(separator: ". "))
            .accessibilityAdjustableAction { way in
                let step = dashboard.size(kind).step + (way == .increment ? 1 : -1)
                if TileSize.allCases.indices.contains(step) { resize(TileSize.allCases[step]) }
            }
    }

    private func resize(_ to: TileSize) { dashboard.resize(kind, to) }

    /// In Customize: the grip to drag the tile, and the button that takes it away.
    private var editBadges: some View {
        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                .frame(width: 18, height: 18)
            if dashboard.current.slots.count > Dashboard.minTiles {
                Button { dashboard.remove(kind) } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(Color.black.opacity(0.55), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PressStyle())
                .help(L("Togli \(kind.title)", "Remove \(kind.title)"))
                .accessibilityLabel(L("Togli \(kind.title)", "Remove \(kind.title)"))
            }
        }
        .padding(6)
    }
}

/// What opening a tile does: its section, or the app it shows.
@MainActor private func openAction(_ kind: WidgetKind, opens: Module?, model: Model) -> (() -> Void)? {
    if let opens { return { model.module = opens } }
    switch kind {
    case .weather: return { openApp("com.apple.weather") }
    case .nowPlaying: return { if model.media.track != nil { model.media.openPlayer() } }
    case .mail: return { model.mail.open() }
    case .timeMachine: return { model.backup.openSettings() }
    default: return nil
    }
}

/// The large icon, cut by the corner; it steps back when the button comes over it. The weather's follows the sky, and a cover needs none.
private struct TileLogo: View {
    let kind: WidgetKind
    let solid: Bool
    let faint: Bool
    let size: TileSize
    @ObservedObject var weather: Weather
    @ObservedObject var media: Media

    var body: some View {
        if kind != .nowPlaying || size != .medium || media.track == nil {
            Image(systemName: kind == .weather ? weather.now?.symbol ?? kind.icon : kind.icon).font(.system(size: 40, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(solid ? .white : kind.iconColor)
                .opacity(faint ? 0.07 : solid ? 0.22 : 0.32)
                .frame(width: 50, height: 50)
                .offset(x: 7, y: -7)
                .accessibilityHidden(true)
        }
    }
}

/// What a tile has only in the menu of the right click.
private struct TileExtras: View {
    let kind: WidgetKind
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var focus: FocusTimer
    @ObservedObject var runner: Shortcuts

    var body: some View {
        switch kind {
        case .pomodoro:
            if focus.state == .stopped {
                Picker(L("Durata", "Length"), selection: Binding(get: { focus.minutes }, set: { focus.choose($0) })) {
                    ForEach(FocusTimer.choices, id: \.self) { Text("\($0) min").tag($0) }
                }
                .pickerStyle(.inline)
            } else {
                Button(L("Azzera", "Reset")) { focus.reset() }
            }
            Divider()
        case .launcher:
            LauncherMenu(dashboard: dashboard, runner: runner)
            Divider()
        default:
            EmptyView()
        }
    }
}

/// Opens an app by its bundle identifier, if it is installed.
@MainActor private func openApp(_ bundle: String) {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
}

/// What can be dragged in Customize: a tile, or a tile of the catalogue. The payload says which and what.
struct TileDrag: ViewModifier {
    let enabled: Bool
    let payload: String
    let kind: WidgetKind

    func body(content: Content) -> some View {
        if enabled {
            content.draggable(payload) {
                Label(kind.title, systemImage: kind.icon).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10))
            }
        } else {
            content
        }
    }
}

/// Where a dragged tile can be let go in Customize.
private struct TileDrop: ViewModifier {
    let enabled: Bool
    @Binding var targeted: Bool
    let perform: (String) -> Bool

    func body(content: Content) -> some View {
        if enabled {
            content.dropDestination(for: String.self) { items, _ in
                items.first.map(perform) ?? false
            } isTargeted: { targeted = $0 }
        } else {
            content
        }
    }
}

/// The small rocking of the tiles while they can be changed.
private struct Wobble: ViewModifier {
    let active: Bool
    let seed: Int
    @State private var tilt = false

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(active ? (tilt ? 0.8 : -0.8) : 0))
            .onAppear { if active { start() } }
            .onChange(of: active) { _, on in
                if on {
                    start()
                } else {
                    var still = Transaction(animation: nil)
                    still.disablesAnimations = true
                    withTransaction(still) { tilt = false }
                }
            }
    }

    private func start() {
        tilt = false
        withAnimation(.easeInOut(duration: 0.15).repeatForever(autoreverses: true).delay(Double(seed % 4) * 0.04)) { tilt = true }
    }
}

/// The empty place for one more tile, in Customize: tap it and pick in the catalogue, or drop a tile on it.
private struct AddTile: View {
    @ObservedObject var dashboard: Dashboard
    @State private var targeted = false

    var body: some View {
        let on = dashboard.selection == .add || targeted
        Button { dashboard.selection = .add } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
                Text(L("Aggiungi o\ntrascina qui", "Add, or\ndrop a tile here")).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(on ? Color.white : Color.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(targeted ? 0.1 : 0.03), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(on ? Color.white : Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(PressStyle())
        .dropDestination(for: String.self) { items, _ in
            items.first.map { dashboard.drop($0, at: nil) } ?? false
        } isTargeted: { targeted = $0 }
        .accessibilityLabel(L("Aggiungi una tile", "Add a tile"))
    }
}
