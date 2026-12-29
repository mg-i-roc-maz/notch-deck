import Foundation

/// The weather now and in the next hours. Foundation only, so build.sh can test it.
struct Conditions {
    let temperature: Double
    let high: Double
    let low: Double
    let humidity: Int
    let wind: Double
    let code: Int
    let isDay: Bool
    /// The next hours, one by one, and when the sun sets, in the city's own time.
    var hours: [Hour] = []
    var sunset = ""
    var tomorrow: (high: Double, low: Double, code: Int)?

    struct Hour: Identifiable {
        let id: Double
        let name: String
        let temperature: Double
        let symbol: String
        /// The chance of rain or snow, in percent.
        var chance = 0
        /// The weather code of the hour.
        var code = 0
        /// Whether to expect rain or snow in it.
        var wet: Bool { Conditions.wet(code) && chance >= 30 }
    }

    /// Rain, snow, drizzle or a storm.
    static func wet(_ code: Int) -> Bool { (51...99).contains(code) }

    /// What matters most: when the rain ends, when it starts, or else the sky.
    var outlook: String {
        if Self.wet(self.code) {
            guard let dry = hours.first(where: { !$0.wet }) else { return text }
            return L("Fino alle \(dry.name)", "Until \(dry.name):00")
        }
        guard let next = hours.first(where: \.wet) else { return text }
        return L("\(Self.text(next.code)) alle \(next.name)", "\(Self.text(next.code)) at \(next.name):00")
    }

    var symbol: String { Self.symbol(code, isDay: isDay) }

    static func symbol(_ code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 80...82: return "cloud.heavyrain.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    var text: String { Self.text(code) }

    static func text(_ code: Int) -> String {
        switch code {
        case 0: return L("Sereno", "Clear sky")
        case 1, 2: return L("Poco nuvoloso", "Partly cloudy")
        case 3: return L("Coperto", "Overcast")
        case 45, 48: return L("Nebbia", "Fog")
        case 51...57: return L("Pioviggine", "Drizzle")
        case 61...67, 80...82: return L("Pioggia", "Rain")
        case 71...77, 85, 86: return L("Neve", "Snow")
        case 95...99: return L("Temporale", "Thunderstorm")
        default: return ""
        }
    }
}
