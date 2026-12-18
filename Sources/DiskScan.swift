import Foundation

/// One row of the disk report: a folder or file inside one of the cache folders.
struct DiskEntry: Identifiable, Equatable {
    let url: URL
    let size: Int64
    var id: String { url.path }
}

/// Measures only folders whose contents apps download or rebuild by themselves,
/// so it never reads personal folders (Photos, Documents…). Foundation only, so build.sh can test it on its own.
enum DiskScan {
    /// Relative to the home; the ones that do not exist are skipped.
    static let roots = [
        "Library/Caches", "Library/Logs",
        "Library/Developer/Xcode/DerivedData", "Library/Developer/CoreSimulator/Caches",
        ".cache", ".npm/_cacache", ".gradle/caches", ".nuget/packages", ".m2/repository",
    ]

    static func relative(_ url: URL, home: URL) -> String {
        let base = home.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path == base ? "" : String(path.dropFirst(base.count + 1))
    }

    /// Allocated bytes of a file or folder, nil when it cannot be read.
    static func size(of url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        if values.isSymbolicLink == true || values.isDirectory != true { return Int64(values.totalFileAllocatedSize ?? 0) }
        guard (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil,
              let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [],
                                                         errorHandler: { _, _ in true }) else { return nil }
        var total: Int64 = 0
        for case let item as URL in walker {
            total += Int64((try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// The heaviest `limit` items inside the cache folders; unreadable and empty ones are left out.
    static func scan(home: URL, limit: Int = 15) -> [DiskEntry] {
        let fm = FileManager.default
        var all: [DiskEntry] = []
        for root in roots {
            for child in (try? fm.contentsOfDirectory(at: home.appendingPathComponent(root), includingPropertiesForKeys: nil)) ?? [] {
                if let size = size(of: child), size > 0 { all.append(DiskEntry(url: child, size: size)) }
            }
        }
        return Array(all.sorted { $0.size > $1.size }.prefix(limit))
    }
}
