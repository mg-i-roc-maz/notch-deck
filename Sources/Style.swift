import SwiftUI

// The look every section shares, first drawn for Health: a colour per section, a banner for what is happening now,
// rings that draw themselves, a timeline of done, now and next, and tiles that lift under the pointer.

extension Module {
    /// The section's own colour: the banner, the header pill, the signals on its tab.
    var color: Color {
        switch self {
        case .today: return .blue
        case .calendar: return .red
        case .todo: return .orange
        case .notes: return .yellow
        case .language: return .pink
        case .shelf: return .brown
        case .clipboard: return .cyan
        case .day: return .indigo
        case .health: return .green
        case .screenTime: return .purple
        case .system: return .teal
        case .dev: return .mint
        case .settings: return Color(white: 0.75)
        }
    }
}

/// Small capitals over a group, as in Health.
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
    }
}

/// A coloured capsule next to a module title: a count, a total, a state.
struct StatusPill: View {
    let text: String
    var icon: String?
    let color: Color
    var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let icon { Label(text, systemImage: icon) } else { Text(text) }
        }
        .font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
        .lineLimit(1)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(color.opacity(0.16), in: Capsule())
        .symbolEffect(.pulse, options: .repeating, isActive: pulse && !reduceMotion)
    }
}

/// The row at the top of a module: what is happening now, or next. It beats while it asks for something.
struct BannerCard<Trailing: View>: View {
    let icon: String
    let color: Color
    var pulse = false
    var dashed = false
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background {
                    if pulse {
                        Pulse(color: color.opacity(0.2), side: 34, corner: 11, seconds: 1.1, beats: [("transform.scale", 1, 1.18)]).id(color)
                    } else {
                        RoundedRectangle(cornerRadius: 11).fill(color.opacity(0.2))
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(color.opacity(pulse ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(color.opacity(pulse || dashed ? 0.3 : 0), style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 3] : []))
        }
    }
}

/// A coloured shape that beats, moved by Core Animation: an endless SwiftUI animation wakes the app at every frame.
final class PulseView: NSView {
    private let shape = CALayer()
    private let beats: [CABasicAnimation]

    /// - beats: what changes, from and to. With one way only, each beat starts over instead of coming back.
    init(color: NSColor, side: CGFloat, corner: CGFloat, seconds: Double, back: Bool = true, beats: [(key: String, from: Double, to: Double)]) {
        self.beats = beats.map { key, from, to in
            let beat = CABasicAnimation(keyPath: key)
            (beat.fromValue, beat.toValue) = (from, to)
            beat.duration = seconds
            beat.autoreverses = back
            beat.repeatCount = .infinity
            beat.timingFunction = CAMediaTimingFunction(name: back ? .easeInEaseOut : .easeOut)
            return beat
        }
        super.init(frame: .zero)
        wantsLayer = true
        shape.bounds.size = CGSize(width: side, height: side)
        shape.cornerRadius = corner
        shape.backgroundColor = color.cgColor
        shape.shadowColor = color.cgColor
        shape.shadowOffset = .zero
        layer?.addSublayer(shape)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    // Core Animation drops the beats when the view leaves the window: they start again when it is back.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for beat in beats { shape.add(beat, forKey: beat.keyPath) }
    }
}

/// The same inside a SwiftUI view. Its colour is read once: give it an identity that follows the colour.
private struct Pulse: NSViewRepresentable {
    let color: Color
    let side: CGFloat
    let corner: CGFloat
    let seconds: Double
    var back = true
    let beats: [(key: String, from: Double, to: Double)]

    func makeNSView(context: Context) -> PulseView {
        PulseView(color: NSColor(color), side: side, corner: corner, seconds: seconds, back: back, beats: beats)
    }

    func updateNSView(_ view: PulseView, context: Context) {}
}

/// The banner slot: always the same height, sliding in from the top when what it says changes.
struct BannerSlot<Content: View>: View {
    let key: String
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            content.id(key).transition(.move(edge: .top).combined(with: .opacity))
        }
        .frame(height: 52)
        .clipped()
        .animation(reduceMotion ? nil : .spring(duration: 0.4), value: key)
    }
}

/// A quick action: lifts on hover, gives under the click.
struct Tile: View {
    let icon: String
    let title: String
    let color: Color
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(color)
                    .symbolEffect(.bounce, value: hovering)
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(hovering ? 0.13 : 0.07), in: RoundedRectangle(cornerRadius: 13))
            .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(PressStyle())
        .offset(y: hovering && !reduceMotion ? -2 : 0)
        .animation(.spring(duration: 0.25), value: hovering)
        .onHover { hovering = $0 }
    }
}

/// A number and what it counts; tinted while it is the chosen filter.
struct StatTile: View {
    let value: String
    let title: String
    let color: Color
    var selected = false
    var action: (() -> Void)?
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { action?() } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.system(size: 16, weight: .bold)).monospacedDigit().foregroundStyle(color)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(selected ? color.opacity(0.22) : Color.white.opacity(hovering && action != nil ? 0.13 : 0.07),
                        in: RoundedRectangle(cornerRadius: 13))
            .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(PressStyle())
        .disabled(action == nil)
        .offset(y: hovering && action != nil && !reduceMotion ? -2 : 0)
        .animation(.spring(duration: 0.25), value: hovering)
        .animation(.spring(duration: 0.3), value: selected)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// What is going on now: a dot with a ring that keeps spreading out.
struct NowDot: View {
    let color: Color
    var size: CGFloat = 12

    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
            .background(Pulse(color: color.opacity(0.4), side: size, corner: size / 2, seconds: 1.4, back: false,
                              beats: [("transform.scale", 1, 2), ("opacity", 1, 0)]).id(color))
            .frame(width: size + 4, height: size + 4)
    }
}

/// A ring that draws itself in when it appears, then follows the value.
struct Ring: View {
    let value: Double
    let color: Color
    let size: CGFloat
    var width: CGFloat = 10
    var delay = 0.0
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: width)
            Circle().trim(from: 0, to: drawn ? min(max(value, 0), 1) : 0)
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .smooth(duration: 1.1).delay(delay), value: drawn)
                .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: value)
        }
        .frame(width: size, height: size)
        .onAppear { drawn = true }
    }
}

/// A bar that grows from the left when it appears.
struct GrowBar: View {
    let value: Double
    let color: Color
    var delay = 0.0
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule().fill(color).frame(width: space.size.width * (drawn ? min(max(value, 0), 1) : 0))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.9).delay(delay), value: drawn)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: value)
            }
        }
        .frame(height: 6)
        .onAppear { drawn = true }
    }
}

/// A label and a value in the colour of what it counts, under a ring.
struct StatRow: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        HStack {
            Text(title).foregroundStyle(color).lineLimit(1)
            Spacer(minLength: 4)
            Text(value).monospacedDigit().lineLimit(1)
        }
        .font(.system(size: 12))
    }
}

/// Where an item stands on a timeline.
enum StepState { case done, now, next }

/// The dot of a timeline row: a check when done, a spreading dot now, an empty ring next.
struct StepDot: View {
    let state: StepState
    var color: Color = .white
    var ring: Color = Color.white.opacity(0.3)

    var body: some View {
        Group {
            switch state {
            case .done:
                Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.black)
                    .frame(width: 16, height: 16).background(Color.green, in: Circle())
                    .transition(.scale.combined(with: .opacity))
            case .now:
                NowDot(color: color)
            case .next:
                Circle().strokeBorder(ring, lineWidth: 2)
                    .background(Circle().fill(Color(white: 0.17)))
                    .frame(width: 16, height: 16)
            }
        }
        .frame(width: 16)
    }
}

/// One line of a timeline: dot, time, title, and what follows on the right.
struct TimelineRow<Trailing: View>: View {
    let state: StepState
    let color: Color
    var ring: Color = Color.white.opacity(0.3)
    let time: String
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            StepDot(state: state, color: color, ring: ring)
            Text(time)
                .font(.system(size: 12, weight: state == .now ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(state == .now ? AnyShapeStyle(color) : AnyShapeStyle(.secondary))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: 42, alignment: .leading)
            Text(title)
                .font(.system(size: 13, weight: state == .now ? .semibold : .regular))
                .strikethrough(state == .done)
                .foregroundStyle(state == .done ? .secondary : .primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            trailing
        }
        .frame(minHeight: 27)
    }
}

/// The line that joins the dots of a timeline, behind the rows.
struct TimelineRail: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.1)).frame(width: 2).padding(.vertical, 13).padding(.leading, 7)
    }
}

/// Rows that arrive from below, one after another.
struct Arrive: ViewModifier {
    var index = 0
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 8)
            .onAppear {
                withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.45).delay(Double(min(index, 8)) * 0.04)) { shown = true }
            }
    }
}

extension View {
    func arrive(_ index: Int = 0) -> some View { modifier(Arrive(index: index)) }
}

/// A round icon button with a tint, for a banner or a header.
struct RoundButton: View {
    let symbol: String
    let help: String
    var color: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.2), in: Circle())
        }
        .buttonStyle(PressStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}
