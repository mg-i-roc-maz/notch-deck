import SwiftUI

enum CalendarFilter: String, CaseIterable {
    case all, events, reminders, overdue
    var title: String {
        switch self {
        case .all: return L("Tutto", "All")
        case .events: return L("Eventi", "Events")
        case .reminders: return L("Promemoria", "Reminders")
        case .overdue: return L("Scaduti", "Overdue")
        }
    }
}

struct CalendarModuleView: View {
    @ObservedObject var agenda: Agenda
    @State private var query = ""
    @State private var searching = false
    @State private var filter = CalendarFilter.all
    @State private var day: Date?
    @State private var month = Date()
    @State private var opened: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let color = Module.calendar.color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 10) {
                ModuleHeader(title: Module.calendar.title, detail: month.formatted(.dateTime.month(.wide).year())) {
                    let today = agenda.events.filter { $0.start.map(Calendar.current.isDateInToday) ?? false }.count
                    StatusPill(text: L("\(today) oggi", "\(today) today"), icon: "calendar", color: color)
                    Chip(title: L("Oggi", "Today")) { day = nil; month = Date(); filter = .all }
                    IconButton(symbol: "magnifyingglass", help: L("Cerca", "Search"), active: searching) {
                        searching.toggle()
                        if !searching { query = "" }
                    }
                    IconButton(symbol: "macwindow", help: L("Apri la finestra Calendario", "Open the Calendar window")) {
                        Windows.toggle("calendar", Module.calendar.title, size: NSSize(width: 820, height: 560)) {
                            CalendarWindow(agenda: agenda)
                        }
                    }
                }
                banner(context.date)
                HStack(alignment: .top, spacing: 14) {
                    MonthGrid(month: $month, selected: $day, compact: true, tint: color, marks: marks)
                        .frame(width: 196)
                    ScrollView {
                        LeadingStack(spacing: 0) {
                            if visible.isEmpty { Muted(L("Niente da mostrare", "Nothing to show")).padding(.top, 4) }
                            ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                                row(item, now: context.date)
                                    .arrive(index)
                                    .onTapGesture { withAnimation(.spring(duration: 0.3)) { opened = opened == item.id ? nil : item.id } }
                            }
                        }
                        .background(alignment: .leading) { if visible.count > 1 { TimelineRail() } }
                    }
                    .frame(maxWidth: .infinity)
                    filters.frame(width: 150)
                }
                .animation(reduceMotion ? nil : .spring(duration: 0.4), value: visible.map(\.id))
            }
        }
        .frame(height: 300, alignment: .top)
    }

    /// The next meeting, beating in its last five minutes; the search field while searching.
    @ViewBuilder private func banner(_ now: Date) -> some View {
        if searching {
            TextField(L("Titolo, luogo, note o calendario", "Title, place, notes or calendar"), text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(height: 52)
        } else if agenda.eventsDenied {
            BannerCard(icon: "lock", color: .orange, title: L("Nessun accesso ai calendari", "No access to Calendars"),
                       detail: L("Apri le impostazioni e attivalo", "Open the settings and turn it on")) {
                Chip(title: L("Apri", "Open")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                }
            }
            .frame(height: 52)
        } else if let next = agenda.meetings.first, let start = next.start {
            let left = start.timeIntervalSince(now)
            let place = [next.location, next.calendar].first { !$0.isEmpty } ?? ""
            let hours = "\(timeText(start))–\(next.end.map(timeText) ?? "")"
            BannerSlot(key: next.id + (left <= 0 ? "now" : "")) {
                BannerCard(icon: left <= 0 ? "video" : "bell.badge", color: left < 300 ? color : .white, pulse: left > 0 && left < 300,
                           title: left <= 0 ? L("Adesso: ", "Now: ") + next.title : "\(countdown(to: start).capitalizedFirst): \(next.title)",
                           detail: place.isEmpty ? hours : "\(place) · \(hours)") {
                    if let link = next.link { Chip(title: L("Entra", "Join"), color: .blue) { NSWorkspace.shared.open(link) } }
                }
            }
        } else {
            let upcoming = agenda.events.first { ($0.start ?? now) > now }
            BannerSlot(key: "free") {
                BannerCard(icon: "sun.max", color: .green, title: L("Nessuna riunione oggi", "No meetings today"),
                           detail: upcoming.map { L("Prossimo: \($0.title) · \(dayText($0.start ?? now))", "Next: \($0.title) · \(dayText($0.start ?? now))") }
                               ?? L("Calendario libero nelle prossime settimane", "Nothing planned in the coming weeks")) { EmptyView() }
            }
        }
    }

    @ViewBuilder private func row(_ item: Item, now: Date) -> some View {
        let state: StepState = item.kind == .reminder ? (item.done ? .done : .next)
            : (item.end ?? now) <= now ? .done : (item.start ?? now) <= now ? .now : .next
        let start = item.start ?? now
        let today = Calendar.current.isDateInToday(start)
        VStack(alignment: .leading, spacing: 2) {
            TimelineRow(state: state, color: item.overdue ? .pink : color,
                        ring: item.kind == .reminder ? .orange : item.color.opacity(0.9),
                        time: item.start == nil ? "—" : item.allDay || !today ? dayText(start) : timeText(start),
                        title: item.title) {
                switch state {
                case .now: Text(L("ora", "now")).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                case .next where item.overdue:
                    Text(L("scaduto", "overdue")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.pink)
                case .next where today && !item.allDay:
                    Text(countdown(to: start)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                case .next where !today && !item.allDay:
                    Text(timeText(start)).font(.system(size: 11)).foregroundStyle(.secondary)
                default: EmptyView()
                }
            }
            if opened == item.id {
                VStack(alignment: .leading, spacing: 4) {
                    let where_ = [item.location, item.calendar].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !where_.isEmpty { Muted(where_).lineLimit(2) }
                    if item.kind == .event, !item.allDay, let end = item.end { Muted("\(timeText(start)) – \(timeText(end))") }
                    if !item.notes.isEmpty { Muted(item.notes).lineLimit(5) }
                    if let link = item.link { Chip(title: L("Entra nella riunione", "Join meeting"), color: .blue) { NSWorkspace.shared.open(link) } }
                }
                .padding(.leading, 24).padding(.bottom, 6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The filters as tiles with their counts; the chosen one again goes back to everything.
    private var filters: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
            ForEach(CalendarFilter.allCases, id: \.self) { item in
                StatTile(value: "\(count(item))", title: item.title, color: tint(item), selected: filter == item) {
                    filter = filter == item ? .all : item
                }
                .frame(height: 60)
            }
        }
    }

    private func tint(_ filter: CalendarFilter) -> Color {
        switch filter {
        case .all: return .white
        case .events: return color
        case .reminders: return .orange
        case .overdue: return .pink
        }
    }

    private func count(_ filter: CalendarFilter) -> Int {
        let now = Date()
        switch filter {
        case .all: return count(.events) + agenda.reminders.filter { !$0.done && $0.start != nil }.count
        case .events: return agenda.events.filter { ($0.end ?? now) > now }.count
        case .reminders: return agenda.reminders.filter { !$0.done }.count
        case .overdue: return agenda.reminders.filter(\.overdue).count
        }
    }

    /// Days that have something, for the dots in the month grid.
    private var marks: Set<DateComponents> {
        Set((agenda.events + agenda.reminders.filter { !$0.done }).compactMap { $0.start }
            .map { Calendar.current.dateComponents([.year, .month, .day], from: $0) })
    }

    private var visible: [Item] {
        let now = Date()
        var items: [Item]
        switch filter {
        case .all: items = agenda.events + agenda.reminders.filter { !$0.done && $0.start != nil }
        case .events: items = agenda.events
        case .reminders: items = agenda.reminders.filter { !$0.done }
        case .overdue: items = agenda.reminders.filter(\.overdue)
        }
        if let day {
            items = items.filter { $0.start.map { Calendar.current.isDate($0, inSameDayAs: day) } ?? false }
        } else if filter != .overdue {
            // Today's finished events stay as done; older ones and the past days go.
            items = items.filter { $0.kind == .reminder || ($0.end ?? now) > now || Calendar.current.isDateInToday($0.start ?? now) }
        }
        return items.filter { $0.matches(query) }
            .sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
            .prefix(40).map { $0 }
    }
}

extension String {
    /// "in 4 min" → "In 4 min", to open a sentence.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// One event or reminder; tapping it shows the details.
struct ItemRow: View {
    let item: Item
    var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                if let start = item.start {
                    Text(item.allDay ? dayText(start) : timeText(start))
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(item.overdue ? .red : .blue)
                    if !item.allDay, let end = item.end { Muted(timeText(end)) }
                    if !item.allDay, !Calendar.current.isDateInToday(start) { Muted(dayText(start)) }
                } else {
                    Muted(L("Senza data", "No date"))
                }
            }
            .frame(width: 64, alignment: .trailing)
            RoundedRectangle(cornerRadius: 2).fill(item.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if item.kind == .reminder { Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 11)) }
                    Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(expanded ? 3 : 1)
                }
                Muted([item.location, item.calendar].filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
                if expanded {
                    if let start = item.start, item.kind == .event, start > Date() { Muted(countdown(to: start)) }
                    if !item.notes.isEmpty { Muted(item.notes).lineLimit(6) }
                    if let link = item.link { Chip(title: L("Entra nella riunione", "Join meeting"), color: .blue) { NSWorkspace.shared.open(link) } }
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A month of days with dots where something is planned.
struct MonthGrid: View {
    @Binding var month: Date
    @Binding var selected: Date?
    var compact = false
    var tint: Color = .blue
    let marks: Set<DateComponents>

    private let calendar = Calendar.current

    var body: some View {
        VStack(spacing: compact ? 4 : 8) {
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain)
                    .accessibilityLabel(L("Mese precedente", "Previous month"))
                Spacer()
                Text(month.formatted(.dateTime.month(.wide).year())).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain)
                    .accessibilityLabel(L("Mese successivo", "Next month"))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: compact ? 2 : 6) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { Text($0.element).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary) }
                ForEach(Array(days.enumerated()), id: \.offset) { _, date in
                    if let date { cell(date) } else { Color.clear.frame(height: compact ? 26 : 44) }
                }
            }
        }
    }

    private func cell(_ date: Date) -> some View {
        let isSelected = selected.map { calendar.isDate($0, inSameDayAs: date) } ?? false
        let today = calendar.isDateInToday(date)
        let marked = marks.contains(calendar.dateComponents([.year, .month, .day], from: date))
        return Button { selected = isSelected ? nil : date } label: {
            VStack(spacing: 1) {
                Text("\(calendar.component(.day, from: date))")
                    .font(.system(size: compact ? 12 : 14, weight: today ? .bold : .regular))
                    .foregroundStyle(isSelected ? .black : (today ? tint : .white))
                Circle().fill(marked ? tint : .clear).frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity).frame(height: compact ? 26 : 44)
            .background(isSelected ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
    }

    private var weekdays: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    private var days: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let lead = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: lead) + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: interval.start) }
    }

    private func shift(_ months: Int) {
        month = calendar.date(byAdding: .month, value: months, to: month) ?? month
    }
}

/// The whole month, with the events and reminders of the chosen day.
struct CalendarWindow: View {
    @ObservedObject var agenda: Agenda
    @State private var month = Date()
    @State private var selected: Date? = Date()
    @State private var opened: String?

    var body: some View {
        let monthItems = items(for: month)
        HStack(alignment: .top, spacing: 20) {
            MonthGrid(month: $month, selected: $selected,
                      marks: Set(monthItems.compactMap { $0.start }.map { Calendar.current.dateComponents([.year, .month, .day], from: $0) }))
                .frame(minWidth: 420)
            VStack(alignment: .leading, spacing: 10) {
                Text(selected.map { $0.formatted(date: .complete, time: .omitted) } ?? L("Tutto il mese", "Whole month"))
                    .font(.system(size: 15, weight: .bold))
                ScrollView {
                    LeadingStack(spacing: 10) {
                        let shown = monthItems.filter { item in
                            guard let selected else { return true }
                            return item.start.map { Calendar.current.isDate($0, inSameDayAs: selected) } ?? false
                        }
                        if shown.isEmpty { Muted(L("Niente in programma", "Nothing planned")) }
                        ForEach(shown) { item in
                            ItemRow(item: item, expanded: opened == item.id)
                                .onTapGesture { opened = opened == item.id ? nil : item.id }
                        }
                    }
                }
            }
            .frame(minWidth: 300)
        }
        .frame(minWidth: 760, minHeight: 480)
        .onAppear { agenda.refresh(ask: [.event]) }
    }

    private func items(for month: Date) -> [Item] {
        guard let start = Calendar.current.dateInterval(of: .month, for: month)?.start else { return [] }
        let reminders = agenda.reminders.filter { item in
            item.start.map { Calendar.current.isDate($0, equalTo: month, toGranularity: .month) } ?? false
        }
        return (agenda.events(from: start, days: 31) + reminders)
            .sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
    }
}
