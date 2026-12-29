import Foundation

/// Check the disk report: only cache folders are measured, heaviest first.
func testDiskScan() {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("notchdeck-disk-\(getpid())")
    defer { try? fm.removeItem(at: home) }
    func make(_ rel: String, _ bytes: Int) {
        let url = home.appendingPathComponent(rel)
        try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(count: bytes).write(to: url)
    }
    make("Library/Caches/big/a", 3_000_000)
    make("Library/Caches/small/a", 100_000)
    make(".npm/_cacache/index/a", 1_000_000)
    make("Pictures/Photos Library.photoslibrary/a", 9_000_000)
    make("Downloads/old.dmg", 9_000_000)
    let found = DiskScan.scan(home: home).map { DiskScan.relative($0.url, home: home) }
    precondition(found == ["Library/Caches/big", ".npm/_cacache/index", "Library/Caches/small"], "\(found)")
    print("Disk scan ok")
}
