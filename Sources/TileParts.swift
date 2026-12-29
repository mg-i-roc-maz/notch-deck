import SwiftUI

// What the tiles of the dashboard are made of: the name, the big value, the buttons, the bars and the lines.

/// A warning, readable on every tile's colour.
let alertColor = RGB(0xffd25e).color

private struct TileNamedKey: EnvironmentKey { static let defaultValue = true }
private struct TileOpenKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }

extension EnvironmentValues {
    /// Whether tiles show their names; without them they are lower.
    var tileNamed: Bool {
        get { self[TileNamedKey.self] }
        set { self[TileNamedKey.self] = newValue }
    }
    /// What a click on the tile does, if anything.
    var tileOpen: (() -> Void)? {
        get { self[TileOpenKey.self] }
        set { self[TileOpenKey.self] = newValue }
    }
}

/// The name of a tile, or what is happening in it; a button where the tile opens something, so the keyboard reaches it too.
/// Where names are hidden, a small icon takes its place on the tiles one row high.
struct TileHead: View {
    let kind: WidgetKind
    var title: String?
    /// A light before the name: green for something that is on.
    var light: Color?
    @Environment(\.tileNamed) private var named
    @Environment(\.tileOpen) private var open

    var body: some View {
        if let open {
            Button(action: open) { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Apri \(kind.title)", "Open \(kind.title)") + (title.map { ": " + $0 } ?? ""))
        } else {
            label.accessibilityElement(children: .ignore).accessibilityLabel(title ?? kind.title)
        }
    }

    private var label: some View {
        HStack(spacing: 5) {
            if let light { Circle().fill(light).frame(width: 7, height: 7) }
            if named {
                Text(title ?? kind.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(title == nil ? 1 : 0.8)
            } else {
                Image(systemName: kind.icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(kind.iconColor).frame(width: 14)
            }
        }
        .frame(height: 15)
    }
}

/// A tile one row high: its name above and its content on the last line, or both on one line where names are hidden.
struct TileRow<Content: View>: View {
    let kind: WidgetKind
    var title: String?
    var light: Color?
    @ViewBuilder var content: Content
    @Environment(\.tileNamed) private var named

    var body: some View {
        if named {
            VStack(alignment: .leading, spacing: 0) {
                TileHead(kind: kind, title: title, light: light)
                Spacer(minLength: 0)
                content.frame(minHeight: 25)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 6) {
                TileHead(kind: kind, title: title, light: light)
                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

/// The value of a tile and a short note next to it.
struct Glance: View {
    let value: String
    var note = ""
    var color = Color.white
    var noteColor = Color.white.opacity(0.85)
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(value).font(.system(size: 20, weight: .semibold)).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
            if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(noteColor).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .frame(height: 24)
        .accessibilityElement(children: .combine)
    }
}

/// Everything is fine, said with a tick.
struct AllGood: View {
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 15, weight: .bold))
            Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
        }
        .frame(height: 24)
        .accessibilityElement(children: .combine)
    }
}

/// A line of small text.
struct Small: View {
    let text: String
    var lines = 2
    init(_ text: String, lines: Int = 2) { (self.text, self.lines) = (text, lines) }
    var body: some View { Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).lineLimit(lines) }
}

/// The title of a column in a wide tile.
struct ColumnTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).frame(height: 14) }
}

/// A button with words. The main one is white, with the words in the tile's colour.
struct Pill: View {
    let title: String
    var symbol: String?
    var main = false
    /// The words on white.
    var ink = Color.black
    /// Low, for the rows of a list.
    var low = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: low ? 9 : 10, weight: .bold)) }
                Text(title).lineLimit(1)
            }
            .font(.system(size: low ? 11 : 12, weight: .semibold)).fixedSize()
            .foregroundStyle(main ? ink : .white)
            .padding(.horizontal, low ? 9 : 11).frame(height: low ? 19 : 25)
            .background(main ? Color.white.opacity(hovering ? 0.88 : 1) : Color.white.opacity(hovering ? 0.32 : 0.2), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .opacity(enabled ? 1 : 0.55)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

/// A round button: lighter under the pointer, white when it is the main one or when what it switches is on.
struct TileButton: View {
    let symbol: String
    let help: String
    var side: CGFloat = 24
    /// The symbol's colour on white; nil for a button that is not the main one.
    var ink: Color?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: side * 0.45, weight: .semibold)).foregroundStyle(ink ?? .white)
                .frame(width: side, height: side)
                .background(Color.white.opacity(ink != nil ? (hovering ? 0.88 : 1) : hovering ? 0.34 : 0.22), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A bar five points high, with a mark where time is.
struct ThinBar: View {
    let share: Double
    var color = Color.white
    var mark: Double?

    var body: some View {
        GrowBar(value: share, color: color).frame(height: 5)
            .overlay {
                if let mark {
                    GeometryReader { space in
                        Capsule().fill(Color.white).frame(width: 2, height: 9)
                            .shadow(color: .black.opacity(0.5), radius: 0.5)
                            .position(x: space.size.width * min(max(mark, 0), 1), y: space.size.height / 2)
                    }
                }
            }
    }
}

/// A name, its value and a bar, with a line below where there is room.
struct Meter: View {
    let name: String
    let value: String
    let share: Double
    var alert = false
    var note = ""
    var mark: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
                Text(value).monospacedDigit().fontWeight(.semibold).foregroundStyle(alert ? alertColor : .white).lineLimit(1).fixedSize()
            }
            .font(.system(size: 11, weight: .medium)).frame(height: 14)
            ThinBar(share: share, color: alert ? alertColor : .white, mark: mark)
            if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).frame(height: 13) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A line of a list in a tile: a dot, the text and a note at the end.
struct Line: View {
    let text: String
    var note = ""
    var color = Color.white

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
            if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).fixedSize() }
        }
        .frame(height: 16)
        .accessibilityElement(children: .combine)
    }
}

/// How long ago, in a word: "10 min", "2 h", "ieri", "gio 31".
func agoText(_ date: Date) -> String {
    let minutes = Int(Date().timeIntervalSince(date) / 60)
    if minutes < 1 { return L("ora", "now") }
    if minutes < 60 { return "\(minutes) min" }
    if Calendar.current.isDateInToday(date) { return "\(minutes / 60) h" }
    if Calendar.current.isDateInYesterday(date) { return L("ieri", "yesterday") }
    return shortDay(date)
}

func shortDay(_ date: Date) -> String { date.formatted(.dateTime.weekday(.abbreviated).day()) }
