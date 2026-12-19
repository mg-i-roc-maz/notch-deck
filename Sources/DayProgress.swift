import SwiftUI

/// Today's events and reminders on one timeline, with how far the workday has gone.
struct DayProgressView: View {
    @ObservedObject var agenda: Agenda
    @ObservedObject var tasks: Tasks
    @ObservedObject var settings: Settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let color = Module.day.color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let items = today
            let finished = items.filter { finishedAt($0, now) }.count
            let workday = workdayProgress(now)
            VStack(alignment: .leading, spacing: 10) {
                ModuleHeader(title: Module.day.title, detail: L("\(items.count) elementi oggi", "\(items.count) items today")) {
                    StatusPill(text: L("\(Int(workday * 100))% della giornata", "\(Int(workday * 100))% of the day"), color: color)
                }
                banner(items, now: now)
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 8) {
                        ZStack {
                            Ring(value: workday, color: color, size: 112)
                            Ring(value: items.isEmpty ? 0 : Double(finished) / Double(items.count), color: .green, size: 84, delay: 0.12)
                            Text(timeText(now)).font(.system(size: 15, weight: .bold)).monospacedDigit()
                        }
                        .frame(width: 116, height: 116)
                        .accessibilityElement()
                        .accessibilityLabel(L("Giornata al \(Int(workday * 100))%, fatti \(finished) di \(items.count)",
                                              "Workday at \(Int(workday * 100))%, \(finished) of \(items.count) done"))
                        VStack(spacing: 3) {
                            StatRow(title: L("Giornata", "Workday"), value: "\(Int(workday * 100))%", color: color)
                            StatRow(title: L("Fatti", "Done"), value: "\(finished)/\(items.count)", color: .green)
                        }
                    }
                    .frame(width: 130)
                    ScrollView {
                        LeadingStack(spacing: 0) {
                            if items.isEmpty { Muted(L("Niente in programma oggi", "Nothing planned today")).padding(.top, 4) }
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in row(item, now: now).arrive(index) }
                            if let bedtime {
                                TimelineRow(state: bedtime <= now ? .now : .next, color: color, ring: color.opacity(0.6),
                                            time: timeText(bedtime), title: L("Ora di dormire", "Bedtime")) {
                                    if bedtime > now { Text(countdown(to: bedtime)).font(.system(size: 11)).foregroundStyle(.secondary) }
                                }
                                .arrive(items.count)
                            }
                        }
                        .background(alignment: .leading) { if items.count + (bedtime == nil ? 0 : 1) > 1 { TimelineRail() } }
                    }
                    .frame(maxWidth: .infinity)
                    .animation(reduceMotion ? nil : .spring(duration: 0.4), value: items.map(\.id))
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                        StatTile(value: "\(items.filter { $0.kind == .event }.count)", title: L("Eventi", "Events"), color: .red).frame(height: 60)
                        StatTile(value: "\(items.filter { $0.kind == .reminder }.count)", title: L("Promemoria", "Reminders"), color: .orange).frame(height: 60)
                        StatTile(value: shortDuration(freeTime(now)), title: L("Libero", "Free"), color: .green).frame(height: 60)
                        StatTile(value: bedtime.map(timeText) ?? "—", title: L("Dormire", "Bedtime"), color: color).frame(height: 60)
                    }
                    .frame(width: 150)
                }
            }
        }
        .frame(height: 300, alignment: .top)
    }

    /// The event going on, or the next thing today.
    @ViewBuilder private func banner(_ items: [Item], now: Date) -> some View {
        if let current = items.first(where: { $0.kind == .event && !$0.allDay && ($0.start ?? now) <= now && ($0.end ?? now) > now }),
           let end = current.end {
            let after = items.first { ($0.start ?? now) >= end && $0.kind == .event && !$0.allDay }
            let gap = after.flatMap { $0.start }.map { $0.timeIntervalSince(end) }
            BannerSlot(key: current.id) {
                BannerCard(icon: "record.circle", color: color, title: L("Adesso: ", "Now: ") + current.title,
                           detail: L("fino alle \(timeText(end))", "until \(timeText(end))")
                               + (gap.map { $0 > 0 ? L(" · poi \(shortDuration($0)) liberi", " · then \(shortDuration($0)) free") : "" } ?? "")) {
                    Text(shortDuration(end.timeIntervalSince(now))).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                }
            }
        } else if let next = items.first(where: { !finishedAt($0, now) && ($0.start ?? now) > now }), let start = next.start {
            BannerSlot(key: next.id) {
                BannerCard(icon: next.kind == .event ? "calendar" : "checklist", color: color,
                           title: L("Prossimo: ", "Next: ") + next.title,
                           detail: "\(timeText(start)) · \(countdown(to: start))") { EmptyView() }
            }
        } else {
            BannerSlot(key: "clear") {
                BannerCard(icon: "checkmark", color: .green, title: L("Niente altro in programma oggi", "Nothing else planned today"),
                           detail: bedtime.map { L("A dormire alle \(timeText($0))", "Bedtime at \(timeText($0))") }
                               ?? L("Il resto della giornata è libero", "The rest of the day is free")) { EmptyView() }
            }
        }
    }

    private var bedtime: Date? {
        guard settings.bedtimeOn else { return nil }
        return Calendar.current.date(bySettingHour: settings.bedtimeHour, minute: 0, second: 0, of: Date())
    }

    private var today: [Item] {
        let calendar = Calendar.current
        let events = settings.dayEvents ? agenda.events.filter { $0.start.map(calendar.isDateInToday) ?? false } : []
        let reminders = settings.dayReminders
            ? agenda.reminders.filter { item in item.start.map(calendar.isDateInToday) ?? false } : []
        return (events + reminders).sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
    }

    private func finishedAt(_ item: Item, _ now: Date) -> Bool {
        item.kind == .reminder ? item.done : (item.end ?? now) <= now
    }

    /// How much of the workday set in Settings has gone.
    private func workdayProgress(_ now: Date) -> Double {
        let calendar = Calendar.current
        guard let start = calendar.date(bySettingHour: settings.workStart, minute: 0, second: 0, of: now) else { return 0 }
        let end = calendar.date(bySettingHour: min(settings.workEnd, 23), minute: settings.workEnd >= 24 ? 59 : 0, second: 0, of: now) ?? start
        guard end > start else { return 0 }
        return min(max(now.timeIntervalSince(start) / end.timeIntervalSince(start), 0), 1)
    }

    /// Time left in the workday outside timed events.
    private func freeTime(_ now: Date) -> TimeInterval {
        let calendar = Calendar.current
        guard let end = calendar.date(bySettingHour: min(settings.workEnd, 23), minute: settings.workEnd >= 24 ? 59 : 0, second: 0, of: now),
              end > now else { return 0 }
        let start = max(now, calendar.date(bySettingHour: settings.workStart, minute: 0, second: 0, of: now) ?? now)
        guard end > start else { return 0 }
        var busy: [(Date, Date)] = []
        for item in today where item.kind == .event && !item.allDay {
            guard let from = item.start, let to = item.end else { continue }
            let a = max(from, start), b = min(to, end)
            if b > a { busy.append((a, b)) }
        }
        // Overlapping meetings count once.
        var taken: TimeInterval = 0
        var reach = start
        for (a, b) in busy.sorted(by: { $0.0 < $1.0 }) where b > reach {
            taken += b.timeIntervalSince(max(a, reach))
            reach = b
        }
        return max(0, end.timeIntervalSince(start) - taken)
    }

    @ViewBuilder private func row(_ item: Item, now: Date) -> some View {
        let state: StepState = finishedAt(item, now) ? .done
            : item.kind == .event && !item.allDay && (item.start ?? now) <= now ? .now : .next
        TimelineRow(state: state, color: color, ring: item.kind == .reminder ? .orange : item.color.opacity(0.9),
                    time: item.allDay ? L("giorno", "all day") : item.start.map(timeText) ?? "", title: item.title) {
            switch state {
            case .now: Text(L("ora", "now")).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            case .next where !item.allDay && (item.start ?? now) > now:
                Text(countdown(to: item.start ?? now)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            default: EmptyView()
            }
            if item.kind == .reminder {
                Button { tasks.toggle(item) } label: {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 15))
                        .foregroundStyle(item.done ? .green : .secondary)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.done ? L("Segna da fare", "Mark as not done") : L("Completa", "Complete"))
            }
        }
    }
}

/// "2 h 10", "45 min": short enough for a tile.
func shortDuration(_ seconds: TimeInterval) -> String {
    let minutes = max(0, Int(seconds / 60))
    if minutes < 60 { return "\(minutes) min" }
    return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60)"
}
