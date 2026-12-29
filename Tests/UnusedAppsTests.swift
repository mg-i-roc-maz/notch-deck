import Foundation

/// Check the unused apps: old, not running, longest unused first; links and uninstallers never listed.
func testUnusedApps() {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("notchdeck-apps-\(getpid())")
    defer { try? fm.removeItem(at: root) }
    for name in ["Old.app", "Older.app", "Recent.app", "Running.app", "Never.app", "New.app", "Unknown.app", "Vendor/Inside.app", "Vendor/Uninstall Inside.app", "Old.app/Contents/Helper.app"] {
        let folder = root.appendingPathComponent(name + "/Contents")
        try! fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try! Data(count: 10_000).write(to: folder.appendingPathComponent("a"))
    }
    try! fm.createSymbolicLink(at: root.appendingPathComponent("Link.app"), withDestinationURL: root.appendingPathComponent("Old.app"))
    let now = Date()
    func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
    let opened = ["Old": ago(200), "Older": ago(400), "Recent": ago(5), "Running": ago(300), "Inside": ago(250)]
    let added = ["Old": ago(1), "Recent": ago(900), "Never": ago(500), "New": ago(2)]
    func name(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }
    let apps = UnusedApps.installed(in: [root, root.appendingPathComponent("missing")])
    precondition(apps.count == 8, "\(apps)")
    let running = apps.first { name($0) == "Running" }!.path + "/Contents/Library/helper"
    let found = UnusedApps.scan(apps, before: UnusedApps.cutoff(months: 3, now: now), executables: ["/sbin/launchd", running],
                                lastOpened: { opened[name($0)] }, installed: { added[name($0)] })
    precondition(found.map(\.name) == ["Never", "Older", "Inside", "Old"], "\(found)")
    precondition(found.map(\.opened) == [false, true, true, true] && found.allSatisfy { $0.size > 0 })
    precondition(UnusedApps.executables()?.isEmpty == false)
    print("Unused apps ok")
}
