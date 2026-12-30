import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

extension Clip {
    var paths: [String] { kind == .files ? text.split(separator: "\n").map(String.init) : [] }

    /// One line for the list.
    var title: String {
        switch kind {
        case .text:
            let line = text.split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) } ?? ""
            return String(line.trimmingCharacters(in: .whitespaces).prefix(160))
        case .image: return L("Immagine ", "Image ") + text
        case .files:
            let name = paths.first.map { ($0 as NSString).lastPathComponent } ?? ""
            return count > 1 ? L("\(name) e altri \(count - 1)", "\(name) and \(count - 1) more") : name
        }
    }

    var icon: String {
        switch kind {
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .files: return count > 1 ? "doc.on.doc" : "doc"
        }
    }

    var measure: String {
        switch kind {
        case .text: return count == 1 ? L("1 carattere", "1 character") : L("\(count) caratteri", "\(count) characters")
        case .image: return ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
        case .files: return count == 1 ? "1 file" : L("\(count) file", "\(count) files")
        }
    }
}

/// The clipboard history: watches what is copied in any app and puts it back on request.
@MainActor
final class Clipboard: ObservableObject {
    static let shortcut = "⌃⌥V"
    /// Bigger texts and images are left out of the history.
    nonisolated private static let maxBytes = 50_000_000

    @Published private(set) var history: ClipHistory
    @Published var query = "" { didSet { if query != oldValue { selected = nil } } }
    @Published var selected: UUID?
    /// Asks the view to put the cursor in the search field.
    @Published var wantsFocus = false
    /// Just put back on the clipboard, for the moment the confirmation stays on screen.
    @Published private(set) var confirmed: UUID?
    @Published private(set) var problem: String?
    @Published private(set) var fileProblem: FileProblem?
    /// Asking whether to clear the history.
    @Published var clearing = false
    /// macOS is set to refuse, or to ask every time, when an app reads what others copied.
    @Published private(set) var restricted = false
    /// Closes the panel; with true, then pastes in the app in front.
    var onFinish: ((_ paste: Bool) -> Void)?
    /// Opened with the shortcut: choosing an entry closes the panel.
    private(set) var fromShortcut = false

    let store: ClipStore
    private let settings: Settings
    private let board: NSPasteboard
    private let front: () -> String?
    /// The app in front at the turn before: whoever copies and changes app at once is still found.
    private var before: String?
    private var seen: Int
    private var wasOff = false
    private var nextTrim = Date.distantPast
    private var clears = 0
    private var timer: Timer?
    /// What the timer was set for.
    private var pace: (on: Bool, end: Date?)?
    private var limitWatch: AnyCancellable?
    private var paceWatch: AnyCancellable?
    private var fading: Task<Void, Never>?

    init(settings: Settings, folder: URL = supportFolder.appendingPathComponent("NotchDeck/Clipboard"), board: NSPasteboard = .general,
         front: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }) {
        self.settings = settings
        self.board = board
        self.front = front
        let store = ClipStore(folder: folder)
        self.store = store
        history = ClipHistory(store.load().map { clip in
            var clip = clip
            if clip.bytes == nil { clip.bytes = store.size(clip.id) }
            return clip
        }, limit: settings.clipLimit)
        seen = board.changeCount
        fileProblem = store.problem
        store.onSave = { [weak self] problem in
            MainActor.assumeIsolated { if self?.fileProblem != problem { self?.fileProblem = problem } }
        }
        // The first time at once: what expired while the app was closed goes now.
        limitWatch = settings.$clipLimit.combineLatest(settings.$clipDays, settings.$clipMegabytes).sink { [weak self] limit, days, megabytes in
            guard let self else { return }
            let dropped = history.setLimit(limit, days: days, bytes: megabytes * 1_000_000)
            if !dropped.isEmpty { store.save(history.clips, dropping: dropped) }
        }
        setPace()
        // After the change, which is announced before it happens.
        paceWatch = settings.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.setPace() }
    }

    /// macOS does not announce a copy: comparing a counter twice a second is the only way.
    /// While nothing is recorded, once a minute is enough for what expires, and the end of a pause has its own time.
    private func setPace() {
        let on = settings.isOn(.clipboard) && !settings.clipOff
        let end = on ? nil : settings.clipPauseEnd
        guard pace?.on != on || pace?.end != end else { return }
        // At once, so nothing copied from here on is taken for what came before, or the other way round.
        if pace != nil { check() }
        pace = (on, end)
        timer?.invalidate()
        let interval = on ? 0.5 : 60
        let timer = Timer(fire: min(end ?? .distantFuture, Date().addingTimeInterval(interval)), interval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = on ? 0.1 : 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    var results: [Clip] { history.matching(query) }

    func retrySave() { store.save(history.clips) }

    func dismissFileProblem() {
        store.dismissProblem()
        fileProblem = nil
    }

    // MARK: Watching

    func check(at now: Date = Date()) {
        if now >= nextTrim {
            nextTrim = now.addingTimeInterval(60)
            let dropped = history.trim(at: now)
            if !dropped.isEmpty { store.save(history.clips, dropping: dropped) }
        }
        if let end = settings.clipPauseEnd, now >= end { settings.resumeClips() }
        let apps = [front(), before]
        before = apps[0]
        // What is copied while paused or turned off is skipped for good, not picked up later: the first turn after it still skips.
        let off = !settings.isOn(.clipboard) || settings.clipOff
        if off || wasOff {
            wasOff = off
            seen = board.changeCount
            return
        }
        guard board.changeCount != seen else { return }
        // Emptied, with the new content still on its way: look again at the next turn.
        guard let types = board.types, !types.isEmpty else { return }
        seen = board.changeCount
        guard !ClipHistory.isPrivate(types.map(\.rawValue)) else { return }
        // Some apps write their own name on the copy (nspasteboard.org).
        let sources = apps + [board.string(forType: .init("org.nspasteboard.source"))]
        guard !sources.contains(where: { $0.map(settings.clipExcluded.contains) ?? false }) else { return }
        refreshAccess()
        read(types, from: apps[0])
    }

    private func read(_ types: [NSPasteboard.PasteboardType], from app: String?) {
        // Files first: Finder also adds their names as text and their icon as an image.
        if types.contains(.fileURL), let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            let data = Data(urls.map(\.path).joined(separator: "\n").utf8)
            add(.files, text: String(decoding: data, as: UTF8.self), digest: data, count: urls.count, app: app, content: [ClipPart.files: data])
        } else if let text = board.string(forType: .string), !text.allSatisfy(\.isWhitespace) {
            let data = Data(text.utf8)
            guard data.count <= Self.maxBytes else { return }
            var content = [NSPasteboard.PasteboardType.string.rawValue: data]
            for type in [NSPasteboard.PasteboardType.rtf, .html] where types.contains(type) {
                if let rich = board.data(forType: type), rich.count <= Self.maxBytes { content[type.rawValue] = rich }
            }
            add(.text, text: String(text.prefix(ClipHistory.textLimit)), digest: data, count: text.count, app: app, content: content)
        } else if let image = board.data(forType: .png) ?? board.data(forType: .tiff) {
            let clears = clears
            Task { [weak self] in
                // Screenshots arrive as uncompressed TIFF, tens of megabytes each: kept as PNG.
                guard let (png, width, height) = await Task.detached(operation: { Self.png(image) }).value else { return }
                // Cleared or turned off meanwhile: it must not come back.
                guard let self, self.clears == clears, settings.isOn(.clipboard) else { return }
                add(.image, text: "\(width)×\(height)", digest: png, count: png.count, app: app, content: [NSPasteboard.PasteboardType.png.rawValue: png])
            }
        }
    }

    nonisolated private static func png(_ data: Data) -> (Data, Int, Int)? {
        guard let image = NSBitmapImageRep(data: data), let png = image.representation(using: .png, properties: [:]),
              png.count <= maxBytes else { return nil }
        return (png, image.pixelsWide, image.pixelsHigh)
    }

    private func add(_ kind: ClipKind, text: String, digest: Data, count: Int, app: String?, content: [String: Data]) {
        let clip = Clip(kind: kind, text: text, digest: Clip.digest(digest), app: app, count: count,
                        bytes: content.values.reduce(0) { $0 + $1.count })
        let dropped = history.add(clip)
        store.save(history.clips, adding: content, for: clip.id, dropping: dropped)
    }

    func refreshAccess() {
        #if compiler(>=6.2)
        if #available(macOS 15.4, *) {
            let value = board.accessBehavior == .alwaysDeny || board.accessBehavior == .ask
            if value != restricted { restricted = value }
        }
        #endif
    }

    // MARK: Using

    /// Opened with the shortcut, ready to search.
    func show() {
        fromShortcut = true
        selected = nil
        wantsFocus = true
    }

    /// The panel closed: next time it starts from the newest entry.
    func reset() {
        fromShortcut = false
        wantsFocus = false
        clearing = false
        problem = nil
        if !query.isEmpty { query = "" }
        selected = nil
    }

    func dismiss() {
        if query.isEmpty { onFinish?(false) } else { query = "" }
    }

    func move(_ step: Int) {
        let clips = results
        guard !clips.isEmpty else { return }
        let index = clips.firstIndex { $0.id == selected } ?? 0
        selected = clips[min(max(index + step, 0), clips.count - 1)].id
    }

    /// Puts an entry back on the clipboard, and pastes it if Settings asks.
    func choose(_ clip: Clip, plain: Bool = false) {
        guard put(clip, plain: plain) else { return }
        problem = nil
        if settings.clipPaste, CGPreflightPostEventAccess() {
            onFinish?(true)
        } else if fromShortcut {
            onFinish?(false)
        } else {
            confirmed = clip.id
            fading?.cancel()
            fading = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled else { return }
                self?.confirmed = nil
            }
        }
    }

    private func put(_ clip: Clip, plain: Bool) -> Bool {
        guard let content = store.content(clip.id) else {
            problem = L("Il contenuto non è più sul disco", "The content is no longer on disk")
            return false
        }
        let objects: [NSPasteboardWriting]
        if clip.kind == .files {
            let paths = String(decoding: content[ClipPart.files] ?? Data(), as: UTF8.self).split(separator: "\n").map(String.init)
            let urls = paths.filter { FileManager.default.fileExists(atPath: $0) }.map { NSURL(fileURLWithPath: $0) }
            guard !urls.isEmpty else {
                problem = L("I file sono stati spostati o eliminati", "The files were moved or deleted")
                return false
            }
            objects = urls
        } else {
            let item = NSPasteboardItem()
            for (type, data) in content where !plain || type == NSPasteboard.PasteboardType.string.rawValue {
                item.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            objects = [item]
        }
        board.clearContents()
        guard board.writeObjects(objects) else {
            problem = L("macOS non ha accettato la copia", "macOS did not accept the copy")
            return false
        }
        // Our own copy: moved to the top here, so it keeps the app it came from.
        seen = board.changeCount
        history.touch(clip.id)
        store.save(history.clips)
        return true
    }

    func togglePin(_ clip: Clip) {
        let dropped = history.togglePin(clip.id)
        store.save(history.clips, dropping: dropped)
    }

    func delete(_ clip: Clip) {
        // The next one takes its place, so several can go one after another.
        let clips = results
        if let index = clips.firstIndex(where: { $0.id == clip.id }) {
            selected = index + 1 < clips.count ? clips[index + 1].id : index > 0 ? clips[index - 1].id : nil
        }
        history.remove(clip.id)
        store.save(history.clips, dropping: [clip.id])
    }

    func clear() {
        clears += 1
        let dropped = history.clear()
        selected = nil
        store.save(history.clips, dropping: dropped)
    }

    /// ⌘V in the app in front. Needs the Accessibility permission.
    // shortcut: the V key by position, as on QWERTY keyboards (Italian included); look the key up in the layout if someone uses Dvorak.
    static func paste() {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }
}

/// Name and icon of the app something was copied from.
@MainActor
private enum SourceApp {
    private static var known: [String: (name: String, icon: NSImage)] = [:]

    static func find(_ id: String?) -> (name: String, icon: NSImage)? {
        guard let id else { return nil }
        if let app = known[id] { return app }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let app = (url.deletingPathExtension().lastPathComponent, NSWorkspace.shared.icon(forFile: url.path))
        known[id] = app
        return app
    }
}

struct ClipboardView: View {
    @ObservedObject var clipboard: Clipboard
    @ObservedObject var settings: Settings
    @ObservedObject var capture: Capture
    @FocusState private var searching: Bool
    /// Where the pointer was at the last key press: a row that scrolls under a still pointer is not a choice.
    @State private var pointer = NSPoint.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let color = Module.clipboard.color

    var body: some View {
        let clips = clipboard.results
        let current = clips.first { $0.id == clipboard.selected } ?? clips.first
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.clipboard.title, detail: L("\(clipboard.history.clips.count) elementi", "\(clipboard.history.clips.count) items")) {
                search
                if settings.clipOff {
                    IconButton(symbol: "play.fill", help: L("Riprendi a registrare", "Resume recording")) { settings.resumeClips() }
                } else {
                    Menu {
                        ForEach([5, 15, 60], id: \.self) { minutes in
                            Button(L("Per \(minutes) minuti", "For \(minutes) minutes")) { settings.clipPauseEnd = Date().addingTimeInterval(Double(minutes) * 60) }
                        }
                        Button(L("Finché non riprendo", "Until I resume")) { settings.clipPaused = true }
                    } label: {
                        Image(systemName: "pause.fill").font(.system(size: 12, weight: .semibold))
                            .frame(width: 26, height: 26).background(Color.white.opacity(0.1), in: Circle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help(L("Metti in pausa", "Pause recording")).accessibilityLabel(L("Metti in pausa", "Pause recording"))
                }
                IconButton(symbol: "trash", help: L("Svuota la cronologia", "Clear the history")) { clipboard.clearing = true }
                    .disabled(!clipboard.history.clips.contains { !$0.pinned })
            }
            banner(current)
            if let current {
                HStack(alignment: .top, spacing: 12) {
                    list(clips, current: current)
                    ClipPreview(clip: current, clipboard: clipboard, color: color)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: Module.clipboard.icon).font(.system(size: 26)).foregroundStyle(color)
                    Muted(clipboard.query.isEmpty ? L("Quello che copi in qualsiasi app compare qui", "What you copy in any app shows up here")
                          : L("Nessun risultato", "No results"))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .frame(height: 300, alignment: .top)
        .background { digits(clips) }
        .onAppear {
            clipboard.refreshAccess()
            takeFocus()
        }
        .onChange(of: clipboard.wantsFocus) { _, _ in takeFocus() }
    }

    private func takeFocus() {
        guard clipboard.wantsFocus else { return }
        // Next turn of the run loop: the field is not in the window yet when it appears.
        DispatchQueue.main.async {
            searching = true
            clipboard.wantsFocus = false
        }
    }

    private var search: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            TextField(L("Cerca", "Search"), text: $clipboard.query)
                .textFieldStyle(.plain).font(.system(size: 12)).tint(color)
                .focused($searching)
                .onKeyPress(.downArrow) { step(1) }
                .onKeyPress(.upArrow) { step(-1) }
                .onKeyPress(keys: [.return], phases: .down) { press in
                    guard press.modifiers.contains(.option) else { return .ignored }
                    chooseCurrent(plain: true)
                    return .handled
                }
                .onSubmit { chooseCurrent() }
                .onExitCommand { clipboard.dismiss() }
        }
        .padding(.horizontal, 10).frame(width: 220, height: 26)
        .background(Color.white.opacity(0.09), in: Capsule())
    }

    private func step(_ value: Int) -> KeyPress.Result {
        pointer = NSEvent.mouseLocation
        clipboard.move(value)
        return .handled
    }

    private func chooseCurrent(plain: Bool = false) {
        let clips = clipboard.results
        guard let clip = clips.first(where: { $0.id == clipboard.selected }) ?? clips.first else { return }
        clipboard.choose(clip, plain: plain)
    }

    /// ⌘1 to ⌘9 choose the first entries. Out of the list, which builds only the rows on screen; the quick tip has its own ⌘1 to ⌘3.
    @ViewBuilder private func digits(_ clips: [Clip]) -> some View {
        if !capture.open {
            ForEach(Array(clips.prefix(9).enumerated()), id: \.offset) { index, clip in
                Button("") { clipboard.choose(clip) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            .buttonStyle(.plain).opacity(0).accessibilityHidden(true)
        }
    }

    private func list(_ clips: [Clip], current: Clip) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(clips.enumerated()), id: \.element.id) { index, clip in
                        ClipRow(clip: clip, settings: settings, index: index, selected: clip.id == current.id, confirmed: clip.id == clipboard.confirmed,
                                clipboard: clipboard, color: color)
                            .onHover { inside in
                                if inside, NSEvent.mouseLocation != pointer { clipboard.selected = clip.id }
                            }
                    }
                }
                .animation(reduceMotion ? nil : .spring(duration: 0.3), value: clips.map(\.id))
            }
            .frame(width: 370)
            .onChange(of: clipboard.selected) { _, id in
                // Only for the keyboard: under the pointer the row is already on screen.
                if let id, NSEvent.mouseLocation == pointer { scroll.scrollTo(id) }
            }
        }
    }

    @ViewBuilder private func banner(_ current: Clip?) -> some View {
        if clipboard.clearing {
            BannerSlot(key: "clear") {
                BannerCard(icon: "trash", color: .red, title: L("Svuotare la cronologia?", "Clear the history?"),
                           detail: L("Gli elementi fissati restano", "Pinned entries stay")) {
                    Chip(title: L("Annulla", "Cancel")) { clipboard.clearing = false }
                    Chip(title: L("Svuota", "Clear"), color: .red) {
                        clipboard.clear()
                        clipboard.clearing = false
                    }
                }
            }
        } else if let problem = clipboard.fileProblem {
            FileProblemBanner(problem: problem, retry: clipboard.retrySave, dismiss: clipboard.dismissFileProblem)
        } else if let problem = clipboard.problem {
            BannerSlot(key: "problem") {
                BannerCard(icon: "exclamationmark.triangle", color: .orange, title: L("Copia non riuscita", "Copy failed"), detail: problem) {}
            }
        } else if clipboard.restricted {
            BannerSlot(key: "restricted") {
                BannerCard(icon: "lock.trianglebadge.exclamationmark", color: .orange,
                           title: L("macOS limita la lettura della clipboard", "macOS limits reading the clipboard"),
                           detail: L("Consentila a NotchDeck in Privacy e sicurezza", "Allow it for NotchDeck in Privacy & Security")) {
                    Chip(title: L("Consenti", "Allow")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")!)
                    }
                }
            }
        } else if settings.clipOff {
            BannerSlot(key: "paused") {
                BannerCard(icon: "pause.fill", color: color, dashed: true, title: settings.clipPauseEnd.map { L("In pausa fino alle \(timeText($0))", "Paused until \(timeText($0))") } ?? L("In pausa", "Paused"),
                           detail: L("Quello che copi adesso non viene registrato", "What you copy now is not recorded")) {
                    Chip(title: L("Riprendi", "Resume"), color: color.opacity(0.35)) { settings.resumeClips() }
                }
            }
        } else if let current {
            let app = SourceApp.find(current.app)?.name
            BannerSlot(key: "clip") {
                BannerCard(icon: current.icon, color: color,
                           title: app.map { L("Copiato da \($0)", "Copied from \($0)") } ?? L("Copiato", "Copied"),
                           detail: current.copied.formatted(.relative(presentation: .named)) + " · " + current.measure) {
                    Muted(settings.clipPaste ? L("⏎ incolla", "⏎ pastes") : L("⏎ copia", "⏎ copies"))
                }
            }
        } else {
            BannerSlot(key: "empty") {
                BannerCard(icon: Module.clipboard.icon, color: color, title: L("Cronologia della clipboard", "Clipboard history"),
                           detail: L("\(Clipboard.shortcut) la apre da qualsiasi app", "\(Clipboard.shortcut) opens it from any app")) {}
            }
        }
    }
}

/// An entry of the list: the app it came from, its first line, and the key that picks it.
private struct ClipRow: View {
    let clip: Clip
    let settings: Settings
    let index: Int
    let selected: Bool
    let confirmed: Bool
    let clipboard: Clipboard
    let color: Color

    var body: some View {
        Button { clipboard.choose(clip, plain: NSEvent.modifierFlags.contains(.option)) } label: {
            HStack(spacing: 9) {
                Group {
                    if clip.kind == .image {
                        ClipImage(id: clip.id, store: clipboard.store, side: 64, fill: true).clipShape(RoundedRectangle(cornerRadius: 5))
                    } else if let app = SourceApp.find(clip.app) {
                        Image(nsImage: app.icon).resizable()
                    } else {
                        Image(systemName: clip.icon).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 20, height: 20)
                Text(clip.title).font(.system(size: 12, weight: selected ? .semibold : .regular)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if confirmed {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(color).transition(.scale.combined(with: .opacity))
                } else {
                    if clip.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(color) }
                    if index < 9 { Text("⌘\(index + 1)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary) }
                }
            }
            .padding(.horizontal, 9).frame(height: 32)
            .background(selected ? color.opacity(0.2) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(PressStyle())
        .animation(.spring(duration: 0.25), value: confirmed)
        .accessibilityLabel(clip.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button(L("Copia", "Copy")) { clipboard.choose(clip) }
            if clip.kind == .text { Button(L("Copia senza formattazione", "Copy without formatting")) { clipboard.choose(clip, plain: true) } }
            Button(clip.pinned ? L("Togli dai fissati", "Unpin") : L("Fissa in alto", "Pin to the top")) { clipboard.togglePin(clip) }
            Divider()
            if let id = clip.app, let app = SourceApp.find(id), !settings.clipExcluded.contains(id) {
                Button(L("Non registrare più da \(app.name)", "Stop recording from \(app.name)")) { settings.clipExcluded.append(id) }
            }
            Button(L("Elimina", "Delete"), role: .destructive) { clipboard.delete(clip) }
        }
    }
}

/// The chosen entry in full, with what can be done with it.
private struct ClipPreview: View {
    let clip: Clip
    let clipboard: Clipboard
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: 6) {
                Chip(title: L("Copia", "Copy"), color: color.opacity(0.35)) { clipboard.choose(clip) }
                if clip.kind == .text {
                    IconButton(symbol: "textformat", help: L("Copia senza formattazione (⌥⏎)", "Copy without formatting (⌥⏎)")) { clipboard.choose(clip, plain: true) }
                }
                Spacer(minLength: 0)
                IconButton(symbol: clip.pinned ? "pin.slash" : "pin", help: clip.pinned ? L("Togli dai fissati", "Unpin") : L("Fissa in alto", "Pin to the top")) {
                    clipboard.togglePin(clip)
                }
                IconButton(symbol: "trash", help: L("Elimina", "Delete")) { clipboard.delete(clip) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var content: some View {
        switch clip.kind {
        case .text:
            ScrollView {
                Text(clip.text + (clip.count > ClipHistory.textLimit ? "…" : ""))
                    .font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(clip.id)
        case .image:
            ClipImage(id: clip.id, store: clipboard.store, side: 600, fill: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .files:
            ScrollView {
                LeadingStack(spacing: 5) {
                    ForEach(clip.paths, id: \.self) { path in
                        Label {
                            Text((path as NSString).lastPathComponent).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                        } icon: {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 16, height: 16)
                        }
                        .help(path)
                    }
                }
            }
        }
    }
}

/// A copied image, read from disk and scaled down in the background.
private struct ClipImage: View {
    let id: UUID
    let store: ClipStore
    let side: Int
    let fill: Bool
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .task(id: id) {
            let (id, store, side) = (id, store, side)
            image = await Task.detached { Self.load(id, store, side) }.value
        }
    }

    nonisolated private static func load(_ id: UUID, _ store: ClipStore, _ side: Int) -> CGImage? {
        guard let data = store.content(id)?[NSPasteboard.PasteboardType.png.rawValue],
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

struct ClipboardSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject var clipboard: Clipboard

    private func size(_ clips: [Clip]) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clips.reduce(0) { $0 + ($1.bytes ?? 0) }), countStyle: .file)
    }

    private func choice(_ title: String, _ value: Binding<Int>, _ options: [Int], _ name: @escaping (Int) -> String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker("", selection: value) { ForEach(options, id: \.self) { Text(name($0)).tag($0) } }
                .labelsHidden().frame(width: 130, alignment: .trailing).accessibilityLabel(title)
        }
    }

    @ViewBuilder private var exclusions: some View {
        HStack {
            Text(L("App da non registrare", "Apps not recorded"))
            Spacer()
            Menu(L("Aggiungi un'app aperta", "Add an open app")) {
                let open = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
                ForEach(open, id: \.processIdentifier) { app in
                    if let id = app.bundleIdentifier, !settings.clipExcluded.contains(id) {
                        Button(app.localizedName ?? id) { settings.clipExcluded.append(id) }
                    }
                }
            }
            .fixedSize()
        }
        ForEach(settings.clipExcluded, id: \.self) { id in
            let name = SourceApp.find(id)?.name ?? id
            HStack {
                Muted(name)
                Spacer()
                Button(L("Togli", "Remove")) { settings.clipExcluded.removeAll { $0 == id } }
                    .controlSize(.small).accessibilityLabel(L("Togli \(name)", "Remove \(name)"))
            }
        }
    }

    var body: some View {
        Card(title: Module.clipboard.title, icon: Module.clipboard.icon) {
            HStack {
                Text(L("Elementi da ricordare", "Entries to remember"))
                Spacer()
                Picker("", selection: $settings.clipLimit) {
                    ForEach([50, 100, 200, 500], id: \.self) { Text("\($0)").tag($0) }
                }
                .labelsHidden().frame(width: 90, alignment: .trailing)
                .accessibilityLabel(L("Elementi da ricordare", "Entries to remember"))
            }
            choice(L("Elimina dopo", "Delete after"), $settings.clipDays, [0, 1, 7, 30, 90]) {
                $0 == 0 ? L("Mai", "Never") : $0 == 1 ? L("1 giorno", "1 day") : L("\($0) giorni", "\($0) days")
            }
            choice(L("Spazio massimo", "Most space used"), $settings.clipMegabytes, [0, 100, 250, 500, 1000]) {
                $0 == 0 ? L("Nessun limite", "No limit") : $0 == 1000 ? "1 GB" : "\($0) MB"
            }
            let clips = clipboard.history.clips, pinned = clips.filter(\.pinned)
            Muted(L("Spazio usato: \(size(clips)), di cui \(size(pinned)) fissati. Gli elementi fissati restano sempre e non contano nei limiti.",
                    "Space used: \(size(clips)), \(size(pinned)) of it pinned. Pinned entries always stay and do not count in the limits."))
            exclusions
            Toggle(L("Incolla subito nell'app in uso", "Paste right away in the app in use"), isOn: Binding(get: { settings.clipPaste }, set: { on in
                settings.clipPaste = on
                // macOS lets an app press ⌘V only with the Accessibility permission: this shows its prompt.
                if on, !CGPreflightPostEventAccess() { CGRequestPostEventAccess() }
            }))
            if settings.clipPaste, !CGPreflightPostEventAccess() {
                PrivacyLink(L("Accessibilità", "Accessibility"), pane: "Privacy_Accessibility")
            }
            Muted(L("\(Clipboard.shortcut) apre la cronologia da qualsiasi app. Le password copiate dai gestori di password non vengono registrate.",
                    "\(Clipboard.shortcut) opens the history from any app. Passwords copied from password managers are not recorded."))
        }
        .font(.system(size: 12))
    }
}
