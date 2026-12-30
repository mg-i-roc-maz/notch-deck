import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = Model()
    private var controller: PanelController!
    private var statusItem: StatusItem!
    private var quickAddKey: HotKey?
    private var clipboardKey: HotKey?
    private var moduleWatch: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu()
        // Left by a crash during a VPN connection.
        Task.detached { VPN.forgetHanded() }
        controller = PanelController(model: model)
        quickAddKey = HotKey(kVK_ANSI_N, id: 1) { [weak self] in self?.controller.toggleCapture() }
        quickAddKey?.enabled = true
        clipboardKey = HotKey(kVK_ANSI_V, id: 2) { [weak self] in self?.controller.toggleClipboard() }
        moduleWatch = model.settings.$disabled.sink { [weak self] disabled in
            self?.clipboardKey?.enabled = !disabled.contains(Module.clipboard.rawValue)
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem = StatusItem(model: model, menu: menu)
        model.health.onOpen = { [weak self] in
            guard let self else { return }
            self.model.module = .health
            self.controller.openFromMenu()
        }
        // Next turn of the run loop, once the menu bar icon has its place.
        if model.introducing { DispatchQueue.main.async { self.controller.introduce() } }
        Updater.started()
    }

    func applicationWillTerminate(_ notification: Notification) { VPN.forgetHanded() }

    /// A menu bar app has no menus of its own, and without these Cmd+V does nothing in text fields.
    private func installEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: L("Annulla", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("Ripeti", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Taglia", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Copia", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Incolla", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Seleziona tutto", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let item = NSMenuItem()
        item.submenu = edit
        let main = NSMenu()
        main.addItem(item)
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // What the icon shows in turns, all at once.
        let lines = statusItem.lines
        for line in lines { menu.addItem(withTitle: line.text, action: nil, keyEquivalent: "").isEnabled = false }
        if !lines.isEmpty { menu.addItem(.separator()) }
        add(menu, L("Apri il pannello", "Open panel"), #selector(openPanel))
        let quick = add(menu, L("Aggiungi al volo", "Quick add"), #selector(quickAdd))
        quick.keyEquivalent = "n"
        quick.keyEquivalentModifierMask = [.control, .option]
        if model.settings.isOn(.clipboard) {
            let history = add(menu, L("Cronologia della clipboard", "Clipboard history"), #selector(openClipboard))
            history.keyEquivalent = "v"
            history.keyEquivalentModifierMask = [.control, .option]
        }
        let login = add(menu, L("Apri all'avvio", "Open at login"), #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        add(menu, L("Controlla aggiornamenti…", "Check for updates…"), #selector(checkUpdates))
        menu.addItem(.separator())
        add(menu, L("Esci da NotchDeck", "Quit NotchDeck"), #selector(quit))
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func openPanel() { controller.openFromMenu() }

    @objc private func quickAdd() { controller.toggleCapture() }

    @objc private func openClipboard() { controller.toggleClipboard() }

    @objc private func checkUpdates() {
        controller.openFromMenu()
        model.updater.check(manual: true)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
