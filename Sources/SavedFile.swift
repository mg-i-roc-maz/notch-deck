import SwiftUI

/// What went wrong with a file of ours, until it is dismissed or the next save works.
enum FileProblem: Equatable {
    /// Damaged: what is on screen comes from the second copy.
    case recovered(URL)
    /// Damaged, with no good copy. The file is where the URL says, untouched.
    case lost(URL)
    /// Damaged: the clipboard entries were made again from their contents.
    case rebuilt
    case unsaved(String)

    var text: String {
        switch self {
        case .recovered: return L("Il file era danneggiato: recuperata l’ultima copia valida", "The file was damaged: the last good copy is back")
        case .lost: return L("Il file non è leggibile: è stato conservato, non sovrascritto", "The file cannot be read: it was kept, not overwritten")
        case .rebuilt: return L("L’elenco era danneggiato: gli elementi ritrovati sono fissati", "The list was damaged: the entries found again are pinned")
        case .unsaved(let reason): return L("Modifiche non salvate: ", "Changes not saved: ") + reason
        }
    }
}

/// A JSON file with a second copy beside it. One that cannot be read is moved aside, never overwritten.
final class SavedFile<Value: Codable> {
    enum Loaded { case found(Value), missing, recovered(Value), lost }

    let url: URL
    var problem: FileProblem?
    private var copy: URL { url.appendingPathExtension("bak") }
    private let keepsDamaged: Bool
    /// The unreadable file could not be moved aside: saving would destroy it.
    private var blocked = false

    /// - keepsDamaged: false when the owner can rebuild the value, so the damaged file is simply replaced.
    init(_ url: URL, keepsDamaged: Bool = true) {
        self.url = url
        self.keepsDamaged = keepsDamaged
    }

    func load() -> Loaded {
        var kept = url
        do {
            let data = try Data(contentsOf: url)
            if let value = Self.decode(data) { return .found(value) }
            kept = setAside()
        } catch CocoaError.fileReadNoSuchFile {
            guard FileManager.default.fileExists(atPath: copy.path) else { return .missing }
        } catch {
            kept = setAside()
        }
        if let value = (try? Data(contentsOf: copy)).flatMap(Self.decode) {
            problem = .recovered(kept)
            Log.failed(.storage, "File damaged, second copy used")
            return .recovered(value)
        }
        problem = .lost(kept)
        Log.failed(.storage, "File damaged, no copy")
        return .lost
    }

    /// False when nothing was written; `problem` says why.
    @discardableResult func save(_ value: Value) -> Bool {
        do {
            if blocked { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(value)
            try data.write(to: url, options: .atomic)
            // After the file itself, so one of the two is always whole.
            try? data.write(to: copy, options: .atomic)
            if case .unsaved? = problem { problem = nil }
            return true
        } catch {
            problem = .unsaved(error.localizedDescription)
            Log.failed(.storage, "File not saved", error)
            return false
        }
    }

    private static func decode(_ data: Data) -> Value? { try? JSONDecoder().decode(Value.self, from: data) }

    private func setAside() -> URL {
        guard keepsDamaged else { return url }
        let name = "\(url.deletingPathExtension().lastPathComponent)-damaged-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(4)).json"
        let kept = url.deletingLastPathComponent().appendingPathComponent(name)
        do { try FileManager.default.moveItem(at: url, to: kept) } catch {
            blocked = true
            return url
        }
        return kept
    }
}

/// Says what happened to a file, with what can be done about it.
struct FileProblemBanner: View {
    let problem: FileProblem
    let retry: () -> Void
    let dismiss: () -> Void

    var body: some View {
        BannerCard(icon: "externaldrive.badge.exclamationmark", color: .orange, title: L("Salvataggio sul Mac", "Saving on this Mac"), detail: problem.text) {
            switch problem {
            case .unsaved: Chip(title: L("Riprova", "Try again"), action: retry)
            case .rebuilt: Chip(title: "OK", action: dismiss)
            case .recovered(let file), .lost(let file):
                if FileManager.default.fileExists(atPath: file.path) {
                    Chip(title: L("Mostra", "Show")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                }
                Chip(title: "OK", action: dismiss)
            }
        }
        .help(problem.text)
        .frame(height: 52)
    }
}
