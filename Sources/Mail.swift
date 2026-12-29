import AppKit

/// Unread mail from the Mail app, for the Mail tile: the inbox of the profile's account, or every inbox.
/// Only Mail can read the accounts of the Mac: when it is closed it is opened hidden, without coming to the front.
@MainActor
final class Mail: ObservableObject {
    struct Message: Identifiable {
        /// Mail's own number, to mark it as read.
        let id: Int
        /// The identifier in its headers, to open it.
        let messageID: String
        let sender: String
        let subject: String
        let date: Date
    }

    /// An exchange with someone invited to a meeting.
    struct Exchange: Sendable {
        let sent: Bool
        let person: String
        let subject: String
        let date: Date
        let text: String
    }

    /// Nil until read, and when the account could not be read.
    @Published private(set) var unread: Int?
    @Published private(set) var messages: [Message] = []
    /// macOS does not let NotchDeck use Mail.
    @Published private(set) var denied = false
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

    private var running: Bool { NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == Self.bundle } }

    func refresh() {
        guard !reading, Date().timeIntervalSince(lastRead) > 30 else { return }
        lastRead = Date()
        reading = true
        Task {
            await launchHidden()
            // The account can change meanwhile: what is read must be for the one asked.
            let account = self.account ?? ""
            let result = await Task.detached {
                runTool("/usr/bin/osascript", ["-e", Mail.unreadScript, account], timeout: 25, errors: true)
            }.value
            reading = false
            guard account == (self.account ?? "") else { return }
            denied = result.status != 0 && (result.output.contains("-1743") || result.output.localizedCaseInsensitiveContains("not authori"))
            let lines = result.output.components(separatedBy: "\n").filter { !$0.isEmpty }
            guard result.status == 0, let first = lines.first, let count = Int(first.trimmingCharacters(in: .whitespaces)) else {
                // One reading missed: what was read before stays, unless access was taken away.
                if denied {
                    unread = nil
                    messages = []
                }
                return
            }
            unread = count
            messages = lines.dropFirst().compactMap { line in
                let fields = line.components(separatedBy: "\t")
                guard fields.count >= 5, let id = Int(fields[0]) else { return nil }
                return Message(id: id, messageID: fields[1], sender: Self.name(fields[3]), subject: fields[4...].joined(separator: " "),
                               date: Date().addingTimeInterval(-Self.seconds(fields[2])))
            }
            .sorted { $0.date > $1.date }
        }
    }

    /// AppleScript writes numbers as the system's language does, and large ones with an exponent.
    nonisolated private static func seconds(_ text: String) -> Double { Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0 }

    /// Opens Mail with no window and without taking the place of the app in use, if it is closed.
    private func launchHidden() async {
        guard !running, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundle) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        configuration.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        try? await Task.sleep(for: .seconds(2))
    }

    /// Opens one message in Mail.
    func open(_ message: Message) {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~@")
        let bare = message.messageID.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        guard !bare.isEmpty, let name = bare.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "message://%3C\(name)%3E") else { return open() }
        NSWorkspace.shared.open(url)
        lastRead = .distantPast
    }

    /// The message leaves the list at once; if Mail refuses, the next reading brings it back.
    func markRead(_ message: Message) {
        messages.removeAll { $0.id == message.id }
        unread = unread.map { max($0 - 1, 0) }
        let account = self.account ?? ""
        Task {
            _ = await Task.detached {
                runTool("/usr/bin/osascript", ["-e", Mail.readScript, account, String(message.id)], timeout: 20)
            }.value
            lastRead = .distantPast
        }
    }

    /// The latest exchanges with these addresses, in the last 45 days: up to three received from each, and what was sent to them.
    func exchanges(with addresses: [String]) async -> [Exchange]? {
        guard !addresses.isEmpty else { return [] }
        await launchHidden()
        let account = self.account ?? ""
        let result = await Task.detached {
            runTool("/usr/bin/osascript", ["-e", Mail.exchangesScript, account] + addresses, timeout: 60)
        }.value
        guard result.status == 0 else { return nil }
        return result.output.components(separatedBy: "\u{1E}").compactMap { record in
            let fields = record.components(separatedBy: "\u{1F}")
            guard fields.count == 5 else { return nil }
            return Exchange(sent: fields[0].hasSuffix("S"), person: Self.name(fields[1]), subject: fields[2],
                            date: Date().addingTimeInterval(-Self.seconds(fields[3])),
                            text: fields[4].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        .sorted { $0.date > $1.date }
    }

    /// Asks Mail for its accounts; opens it hidden if it is closed, since only Mail knows them.
    func loadAccounts() {
        guard !loadingAccounts else { return }
        loadingAccounts = true
        Task {
            await launchHidden()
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

    /// The inboxes to read. An empty account name is Mail's combined inbox; otherwise the account's INBOX (names compare without case).
    nonisolated private static let boxesScript = """
    on boxes(wanted)
        tell application "Mail"
            if wanted is "" then return {inbox}
            set found to {}
            repeat with candidate in mailboxes of account wanted
                if name of candidate is "INBOX" then set end of found to contents of candidate
            end repeat
            return found
        end tell
    end boxes
    """

    /// The unread count on the first line, then some unread messages as number, identifier, seconds since it came, sender and subject, with tabs.
    nonisolated private static let unreadScript = boxesScript + "\n" + """
    on run argv
        set total to 0
        set out to ""
        repeat with box in boxes(item 1 of argv)
            tell application "Mail"
                set total to total + (unread count of box)
                set shown to 0
                set found to (messages of box whose read status is false)
                repeat with msg in found
                    if shown ≥ 10 then exit repeat
                    set shown to shown + 1
                    try
                        set age to ((current date) - (date received of msg)) as integer
                        set out to out & (id of msg) & tab & (message id of msg) & tab & age & tab & (sender of msg) & tab & (subject of msg) & linefeed
                    end try
                end repeat
            end tell
        end repeat
        return (total as text) & linefeed & out
    end run
    """

    nonisolated private static let readScript = boxesScript + "\n" + """
    on run argv
        set wantedID to (item 2 of argv) as integer
        repeat with box in boxes(item 1 of argv)
            tell application "Mail"
                repeat with msg in (messages of box whose id is wantedID)
                    set read status of msg to true
                end repeat
            end tell
        end repeat
    end run
    """

    /// Records ended by character 30, fields divided by character 31: R or S, the person, the subject, seconds ago, how the text begins.
    nonisolated private static let exchangesScript = boxesScript + "\n" + """
    on opening(msg)
        tell application "Mail" to set whole to content of msg
        if (length of whole) > 900 then return text 1 thru 900 of whole
        return whole
    end opening
    on run argv
        set wanted to item 1 of argv
        set people to rest of argv
        set gap to character id 31
        set stopMark to character id 30
        set limit to (current date) - 45 * days
        set out to ""
        repeat with box in boxes(wanted)
            repeat with person in people
                set who to person as text
                try
                    tell application "Mail" to set found to (messages of box whose sender contains who and date received > limit)
                    set shown to 0
                    repeat with msg in found
                        if shown ≥ 3 then exit repeat
                        set shown to shown + 1
                        tell application "Mail" to set {writer, about, came} to {sender of msg, subject of msg, date received of msg}
                        set out to out & "R" & gap & writer & gap & about & gap & (((current date) - came) as integer) & gap & my opening(msg) & stopMark
                    end repeat
                end try
            end repeat
        end repeat
        try
            tell application "Mail" to set found to (messages of sent mailbox whose date sent > limit)
            set shown to 0
            set looked to 0
            repeat with msg in found
                if shown ≥ 4 or looked ≥ 60 then exit repeat
                set looked to looked + 1
                tell application "Mail"
                    set mine to true
                    if wanted is not "" then set mine to (name of account of mailbox of msg is wanted)
                    set receivers to address of to recipients of msg
                end tell
                if mine then
                    repeat with person in people
                        if receivers contains (person as text) then
                            tell application "Mail" to set {about, went} to {subject of msg, date sent of msg}
                            set out to out & "S" & gap & (person as text) & gap & about & gap & (((current date) - went) as integer) & gap & my opening(msg) & stopMark
                            set shown to shown + 1
                            exit repeat
                        end if
                    end repeat
                end if
            end repeat
        end try
        return out
    end run
    """

    nonisolated private static let accountsScript = """
    tell application "Mail"
        set AppleScript's text item delimiters to linefeed
        return (name of every account) as text
    end tell
    """
}
