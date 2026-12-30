import EventKit
import AppKit
import SwiftUI

/// An event or a reminder from the macOS accounts.
struct Item: Identifiable {
    enum Kind { case event, reminder }
    let id: String
    let itemID: String
    let kind: Kind
    let title: String
    /// Event start, or reminder due date.
    let start: Date?
    let end: Date?
    let allDay: Bool
    let location: String
    let notes: String
    let calendar: String
    let color: Color
    let done: Bool
    let link: URL?
    /// The event's organizer, "" when there is none or for a reminder.
    let organizer: String
    /// How many people are invited, 0 when the event lists none.
    let attendees: Int

    var overdue: Bool {
        guard kind == .reminder, !done, let start else { return false }
        return allDay ? start < Calendar.current.startOfDay(for: Date()) : start < Date()
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || [title, location, notes, calendar].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

typealias Meeting = Item

/// Events and reminders, shared by Calendar, To do, Day progress and Health.
@MainActor
final class Agenda: ObservableObject {
    /// From the start of today, six weeks ahead.
    @Published private(set) var events: [Item] = []
    /// Open reminders, plus those completed in the last two weeks.
    @Published private(set) var reminders: [Item] = []
    @Published private(set) var eventsDenied = false
    @Published private(set) var remindersDenied = false
    /// calendarIdentifiers the user turned off; new Calendars stay visible.
    /// shortcut: identifiers may change after an Account re-sync and the Calendar reappears; add a title fallback if users hit it.
    @Published private(set) var hiddenCalendars: [String] = UserDefaults.standard.stringArray(forKey: "hiddenCalendars") ?? []
    /// The account of the current Dashboard profile: only its calendars show. Nil shows every account.
    private(set) var account: String?
    private(set) var store = EKEventStore()
    private var askedEvents = false
    private var askedReminders = false
    /// One for each source: reading the events alone must not make the reminders look fresh.
    private var lastRead: [EKEntityType: Date] = [:]
    private var reminderReads = 0

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    var denied: Bool { eventsDenied }

    /// Today's timed events that have not ended yet.
    var meetings: [Item] {
        let now = Date()
        return events.filter { !$0.allDay && ($0.end ?? now) > now && Calendar.current.isDateInToday($0.start ?? now) }
    }

    var inMeeting: Bool {
        let now = Date()
        return events.contains { !$0.allDay && ($0.start ?? now) <= now && ($0.end ?? now) > now }
    }

    /// macOS has never asked for this access.
    func unasked(_ type: EKEntityType) -> Bool { EKEventStore.authorizationStatus(for: type) == .notDetermined }

    /// A button that asks for the access, for where asking by itself would come out of nowhere.
    func ask(_ type: EKEntityType) {
        if type == .event { askedEvents = false } else { askedReminders = false }
        reload(ask: [type], events: type == .event, reminders: type == .reminder)
    }

    /// - ask: what macOS may ask for now, because the section on screen is about it.
    func refresh(ask: Set<EKEntityType> = [], reminders: Bool = true) {
        // An access not asked for yet does not wait for the next turn.
        func due(_ type: EKEntityType) -> Bool { stale(type) || (ask.contains(type) && unasked(type)) }
        let (events, reminders) = (due(.event), reminders && due(.reminder))
        if events || reminders { reload(ask: ask, events: events, reminders: reminders) }
    }

    func stale(_ type: EKEntityType) -> Bool { Date().timeIntervalSince(lastRead[type] ?? .distantPast) > 30 }

    func reload(ask: Set<EKEntityType> = [], events: Bool = true, reminders: Bool = true) {
        if events {
            lastRead[.event] = Date()
            if access(.event, ask: ask.contains(.event)) { self.events = self.events(from: Calendar.current.startOfDay(for: Date()), days: 42) }
        }
        if reminders {
            lastRead[.reminder] = Date()
            if access(.reminder, ask: ask.contains(.reminder)) { Task { await readReminders() } }
        }
    }

    /// Saves the choice and rereads events at once, past the `refresh` throttle.
    func setHidden(_ id: String, _ hidden: Bool) {
        hiddenCalendars = hidden ? Array(Set(hiddenCalendars + [id])) : hiddenCalendars.filter { $0 != id }
        UserDefaults.standard.set(hiddenCalendars, forKey: "hiddenCalendars")
        reload(reminders: false)
    }

    /// Follows the profile: rereads events at once when its account changes.
    func setAccount(_ account: String?) {
        guard account != self.account else { return }
        self.account = account
        reload(reminders: false)
    }

    func events(from start: Date, days: Int) -> [Item] {
        guard let end = Calendar.current.date(byAdding: .day, value: days, to: start) else { return [] }
        let visible = visibleCalendars
        // An empty list means "every calendar" to EventKit.
        guard !visible.isEmpty else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: visible))
            .filter { $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .map(Agenda.item)
    }

    /// The event behind an item: of those that repeat, the one on that day.
    func event(_ item: Item) -> EKEvent? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess, let start = item.start else { return nil }
        let day = store.predicateForEvents(withStart: start.addingTimeInterval(-60), end: (item.end ?? start).addingTimeInterval(60), calendars: nil)
        return store.events(matching: day).first { $0.calendarItemIdentifier == item.itemID && $0.startDate == start }
    }

    /// The events already over, from the calendars shown.
    func pastEvents(from start: Date, to end: Date) -> [EKEvent] {
        let visible = visibleCalendars
        guard !visible.isEmpty, start < end else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: visible)).filter { $0.status != .canceled && $0.endDate <= end }
    }

    private var visibleCalendars: [EKCalendar] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        return store.calendars(for: .event).filter {
            !hiddenCalendars.contains($0.calendarIdentifier) && (account == nil || $0.source?.title == account)
        }
    }

    private func access(_ type: EKEntityType, ask: Bool) -> Bool {
        let isEvent = type == .event
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess:
            if isEvent { eventsDenied = false } else { remindersDenied = false }
            return true
        case .notDetermined:
            guard ask, !(isEvent ? askedEvents : askedReminders) else { return false }
            if isEvent { askedEvents = true } else { askedReminders = true }
            let done: @Sendable (Bool, Error?) -> Void = { [weak self] _, _ in
                Task { @MainActor in
                    // A store created before access was granted keeps returning nothing.
                    self?.store = EKEventStore()
                    self?.reload(events: isEvent, reminders: !isEvent)
                }
            }
            if isEvent { store.requestFullAccessToEvents(completion: done) }
            else { store.requestFullAccessToReminders(completion: done) }
            return false
        default:
            if !(isEvent ? eventsDenied : remindersDenied) { Log.failed(.permission, "Access denied", isEvent ? "Calendar" : "Reminders") }
            if isEvent { eventsDenied = true } else { remindersDenied = true }
            return false
        }
    }

    private func readReminders() async {
        reminderReads += 1
        let read = reminderReads
        let open = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let closed = store.predicateForCompletedReminders(withCompletionDateStarting: Date().addingTimeInterval(-14 * 86400),
                                                          ending: nil, calendars: nil)
        let all = await fetch(open) + fetch(closed)
        // A later read is on its way, or already here: this one is older.
        guard read == reminderReads else { return }
        reminders = all.sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
    }

    private func fetch(_ predicate: NSPredicate) async -> [Item] {
        await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { found in
                continuation.resume(returning: (found ?? []).map(Agenda.item))
            }
        }
    }

    nonisolated static func item(_ source: EKCalendarItem) -> Item {
        let color = Color(cgColor: source.calendar?.cgColor ?? CGColor(gray: 0.6, alpha: 1))
        if let event = source as? EKEvent {
            return Item(id: "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSince1970)",
                        itemID: event.calendarItemIdentifier, kind: .event,
                        title: event.title ?? L("Senza titolo", "Untitled"),
                        start: event.startDate, end: event.endDate, allDay: event.isAllDay,
                        location: event.location ?? "", notes: event.notes ?? "",
                        calendar: event.calendar?.title ?? "", color: color, done: false, link: link(of: event),
                        organizer: event.organizer.map { $0.isCurrentUser ? L("Tu", "You") : ($0.name ?? "") } ?? "",
                        attendees: event.attendees?.count ?? 0)
        }
        let reminder = source as! EKReminder
        let due = reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
        return Item(id: reminder.calendarItemIdentifier, itemID: reminder.calendarItemIdentifier, kind: .reminder,
                    title: reminder.title ?? L("Senza titolo", "Untitled"), start: due, end: nil,
                    allDay: reminder.dueDateComponents?.hour == nil,
                    location: reminder.location ?? "", notes: reminder.notes ?? "",
                    calendar: reminder.calendar?.title ?? "", color: color, done: reminder.isCompleted, link: nil,
                    organizer: "", attendees: 0)
    }

    /// First video call address found in the event.
    nonisolated private static func link(of event: EKEvent) -> URL? {
        let text = [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }.joined(separator: "\n")
        let pattern = "https://(teams\\.microsoft\\.com|teams\\.live\\.com|[a-z0-9.-]*zoom\\.us|meet\\.google\\.com)/[^\\s<>\"]+"
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return URL(string: String(text[range]))
    }
}

func timeText(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

func countdown(to start: Date) -> String {
    let minutes = Int((start.timeIntervalSinceNow / 60).rounded(.up))
    if minutes <= 0 { return L("in corso", "now") }
    if minutes < 60 { return L("tra \(minutes) min", "in \(minutes) min") }
    if minutes < 24 * 60 { return L("tra \(minutes / 60) h \(minutes % 60) min", "in \(minutes / 60) h \(minutes % 60) min") }
    return L("tra \(minutes / 1440) g", "in \(minutes / 1440) d")
}

func dayText(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return L("Oggi", "Today") }
    if calendar.isDateInTomorrow(date) { return L("Domani", "Tomorrow") }
    if calendar.isDateInYesterday(date) { return L("Ieri", "Yesterday") }
    return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
}
