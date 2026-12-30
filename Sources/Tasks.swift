import CoreLocation
import EventKit
import SwiftUI

/// A deleted reminder, kept so it can be restored. Reminders itself has no trash.
struct TrashEntry: Codable, Identifiable {
    var id = UUID()
    let title: String
    let notes: String
    let due: DateComponents?
    let calendarID: String?
    let deletedAt: Date
    /// The reminder this entry stands for: the one to be removed, then the one made again from it. While Reminders has it, the entry is not needed.
    /// Optional, like the next ones, so the entries saved before them still decode.
    var itemID: String?
    var start: DateComponents?
    var completed: Date?
    var priority: Int?
    var url: URL?
    var location: String?
    var alarms: [Alarm]?
    var rules: [Rule]?

    struct Alarm: Codable, Equatable {
        var date: Date?
        var offset: Double
        var proximity: Int
        var place: String?
        var latitude: Double?
        var longitude: Double?
        var radius: Double?
    }

    struct Rule: Codable, Equatable {
        /// The week number is 0 for every week.
        struct Day: Codable, Equatable { let day: Int, week: Int }
        var frequency: Int
        var interval: Int
        var days: [Day]?
        var monthDays: [Int]?
        var months: [Int]?
        var weeks: [Int]?
        var yearDays: [Int]?
        var positions: [Int]?
        var end: Date?
        var count: Int?
    }
}

/// Between a reminder and its entry in the trash: everything EventKit gives. Tags, subtasks, images and flags are not there.
extension TrashEntry {
    init(_ reminder: EKReminder, deletedAt: Date = Date()) {
        self.init(title: reminder.title ?? "", notes: reminder.notes ?? "", due: reminder.dueDateComponents,
                  calendarID: reminder.calendar?.calendarIdentifier, deletedAt: deletedAt)
        itemID = reminder.calendarItemIdentifier
        start = reminder.startDateComponents
        completed = reminder.isCompleted ? reminder.completionDate ?? deletedAt : nil
        priority = reminder.priority
        url = reminder.url
        location = reminder.location
        alarms = reminder.alarms?.map { alarm in
            let place = alarm.structuredLocation
            return Alarm(date: alarm.absoluteDate, offset: alarm.relativeOffset, proximity: alarm.proximity.rawValue, place: place?.title,
                         latitude: place?.geoLocation?.coordinate.latitude, longitude: place?.geoLocation?.coordinate.longitude, radius: place?.radius)
        }
        rules = reminder.recurrenceRules?.map { rule in
            Rule(frequency: rule.frequency.rawValue, interval: rule.interval,
                 days: rule.daysOfTheWeek?.map { .init(day: $0.dayOfTheWeek.rawValue, week: $0.weekNumber) },
                 monthDays: rule.daysOfTheMonth?.map(\.intValue), months: rule.monthsOfTheYear?.map(\.intValue),
                 weeks: rule.weeksOfTheYear?.map(\.intValue), yearDays: rule.daysOfTheYear?.map(\.intValue),
                 positions: rule.setPositions?.map(\.intValue), end: rule.recurrenceEnd?.endDate,
                 count: rule.recurrenceEnd.flatMap { $0.occurrenceCount > 0 ? $0.occurrenceCount : nil })
        }
    }

    func fill(_ reminder: EKReminder) {
        reminder.title = title
        reminder.notes = notes.isEmpty ? nil : notes
        reminder.startDateComponents = start
        reminder.dueDateComponents = due
        reminder.priority = priority ?? 0
        reminder.url = url
        reminder.location = location
        reminder.alarms = alarms?.map { saved in
            let alarm = saved.date.map { EKAlarm(absoluteDate: $0) } ?? EKAlarm(relativeOffset: saved.offset)
            if let name = saved.place {
                let place = EKStructuredLocation(title: name)
                if let latitude = saved.latitude, let longitude = saved.longitude { place.geoLocation = CLLocation(latitude: latitude, longitude: longitude) }
                place.radius = saved.radius ?? 0
                alarm.structuredLocation = place
                alarm.proximity = EKAlarmProximity(rawValue: saved.proximity) ?? .none
            }
            return alarm
        }
        // An empty list is not the same as none to EventKit.
        func numbers(_ list: [Int]?) -> [NSNumber]? { list.flatMap { $0.isEmpty ? nil : $0.map(NSNumber.init) } }
        reminder.recurrenceRules = rules?.compactMap { saved in
            guard let frequency = EKRecurrenceFrequency(rawValue: saved.frequency), saved.interval > 0 else { return nil }
            let days = saved.days?.compactMap { day in EKWeekday(rawValue: day.day).map { EKRecurrenceDayOfWeek(dayOfTheWeek: $0, weekNumber: day.week) } }
            return EKRecurrenceRule(recurrenceWith: frequency, interval: saved.interval, daysOfTheWeek: days?.isEmpty == true ? nil : days,
                                    daysOfTheMonth: numbers(saved.monthDays), monthsOfTheYear: numbers(saved.months),
                                    weeksOfTheYear: numbers(saved.weeks), daysOfTheYear: numbers(saved.yearDays), setPositions: numbers(saved.positions),
                                    end: saved.end.map { EKRecurrenceEnd(end: $0) } ?? saved.count.map { EKRecurrenceEnd(occurrenceCount: $0) })
        }
        if let completed { reminder.completionDate = completed }
    }
}

/// Changes to Reminders, plus the local trash.
@MainActor
final class Tasks: ObservableObject {
    let agenda: Agenda
    let settings: Settings
    @Published private(set) var trash: [TrashEntry] = []
    @Published var problem: String?
    @Published private(set) var fileProblem: FileProblem?
    private let file: SavedFile<[TrashEntry]>

    init(agenda: Agenda, settings: Settings, folder: URL = supportFolder.appendingPathComponent("NotchDeck")) {
        file = SavedFile(folder.appendingPathComponent("trash.json"))
        self.agenda = agenda
        self.settings = settings
        switch file.load() {
        case .found(let saved): trash = saved
        case .recovered(let saved):
            trash = saved
            file.save(saved)
        case .missing, .lost: break
        }
        fileProblem = file.problem
        reconcile { store.calendarItem(withIdentifier: $0) != nil }
        expire()
    }

    /// Drops the entries whose reminder is still in Reminders: the app quit before removing it, or right after making it again.
    func reconcile(exists: (String) -> Bool) {
        let kept = trash.filter { !($0.itemID.map(exists) ?? false) }
        guard kept.count != trash.count else { return }
        trash = kept
        persist()
    }

    private var store: EKEventStore { agenda.store }

    @discardableResult
    func add(_ title: String, due: Date?, allDay: Bool = false) -> Bool {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            if agenda.unasked(.reminder) {
                agenda.ask(.reminder)
                problem = L("Consenti l'accesso ai Promemoria, poi salva di nuovo", "Allow access to Reminders, then save again")
            } else {
                problem = L("NotchDeck non ha accesso ai Promemoria", "NotchDeck has no access to Reminders")
            }
            return false
        }
        guard let list = store.defaultCalendarForNewReminders() else {
            problem = L("Nessuna lista in Promemoria", "No list in Reminders")
            return false
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = text
        reminder.calendar = list
        if let due {
            let parts: Set<Calendar.Component> = allDay ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute]
            reminder.dueDateComponents = Calendar.current.dateComponents(parts, from: due)
        }
        return save(reminder)
    }

    func toggle(_ item: Item) {
        guard let reminder = reminder(item) else { return }
        reminder.isCompleted.toggle()
        save(reminder)
    }

    @discardableResult
    func update(_ item: Item, title: String, due: Date?, allDay: Bool, notes: String) -> Bool {
        guard let reminder = reminder(item) else { return false }
        reminder.title = title
        reminder.notes = notes.isEmpty ? nil : notes
        let parts: Set<Calendar.Component> = allDay ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute]
        reminder.dueDateComponents = due.map { Calendar.current.dateComponents(parts, from: $0) }
        return save(reminder)
    }

    func delete(_ item: Item) {
        guard let reminder = reminder(item) else { return }
        discard(TrashEntry(reminder)) {
            do { try store.remove(reminder, commit: true) } catch {
                store.reset()
                throw error
            }
        }
    }

    /// The entry reaches the disk before the reminder goes: with no copy, nothing is removed.
    func discard(_ entry: TrashEntry, remove: () throws -> Void) {
        trash.insert(entry, at: 0)
        guard persist() else {
            trash.removeAll { $0.id == entry.id }
            return
        }
        do {
            try remove()
            problem = nil
            agenda.reload(events: false)
        } catch {
            Log.failed(.sync, "Reminder not removed", error)
            problem = error.localizedDescription
            trash.removeAll { $0.id == entry.id }
            persist()
        }
    }

    func restore(_ entry: TrashEntry) {
        let reminder = EKReminder(eventStore: store)
        entry.fill(reminder)
        reminder.calendar = entry.calendarID.flatMap { store.calendar(withIdentifier: $0) } ?? store.defaultCalendarForNewReminders()
        bringBack(entry, as: reminder.calendarItemIdentifier) { save(reminder) }
    }

    /// The entry takes the name of the new reminder before that is saved, so that one of the two always tells about the other.
    func bringBack(_ entry: TrashEntry, as id: String, save: () -> Bool) {
        guard let index = trash.firstIndex(where: { $0.id == entry.id }) else { return }
        let before = trash[index].itemID
        trash[index].itemID = id
        guard persist() else {
            trash[index].itemID = before
            return
        }
        if save() {
            trash.removeAll { $0.id == entry.id }
            persist()
        }
    }

    func erase(_ entry: TrashEntry) {
        trash.removeAll { $0.id == entry.id }
        persist()
    }

    /// Drops trash entries older than the retention set in Settings.
    func expire() {
        let limit = Date().addingTimeInterval(-Double(settings.trashDays) * 86400)
        let kept = trash.filter { $0.deletedAt > limit }
        if kept.count != trash.count {
            trash = kept
            persist()
        }
    }

    private func reminder(_ item: Item) -> EKReminder? {
        store.calendarItem(withIdentifier: item.itemID) as? EKReminder
    }

    @discardableResult
    private func save(_ reminder: EKReminder) -> Bool {
        do {
            try store.save(reminder, commit: true)
            problem = nil
            agenda.reload(events: false)
            return true
        } catch {
            Log.failed(.sync, "Reminder not saved", error)
            problem = error.localizedDescription
            // Forgets what was refused, or it would go in with the next save.
            store.reset()
            return false
        }
    }

    func dismissFileProblem() {
        file.problem = nil
        fileProblem = nil
    }

    @discardableResult
    func persist() -> Bool {
        let saved = file.save(trash)
        fileProblem = file.problem
        return saved
    }
}

enum TaskList: String, CaseIterable {
    case active, done, trash
    var title: String {
        switch self {
        case .active: return L("Attive", "Active")
        case .done: return L("Fatte", "Done")
        case .trash: return L("Cestino", "Trash")
        }
    }
    var icon: String {
        switch self {
        case .active: return "circle"
        case .done: return "checkmark.circle"
        case .trash: return "trash"
        }
    }
}

enum TaskFilter: String, CaseIterable {
    case day, overdue, upcoming, noDate, all
    var title: String {
        switch self {
        case .day: return L("Oggi", "Day")
        case .overdue: return L("Scadute", "Overdue")
        case .upcoming: return L("Prossime", "Upcoming")
        case .noDate: return L("Senza data", "No date")
        case .all: return L("Tutte", "All")
        }
    }

    func keeps(_ item: Item) -> Bool {
        let calendar = Calendar.current
        switch self {
        case .all: return true
        case .noDate: return item.start == nil
        case .overdue: return item.overdue
        case .day: return item.start.map { calendar.isDateInToday($0) } ?? false
        case .upcoming: return item.start.map { $0 > calendar.startOfDay(for: Date()) && !calendar.isDateInToday($0) } ?? false
        }
    }
}

enum DueChoice: String, CaseIterable {
    case none, today, tomorrow
    var title: String {
        switch self {
        case .none: return L("Senza data", "No date")
        case .today: return L("Oggi 18:00", "Today 6 PM")
        case .tomorrow: return L("Domani 9:00", "Tomorrow 9 AM")
        }
    }
    var date: Date? {
        let calendar = Calendar.current
        switch self {
        case .none: return nil
        case .today: return calendar.date(bySettingHour: 18, minute: 0, second: 0, of: Date())
        case .tomorrow: return calendar.date(byAdding: .day, value: 1, to: calendar.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!)
        }
    }
}

/// The to-do list, in the panel and in its own window.
struct TodoView: View {
    @ObservedObject var tasks: Tasks
    @ObservedObject var agenda: Agenda
    var inWindow = false
    @State private var list = TaskList.active
    @State private var filter = TaskFilter.all
    @State private var draft = ""
    @State private var due = DueChoice.none
    @State private var query = ""
    @State private var searching = false
    @State private var editing: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let color = Module.todo.color

    /// The lists and the filters of the active list, as one set of tiles.
    private enum Pick: CaseIterable {
        case all, day, overdue, upcoming, noDate, done, trash
        var list: TaskList { self == .done ? .done : self == .trash ? .trash : .active }
        var filter: TaskFilter {
            switch self {
            case .day: return .day
            case .overdue: return .overdue
            case .upcoming: return .upcoming
            case .noDate: return .noDate
            default: return .all
            }
        }
        var title: String {
            switch self {
            case .all: return TaskList.active.title
            case .done: return TaskList.done.title
            case .trash: return TaskList.trash.title
            default: return filter.title
            }
        }
        var color: Color {
            switch self {
            case .all: return Module.todo.color
            case .day: return .blue
            case .overdue: return .pink
            case .upcoming: return .indigo
            case .noDate: return .gray
            case .done: return .green
            case .trash: return Color(white: 0.7)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.todo.title, detail: L("\(active.count) attive", "\(active.count) active")) {
                if overdue.isEmpty {
                    StatusPill(text: L("In pari", "All caught up"), icon: "checkmark", color: .green)
                } else {
                    StatusPill(text: L("\(overdue.count) scadute", "\(overdue.count) overdue"), icon: "exclamationmark.circle", color: .pink)
                }
                IconButton(symbol: "magnifyingglass", help: L("Cerca", "Search"), active: searching) {
                    searching.toggle()
                    if !searching { query = "" }
                }
                if !inWindow {
                    IconButton(symbol: "macwindow", help: L("Apri la finestra Attività", "Open the Tasks window")) {
                        Windows.toggle("tasks", Module.todo.title, size: NSSize(width: 760, height: 560)) {
                            TodoView(tasks: tasks, agenda: agenda, inWindow: true)
                        }
                    }
                }
            }
            banner
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 8) {
                    let dueToday = agenda.reminders.filter { $0.start.map(Calendar.current.isDateInToday) ?? false }
                    let doneToday = dueToday.filter(\.done).count
                    ZStack {
                        Ring(value: dueToday.isEmpty ? 0 : Double(doneToday) / Double(dueToday.count), color: color, size: 112)
                        Ring(value: active.isEmpty ? 0 : Double(overdue.count) / Double(active.count), color: .pink, size: 84, delay: 0.12)
                        Text("\(doneToday)/\(dueToday.count)").font(.system(size: 17, weight: .bold)).monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .frame(width: 116, height: 116)
                    .accessibilityElement()
                    .accessibilityLabel(L("Oggi fatte \(doneToday) di \(dueToday.count), scadute \(overdue.count)",
                                          "Today \(doneToday) of \(dueToday.count) done, \(overdue.count) overdue"))
                    VStack(spacing: 3) {
                        StatRow(title: L("Fatte oggi", "Done today"), value: "\(doneToday)/\(dueToday.count)", color: color)
                        StatRow(title: L("Scadute", "Overdue"), value: "\(overdue.count)", color: .pink)
                    }
                }
                .frame(width: 130)
                VStack(alignment: .leading, spacing: 6) {
                    if list == .active {
                        HStack(spacing: 6) {
                            Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundStyle(color)
                            TextField(L("Nuova attività, poi Invio", "New task, then Return"), text: $draft)
                                .textFieldStyle(.plain)
                                .onSubmit { if tasks.add(draft, due: due.date) { draft = "" } }
                            Picker("", selection: $due) {
                                ForEach(DueChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .labelsHidden().frame(width: 112).controlSize(.small)
                            .accessibilityLabel(L("Scadenza", "Due"))
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                    }
                    ScrollView {
                        LeadingStack(spacing: 2) {
                            if list == .trash { trashRows } else { taskRows }
                        }
                        .animation(reduceMotion ? nil : .spring(duration: 0.4), value: shown.map(\.id))
                        .animation(reduceMotion ? nil : .spring(duration: 0.4), value: tasks.trash.map(\.id))
                    }
                }
                .frame(maxWidth: .infinity)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                    ForEach(Pick.allCases, id: \.self) { pick in
                        StatTile(value: "\(count(pick))", title: pick.title, color: pick.color,
                                 selected: list == pick.list && (pick.list != .active || filter == pick.filter)) {
                            list = pick.list
                            filter = pick.filter
                        }
                        .frame(height: 44)
                    }
                }
                .frame(width: 160)
            }
        }
        .frame(height: inWindow ? nil : 300, alignment: .top)
        .frame(minHeight: inWindow ? 480 : nil)
    }

    /// The oldest overdue task, the next due one, the search field while searching.
    @ViewBuilder private var banner: some View {
        if searching {
            TextField(L("Cerca nelle attività", "Search tasks"), text: $query).textFieldStyle(.roundedBorder).frame(height: 52)
        } else if agenda.remindersDenied {
            BannerCard(icon: "lock", color: .orange, title: L("Nessun accesso ai Promemoria", "No access to Reminders"),
                       detail: L("Apri le impostazioni e attivalo", "Open the settings and turn it on")) {
                Chip(title: L("Apri", "Open")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
                }
            }
            .frame(height: 52)
        } else if let problem = tasks.fileProblem {
            FileProblemBanner(problem: problem, retry: { tasks.persist() }, dismiss: tasks.dismissFileProblem)
        } else if let problem = tasks.problem {
            BannerCard(icon: "exclamationmark.triangle", color: .red, title: L("Qualcosa non è andato", "Something went wrong"), detail: problem) { EmptyView() }
                .frame(height: 52)
        } else if let late = overdue.first {
            BannerSlot(key: late.id) {
                BannerCard(icon: "exclamationmark.circle", color: color, pulse: true,
                           title: L("Scaduta: ", "Overdue: ") + late.title,
                           detail: (late.start.map { late.allDay ? dayText($0) : "\(dayText($0)) \(timeText($0))" } ?? "")
                               + (overdue.count > 1 ? L(" · +\(overdue.count - 1) altre", " · +\(overdue.count - 1) more") : "")) {
                    Chip(title: L("Completa", "Complete"), color: .blue) { tasks.toggle(late) }
                    Chip(title: L("Domani", "Tomorrow")) {
                        tasks.update(late, title: late.title, due: DueChoice.tomorrow.date, allDay: false, notes: late.notes)
                    }
                }
            }
        } else if let next = active.first(where: { $0.start != nil }), let start = next.start {
            BannerSlot(key: next.id) {
                BannerCard(icon: "checklist", color: color, title: L("Prossima: ", "Next: ") + next.title,
                           detail: next.allDay ? dayText(start) : "\(dayText(start)) \(timeText(start))") {
                    Chip(title: L("Completa", "Complete"), color: .blue) { tasks.toggle(next) }
                }
            }
        } else {
            BannerSlot(key: "clear") {
                BannerCard(icon: "checkmark", color: .green, title: L("Niente in scadenza", "Nothing due"),
                           detail: L("Scrivi qui sotto una nuova attività", "Write a new task below")) { EmptyView() }
            }
        }
    }

    private var active: [Item] { agenda.reminders.filter { !$0.done } }
    private var overdue: [Item] { active.filter(\.overdue) }

    private func count(_ pick: Pick) -> Int {
        switch pick.list {
        case .active: return active.filter(pick.filter.keeps).count
        case .done: return agenda.reminders.filter(\.done).count
        case .trash: return tasks.trash.count
        }
    }

    private var shown: [Item] {
        let base = list == .done ? agenda.reminders.filter(\.done) : active.filter(filter.keeps)
        return base.filter { $0.matches(query) }
    }

    @ViewBuilder private var taskRows: some View {
        if shown.isEmpty { Muted(L("Nessuna attività", "No tasks")).padding(.top, 4) }
        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
            if editing == item.id {
                TaskEditor(item: item, tasks: tasks) { editing = nil }
            } else {
                TaskRow(item: item, color: color, toggle: { tasks.toggle(item) }, edit: { editing = item.id }, delete: { tasks.delete(item) })
                    .arrive(index)
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .move(edge: .trailing))))
            }
        }
    }

    @ViewBuilder private var trashRows: some View {
        if tasks.trash.isEmpty {
            Muted(L("Il cestino è vuoto. Le attività restano qui \(tasks.settings.trashDays) giorni.",
                    "The trash is empty. Tasks stay here for \(tasks.settings.trashDays) days."))
        }
        ForEach(tasks.trash) { entry in
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Muted(L("Eliminata \(dayText(entry.deletedAt))", "Deleted \(dayText(entry.deletedAt))"))
                }
                Spacer()
                Chip(title: L("Ripristina", "Restore"), color: .blue) { tasks.restore(entry) }
                IconButton(symbol: "xmark", help: L("Elimina definitivamente", "Delete forever")) { tasks.erase(entry) }
            }
            .padding(.vertical, 3)
            .transition(.opacity.combined(with: .move(edge: .trailing)))
        }
        if !tasks.trash.isEmpty {
            Muted(L("Tag, sottoattività, immagini e contrassegni non si possono ripristinare.", "Tags, subtasks, images and flags cannot be restored."))
                .padding(.top, 4)
        }
    }
}

/// One task: a ring that fills with a bounce when it is done; edit and delete show under the pointer.
private struct TaskRow: View {
    let item: Item
    let color: Color
    let toggle: () -> Void
    let edit: () -> Void
    let delete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggle) {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 17))
                    .foregroundStyle(item.done ? .green : item.overdue ? .pink : color)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: item.done)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.done ? L("Segna da fare", "Mark as not done") : L("Completa", "Complete"))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                if let start = item.start {
                    Text(L("Scadenza ", "Due ") + (item.allDay ? dayText(start) : "\(dayText(start)) \(timeText(start))"))
                        .font(.system(size: 11)).foregroundStyle(item.overdue ? .pink : .secondary)
                }
            }
            Spacer(minLength: 4)
            IconButton(symbol: "pencil", help: L("Modifica", "Edit"), action: edit).opacity(hovering ? 1 : 0)
            IconButton(symbol: "trash", help: L("Sposta nel cestino", "Move to trash"), action: delete).opacity(hovering ? 1 : 0)
        }
        .padding(.vertical, 3).padding(.horizontal, 4)
        .background(Color.white.opacity(hovering ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

/// Title, due date and notes of one reminder.
struct TaskEditor: View {
    let item: Item
    let tasks: Tasks
    let done: () -> Void
    @State private var title: String
    @State private var notes: String
    @State private var hasDue: Bool
    @State private var allDay: Bool
    @State private var due: Date

    init(item: Item, tasks: Tasks, done: @escaping () -> Void) {
        self.item = item
        self.tasks = tasks
        self.done = done
        _title = State(initialValue: item.title)
        _notes = State(initialValue: item.notes)
        _hasDue = State(initialValue: item.start != nil)
        _allDay = State(initialValue: item.allDay)
        _due = State(initialValue: item.start ?? Date())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("Titolo", "Title"), text: $title).textFieldStyle(.roundedBorder)
            HStack {
                Toggle(L("Scadenza", "Due"), isOn: $hasDue)
                if hasDue {
                    Toggle(L("Tutto il giorno", "All day"), isOn: $allDay)
                    DatePicker("", selection: $due, displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
                        .labelsHidden()
                }
            }
            .font(.system(size: 12)).toggleStyle(.checkbox)
            TextEditor(text: $notes).font(.system(size: 12)).frame(height: 60)
                .scrollContentBackground(.hidden).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel(L("Note", "Notes"))
            HStack {
                Spacer()
                Chip(title: L("Annulla", "Cancel"), action: done)
                Chip(title: L("Salva", "Save"), color: .blue) {
                    if tasks.update(item, title: title, due: hasDue ? due : nil, allDay: allDay, notes: notes) { done() }
                }
            }
        }
        .padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}
