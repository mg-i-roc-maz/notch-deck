import AppKit
import SwiftUI

/// The first tile: a Health reminder waiting, the next meeting or the day. Large unless another tile takes its room.
struct EventTile: View {
    @ObservedObject var model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings
    @ObservedObject var agenda: Agenda
    @ObservedObject var health: Health
    let size: TileSize
    @State private var hovering = false

    private struct Act {
        let title: String
        let symbol: String
        var main = false
        let run: () -> Void
    }

    private struct Face {
        let top: String
        let title: String
        let detail: String
        var beat: Color?
        var acts: [Act] = []
        var opens: Module?
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            tile(face(context.date))
        }
    }

    private func tile(_ face: Face) -> some View {
        let open = face.opens.flatMap { settings.isOn($0) ? $0 : nil }
        let short = settings.hideWidgetHeaders && size != .large
        return VStack(alignment: .leading, spacing: size == .large ? 3 : 1) {
            if !short {
                HStack(spacing: 5) {
                    if let beat = face.beat { NowDot(color: beat, size: 6) }
                    Text(face.top).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
                .padding(.trailing, size == .large ? 0 : 20)
            }
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: size == .large ? 3 : 1) {
                    Text(face.title).font(.system(size: size == .large ? 20 : 14, weight: .semibold)).lineLimit(size == .large ? 2 : 1)
                    Text(short ? face.top + " · " + face.detail : face.detail).font(.system(size: size == .large ? 12 : 11))
                        .foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if size == .medium {
                    ForEach(Array(face.acts.prefix(2).enumerated()), id: \.offset) { _, act in pill(act) }
                } else if size == .small, let act = face.acts.first(where: \.main) {
                    TileButton(symbol: act.symbol, help: act.title, action: act.run)
                }
            }
            Spacer(minLength: 0)
            if size == .large {
                HStack(spacing: 8) {
                    ForEach(Array(face.acts.enumerated()), id: \.offset) { _, act in pill(act) }
                    if face.opens == .calendar, open != nil {
                        pill(Act(title: L("Agenda", "Agenda"), symbol: "calendar") { model.module = .calendar })
                    }
                }
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TileSurface(fill: dashboard.current.solid == true ? RGB(0x1f5fc4).color : nil, lit: hovering && open != nil && !dashboard.editing))
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { if let open, !dashboard.editing { model.module = open } }
        .overlay(alignment: .topTrailing) {
            if size != .large, !dashboard.editing, !settings.hideWidgetHeaders {
                SizeButton(large: false, title: L("Ingrandisci il prossimo evento", "Enlarge the next event")) { dashboard.resize(nil, .small) }
                    .opacity(hovering ? 1 : 0)
            }
        }
        .opacity(dashboard.editing ? 0.6 : 1)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .contextMenu {
            if size != .large, !dashboard.editing { Button(L("Grande", "Large")) { dashboard.resize(nil, .small) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Prossimo evento", "Next event"))
    }

    private func pill(_ act: Act) -> some View {
        Button(action: act.run) {
            Text(act.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(act.main ? Color(red: 0.09, green: 0.27, blue: 0.58) : .white)
                .padding(.horizontal, 13).frame(height: 27)
                .background(act.main ? Color.white : Color.white.opacity(0.2), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .disabled(dashboard.editing)
    }

    private func face(_ now: Date) -> Face {
        let next = agenda.meetings.first
        let left = next?.start?.timeIntervalSince(now) ?? .infinity
        // A meeting about to start comes before a Health reminder, and the reminder before a later one.
        if left >= 15 * 60, let nudge = health.signal {
            return Face(top: L("Salute", "Health"), title: nudge.title, detail: nudge.detail, beat: Module.health.color, acts: [
                Act(title: L("Fatto", "Done"), symbol: "checkmark", main: true) { health.complete(nudge) },
                Act(title: L("Dopo", "Later"), symbol: "clock") { health.later(nudge) },
            ], opens: .health)
        }
        if let next, let start = next.start {
            let hours = size == .small ? timeText(start) : "\(timeText(start))–\(next.end.map(timeText) ?? "")"
            return Face(top: left <= 0 ? L("Adesso", "Now") : countdown(to: start).capitalizedFirst, title: next.title,
                        detail: hours + (next.location.isEmpty ? "" : " · \(next.location)"), beat: left < 300 ? .red : nil,
                        acts: next.link.map { link in [Act(title: L("Entra", "Join"), symbol: "video.fill", main: true) { NSWorkspace.shared.open(link) }] } ?? [],
                        opens: .calendar)
        }
        return Face(top: greeting(now), title: now.formatted(size == .small ? .dateTime.weekday(.abbreviated).day().month(.abbreviated)
                                                               : .dateTime.weekday(.wide).day().month(.wide)).capitalizedFirst,
                    detail: L("Nessun altro evento oggi", "Nothing else today"), opens: .calendar)
    }

    private func greeting(_ now: Date) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        if hour < 12 { return L("Buongiorno", "Good morning") }
        if hour < 18 { return L("Buon pomeriggio", "Good afternoon") }
        return L("Buonasera", "Good evening")
    }
}

/// The tile's plate: a veil of white with a thin edge, or its own colour.
struct TileSurface: View {
    let fill: Color?
    let lit: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        shape.fill(fill ?? Color.white.opacity(0.075))
            .overlay(shape.fill(Color.white.opacity(lit ? 0.07 : 0)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }
}

/// The white button in the corner that makes a tile large, or small again.
struct SizeButton: View {
    let large: Bool
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
                .frame(width: 24, height: 24)
                .background(Color.white, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .padding(7)
        .help(title)
        .accessibilityLabel(title)
    }
}
