import AppKit
import SwiftUI

// MARK: - Music

/// What is playing, with its cover and its buttons together; with nothing on, a button that starts a player.
struct MusicTile: View {
    @ObservedObject var media: Media
    let size: TileSize
    @Environment(\.tileNamed) private var named
    private let ink = WidgetKind.nowPlaying.fillColor

    var body: some View {
        if let track = media.track {
            switch size {
            case .small:
                TileRow(kind: .nowPlaying) {
                    HStack(spacing: 6) {
                        words(track, title: 12)
                        play(track, side: 24)
                    }
                }
                .help("\(track.title) · \(track.artist)")
            case .medium:
                HStack(spacing: 10) {
                    cover(named ? 50 : 32)
                    words(track, title: 13)
                    HStack(spacing: 7) {
                        previous(24)
                        play(track, side: 30)
                        next(24)
                    }
                }
                .frame(maxHeight: .infinity)
            default:
                HStack(spacing: 13) {
                    cover(named ? 108 : 88)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        Text(track.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.88)).lineLimit(1)
                        Spacer(minLength: 4)
                        HStack(spacing: 8) {
                            previous(28)
                            play(track, side: 38)
                            next(28)
                        }
                    }
                    .padding(.top, 4)
                    .frame(maxWidth: .infinity, maxHeight: named ? 108 : 88, alignment: .topLeading)
                }
                .frame(maxHeight: .infinity)
            }
        } else {
            let players = Media.installed
            TileRow(kind: .nowPlaying) {
                if media.starting {
                    Small(L("Avvio…", "Starting…"))
                } else if players.isEmpty {
                    Small(L("Niente in riproduzione", "Nothing playing"))
                } else {
                    HStack(spacing: 8) {
                        ForEach(Array(players.prefix(size == .small ? 1 : 2).enumerated()), id: \.element.bundle) { index, player in
                            Pill(title: player.name, symbol: "play.fill", main: index == 0, ink: ink) { media.start(player.bundle) }
                        }
                    }
                }
            }
        }
    }

    private func words(_ track: Track, title: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(track.title).font(.system(size: title, weight: .semibold)).lineLimit(1)
            if !track.artist.isEmpty { Text(track.artist).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cover(_ side: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: side * 0.12).fill(Color.white.opacity(0.16))
            if let picture = media.cover {
                Image(nsImage: picture).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.system(size: side * 0.4))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.12))
        .accessibilityHidden(true)
    }

    private func play(_ track: Track, side: CGFloat) -> some View {
        TileButton(symbol: track.playing ? "pause.fill" : "play.fill", help: track.playing ? L("Pausa", "Pause") : L("Riproduci", "Play"),
                   side: side, ink: ink) { media.command(.toggle) }
    }

    private func previous(_ side: CGFloat) -> some View { TileButton(symbol: "backward.fill", help: L("Precedente", "Previous"), side: side) { media.command(.previous) } }
    private func next(_ side: CGFloat) -> some View { TileButton(symbol: "forward.fill", help: L("Successivo", "Next"), side: side) { media.command(.next) } }
}

// MARK: - Focus

/// The focus timer: a click on a length starts it, and at the end the break is ready.
struct FocusTile: View {
    @ObservedObject var focus: FocusTimer
    @ObservedObject var health: Health
    let size: TileSize
    @Environment(\.tileNamed) private var named
    private let ink = WidgetKind.pomodoro.fillColor
    private var small: Bool { size == .small }

    var body: some View {
        switch focus.state {
        case .stopped:
            if let activity = health.activity {
                rest(activity.kind, until: activity.end)
            } else if small {
                TileRow(kind: .pomodoro) {
                    HStack(spacing: 6) {
                        Glance(value: focus.text)
                        Spacer(minLength: 0)
                        TileButton(symbol: "play.fill", help: L("Avvia", "Start"), ink: ink) { focus.toggle() }
                    }
                }
            } else {
                TileRow(kind: .pomodoro) {
                    HStack(spacing: 6) {
                        ForEach(FocusTimer.choices, id: \.self) { minutes in
                            Pill(title: minutes == 60 ? "60" : "\(minutes) min", main: minutes == focus.minutes, ink: ink) { focus.start(minutes) }
                                .accessibilityLabel(L("Avvia \(minutes) minuti", "Start \(minutes) minutes"))
                        }
                    }
                }
            }
        case .running:
            let until = timeText(focus.end)
            clock(title: small ? L("Fino alle \(until)", "Until \(until)") : L("Focus · fino alle \(until)", "Focus · until \(until)"), faint: false)
        case .paused:
            clock(title: small ? L("In pausa", "Paused") : L("Focus · in pausa", "Focus · paused"), faint: true)
        case .finished:
            TileRow(kind: .pomodoro, title: small ? L("Focus finito", "Focus done") : L("Focus finito · \(focus.minutes) min", "Focus done · \(focus.minutes) min")) {
                HStack(spacing: 8) {
                    Pill(title: small ? L("Pausa", "Break") : L("Pausa 3 min", "3 min break"), main: true, ink: ink) {
                        focus.reset()
                        health.start(.move)
                    }
                    if !small { Pill(title: L("Altri \(focus.minutes) min", "\(focus.minutes) min more")) { focus.start(focus.minutes) } }
                }
            }
        }
    }

    private func clock(title: String, faint: Bool) -> some View {
        TileRow(kind: .pomodoro, title: title) {
            HStack(spacing: 10) {
                Glance(value: focus.text).opacity(faint ? 0.65 : 1).fixedSize()
                if small { Spacer(minLength: 0) } else { ThinBar(share: focus.share).opacity(faint ? 0.65 : 1) }
                TileButton(symbol: faint ? "play.fill" : "pause.fill", help: faint ? L("Riprendi", "Resume") : L("Pausa", "Pause"), ink: ink) { focus.toggle() }
                if !small { TileButton(symbol: "arrow.counterclockwise", help: L("Azzera", "Reset")) { focus.reset() } }
            }
        }
    }

    /// The break taken from here, until it ends.
    private func rest(_ kind: Activity, until end: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = Int(max(end.timeIntervalSince(context.date), 0).rounded(.up))
            TileRow(kind: .pomodoro, title: small ? kind.title : L("Pausa", "Break") + " · " + kind.title) {
                HStack(spacing: 6) {
                    Glance(value: String(format: "%d:%02d", left / 60, left % 60))
                    Spacer(minLength: 0)
                    TileButton(symbol: "stop.fill", help: L("Ferma", "Stop")) { health.stop() }
                }
            }
        }
    }
}

// MARK: - Shelf

/// The files on the shelf, to drag out from the tile itself or to send. A file let go on the tile stays here.
struct ShelfTile: View {
    @ObservedObject var model: Model
    @ObservedObject var shelf: Shelf
    let size: TileSize
    @Environment(\.tileNamed) private var named
    @Environment(\.tileOpen) private var open
    @State private var targeted = false
    private let ink = WidgetKind.shelf.fillColor

    var body: some View {
        let dropping = targeted || model.dropTargeted
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Kept under the invitation: a file dragged out of here starts from it.
            .opacity(dropping ? 0 : 1)
            .overlay {
                if dropping {
                    Text(L("Lascia qui", "Drop here")).font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white, style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
                        .padding(.horizontal, -6).padding(.vertical, -5)
                }
            }
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in
                shelf.add(urls)
                return true
            } isTargeted: { targeted = $0 }
            .animation(.easeOut(duration: 0.15), value: dropping)
    }

    @ViewBuilder private var content: some View {
        let files = shelf.files
        if files.isEmpty {
            TileRow(kind: .shelf) {
                HStack(spacing: 6) {
                    Small(L("Trascina qui i file", "Drop files here"), lines: 1)
                    Spacer(minLength: 0)
                    if size != .small { Pill(title: L("Scegli…", "Choose…")) { shelf.choose() } }
                }
            }
        } else {
            switch size {
            case .small:
                TileRow(kind: .shelf) {
                    HStack(spacing: 9) {
                        ZStack {
                            if files.count > 1 { FileThumbnail(url: files[1], side: 26).rotationEffect(.degrees(9)).offset(x: 7) }
                            FileThumbnail(url: files[0], side: 26)
                        }
                        .frame(width: files.count > 1 ? 36 : 27, height: 27)
                        .overlay { FilesDrag(files: files, model: model) { open?() } }
                        .help(L("Trascina fuori tutti i file", "Drag all the files out"))
                        Glance(value: "\(files.count)", note: L("file", files.count == 1 ? "file" : "files"))
                    }
                }
            case .medium:
                TileRow(kind: .shelf) {
                    HStack(spacing: 6) {
                        ForEach(files.prefix(3), id: \.self) { ShelfFile(url: $0, side: named ? 31 : 28, named: false, shelf: shelf) }
                        if files.count > 3 { more(files.count - 3, side: named ? 31 : 28) }
                        Spacer(minLength: 0)
                        airdrop
                    }
                }
            default:
                VStack(alignment: .leading, spacing: 0) {
                    if named { TileHead(kind: .shelf).padding(.bottom, 7) }
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(files.prefix(files.count > 4 ? 3 : 4), id: \.self) { ShelfFile(url: $0, side: 43, named: named, shelf: shelf) }
                        if files.count > 4 { more(files.count - 3, side: 43) }
                        Spacer(minLength: 0)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        airdrop
                        Pill(title: "Mail") { shelf.share(.composeEmail, all: true) }
                        Pill(title: L("Copia", "Copy")) { shelf.copy(all: true) }
                        Pill(title: L("Svuota", "Clear")) { withAnimation(.spring(duration: 0.3)) { shelf.clear() } }
                    }
                }
            }
        }
    }

    private var airdrop: some View { Pill(title: "AirDrop", main: true, ink: ink) { shelf.share(.sendViaAirDrop, all: true) } }

    /// The files that do not fit: a click opens the section with all of them.
    private func more(_ count: Int, side: CGFloat) -> some View {
        Button { open?() } label: {
            Text("+\(count)").font(.system(size: 12, weight: .semibold))
                .frame(width: side, height: side)
                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(L("Altri \(count) file", "\(count) more files"))
    }
}

/// One file of the shelf: dragged out alone, with a cross to take it off under the pointer.
private struct ShelfFile: View {
    let url: URL
    let side: CGFloat
    let named: Bool
    let shelf: Shelf
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 3) {
            FileThumbnail(url: url, side: side)
                .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                .overlay(alignment: .topTrailing) {
                    if hovering {
                        Button { withAnimation(.spring(duration: 0.3)) { shelf.remove(url) } } label: {
                            Image(systemName: "xmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(WidgetKind.shelf.fillColor)
                                .frame(width: 16, height: 16).background(.white, in: Circle()).contentShape(Circle())
                        }
                        .buttonStyle(PressStyle())
                        .offset(x: 6, y: -5)
                        .accessibilityLabel(L("Togli \(url.lastPathComponent)", "Remove \(url.lastPathComponent)"))
                    }
                }
            if named { Text(url.deletingPathExtension().lastPathComponent).font(.system(size: 11)).lineLimit(1).truncationMode(.middle).frame(width: 56) }
        }
        .onHover { hovering = $0 }
        .help(url.lastPathComponent)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(url.lastPathComponent)
    }
}

/// Drags several files at once, which SwiftUI's own drag does not do; without a movement it is a click.
private struct FilesDrag: NSViewRepresentable {
    let files: [URL]
    let model: Model
    let click: () -> Void

    func makeNSView(context: Context) -> Source { Source() }
    func updateNSView(_ view: Source, context: Context) {
        view.files = files
        view.model = model
        view.click = click
    }

    final class Source: NSView, NSDraggingSource {
        var files: [URL] = []
        weak var model: Model?
        var click: () -> Void = {}
        private var start: NSPoint?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
        override func mouseUp(with event: NSEvent) {
            if start != nil { click() }
            start = nil
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 else { return }
            self.start = nil
            let items = files.enumerated().map { index, file in
                let item = NSDraggingItem(pasteboardWriter: file as NSURL)
                let shift = CGFloat(min(index, 4)) * 4
                item.setDraggingFrame(NSRect(x: shift, y: shift, width: 32, height: 32), contents: NSWorkspace.shared.icon(forFile: file.path))
                return item
            }
            guard !items.isEmpty else { return }
            // The pointer leaves the panel with the files: it stays open until they are let go.
            model?.pulling = true
            beginDraggingSession(with: items, event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { model?.pulling = false }
    }
}

// MARK: - Quick note

/// A line to write a note, or a reminder for today; then what was saved, with a way back, and the last notes.
struct NoteTile: View {
    @ObservedObject var model: Model
    @ObservedObject var notes: Notes
    let size: TileSize
    @Environment(\.tileNamed) private var named
    @FocusState private var focused: Bool
    @State private var saved: Saved?
    @State private var problem: String?
    @State private var hovered: UUID?
    private let ink = WidgetKind.note.fillColor

    private enum Saved: Equatable { case note(UUID), todo }

    var body: some View {
        if size.tall {
            VStack(alignment: .leading, spacing: 0) {
                if named { TileHead(kind: .note).padding(.bottom, 5) }
                entry.frame(height: 26)
                VStack(spacing: 0) {
                    ForEach(notes.all.sorted { $0.updated > $1.updated }.prefix(named ? 3 : 2)) { row($0) }
                }
                .padding(.top, 5)
                Spacer(minLength: 0)
            }
        } else {
            TileRow(kind: .note) { entry }
        }
    }

    @ViewBuilder private var entry: some View {
        if let saved {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                Text(saved == .todo ? L("In Da fare", "In To do") : size == .small ? L("Salvata", "Saved") : L("Nota salvata", "Note saved"))
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if size != .small, case .note(let id) = saved {
                    Pill(title: L("Annulla", "Undo"), low: true) {
                        // What was written goes back in the field.
                        model.draft = notes.body(id)
                        notes.delete(id)
                        self.saved = nil
                        focused = true
                    }
                }
            }
            .task(id: saved) {
                try? await Task.sleep(for: .seconds(size == .small ? 2 : 5))
                if !Task.isCancelled { self.saved = nil }
            }
        } else {
            HStack(spacing: 6) {
                TextField(L("Scrivi e Invio", "Type, Return"), text: Binding(get: { model.draft }, set: {
                    model.draft = $0
                    problem = nil
                }))
                .textFieldStyle(.plain).font(.system(size: 12))
                .focused($focused)
                .onSubmit { save() }
                .accessibilityLabel(L("Scrivi una nota", "Write a note"))
                if let problem = problem ?? notes.fileProblem?.text {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.orange)
                        .help(problem).accessibilityLabel(problem)
                }
                if size != .small, !model.draft.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button { todo() } label: {
                        Text(L("Da fare", "To do")).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink)
                            .padding(.horizontal, 8).frame(height: 18).background(.white, in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(PressStyle())
                    .help(problem ?? L("Aggiungi ai promemoria di oggi", "Add to today's reminders"))
                }
            }
            .padding(.leading, 8).padding(.trailing, 4).frame(height: 24)
            .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7).strokeBorder(problem != nil ? alertColor : .white.opacity(focused ? 0.7 : 0), lineWidth: 1.5)
            }
        }
    }

    private func row(_ note: Note) -> some View {
        HStack(spacing: 6) {
            Button {
                notes.selected = note.id
                if model.settings.isOn(.notes) { model.module = .notes }
            } label: {
                HStack(spacing: 0) {
                    Text(note.title.isEmpty ? L("Nuova nota", "New note") : note.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Apri la nota", "Open the note"))
            if hovered == note.id {
                Button(L("Copia", "Copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(note.body, forType: .string)
                }
                .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
            } else {
                Text(when(note.updated)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).fixedSize()
            }
        }
        .padding(.horizontal, 6).frame(height: 20)
        .background(Color.white.opacity(hovered == note.id ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 6))
        .padding(.horizontal, -6)
        .onHover { inside in
            if inside { hovered = note.id } else if hovered == note.id { hovered = nil }
        }
    }

    private func when(_ date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return L("ora", "now") }
        if Calendar.current.isDateInToday(date) { return timeText(date) }
        if Calendar.current.isDateInYesterday(date) { return L("ieri", "yesterday") }
        return Date().timeIntervalSince(date) < 6 * 86400 ? date.formatted(.dateTime.weekday(.abbreviated)) : date.formatted(.dateTime.day().month(.abbreviated))
    }

    private func save() {
        guard let id = notes.add(model.draft) else {
            // Not saved: the text stays in the field.
            if !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problem = notes.fileProblem?.text }
            return
        }
        model.draft = ""
        saved = .note(id)
    }

    /// The text stays in the field if Reminders refuses it.
    private func todo() {
        if model.tasks.add(model.draft, due: Date(), allDay: true) {
            model.draft = ""
            saved = .todo
        } else {
            problem = model.tasks.problem
        }
    }
}

// MARK: - Launcher

/// The shortcuts of the Shortcuts app: which there are, and how the last run of each went.
@MainActor
final class Shortcuts: ObservableObject {
    enum State { case running, done, failed }
    @Published private(set) var available: [String] = []
    @Published private(set) var states: [String: State] = [:]
    private var loaded = false

    func load() {
        guard !loaded else { return }
        loaded = true
        Task {
            available = await Task.detached {
                runTool("/usr/bin/shortcuts", ["list"]).output.split(separator: "\n").map(String.init).sorted()
            }.value
        }
    }

    func run(_ name: String) {
        guard states[name] != .running else { return }
        states[name] = .running
        Task {
            let ok = await Task.detached { runTool("/usr/bin/shortcuts", ["run", name], timeout: 600).status == 0 }.value
            states[name] = ok ? .done : .failed
            try? await Task.sleep(for: .seconds(ok ? 2 : 4))
            if states[name] != .running { states[name] = nil }
        }
    }
}

/// Apps, folders and documents to open, and the shortcuts to run. A dot marks the apps already open; an icon dragged on another takes its place.
struct LauncherTile: View {
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var runner: Shortcuts
    let size: TileSize
    @Environment(\.tileNamed) private var named
    /// The paths of the apps that are open.
    @State private var open: Set<String> = []
    private let ink = WidgetKind.launcher.fillColor

    var body: some View {
        let apps = dashboard.current.launcher, shortcuts = dashboard.current.shortcuts
        content(apps, shortcuts)
            .onAppear {
                mark(apps)
                runner.load()
            }
            .onChange(of: apps) { _, now in mark(now) }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in mark(dashboard.current.launcher) }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in mark(dashboard.current.launcher) }
    }

    @ViewBuilder private func content(_ apps: [String], _ shortcuts: [String]) -> some View {
        if apps.isEmpty, shortcuts.isEmpty {
            TileRow(kind: .launcher) { Pill(title: L("Aggiungi…", "Add…"), main: true, ink: ink) { dashboard.addToLauncher() } }
        } else {
            switch size {
            case .small:
                TileRow(kind: .launcher) {
                    if apps.isEmpty { chips(shortcuts) } else { icons(apps, side: 23, gap: 5) }
                }
            case .medium:
                TileRow(kind: .launcher) {
                    HStack(spacing: 10) {
                        if !apps.isEmpty { icons(apps, side: 26, gap: 7).frame(width: shortcuts.isEmpty ? nil : 126) }
                        if !shortcuts.isEmpty { chips(shortcuts) }
                    }
                }
            case .large:
                VStack(alignment: .leading, spacing: 0) {
                    if named { TileHead(kind: .launcher).padding(.bottom, 7) }
                    icons(apps, side: 36, gap: 2, cell: 48)
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        chips(shortcuts)
                        Spacer(minLength: 0)
                        add
                    }
                }
            case .extra:
                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 0) {
                        if named { TileHead(kind: .launcher) }
                        Spacer(minLength: 0)
                        icons(apps, side: 40, gap: 2, cell: 58)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 7) {
                        ColumnTitle(L("Comandi Rapidi", "Shortcuts"))
                        ZStack(alignment: .bottomTrailing) {
                            ScrollView(showsIndicators: false) {
                                Flow(gap: 6) { ForEach(shortcuts, id: \.self) { chip($0) } }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                            add
                        }
                    }
                    .frame(width: 215)
                }
            }
        }
    }

    /// - cell: the width of an app with its name; nil without names.
    private func icons(_ apps: [String], side: CGFloat, gap: CGFloat, cell: CGFloat? = nil) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: gap) {
                ForEach(apps, id: \.self) { path in
                    let name = FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
                    VStack(spacing: 2) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: side, height: side)
                        Circle().fill(.white).frame(width: 3.5, height: 3.5).opacity(open.contains(path) ? 1 : 0)
                        if let cell, named { Text(name).font(.system(size: 11)).lineLimit(1).frame(width: cell) }
                    }
                    .frame(width: cell)
                    .contentShape(Rectangle())
                    .onTapGesture { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                    .draggable("app:" + path) { Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: side, height: side) }
                    .dropDestination(for: String.self) { items, _ in
                        guard let item = items.first, item.hasPrefix("app:") else { return false }
                        dashboard.moveInLauncher(String(item.dropFirst(4)), to: path)
                        return true
                    }
                    .help(name)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                    .contextMenu {
                        Button(L("Togli \(name)", "Remove \(name)")) { dashboard.removeFromLauncher(path) }
                        Divider()
                        LauncherMenu(dashboard: dashboard, runner: runner)
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(height: side + 5.5 + (cell != nil && named ? 16 : 0))
    }

    private func chips(_ names: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { ForEach(names, id: \.self) { chip($0) } } }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func chip(_ name: String) -> some View {
        let state = runner.states[name]
        let short = name.count > 22 ? name.prefix(21) + "…" : name
        return Pill(title: state == .running ? L("In corso…", "Running…") : state == .failed ? L("Non riuscito", "Failed") : short,
                    symbol: state == .done ? "checkmark" : state == nil ? "bolt.fill" : nil, main: state != nil, ink: ink) { runner.run(name) }
            .help(name)
            .accessibilityLabel(name)
            .contextMenu {
                Button(L("Togli \(name)", "Remove \(name)")) { dashboard.current.shortcuts.removeAll { $0 == name } }
                Divider()
                LauncherMenu(dashboard: dashboard, runner: runner)
            }
    }

    private var add: some View {
        Menu { LauncherMenu(dashboard: dashboard, runner: runner) } label: {
            Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(RGB(0x6a76cf).color, in: RoundedRectangle(cornerRadius: 7))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(L("Aggiungi al lanciatore", "Add to the launcher"))
        .accessibilityLabel(L("Aggiungi al lanciatore", "Add to the launcher"))
    }

    private func mark(_ paths: [String]) {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        open = Set(paths.filter { path in Bundle(path: path)?.bundleIdentifier.map(running.contains) ?? false })
    }
}

/// What can be added to the launcher, from its button or with the right click.
struct LauncherMenu: View {
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var runner: Shortcuts

    var body: some View {
        Button(L("Aggiungi app, cartella o documento…", "Add an app, folder or document…")) { dashboard.addToLauncher() }
        Menu(L("Aggiungi Comando Rapido", "Add a shortcut")) {
            let left = runner.available.filter { !dashboard.current.shortcuts.contains($0) }
            if left.isEmpty { Text(L("Nessun altro comando rapido", "No other shortcuts")) }
            ForEach(left, id: \.self) { name in Button(name) { dashboard.current.shortcuts.append(name) } }
        }
    }
}

/// Views one after the other, on as many lines as they need.
struct Flow: Layout {
    var gap: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, place(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + gap
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + gap
            line = max(line, size.height)
            widest = max(widest, x - gap)
        }
        return (points, CGSize(width: widest, height: y + line))
    }
}

// MARK: - Quick actions

/// Keep awake, microphone, sleep timer, dark theme and display off. White means on.
struct QuickActionsTile: View {
    @ObservedObject var actions: QuickActions
    @ObservedObject var settings: Settings
    let size: TileSize
    @Environment(\.tileNamed) private var named
    /// In a large tile the length is chosen inside it.
    @State private var choosing: Choice?
    @State private var ending = QuickActions.Ending.sleep
    private let ink = WidgetKind.quickActions.fillColor

    private enum Choice { case awake, timer }

    private struct Act: Identifiable {
        let id: String
        let symbol: String
        let short: String
        let name: String
        let state: String
        let on: Bool
        /// Nil for those that ask how long first.
        var choice: Choice?
        let run: () -> Void
    }

    private var acts: [Act] {
        let awake = actions.awakeUntil.map { L("fino alle ", "until ") + timeText($0) } ?? (actions.awake ? L("acceso", "on") : L("spento", "off"))
        let stop = actions.timerEnd.map { (actions.ending == .sleep ? L("stop alle ", "sleep at ") : L("spegne alle ", "off at ")) + timeText($0) }
        var list = [
            Act(id: "awake", symbol: "cup.and.saucer.fill", short: L("Sveglio", "Awake"), name: L("Sveglio", "Keep awake"), state: awake, on: actions.awake,
                choice: actions.awake ? nil : .awake) { actions.sleepAgain() },
            Act(id: "mic", symbol: actions.muted ? "mic.slash.fill" : "mic.fill", short: L("Microfono", "Mic"), name: L("Microfono", "Microphone"),
                state: actions.muted ? L("spento", "muted") : L("acceso", "on"), on: actions.muted) { actions.toggleMicrophone() },
            Act(id: "timer", symbol: "moon.zzz.fill", short: "Timer", name: L("Timer di stop", "Sleep timer"), state: stop ?? L("spento", "off"),
                on: stop != nil, choice: stop == nil ? .timer : nil) { actions.cancelTimer() },
        ]
        if size != .small {
            list.append(Act(id: "dark", symbol: "circle.lefthalf.filled", short: L("Tema", "Theme"), name: L("Tema scuro", "Dark theme"),
                            state: actions.dark ? L("acceso", "on") : L("spento", "off"), on: actions.dark) { actions.toggleDark() })
        }
        list.append(Act(id: "display", symbol: "display", short: L("Schermo", "Display"), name: L("Spegni schermo", "Display off"),
                        state: L("subito", "right away"), on: false) { actions.displayOff() })
        return list
    }

    var body: some View {
        switch size {
        case .small:
            TileRow(kind: .quickActions) {
                HStack(spacing: 4) { ForEach(acts) { round($0, side: 24) } }
            }
            .help(actions.problem ?? "")
        case .medium:
            VStack(alignment: .leading, spacing: 0) {
                if named { TileHead(kind: .quickActions, title: actions.problem) }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    ForEach(acts) { act in
                        VStack(spacing: 1) {
                            round(act, side: 24)
                            Text(act.short).font(.system(size: 10, weight: .medium)).lineLimit(1).fixedSize().frame(height: 11).accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.bottom, -4)
        default:
            VStack(alignment: .leading, spacing: 6) {
                if named { TileHead(kind: .quickActions, title: actions.problem) }
                if let choosing { choice(choosing) } else { cards }
            }
            .onDisappear { choosing = nil }
        }
    }

    @ViewBuilder private func round(_ act: Act, side: CGFloat) -> some View {
        if let choice = act.choice {
            Menu { lengths(choice) } label: { circle(act, side: side) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help(act.name).accessibilityLabel(act.name).accessibilityValue(act.state)
        } else {
            Button(action: act.run) { circle(act, side: side) }
                .buttonStyle(PressStyle())
                .help(act.id == "display" ? act.name : "\(act.name): \(act.state)").accessibilityLabel(act.name).accessibilityValue(act.state)
                .accessibilityAddTraits(act.on ? .isSelected : [])
        }
    }

    private func circle(_ act: Act, side: CGFloat) -> some View {
        Image(systemName: act.symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(act.on ? ink : .white)
            .frame(width: side, height: side)
            .background(Color.white.opacity(act.on ? 1 : 0.22), in: Circle())
            .contentShape(Circle())
    }

    @ViewBuilder private func lengths(_ choice: Choice) -> some View {
        switch choice {
        case .awake:
            Section(L("Mantieni sveglio per", "Keep awake for")) {
                ForEach(awakeChoices, id: \.title) { item in Button(item.title) { actions.keepAwake(until: item.end) } }
            }
        case .timer:
            Section(L("Stop dopo", "Sleep after")) {
                ForEach([15, 30, 60, 90, 120], id: \.self) { minutes in Button("\(minutes) min") { actions.startTimer(minutes: minutes, .sleep) } }
            }
            Section(L("Spegni dopo", "Shut down after")) {
                ForEach([15, 30, 60, 90, 120], id: \.self) { minutes in Button("\(minutes) min") { actions.startTimer(minutes: minutes, .shutDown) } }
            }
        }
    }

    /// An hour, two, until the end of the workday while it lasts, or for good.
    private var awakeChoices: [(title: String, end: Date?)] {
        let now = Date()
        var list: [(title: String, end: Date?)] = [(L("1 ora", "1 hour"), now.addingTimeInterval(3600)), (L("2 ore", "2 hours"), now.addingTimeInterval(7200))]
        let evening = Calendar.current.startOfDay(for: now).addingTimeInterval(Double(settings.workEnd) * 3600)
        if evening.timeIntervalSince(now) > 600 { list.append((L("Fino alle ", "Until ") + timeText(evening), evening)) }
        else { list.append((L("4 ore", "4 hours"), now.addingTimeInterval(14400))) }
        return list + [(L("Sempre", "Always"), nil)]
    }

    private var cards: some View {
        let list = acts
        return VStack(spacing: 6) {
            HStack(spacing: 6) { card(list[0]); card(list[1]) }
            HStack(spacing: 6) { card(list[2]); card(list[3]) }
            card(list[4])
        }
    }

    private func card(_ act: Act) -> some View {
        Button { if let choice = act.choice { choosing = choice } else { act.run() } } label: {
            HStack(spacing: 9) {
                Image(systemName: act.symbol).font(.system(size: 13, weight: .medium)).frame(width: 18)
                VStack(alignment: .leading, spacing: 0) {
                    Text(act.name).font(.system(size: 12, weight: .semibold))
                    if named { Text(act.state).font(.system(size: 11)).opacity(0.88) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(act.on ? ink : .white)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(act.on ? 1 : 0.15), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore).accessibilityLabel(act.name).accessibilityValue(act.state)
        .accessibilityAddTraits(act.on ? [.isButton, .isSelected] : .isButton)
    }

    private func choice(_ what: Choice) -> some View {
        let options: [(title: String, run: () -> Void)] = what == .awake
            ? awakeChoices.map { item in (item.title, { actions.keepAwake(until: item.end) }) }
            : [15, 30, 60, 120].map { minutes in ("\(minutes) min", { actions.startTimer(minutes: minutes, ending) }) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if what == .awake {
                    Text(L("Mantieni sveglio per…", "Keep awake for…")).font(.system(size: 14, weight: .semibold))
                } else {
                    Pill(title: L("Stop tra…", "Sleep in…"), main: ending == .sleep, ink: ink, low: true) { ending = .sleep }
                    Pill(title: L("Spegni tra…", "Shut down in…"), main: ending == .shutDown, ink: ink, low: true) { ending = .shutDown }
                }
                Spacer(minLength: 0)
                Button { choosing = nil } label: { Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).frame(width: 20, height: 20).contentShape(Rectangle()) }
                    .buttonStyle(PressStyle()).help(L("Indietro", "Back")).accessibilityLabel(L("Indietro", "Back"))
            }
            .frame(height: 22)
            ForEach([0, 2], id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(row..<row + 2, id: \.self) { index in
                        Button {
                            options[index].run()
                            choosing = nil
                        } label: {
                            Text(options[index].title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.white.opacity(0.2), in: Capsule()).contentShape(Capsule())
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
        }
    }
}
