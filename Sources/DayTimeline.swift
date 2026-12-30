import AppKit
import SwiftUI

/// Today's workday on one line: the time gone, the events in their colours and a marker for now.
struct DayTimeline: View {
    @ObservedObject var agenda: Agenda
    @ObservedObject var settings: Settings
    @ObservedObject var preparation: Preparation
    /// The event under the pointer, whose details open below the bar and stay while the pointer is on them.
    @State private var hovered: String?
    @State private var closing: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// An event and its row: events that overlap share the height of the bar, one row each.
    struct Placed: Identifiable {
        let item: Item
        let lane: Int
        let lanes: Int
        var id: String { item.id }
    }

    private static let gap: CGFloat = 3
    private static let cardWidth: CGFloat = 270

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let calendar = Calendar.current
            let from = min(settings.workStart, 23)
            let to = min(max(settings.workEnd, from + 1), 24)
            let start = calendar.startOfDay(for: context.date).addingTimeInterval(Double(from) * 3600)
            let total = Double(to - from) * 3600
            let items = agenda.events.filter { item in !item.allDay && item.start.map { calendar.isDateInToday($0) } == true }
            let placed = Self.place(items)
            // The bar grows with the overlaps, up to three rows high; more rows share that height.
            let rows = min(placed.map(\.lanes).max() ?? 1, 3)
            let inner: CGFloat = rows == 1 ? 24 : CGFloat(rows) * 18 + CGFloat(rows - 1) * Self.gap
            let bar = inner + 10
            let hours = Array(stride(from: from, through: to, by: to - from > 8 ? 2 : 1))
            GeometryReader { space in
                let width = space.size.width
                let x: (Date) -> CGFloat = { date in CGFloat(min(max(date.timeIntervalSince(start) / total, 0), 1)) * width }
                let nowShown = context.date > start && context.date < start.addingTimeInterval(total)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.045))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
                        .frame(width: width, height: bar)
                    // The hours already gone, filled up to now.
                    UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12)
                        .fill(LinearGradient(colors: [Module.day.color.opacity(0.06), Module.day.color.opacity(0.3)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: x(context.date), height: bar)
                    ForEach(hours, id: \.self) { hour in
                        Rectangle().fill(Color.white.opacity(0.06)).frame(width: 1, height: inner)
                            .offset(x: width * CGFloat(hour - from) / CGFloat(to - from), y: 5)
                    }
                    ForEach(placed) { place in
                        let item = place.item
                        let left = x(item.start ?? start)
                        let right = x(item.end ?? item.start ?? start)
                        let height = (inner - CGFloat(place.lanes - 1) * Self.gap) / CGFloat(place.lanes)
                        if right - left > 3 {
                            EventChip(item: item, width: max(right - left - 2, 4), height: height, on: hovered == item.id)
                                .offset(x: left + 1, y: 5 + CGFloat(place.lane) * (height + Self.gap))
                                .onHover { point(item.id, $0) }
                        }
                    }
                    if nowShown {
                        // Red, as in Calendar.
                        Capsule().fill(Color.red).frame(width: 2, height: bar + 6).offset(x: x(context.date) - 1, y: -3)
                    }
                    ForEach(hours, id: \.self) { hour in
                        Text("\(hour)").font(.system(size: 11)).foregroundStyle(.secondary)
                            .position(x: min(max(width * CGFloat(hour - from) / CGFloat(to - from), 6), width - 6), y: bar + 10)
                    }
                    if let place = placed.first(where: { $0.id == hovered }), let begin = place.item.start {
                        let middle = (x(begin) + x(place.item.end ?? begin)) / 2
                        EventCard(item: place.item, now: context.date, prepared: preparation.prepared(place.item)) { preparation.open(place.item) }
                            .frame(width: Self.cardWidth)
                            // The gap below the bar counts as the card, so the pointer can cross it.
                            .padding(.top, 22)
                            .contentShape(Rectangle())
                            .onHover { point(place.id, $0) }
                            .offset(x: min(max(middle - Self.cardWidth / 2, 0), max(width - Self.cardWidth, 0)), y: bar)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                    }
                }
                .animation(reduceMotion ? nil : .spring(duration: 0.25), value: hovered)
            }
            .frame(height: bar + 18)
            .animation(reduceMotion ? nil : .spring(duration: 0.3), value: rows)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Giornata: \(items.count) eventi oggi", "Day: \(items.count) events today"))
        }
    }

    /// Leaving the event gives the time to reach its card.
    private func point(_ id: String, _ inside: Bool) {
        closing?.cancel()
        if inside {
            hovered = id
        } else if hovered == id {
            closing = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled, hovered == id { hovered = nil }
            }
        }
    }

    /// Puts each event in the first row free at its start. Events that overlap, directly or through another,
    /// form a group, and every event of a group takes the group's number of rows, so the rest stay full height.
    static func place(_ items: [Item]) -> [Placed] {
        var placed: [Placed] = []
        var group: [(item: Item, lane: Int)] = []
        var laneEnds: [Date] = []
        var groupEnd = Date.distantPast
        func close() {
            placed += group.map { Placed(item: $0.item, lane: $0.lane, lanes: max(laneEnds.count, 1)) }
            group = []
            laneEnds = []
        }
        for item in items.sorted(by: { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }) {
            let begin = item.start ?? .distantPast
            let finish = max(item.end ?? begin, begin)
            if !group.isEmpty, begin >= groupEnd { close() }
            let lane = laneEnds.firstIndex { $0 <= begin } ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(finish) } else { laneEnds[lane] = finish }
            group.append((item, lane))
            groupEnd = group.count == 1 ? finish : max(groupEnd, finish)
        }
        close()
        return placed
    }
}

/// An event on the day's bar: its colour as a stripe on the left, a soft wash, the title and, with room, the time.
private struct EventChip: View {
    let item: Item
    let width: CGFloat
    let height: CGFloat
    let on: Bool

    var body: some View {
        let radius: CGFloat = height < 16 ? 4 : 7
        HStack(spacing: 5) {
            Rectangle().fill(item.color).frame(width: 3)
            // Too many overlaps leave no room to read a title: the pointer opens the details.
            if height >= 14 { Text(item.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1) }
            if width > 150, height >= 16, let start = item.start {
                Text("\(timeText(start))–\(timeText(item.end ?? start))").font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.8)).lineLimit(1).fixedSize()
            }
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .leading)
        .background(item.color.opacity(on ? 0.5 : 0.3))
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .contentShape(Rectangle())
        .help("\(item.start.map(timeText) ?? "")–\(item.end.map(timeText) ?? "") · \(item.title)")
    }
}

/// The details of the event under the pointer: what is happening with it now, then a row with an icon for each fact.
private struct EventCard: View {
    let item: Item
    let now: Date
    let prepared: Bool
    let prepare: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Circle().fill(item.color).frame(width: 7, height: 7)
                    Text(status).font(.system(size: 11, weight: .semibold)).foregroundStyle(item.color)
                        .lineLimit(1)
                }
                Text(item.title).font(.system(size: 14, weight: .bold)).lineLimit(2)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(item.color.opacity(0.16))
            VStack(alignment: .leading, spacing: 7) {
                if let start = item.start {
                    row("clock", L("Orario", "Time"), "\(timeText(start)) – \(timeText(item.end ?? start))")
                    row("timer", L("Durata", "Duration"), duration(from: start, to: item.end ?? start))
                }
                if !item.organizer.isEmpty { row("person", L("Organizzatore", "Organizer"), item.organizer) }
                row("calendar", L("Calendario", "Calendar"), item.calendar)
                if item.attendees > 0 { row("person.2", L("Invitati", "Invited"), L("\(item.attendees) persone", "\(item.attendees) people")) }
                if !item.location.isEmpty { row("mappin.and.ellipse", L("Luogo", "Place"), item.location) }
                if let host = item.link?.host { row("video", L("Video", "Video"), host.replacingOccurrences(of: "www.", with: "")) }
                if (item.end ?? item.start ?? now) > now || prepared {
                    HStack(spacing: 8) {
                        Pill(title: prepared ? L("Apri scheda", "Open brief") : L("Prepara", "Prepare"), symbol: prepared ? "checkmark" : "sparkles",
                             main: true, ink: WidgetKind.reminders.fillColor, action: prepare)
                        if let link = item.link, (item.end ?? now) > now { Pill(title: L("Entra", "Join")) { NSWorkspace.shared.open(link) } }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(12)
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .background(Color(white: 0.11).opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 18, y: 10)
        .environment(\.colorScheme, .dark)
    }

    private var status: String {
        guard let start = item.start else { return "" }
        let end = item.end ?? start
        let minutes = { (date: Date) in max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up))) }
        if now >= end { return L("Concluso", "Ended") }
        if now >= start { return L("In corso · finisce tra \(minutes(end)) min", "Now · ends in \(minutes(end)) min") }
        return countdown(to: start).capitalizedFirst
    }

    private func duration(from start: Date, to end: Date) -> String {
        let minutes = Int((end.timeIntervalSince(start) / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    private func row(_ symbol: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 14)
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
            Text(value).font(.system(size: 11, weight: .semibold)).lineLimit(1)
        }
    }
}
