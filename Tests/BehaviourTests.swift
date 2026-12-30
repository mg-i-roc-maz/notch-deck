import CoreLocation
import EventKit
import Foundation

/// A folder and preferences of its own for a test, removed after it.
@MainActor
private func scratch(_ name: String, _ work: @MainActor (URL, UserDefaults) -> Void) {
    let suite = "notchdeck-\(name)-\(getpid())"
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
    work(folder, UserDefaults(suiteName: suite)!)
}

/// Check the profiles that turn on by themselves: next day at the same hour, overnight, and a choice made by hand.
@MainActor
func testProfiles() {
    func at(_ day: Int, _ hour: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: 10))! }
    scratch("profiles") { folder, defaults in
        let dashboard = Dashboard(folder: folder, defaults: defaults)
        let day = Profile(name: "day", slots: [.weather], auto: true, from: 9, to: 18)
        let night = Profile(name: "night", slots: [.weather], auto: true, from: 22, to: 6)
        let hand = Profile(name: "hand", slots: [.weather])
        dashboard.profiles = [day, night, hand]
        dashboard.currentID = hand.id
        dashboard.autoSwitch(at: at(3, 9))
        precondition(dashboard.currentID == day.id)
        dashboard.currentID = hand.id
        for hour in 9..<18 { dashboard.autoSwitch(at: at(3, hour)) }
        precondition(dashboard.currentID == hand.id, "a choice by hand lasts until the hours end")
        dashboard.autoSwitch(at: at(4, 9))
        precondition(dashboard.currentID == day.id, "same hour, next day")
        dashboard.autoSwitch(at: at(4, 23))
        precondition(dashboard.currentID == night.id)
        dashboard.currentID = hand.id
        dashboard.autoSwitch(at: at(5, 2))
        precondition(dashboard.currentID == hand.id, "still the same night")
        dashboard.autoSwitch(at: at(5, 23))
        precondition(dashboard.currentID == night.id, "the night after")

        // Sizes: small is kept after a restart, in a profile that had a bigger tile in 0.40 too.
        var old = Profile(name: "old", slots: [.weather, .water, .system])
        (old.big, old.bigSize) = (.water, .large)
        dashboard.profiles = [old]
        dashboard.currentID = old.id
        let read = Dashboard(folder: folder, defaults: defaults)
        precondition(read.size(.water) == .large && read.size(nil) == .small, "the layout of 0.40")
        read.resize(.water, .small)
        precondition(Dashboard(folder: folder, defaults: defaults).size(.water) == .small)
    }
    precondition(TileSize.small.note(shown: .medium) != nil && TileSize.medium.note(shown: .medium) == nil)
    print("Profiles ok")
}

/// Check that reading the events alone does not make the reminders look fresh. Never asks for access.
@MainActor
func testAgenda() {
    let agenda = Agenda()
    agenda.reload(ask: false, reminders: false)
    precondition(!agenda.stale(.event) && agenda.stale(.reminder))
    agenda.refresh(ask: false)
    precondition(!agenda.stale(.reminder))
    print("Agenda ok")
}

/// Check the trash of the reminders: what comes back, and that a failure at any step loses and duplicates nothing.
@MainActor
func testTrash() {
    // Reminders in memory only: nothing is saved to the Mac's own.
    let store = EKEventStore()
    let reminder = EKReminder(eventStore: store)
    reminder.title = "Pay"
    reminder.notes = "note"
    reminder.startDateComponents = DateComponents(year: 2026, month: 3, day: 1)
    reminder.dueDateComponents = DateComponents(year: 2026, month: 3, day: 2)
    reminder.priority = 1
    reminder.url = URL(string: "https://example.com")
    let place = EKStructuredLocation(title: "Office")
    place.geoLocation = CLLocation(latitude: 45, longitude: 9)
    place.radius = 100
    let near = EKAlarm(relativeOffset: 0)
    near.structuredLocation = place
    near.proximity = .enter
    reminder.alarms = [EKAlarm(absoluteDate: Date(timeIntervalSince1970: 1_800_000_000)), near]
    reminder.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .monthly, interval: 2, daysOfTheWeek: [EKRecurrenceDayOfWeek(.friday, weekNumber: -1)],
                                                 daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil,
                                                 setPositions: nil, end: EKRecurrenceEnd(occurrenceCount: 5))]
    let entry = try! JSONDecoder().decode(TrashEntry.self, from: JSONEncoder().encode(TrashEntry(reminder)))
    let copy = EKReminder(eventStore: store)
    entry.fill(copy)
    let again = TrashEntry(copy)
    precondition(again.title == "Pay" && again.notes == "note" && again.priority == 1 && again.url == reminder.url && again.completed == nil)
    precondition(again.due?.day == 2 && again.due?.hour == nil && again.start?.day == 1, "whole days stay whole days")
    precondition(again.alarms!.allSatisfy(entry.alarms!.contains) && again.alarms?.count == 2 && again.alarms?.contains { $0.place == "Office" && $0.latitude == 45 } == true, "\(String(describing: again.alarms))")
    precondition(again.rules == entry.rules && again.rules?.first?.count == 5 && again.rules?.first?.days == [.init(day: 6, week: -1)], "\(String(describing: again.rules))")
    reminder.completionDate = Date(timeIntervalSince1970: 1_700_000_000)
    let done = EKReminder(eventStore: store)
    TrashEntry(reminder).fill(done)
    precondition(done.isCompleted && done.completionDate == reminder.completionDate)
    // Saved before 0.45.
    precondition((try? JSONDecoder().decode(TrashEntry.self, from: Data(#"{"id":"\#(UUID())","title":"a","notes":"","deletedAt":0}"#.utf8))) != nil)

    struct Refused: Error {}
    let fm = FileManager.default
    scratch("trash") { folder, _ in
        let agenda = Agenda(), settings = Settings()
        @MainActor func open() -> Tasks { Tasks(agenda: agenda, settings: settings, folder: folder) }
        var entry = TrashEntry(title: "a", notes: "", due: nil, calendarID: nil, deletedAt: Date())
        entry.itemID = "notchdeck-test-old"
        // A file in place of the folder: the copy cannot be written, so the reminder stays.
        let tasks = open()
        try! Data().write(to: folder)
        tasks.discard(entry) { preconditionFailure("removed without a copy") }
        precondition(tasks.trash.isEmpty && tasks.fileProblem != nil)
        try! fm.removeItem(at: folder)

        tasks.discard(entry) { throw Refused() }
        precondition(tasks.trash.isEmpty && open().trash.isEmpty && tasks.problem != nil, "still in Reminders, so not in the trash")
        tasks.discard(entry) { precondition(open().trash.count == 1, "on disk before the reminder goes") }
        precondition(tasks.trash.count == 1 && tasks.problem == nil)

        tasks.bringBack(entry, as: "notchdeck-test-new") { false }
        precondition(open().trash.count == 1, "refused by Reminders: still in the trash")
        // Quit between the two steps of a restore: the reminder is there, so the entry goes.
        let restarted = open()
        restarted.reconcile { $0 == "notchdeck-test-new" }
        precondition(restarted.trash.isEmpty && open().trash.isEmpty)
        tasks.bringBack(entry, as: "notchdeck-test-new") { true }
        precondition(tasks.trash.isEmpty && open().trash.isEmpty)
    }
    print("Trash ok")
}

/// Check that a pause of Screen Time counts for no app, and that it starts again from the app in front.
@MainActor
func testScreenTime() {
    let settings = Settings()
    precondition(settings.isOn(.screenTime))
    scratch("screen") { folder, _ in
        var front = "a"
        var idle = 0.0
        let time = ScreenTime(settings: settings, folder: folder, front: { front }, idle: { idle })
        let start = Date()
        time.account(at: start.addingTimeInterval(30))
        precondition(abs(time.usage.apps["a"]! - 30) < 1)
        time.account(at: start)
        settings.set(.screenTime, false)
        let counted = time.usage.apps
        front = "b"
        time.activated("b")
        time.account(at: start.addingTimeInterval(60))
        precondition(time.usage.apps == counted, "nothing during the pause")
        time.account(at: start)
        settings.set(.screenTime, true)
        precondition(time.current == "b" && time.usage.switches == 0)
        time.account(at: Date().addingTimeInterval(20))
        precondition(time.usage.apps["a"] == counted["a"] && abs(time.usage.apps["b"]! - 20) < 1, "\(time.usage)")
        // Asleep, or nobody at the Mac.
        let last = time.usage.apps
        time.account(at: Date().addingTimeInterval(3600))
        idle = 500
        time.account(at: Date().addingTimeInterval(3630))
        precondition(time.usage.apps == last)
    }
    settings.set(.screenTime, true)
    print("Screen time ok")
}

/// Check that the end of one pull does not let go of the next.
@MainActor
func testPullHold() async {
    let hold = PullHold()
    hold.begin()
    hold.end(after: .milliseconds(50))
    hold.begin()
    try? await Task.sleep(for: .milliseconds(150))
    precondition(hold.on, "the second pull is still going")
    hold.end(after: .milliseconds(50))
    try? await Task.sleep(for: .milliseconds(150))
    precondition(!hold.on)
    print("Pull hold ok")
}

/// Check the weather against a stand-in for Open-Meteo: unknown city, no network, and a slow answer for the city before.
@MainActor
func testWeather() async {
    final class Service {
        var asked: [String] = []
        var online = true
        var slow: CheckedContinuation<Void, Never>?
        func answer(_ url: URL) async -> [String: Any]? {
            let name = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first!.value!
            asked.append(name)
            if name == "Slow" { await withCheckedContinuation { slow = $0 } }
            guard online else { return nil }
            if url.host!.hasPrefix("geocoding") {
                return name == "Nowhere" ? [:] : ["results": [["name": name, "latitude": Double(name.count), "longitude": 9.0]]]
            }
            return ["current": ["temperature_2m": Double(name)!], "daily": [String: Any]()]
        }
    }
    let service = Service()
    let settings = Settings()
    let city = settings.city
    defer { settings.city = city }
    let weather = Weather(settings: settings, fetch: service.answer)
    let start = Date()
    func refresh(_ seconds: Double) async {
        weather.refresh(asking: false, at: start.addingTimeInterval(seconds))
        try? await Task.sleep(for: .milliseconds(30))
    }

    settings.city = "Nowhere"
    for second in stride(from: 0.0, to: 600, by: 2) { weather.refresh(asking: false, at: start.addingTimeInterval(second)); await Task.yield(); await Task.yield() }
    try? await Task.sleep(for: .milliseconds(30))
    precondition((2...5).contains(service.asked.count), "asked \(service.asked.count) times in ten minutes")
    precondition(weather.now == nil && weather.problem != nil)

    settings.city = "Roma"
    await refresh(600)
    precondition(weather.now?.temperature == 4 && weather.place == "Roma" && weather.problem == nil)
    service.online = false
    await refresh(1600)
    precondition(weather.now?.temperature == 4 && weather.problem != nil && weather.updated == start.addingTimeInterval(600), "the last weather, marked as old")
    service.online = true
    await refresh(1630)
    precondition(weather.problem != nil, "not before a minute")
    await refresh(1661)
    precondition(weather.problem == nil && weather.updated == start.addingTimeInterval(1661))

    settings.city = "Slow"
    await refresh(1700)
    let count = service.asked.count
    await refresh(1702)
    precondition(service.asked.count == count, "one request at a time")
    settings.city = "Milano"
    await refresh(1704)
    service.slow!.resume()
    try? await Task.sleep(for: .milliseconds(30))
    precondition(weather.place == "Milano" && weather.now?.temperature == 6, "\(weather.place)")
    service.online = false
    settings.city = "Torino"
    await refresh(1710)
    precondition(weather.now == nil, "never the weather of another city")
    print("Weather ok")
}
