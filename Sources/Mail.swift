import AppKit

/// Unread mail from the Mail app, for the Mail tile: the inbox of the profile's account, or every inbox.
/// Read only while Mail is open, so the tile never launches it by itself.
@MainActor
final class Mail: ObservableObject {
    struct Message: Identifiable {
        let id: Int
        let sender: String
        let subject: String
    }

    /// Nil until read, and when the account could not be read.
    @Published private(set) var unread: Int?
    @Published private(set) var messages: [Message] = []
    @Published private(set) var running = false
    /// The account names Mail had at the last look, kept so Settings can list them while Mail is closed.
    @Published private(set) var accounts: [String] = UserDefaults.standard.stringArray(forKey: "mailAccounts") ?? []
    @Published private(set) var loadingAccounts = false
    private(set) var account: String?
    private var lastRead = Date.distantPast
    @Published private(set) var reading = false
    private static let bundle = "com.apple.mail"

    func setAccount(_ account: String?) {
        guard account != self.account else { return }
        self.account = account
        unread = nil
        messages = []
        lastRead = .distantPast
    }

    func refresh() {
        let open = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == Self.bundle }
        // Set only on a change: the panel refreshes every two seconds and each set redraws it.
        if open != running { running = open }
        guard open else {
            if unread != nil { unread = nil }
            if !messages.isEmpty { messages = [] }
            lastRead = .distantPast
            return
        }
        guard !reading, Date().timeIntervalSince(lastRead) > 30 else { return }
        lastRead = Date()
        reading = true
        let account = self.account ?? ""
        Task {
            let output = await Task.detached {
                runTool("/usr/bin/osascript", ["-e", Mail.unreadScript, account], timeout: 20).output
            }.value
            reading = false
            // An account changed while Mail was answering: the next refresh reads the new one.
            guard account == (self.account ?? "") else { return }
            let lines = output.components(separatedBy: "\n").filter { !$0.isEmpty }
            guard let first = lines.first, let count = Int(first.trimmingCharacters(in: .whitespaces)) else {
                unread = nil
                messages = []
                return
            }
            unread = count
            messages = lines.dropFirst().enumerated().compactMap { index, line in
                let fields = line.components(separatedBy: "\t")
                guard fields.count >= 2 else { return nil }
                return Message(id: index, sender: Self.name(fields[0]), subject: fields[1...].joined(separator: " "))
            }
        }
    }

    /// Asks Mail for its accounts; opens Mail if it is closed, since only Mail knows them.
    func loadAccounts() {
        guard !loadingAccounts else { return }
        loadingAccounts = true
        Task {
            let output = await Task.detached {
                runTool("/usr/bin/osascript", ["-e", Mail.accountsScript], timeout: 30).output
            }.value
            loadingAccounts = false
            let names = output.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !names.isEmpty else { return }
            accounts = names
            UserDefaults.standard.set(names, forKey: "mailAccounts")
        }
    }

    func open() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundle) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        lastRead = .distantPast
    }

    /// "Anna Rossi <anna@example.com>" becomes "Anna Rossi"; an address alone stays as it is.
    nonisolated private static func name(_ sender: String) -> String {
        let trimmed = sender.trimmingCharacters(in: .whitespaces)
        guard let open = trimmed.firstIndex(of: "<"), open != trimmed.startIndex else { return trimmed }
        return trimmed[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
    }

    /// The unread count on the first line, then up to three unread messages as sender, tab, subject.
    /// An empty account name reads Mail's combined inbox; otherwise the account's INBOX (names compare without case).
    nonisolated private static let unreadScript = """
    on run argv
        set wanted to item 1 of argv
        tell application "Mail"
            if wanted is "" then
                set boxes to {inbox}
            else
                set boxes to {}
                repeat with candidate in mailboxes of account wanted
                    if name of candidate is "INBOX" then set end of boxes to contents of candidate
                end repeat
            end if
            set total to 0
            set out to ""
            set shown to 0
            repeat with box in boxes
                set total to total + (unread count of box)
                if shown < 3 then
                    set found to (messages of box whose read status is false)
                    repeat with msg in found
                        if shown ≥ 3 then exit repeat
                        set out to out & (sender of msg) & tab & (subject of msg) & linefeed
                        set shown to shown + 1
                    end repeat
                end if
            end repeat
            return (total as text) & linefeed & out
        end tell
    end run
    """

    nonisolated private static let accountsScript = """
    tell application "Mail"
        set AppleScript's text item delimiters to linefeed
        return (name of every account) as text
    end tell
    """
}
