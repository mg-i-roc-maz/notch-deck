import SwiftUI

/// How strong the colours of the hour are behind the dashboard.
enum Glow: String, Codable, CaseIterable {
    case hint, soft, full
    var title: String {
        switch self {
        case .hint: return L("Accenno", "Hint")
        case .soft: return L("Morbido", "Soft")
        case .full: return L("Pieno", "Full")
        }
    }
}

struct RGB {
    let red, green, blue: Double
    init(_ hex: UInt32) {
        red = Double(hex >> 16 & 255) / 255
        green = Double(hex >> 8 & 255) / 255
        blue = Double(hex & 255) / 255
    }
    private init(_ red: Double, _ green: Double, _ blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }
    func mixed(_ other: RGB, _ share: Double) -> RGB {
        RGB(red + (other.red - red) * share, green + (other.green - green) * share, blue + (other.blue - blue) * share)
    }
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

/// The colours of the hour: only blurred light, warm low on the left at dawn, blue from above by day, orange low on the right
/// at dusk, a little moonlight at night. It passes slowly from one to the next.
struct SkyView: View {
    let daylight: Daylight
    let glow: Glow
    /// The panel's transparency: the glass shows through the dark base.
    var transparency = 0.0

    /// A blurred ellipse, its size and centre as shares of the panel.
    private struct Light {
        let color: RGB
        let strength, width, height, x, y: Double
        init(_ hex: UInt32, _ strength: Double, _ width: Double, _ height: Double, _ x: Double, _ y: Double) {
            color = RGB(hex)
            (self.strength, self.width, self.height, self.x, self.y) = (strength, width, height, x, y)
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let light = daylight.light(at: context.date)
            Canvas { canvas, size in
                let whole = Path(CGRect(origin: .zero, size: size))
                let solid = 1 - transparency * (glow == .full ? 0.25 : 0.6)
                if glow == .full {
                    let from = Self.sky(light.from), to = Self.sky(light.to)
                    let stops = zip(zip(from, to), [0, 0.28, 0.47, 0.88]).map { pair, at in
                        Gradient.Stop(color: pair.0.mixed(pair.1, light.share).color.opacity(solid), location: at)
                    }
                    canvas.fill(whole, with: .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                } else {
                    canvas.fill(whole, with: .color(Self.base(light.from).mixed(Self.base(light.to), light.share).color.opacity(solid)))
                }
                for (moment, share) in [(light.from, 1 - light.share), (light.to, light.share)] {
                    for item in glow == .full ? [Self.sun(moment)] : Self.lights(moment) {
                        let strength = min(item.strength * (glow == .hint ? 0.72 : glow == .soft ? 1.35 : 1), 0.95) * share
                        guard strength > 0 else { continue }
                        var layer = canvas
                        layer.translateBy(x: size.width * item.x, y: size.height * item.y)
                        layer.scaleBy(x: size.width * item.width / 100, y: size.height * item.height / 100)
                        let color = item.color.color
                        let fade = Gradient(stops: [.init(color: color.opacity(strength), location: 0),
                                                    .init(color: color.opacity(strength * 0.55), location: 0.38),
                                                    .init(color: color.opacity(0), location: 1)])
                        layer.fill(Path(ellipseIn: CGRect(x: -100, y: -100, width: 200, height: 200)),
                                   with: .radialGradient(fade, center: .zero, startRadius: 0, endRadius: 100))
                    }
                }
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private static func base(_ moment: Moment) -> RGB {
        switch moment {
        case .dawn: return RGB(0x221f2c)
        case .day: return RGB(0x1a232f)
        case .dusk: return RGB(0x231c29)
        case .night: return RGB(0x13151e)
        }
    }

    private static func lights(_ moment: Moment) -> [Light] {
        switch moment {
        case .dawn: return [Light(0x5a5aa8, 0.30, 0.70, 0.60, 0.70, -0.10), Light(0xa45c94, 0.42, 0.80, 0.80, 0.40, 1.10),
                            Light(0xff9f86, 0.50, 0.62, 0.70, 0.08, 1.04)]
        case .day: return [Light(0x2b6f9e, 0.22, 0.70, 0.60, 0.90, 1.10), Light(0x2f86c8, 0.50, 0.95, 0.95, 0.50, -0.10),
                           Light(0x8fd6f2, 0.46, 0.60, 0.66, 0.52, -0.14)]
        case .dusk: return [Light(0x4a3a94, 0.36, 0.80, 0.66, 0.18, -0.12), Light(0xc0406a, 0.40, 0.80, 0.86, 0.66, 1.12),
                            Light(0xff8f3f, 0.54, 0.58, 0.72, 0.94, 1.02)]
        case .night: return [Light(0x1c2260, 0.30, 0.80, 0.60, 0.90, 1.10), Light(0x2a3388, 0.38, 0.90, 0.90, 0.30, -0.10),
                             Light(0x7f8cf0, 0.26, 0.44, 0.54, 0.16, -0.10)]
        }
    }

    /// Full: the colours from top to bottom, and one light over them.
    private static func sky(_ moment: Moment) -> [RGB] {
        switch moment {
        case .dawn: return [0x3d3f80, 0x94507f, 0xb8635f, 0x43305c].map { RGB($0) }
        case .day: return [0x14508f, 0x2272b0, 0x2f8db8, 0x123f6b].map { RGB($0) }
        case .dusk: return [0x30276c, 0x85356f, 0xbb4f38, 0x3a1f4e].map { RGB($0) }
        case .night: return [0x0a1030, 0x161f52, 0x272b70, 0x070b1e].map { RGB($0) }
        }
    }

    private static func sun(_ moment: Moment) -> Light {
        switch moment {
        case .dawn: return Light(0xffb08c, 0.62, 0.34, 0.46, 0.22, 0.46)
        case .day: return Light(0xa8e2f5, 0.62, 0.34, 0.46, 0.50, 0.04)
        case .dusk: return Light(0xffa552, 0.62, 0.34, 0.46, 0.80, 0.46)
        case .night: return Light(0x6a78dc, 0.40, 0.34, 0.46, 0.24, 0.08)
        }
    }
}

/// The dashboard's background: the current profile's strength over the weather's daylight.
struct DashboardSky: View {
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var weather: Weather
    let transparency: Double

    var body: some View {
        SkyView(daylight: weather.light, glow: dashboard.current.glow ?? .hint, transparency: transparency)
    }
}

extension WidgetKind {
    /// The tile's own colour: the large icon on a glass tile, and the fill of a coloured one, dark enough for white text.
    private var colors: (icon: UInt32, fill: UInt32) {
        switch self {
        case .events: return (0xff9d95, 0xb03a34)
        case .reminders: return (0x9ec2ff, 0x1f5fc4)
        case .weather: return (0x9ed0ff, 0x2874c9)
        case .water: return (0x7fe3f2, 0x0a7690)
        case .limits: return (0xd3b5ff, 0x7546c4)
        case .dev: return (0x8ce8b4, 0x1b7a49)
        case .screenTime: return (0xffa6d2, 0xa83a78)
        case .system: return (0x7fe0d2, 0x157a70)
        case .nowPlaying: return (0xffb3a6, 0xb0452f)
        case .shelf: return (0xdcbd9a, 0x80592f)
        case .pomodoro: return (0xffd27a, 0x8f6408)
        case .note: return (0xffe28a, 0x86690a)
        case .launcher, .launcherWide: return (0xa9b8ff, 0x4a58c0)
        case .shortcuts: return (0xb9a9ff, 0x5f48c4)
        case .quickActions: return (0xa8d8c8, 0x2a7560)
        case .mirror: return (0x9fd4e8, 0x2b7089)
        case .mail: return (0x9ed0ff, 0x2a66b8)
        case .timeMachine: return (0xc4e08a, 0x5a741b)
        case .quote, .dayProgress, .empty: return (0xd0d4dc, 0x535a68)
        }
    }
    var iconColor: Color { RGB(colors.icon).color }
    var fillColor: Color { RGB(colors.fill).color }
}
