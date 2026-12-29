import AppKit
import PDFKit
import QuickLookThumbnailing
import SwiftUI

/// Files dropped on the panel, waiting to be shared or dragged elsewhere. The list is kept across restarts, without the files deleted meanwhile.
@MainActor
final class Shelf: NSObject, ObservableObject, NSSharingServiceDelegate, NSSharingServicePickerDelegate {
    @Published private(set) var files: [URL] = Shelf.saved() {
        didSet { UserDefaults.standard.set(files.map(\.path), forKey: "shelfFiles") }
    }
    @Published var selected: Set<URL> = []
    /// True while a sharing window (AirDrop, Mail…) is on screen, so the panel stays open behind it.
    @Published private(set) var busy = false { didSet { onBusy?(busy) } }
    /// Lets the panel step down below the sharing and file windows while they are open.
    var onBusy: ((Bool) -> Void)?
    private var service: NSSharingService?

    enum Mode { case share, tools }
    @Published var mode = Mode.share
    @Published var group = ToolGroup.pdf
    /// What the tools are doing now, while they work.
    @Published private(set) var working: String?
    /// How the last tool run went, until it is dismissed or another starts.
    @Published var outcome: FileOutcome?

    /// The files of the last run that are still there.
    private static func saved() -> [URL] {
        let paths = UserDefaults.standard.stringArray(forKey: "shelfFiles") ?? []
        return paths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// The selected files, or all of them when nothing is selected.
    var targets: [URL] { selected.isEmpty ? files : files.filter(selected.contains) }

    func add(_ urls: [URL]) {
        for url in urls where url.isFileURL && !files.contains(url) { files.append(url) }
    }

    func remove(_ url: URL) {
        files.removeAll { $0 == url }
        selected.remove(url)
    }

    func clear() {
        files = []
        selected = []
        outcome = nil
    }

    /// Moves a file one place left or right, which is the order a merge follows.
    func move(_ url: URL, by offset: Int) {
        guard let index = files.firstIndex(of: url) else { return }
        let target = index + offset
        guard files.indices.contains(target) else { return }
        files.swapAt(index, target)
    }

    var kinds: [FileKind: Int] {
        targets.reduce(into: [:]) { $0[FileKind($1), default: 0] += 1 }
    }

    /// Runs a file tool on the targets; what comes out joins the shelf, selected.
    func run(_ action: FileAction) {
        guard working == nil else { return }
        let items = targets
        working = action.progress
        outcome = nil
        Task { @MainActor in
            let result = await FileTools.perform(action, on: items)
            for (old, new) in result.renamed {
                if let index = files.firstIndex(of: old) { files[index] = new }
                selected.remove(old)
            }
            add(result.files)
            if !result.files.isEmpty { selected = Set(result.files) }
            working = nil
            outcome = result
        }
    }

    func revealOutcome() {
        guard let files = outcome?.files, !files.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(files)
    }

    func copyPaths() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(targets.map(\.path).joined(separator: "\n"), forType: .string)
        outcome = FileOutcome(ok: true, title: targets.count == 1 ? L("Percorso copiato", "Path copied") : L("\(targets.count) percorsi copiati", "\(targets.count) paths copied"),
                              detail: L("Negli appunti, uno per riga", "On the clipboard, one per line"), files: [])
    }

    /// Weight, pages and resolution of the targets, in the banner.
    func info() {
        let items = targets
        var parts = [L("\(items.count) file", "\(items.count) files") + " · "
                     + ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + FileTools.size($1) }, countStyle: .file)]
        let pages = items.filter { FileKind($0) == .pdf }.compactMap(FileTools.pageCount).reduce(0, +)
        if pages > 0 { parts.append(L("\(pages) pagine PDF", "\(pages) PDF pages")) }
        let images = items.filter { FileKind($0) == .image }.compactMap(FileTools.pixelSize)
        if images.count == 1, let size = images.first { parts.append("\(size.width)×\(size.height) px") }
        else if !images.isEmpty { parts.append(L("\(images.count) immagini", "\(images.count) images")) }
        let title = items.count == 1 ? items[0].lastPathComponent : L("Informazioni", "Information")
        outcome = FileOutcome(ok: true, title: title, detail: parts.joined(separator: " · "), files: [])
    }

    func toggle(_ url: URL) {
        if selected.contains(url) { selected.remove(url) } else { selected.insert(url) }
    }

    func selectAll() { selected = selected.count == files.count ? [] : Set(files) }

    func canShare(_ name: NSSharingService.Name) -> Bool {
        !targets.isEmpty && (NSSharingService(named: name)?.canPerform(withItems: targets) ?? false)
    }

    /// - all: every file, whatever is selected in the section.
    func share(_ name: NSSharingService.Name, all: Bool = false) {
        let items = all ? files : targets
        guard let service = NSSharingService(named: name), service.canPerform(withItems: items) else { return }
        service.delegate = self
        self.service = service
        busy = true
        // The app is an accessory: without this the sharing window can open behind other apps.
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: items)
    }

    /// The system share menu, for every other channel.
    func more(from view: NSView) {
        let picker = NSSharingServicePicker(items: targets)
        picker.delegate = self
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    func copy(all: Bool = false) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects((all ? files : targets) as [NSURL])
    }

    func reveal() { NSWorkspace.shared.activateFileViewerSelecting(targets) }

    /// Alternative to dragging, for keyboard and assistive technology users.
    func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        busy = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { add(panel.urls) }
        busy = false
    }

    nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> NSSharingServiceDelegate? { self }

    nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        guard service != nil else { return }
        Task { @MainActor in
            self.busy = true
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        Task { @MainActor in self.finished() }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        Task { @MainActor in self.finished() }
    }

    private func finished() {
        busy = false
        service = nil
    }
}

/// The tools, grouped by the kind of file they work on.
enum ToolGroup: String, CaseIterable, Identifiable {
    case pdf, image, document, general
    var id: String { rawValue }

    var title: String {
        switch self {
        case .pdf: return "PDF"
        case .image: return L("Immagini", "Images")
        case .document: return L("Documenti", "Documents")
        case .general: return L("Generali", "General")
        }
    }

    var color: Color {
        switch self {
        case .pdf: return .red
        case .image: return .purple
        case .document: return .blue
        case .general: return Module.shelf.color
        }
    }

    var kind: FileKind? {
        switch self {
        case .pdf: return .pdf
        case .image: return .image
        case .document: return .document
        case .general: return nil
        }
    }
}

/// A tool that needs a choice first: a format, a size, a password, a name.
enum ToolMenu: Hashable {
    case imageFormat, pdfImages, resize, rotateImage, flip, rotatePDF, pages, protect, unlock, rename

    var title: String {
        switch self {
        case .imageFormat: return L("Converti le immagini in…", "Convert the images to…")
        case .pdfImages: return L("Salva le pagine come…", "Save the pages as…")
        case .resize: return L("Lato più lungo, o scala", "Longest side, or scale")
        case .rotateImage, .rotatePDF: return L("Ruota di…", "Rotate by…")
        case .flip: return L("Rifletti in…", "Flip…")
        case .pages: return L("Quali pagine tenere?", "Which pages to keep?")
        case .protect: return L("Password per aprire il PDF", "Password to open the PDF")
        case .unlock: return L("Password attuale del PDF", "Current password of the PDF")
        case .rename: return L("Nome comune, poi un numero", "One name, then a number")
        }
    }

    /// Placeholder of the text the choice needs, and whether it is secret.
    var field: (placeholder: String, secret: Bool)? {
        switch self {
        case .pages: return (L("Es. 1-3, 5, 8-", "E.g. 1-3, 5, 8-"), false)
        case .protect, .unlock: return (L("Password", "Password"), true)
        case .rename: return (L("Es. Fattura", "E.g. Invoice"), false)
        default: return nil
        }
    }

    var options: [ToolOption] {
        switch self {
        case .imageFormat:
            return [FileFormat.png, .jpeg, .heic, .tiff, .gif, .bmp, .pdf].map { format in
                ToolOption(title: format.title, badge: format.title) { _ in .convertImage(format) }
            }
        case .pdfImages:
            return [FileFormat.png, .jpeg, .heic, .tiff].map { format in
                ToolOption(title: format.title, badge: format.title) { _ in .pdfImages(format) }
            }
        case .resize:
            return [ImageSize.longest(3840), .longest(2048), .longest(1280), .longest(800), .scale(75), .scale(50), .scale(25)].map { size in
                ToolOption(title: size.title, badge: size.title.replacingOccurrences(of: " px", with: "")) { _ in .resize(size) }
            }
        case .rotateImage:
            return [ToolOption(title: L("90° a sinistra", "90° left"), symbol: "rotate.left") { _ in .rotateImage(3) },
                    ToolOption(title: L("90° a destra", "90° right"), symbol: "rotate.right") { _ in .rotateImage(1) },
                    ToolOption(title: "180°", badge: "180°") { _ in .rotateImage(2) }]
        case .rotatePDF:
            return [ToolOption(title: L("90° a sinistra", "90° left"), symbol: "rotate.left") { _ in .rotatePDF(-90) },
                    ToolOption(title: L("90° a destra", "90° right"), symbol: "rotate.right") { _ in .rotatePDF(90) },
                    ToolOption(title: "180°", badge: "180°") { _ in .rotatePDF(180) }]
        case .flip:
            return [ToolOption(title: L("Orizzontale", "Horizontal"), symbol: "arrow.left.and.right") { _ in .flip(horizontal: true) },
                    ToolOption(title: L("Verticale", "Vertical"), symbol: "arrow.up.and.down") { _ in .flip(horizontal: false) }]
        case .pages:
            return [ToolOption(title: L("Queste", "These"), symbol: "checkmark", needsField: true) { .extractPages(.list($0)) },
                    ToolOption(title: L("Prima", "First"), symbol: "arrow.up.to.line") { _ in .extractPages(.first) },
                    ToolOption(title: L("Ultima", "Last"), symbol: "arrow.down.to.line") { _ in .extractPages(.last) },
                    ToolOption(title: L("Dispari", "Odd"), badge: "1 3 5") { _ in .extractPages(.odd) },
                    ToolOption(title: L("Pari", "Even"), badge: "2 4 6") { _ in .extractPages(.even) }]
        case .protect:
            return [ToolOption(title: L("Proteggi", "Protect"), symbol: "lock", needsField: true) { .protect($0) }]
        case .unlock:
            return [ToolOption(title: L("Sblocca", "Unlock"), symbol: "lock.open", needsField: true) { .unlock($0) }]
        case .rename:
            return [ToolOption(title: L("+ numero", "+ number"), badge: "1 2 3", needsField: true) { .rename($0, dated: false) },
                    ToolOption(title: L("+ data", "+ date"), symbol: "calendar", needsField: true) { .rename($0, dated: true) }]
        }
    }
}

struct ToolOption: Identifiable {
    let title: String
    var badge: String?
    var symbol: String?
    var needsField = false
    let make: (String) -> FileAction
    var id: String { title }
}

struct ShelfView: View {
    @ObservedObject var shelf: Shelf
    var targeted = false
    @State private var menu: ToolMenu?
    @State private var field = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let color = Module.shelf.color

    private var tools: Bool { shelf.mode == .tools && !shelf.files.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.shelf.title, detail: detail) {
                if !shelf.selected.isEmpty {
                    StatusPill(text: L("\(shelf.selected.count) selezionati", "\(shelf.selected.count) selected"), icon: "checkmark.circle", color: color)
                        .fixedSize()
                }
                if !shelf.files.isEmpty {
                    Picker(L("Modalità", "Mode"), selection: Binding(get: { shelf.mode }, set: { mode in
                        shelf.mode = mode
                        closeMenu()
                    })) {
                        Text(L("Condividi", "Share")).tag(Shelf.Mode.share)
                        Text(L("Strumenti", "Tools")).tag(Shelf.Mode.tools)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    IconButton(symbol: shelf.selected.count == shelf.files.count ? "checkmark.circle.fill" : "checkmark.circle",
                               help: L("Seleziona tutto", "Select all")) { shelf.selectAll() }
                    IconButton(symbol: "trash", help: L("Svuota lo shelf", "Clear the shelf")) {
                        withAnimation(.spring(duration: 0.35)) { shelf.clear() }
                        closeMenu()
                    }
                }
                IconButton(symbol: "plus", help: L("Scegli file…", "Choose files…")) { shelf.choose() }
            }
            banner
            if shelf.files.isEmpty {
                HStack(spacing: 10) {
                    ForEach(0..<4, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .frame(width: 104, height: 118)
                            .overlay(Image(systemName: "doc").font(.system(size: 22)).foregroundStyle(.white.opacity(0.2)))
                            .arrive(index)
                    }
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
            } else {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(shelf.files.enumerated()), id: \.element) { index, url in tile(url).id(url).arrive(index) }
                        }
                        .padding(.vertical, 2)
                        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: shelf.files)
                    }
                    // New results join at the end: bring them into view.
                    .onChange(of: shelf.files.count) { old, new in
                        if new > old, let last = shelf.files.last {
                            withAnimation(reduceMotion ? nil : .spring(duration: 0.4)) { reader.scrollTo(last, anchor: .trailing) }
                        }
                    }
                }
                .frame(height: tools ? 80 : 122)
                if tools {
                    groupRow
                    toolRow.disabled(shelf.working != nil)
                } else {
                    shareRow
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: shelf.mode)
        .frame(height: 300, alignment: .top)
    }

    private func closeMenu() {
        menu = nil
        field = ""
    }

    // MARK: Banner

    @ViewBuilder private var banner: some View {
        if !tools || targeted {
            BannerCard(icon: targeted ? "arrow.down.circle.fill" : "tray.and.arrow.down", color: targeted ? .blue : color,
                       pulse: targeted, dashed: !targeted,
                       title: targeted ? L("Rilascia per aggiungere", "Drop to add") : L("Rilascia qui i file", "Drop files here"),
                       detail: shelf.files.isEmpty ? L("Poi condividili, uniscili in un PDF, convertili o riducili", "Then share, merge, convert or shrink them")
                                                   : L("Trascinali fuori, in qualsiasi app", "Drag them out, into any app")) { EmptyView() }
                .frame(height: 52)
                .scaleEffect(targeted && !reduceMotion ? 1.02 : 1)
                .animation(.spring(duration: 0.3), value: targeted)
        } else {
            BannerSlot(key: bannerKey) {
                if let working = shelf.working {
                    BannerCard(icon: "gearshape.2", color: color, pulse: true, title: working,
                               detail: L("Gli originali restano come sono", "The originals stay as they are")) {
                        ProgressView().controlSize(.small)
                    }
                } else if let outcome = shelf.outcome {
                    let tint: Color = outcome.ok ? .green : .orange
                    BannerCard(icon: outcome.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", color: tint,
                               title: outcome.title, detail: outcome.detail) {
                        if !outcome.files.isEmpty {
                            RoundButton(symbol: "folder", help: L("Mostra nel Finder", "Show in Finder"), color: tint) { shelf.revealOutcome() }
                        }
                        RoundButton(symbol: "xmark", help: L("Chiudi", "Close")) { shelf.outcome = nil }
                    }
                } else {
                    BannerCard(icon: "wand.and.stars", color: color, title: menu?.title ?? L("Strumenti per i file", "File tools"), detail: scope) {
                        EmptyView()
                    }
                }
            }
        }
    }

    private var bannerKey: String {
        if let working = shelf.working { return "working " + working }
        if let outcome = shelf.outcome { return "outcome " + outcome.title + outcome.detail }
        return "idle " + (menu?.title ?? "")
    }

    /// Which files the tools will work on, and where the results go.
    private var scope: String {
        let kinds = shelf.kinds
        let names: [(FileKind, String, String)] = [
            (.pdf, "PDF", "PDF"), (.image, L("immagini", "images"), L("immagine", "image")),
            (.document, L("documenti", "documents"), L("documento", "document")),
            (.archive, L("archivi", "archives"), L("archivio", "archive")), (.other, L("altri", "others"), L("altro", "other")),
        ]
        let parts = names.compactMap { kind, many, one in kinds[kind].map { "\($0) " + ($0 == 1 ? one : many) } }
        let on = shelf.selected.isEmpty ? L("Su tutti", "On all") : L("Sui selezionati", "On the selected")
        return on + ": " + parts.joined(separator: " · ") + " · " + L("risultati in Download", "results in Downloads")
    }

    // MARK: Rows

    private var shareRow: some View {
        HStack(spacing: 8) {
            channel(.sendViaAirDrop, "AirDrop", .blue)
            channel(.composeMessage, L("Messaggi", "Messages"), .green)
            channel(.composeEmail, "Mail", .cyan)
            ShareIcon(image: NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil),
                      title: L("Copia", "Copy"), color: color, enabled: true) { shelf.copy() }
            ShareIcon(image: NSImage(systemSymbolName: "folder", accessibilityDescription: nil),
                      title: L("Mostra nel Finder", "Show in Finder"), color: .teal, enabled: true) { shelf.reveal() }
            MoreButton(shelf: shelf)
                .frame(maxWidth: .infinity, minHeight: 58, maxHeight: 58)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 13))
        }
    }

    private func count(_ group: ToolGroup) -> Int {
        group.kind.map { shelf.kinds[$0] ?? 0 } ?? shelf.targets.count
    }

    /// The chosen group, or the first one with files for it.
    private var group: ToolGroup {
        count(shelf.group) > 0 ? shelf.group : ToolGroup.allCases.first { count($0) > 0 } ?? .general
    }

    private var groupRow: some View {
        HStack(spacing: 6) {
            ForEach(ToolGroup.allCases) { item in
                let number = count(item)
                let chosen = item == group
                Button {
                    shelf.group = item
                    closeMenu()
                } label: {
                    HStack(spacing: 5) {
                        Text(item.title)
                        if item != .general {
                            Text("\(number)").font(.system(size: 10, weight: .bold)).monospacedDigit()
                                .padding(.horizontal, 5)
                                .background((chosen ? Color.black : Color.white).opacity(0.18), in: Capsule())
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(chosen ? Color.black : Color.white)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(chosen ? item.color : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .disabled(number == 0)
                .opacity(number == 0 ? 0.35 : 1)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
            Spacer(minLength: 4)
            if menu == nil {
                Text(L("Agisce sui selezionati, o su tutti", "Works on the selected files, or all"))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(height: 26)
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: group)
    }

    @ViewBuilder private var toolRow: some View {
        if let menu {
            HStack(spacing: 8) {
                ToolTile(symbol: "chevron.left", title: L("Indietro", "Back"), color: .white, help: L("Torna agli strumenti", "Back to the tools")) {
                    closeMenu()
                }
                .frame(width: 70)
                if let spec = menu.field {
                    Group {
                        if spec.secret { SecureField(spec.placeholder, text: $field) } else { TextField(spec.placeholder, text: $field) }
                    }
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 58, maxHeight: 58)
                    .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.white.opacity(0.15)))
                    .onSubmit { if let option = menu.options.first(where: \.needsField) { choose(option) } }
                }
                ForEach(menu.options) { option in
                    ToolTile(symbol: option.symbol, badge: option.badge, title: option.title, color: group.color, help: option.title,
                             enabled: !option.needsField || !field.trimmingCharacters(in: .whitespaces).isEmpty) { choose(option) }
                        .frame(width: menu.field == nil ? nil : 84)
                }
            }
            .transition(.move(edge: .trailing).combined(with: .opacity))
        } else {
            HStack(spacing: 8) {
                ForEach(items(group)) { item in
                    ToolTile(symbol: item.symbol, title: item.title, color: item.color, help: item.help, enabled: item.enabled, more: item.menu != nil) {
                        if let menu = item.menu { withAnimation(reduceMotion ? nil : .spring(duration: 0.3)) { self.menu = menu } } else { item.perform() }
                    }
                }
            }
            .id(group)
            .transition(.opacity)
        }
    }

    private func choose(_ option: ToolOption) {
        let action = option.make(field.trimmingCharacters(in: .whitespaces))
        closeMenu()
        shelf.run(action)
    }

    private struct ToolItem: Identifiable {
        let symbol: String
        let title: String
        let color: Color
        let help: String
        var enabled = true
        var menu: ToolMenu?
        var perform: () -> Void = {}
        var id: String { title }
    }

    private func items(_ group: ToolGroup) -> [ToolItem] {
        let kinds = shelf.kinds
        let mergeable = kinds.filter { $0.key.mergeable }.values.reduce(0, +)
        let merge = ToolItem(symbol: "rectangle.stack.badge.plus", title: L("Unisci in PDF", "Merge to PDF"), color: .red,
                             help: L("PDF, immagini e documenti in un solo PDF, nell'ordine dello shelf", "PDFs, images and documents in one PDF, in shelf order"),
                             enabled: mergeable >= 2 || (mergeable == 1 && kinds[.pdf] == nil)) { shelf.run(.merge) }
        switch group {
        case .pdf:
            return [
                ToolItem(symbol: "rectangle.stack.badge.plus", title: L("Unisci", "Merge"), color: .red, help: merge.help, enabled: merge.enabled) { shelf.run(.merge) },
                ToolItem(symbol: "scissors", title: L("Dividi", "Split"), color: .orange, help: L("Ogni pagina in un PDF a sé", "Each page in a PDF of its own")) { shelf.run(.split) },
                ToolItem(symbol: "doc.on.doc", title: L("Pagine", "Pages"), color: .yellow, help: L("Tieni solo alcune pagine", "Keep only some pages"), menu: .pages),
                ToolItem(symbol: "rotate.right", title: L("Ruota", "Rotate"), color: .cyan, help: L("Ruota tutte le pagine", "Rotate every page"), menu: .rotatePDF),
                ToolItem(symbol: "arrow.down.right.and.arrow.up.left", title: L("Comprimi", "Compress"), color: .green,
                         help: L("Immagini compresse e ridotte per lo schermo", "Images compressed and scaled for screen")) { shelf.run(.compressPDF) },
                ToolItem(symbol: "photo.on.rectangle", title: L("Immagini", "Images"), color: .purple, help: L("Ogni pagina come immagine", "Each page as an image"), menu: .pdfImages),
                ToolItem(symbol: "text.viewfinder", title: L("Testo", "Text"), color: .indigo,
                         help: L("Il testo in un file .txt, letto anche dalle scansioni", "The text in a .txt file, read from scans too")) { shelf.run(.pdfText) },
                ToolItem(symbol: "lock", title: L("Proteggi", "Protect"), color: .pink, help: L("Chiedi una password per aprirlo", "Ask for a password to open it"), menu: .protect),
                ToolItem(symbol: "lock.open", title: L("Sblocca", "Unlock"), color: .gray, help: L("Togli la password, conoscendola", "Remove the password, if you know it"), menu: .unlock),
            ]
        case .image:
            return [
                ToolItem(symbol: "arrow.triangle.2.circlepath", title: L("Converti", "Convert"), color: .blue, help: "PNG, JPEG, HEIC, TIFF, GIF, BMP, PDF", menu: .imageFormat),
                ToolItem(symbol: "aspectratio", title: L("Ridimensiona", "Resize"), color: .cyan, help: L("Cambia le dimensioni in pixel", "Change the size in pixels"), menu: .resize),
                ToolItem(symbol: "scalemass", title: L("Riduci peso", "Lighten"), color: .green,
                         help: L("JPEG di qualità media, al massimo 3000 pixel", "Medium-quality JPEG, at most 3000 pixels")) { shelf.run(.lighten) },
                ToolItem(symbol: "rotate.right", title: L("Ruota", "Rotate"), color: .orange, help: L("Ruota di 90° o 180°", "Rotate by 90° or 180°"), menu: .rotateImage),
                ToolItem(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", title: L("Rifletti", "Flip"), color: .yellow,
                         help: L("Specchia in orizzontale o in verticale", "Mirror horizontally or vertically"), menu: .flip),
                merge,
                ToolItem(symbol: "text.viewfinder", title: L("Testo", "Text"), color: .indigo, help: L("Il testo nelle immagini, in un file .txt", "The text in the images, in a .txt file")) { shelf.run(.ocr) },
                ToolItem(symbol: "location.slash", title: L("Togli EXIF", "Strip EXIF"), color: .pink,
                         help: L("Una copia senza fotocamera, data e posizione", "A copy without camera, date and location")) { shelf.run(.stripMetadata) },
            ]
        case .document:
            return [
                ToolItem(symbol: "doc.richtext", title: L("In PDF", "To PDF"), color: .red, help: L("Impaginato su A4", "Laid out on A4")) { shelf.run(.convertDocument(.pdf)) },
                ToolItem(symbol: "doc.text", title: L("In Word", "To Word"), color: .blue, help: "Microsoft Word (.docx)") { shelf.run(.convertDocument(.docx)) },
                ToolItem(symbol: "doc.plaintext", title: L("In RTF", "To RTF"), color: .cyan, help: "Rich Text Format (.rtf)") { shelf.run(.convertDocument(.rtf)) },
                ToolItem(symbol: "text.alignleft", title: L("In testo", "To text"), color: .gray, help: L("Solo il testo (.txt)", "Text only (.txt)")) { shelf.run(.convertDocument(.txt)) },
                ToolItem(symbol: "chevron.left.forwardslash.chevron.right", title: L("In HTML", "To HTML"), color: .orange, help: L("Pagina web (.html)", "Web page (.html)")) { shelf.run(.convertDocument(.html)) },
                merge,
            ]
        case .general:
            return [
                ToolItem(symbol: "doc.zipper", title: L("Comprimi ZIP", "Zip"), color: color, help: L("Un archivio ZIP con tutti i file", "One ZIP archive with every file")) { shelf.run(.zip) },
                ToolItem(symbol: "archivebox", title: L("Estrai", "Extract"), color: .orange, help: "ZIP, TAR, GZ, 7Z, RAR",
                         enabled: (kinds[.archive] ?? 0) > 0) { shelf.run(.unarchive) },
                ToolItem(symbol: "character.cursor.ibeam", title: L("Rinomina", "Rename"), color: .blue,
                         help: L("Rinomina i file con un nome e un numero", "Rename the files with a name and a number"), menu: .rename),
                ToolItem(symbol: "plus.square.on.square", title: L("Duplica", "Duplicate"), color: .green, help: L("Una copia accanto all'originale", "A copy next to the original")) { shelf.run(.duplicate) },
                ToolItem(symbol: "link", title: L("Copia percorso", "Copy path"), color: .cyan, help: L("I percorsi negli appunti", "The paths on the clipboard")) { shelf.copyPaths() },
                ToolItem(symbol: "info.circle", title: L("Info", "Info"), color: .gray, help: L("Peso, pagine e risoluzione", "Size, pages and resolution")) { shelf.info() },
            ]
        }
    }

    // MARK: Files

    private var detail: String {
        guard !shelf.files.isEmpty else { return "" }
        let bytes = shelf.files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        let size = bytes > 0 ? " · " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) : ""
        return L("\(shelf.files.count) file", "\(shelf.files.count) files") + size
    }

    private func channel(_ name: NSSharingService.Name, _ title: String, _ tint: Color) -> some View {
        ShareIcon(image: NSSharingService(named: name)?.image, title: title, color: tint, enabled: shelf.canShare(name)) { shelf.share(name) }
    }

    private func tile(_ url: URL) -> some View {
        let isSelected = shelf.selected.contains(url)
        let compact = tools
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        return VStack(spacing: compact ? 3 : 5) {
            FileThumbnail(url: url, side: compact ? 34 : 56)
            Text(url.lastPathComponent).font(.system(size: 11, weight: .semibold)).lineLimit(compact ? 1 : 2).multilineTextAlignment(.center)
            if !compact, let bytes { Text(bytes).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
        }
        .padding(.horizontal, 6)
        .frame(width: compact ? 92 : 104, height: compact ? 76 : 118)
        .background(isSelected ? Color.blue.opacity(0.3) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .topTrailing) {
            Button { withAnimation(.spring(duration: 0.35)) { shelf.remove(url) } } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 15)) }
                .buttonStyle(.plain).padding(5)
                .accessibilityLabel(L("Togli \(url.lastPathComponent)", "Remove \(url.lastPathComponent)"))
        }
        .overlay(alignment: .topLeading) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue).padding(5)
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0.5), value: isSelected)
        .contentShape(Rectangle())
        .onTapGesture { shelf.toggle(url) }
        // Files can be dragged back out of the shelf, into any app.
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu {
            Button(L("Sposta a sinistra", "Move left")) { withAnimation(.spring(duration: 0.35)) { shelf.move(url, by: -1) } }
                .disabled(shelf.files.first == url)
            Button(L("Sposta a destra", "Move right")) { withAnimation(.spring(duration: 0.35)) { shelf.move(url, by: 1) } }
                .disabled(shelf.files.last == url)
            Divider()
            Button(L("Mostra nel Finder", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button(L("Togli dallo shelf", "Remove from the shelf")) { withAnimation(.spring(duration: 0.35)) { shelf.remove(url) } }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { shelf.toggle(url) }
    }
}

/// A preview of the file as Quick Look draws it, with the page count of a PDF; its icon until then.
struct FileThumbnail: View {
    let url: URL
    let side: CGFloat
    @State private var preview: NSImage?
    @State private var pages: Int?

    var body: some View {
        Image(nsImage: preview ?? NSWorkspace.shared.icon(forFile: url.path))
            .resizable().scaledToFit()
            .frame(width: side, height: side)
            .overlay(alignment: .bottomTrailing) {
                if let pages, pages > 1 {
                    Text("\(pages) p").font(.system(size: 8, weight: .bold)).monospacedDigit()
                        .padding(.horizontal, 3).padding(.vertical, 1)
                        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 3))
                }
            }
            .task(id: url) {
                let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 112, height: 112),
                                                           scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
                preview = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
                if FileKind(url) == .pdf {
                    let file = url
                    pages = await Task.detached { FileTools.pageCount(file) }.value
                }
            }
    }
}

/// A file tool as a tile: a symbol or a short label in a tinted square, and its name.
private struct ToolTile: View {
    var symbol: String?
    var badge: String?
    let title: String
    let color: Color
    let help: String
    var enabled = true
    var more = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Group {
                    if let badge {
                        Text(badge).font(.system(size: badge.count > 4 ? 8 : 10, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
                    } else {
                        Image(systemName: symbol ?? "questionmark").font(.system(size: 14, weight: .semibold))
                    }
                }
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
                Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(Color.white.opacity(hovering ? 0.13 : 0.07), in: RoundedRectangle(cornerRadius: 13))
            .overlay(alignment: .topTrailing) {
                if more { Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold)).foregroundStyle(.secondary).padding(6) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(PressStyle())
        .offset(y: hovering && !reduceMotion ? -2 : 0)
        .animation(.spring(duration: 0.25), value: hovering)
        .onHover { hovering = $0 && enabled }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
        .accessibilityLabel(title)
        .accessibilityHint(help)
    }
}

/// A sharing channel as a tile: its icon in a tinted square and its name.
struct ShareIcon: View {
    let image: NSImage?
    let title: String
    var color: Color = .white
    let enabled: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Group {
                    if let image { Image(nsImage: image).resizable().scaledToFit() } else { Image(systemName: "square.and.arrow.up") }
                }
                .frame(width: 18, height: 18)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
                Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(Color.white.opacity(hovering ? 0.13 : 0.07), in: RoundedRectangle(cornerRadius: 13))
            .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(PressStyle())
        .offset(y: hovering ? -2 : 0)
        .animation(.spring(duration: 0.25), value: hovering)
        .onHover { hovering = $0 && enabled }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Opens the system share menu, anchored to the button itself.
private struct MoreButton: NSViewRepresentable {
    let shelf: Shelf

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: L("Altro…", "More…"))!,
                              target: context.coordinator, action: #selector(Coordinator.open(_:)))
        button.isBordered = false
        button.contentTintColor = .white
        button.toolTip = L("Altri canali…", "More channels…")
        button.setAccessibilityLabel(L("Altri canali", "More channels"))
        button.widthAnchor.constraint(equalToConstant: 38).isActive = true
        button.heightAnchor.constraint(equalToConstant: 38).isActive = true
        return button
    }

    func updateNSView(_ view: NSButton, context: Context) { context.coordinator.shelf = shelf }

    func makeCoordinator() -> Coordinator { Coordinator(shelf: shelf) }

    @MainActor
    final class Coordinator: NSObject {
        var shelf: Shelf
        init(shelf: Shelf) { self.shelf = shelf }
        @objc func open(_ sender: NSButton) { shelf.more(from: sender) }
    }
}
