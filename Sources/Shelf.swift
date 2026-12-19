import AppKit
import SwiftUI

/// Files dropped on the panel, waiting to be shared or dragged elsewhere. Kept in memory only.
@MainActor
final class Shelf: NSObject, ObservableObject, NSSharingServiceDelegate, NSSharingServicePickerDelegate {
    @Published private(set) var files: [URL] = []
    @Published var selected: Set<URL> = []
    /// True while a sharing window (AirDrop, Mail…) is on screen, so the panel stays open behind it.
    @Published private(set) var busy = false { didSet { onBusy?(busy) } }
    /// Lets the panel step down below the sharing and file windows while they are open.
    var onBusy: ((Bool) -> Void)?
    private var service: NSSharingService?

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
    }

    func toggle(_ url: URL) {
        if selected.contains(url) { selected.remove(url) } else { selected.insert(url) }
    }

    func selectAll() { selected = selected.count == files.count ? [] : Set(files) }

    func canShare(_ name: NSSharingService.Name) -> Bool {
        !targets.isEmpty && (NSSharingService(named: name)?.canPerform(withItems: targets) ?? false)
    }

    func share(_ name: NSSharingService.Name) {
        let items = targets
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

    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(targets as [NSURL])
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

struct ShelfView: View {
    @ObservedObject var shelf: Shelf
    var targeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let color = Module.shelf.color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.shelf.title, detail: detail) {
                if !shelf.selected.isEmpty {
                    StatusPill(text: L("\(shelf.selected.count) selezionati", "\(shelf.selected.count) selected"), icon: "checkmark.circle", color: color)
                }
                if !shelf.files.isEmpty {
                    IconButton(symbol: shelf.selected.count == shelf.files.count ? "checkmark.circle.fill" : "checkmark.circle",
                               help: L("Seleziona tutto", "Select all")) { shelf.selectAll() }
                    IconButton(symbol: "trash", help: L("Svuota lo shelf", "Clear the shelf")) { withAnimation(.spring(duration: 0.35)) { shelf.clear() } }
                }
                IconButton(symbol: "plus", help: L("Scegli file…", "Choose files…")) { shelf.choose() }
            }
            BannerCard(icon: targeted ? "arrow.down.circle.fill" : "tray.and.arrow.down", color: targeted ? .blue : color,
                       pulse: targeted, dashed: !targeted,
                       title: targeted ? L("Rilascia per aggiungere", "Drop to add") : L("Rilascia qui i file", "Drop files here"),
                       detail: shelf.files.isEmpty ? L("Poi condividili con AirDrop, Messaggi, Mail e altro", "Then share them with AirDrop, Messages, Mail and more")
                                                   : L("Trascinali fuori, in qualsiasi app", "Drag them out, into any app")) { EmptyView() }
                .frame(height: 52)
                .scaleEffect(targeted && !reduceMotion ? 1.02 : 1)
                .animation(.spring(duration: 0.3), value: targeted)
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
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(shelf.files.enumerated()), id: \.element) { index, url in tile(url).arrive(index) }
                    }
                    .padding(.vertical, 2)
                    .animation(reduceMotion ? nil : .spring(duration: 0.35), value: shelf.files)
                }
                .frame(height: 122)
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
        }
        .frame(height: 300, alignment: .top)
    }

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
        return VStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 56, height: 56)
            Text(url.lastPathComponent).font(.system(size: 11, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 6)
        .frame(width: 104, height: 118)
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
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { shelf.toggle(url) }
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
