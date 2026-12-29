import CoreLocation
import Foundation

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
    var tomorrow: (high: Double, low: Double)?

    struct Hour: Identifiable {
        let id: Double
        let name: String
        let temperature: Double
        let symbol: String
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

    var text: String {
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

/// Current weather, sunrise and sunset from Open-Meteo, which needs no API key. Only the city, or the place, leaves the Mac.
@MainActor
final class Weather: ObservableObject {
    @Published private(set) var now: Conditions?
    @Published private(set) var place = ""
    /// With `now` still set, the weather shown is the last one received, at `updated`.
    @Published private(set) var problem: String?
    private(set) var updated = Date.distantPast
    /// The last sunrise and sunset received, kept for when Open-Meteo cannot be reached.
    @Published private(set) var daylight: Daylight = {
        let saved = UserDefaults.standard
        let rise = saved.double(forKey: "sunrise"), set = saved.double(forKey: "sunset")
        return set > rise && rise > 0 ? Daylight(sunrise: Date(timeIntervalSince1970: rise), sunset: Date(timeIntervalSince1970: set)) : .usual()
    }()
    private let settings: Settings
    private let fetch: (URL) async -> [String: Any]?
    private struct Spot { let key: String, name: String, latitude: Double, longitude: Double }
    private var located: Spot?
    /// The city or the place last asked for, whether or not it was found.
    private var asked = ""
    private var next = Date.distantPast
    private var failures = 0
    private var reading = false
    /// Tells the answer to the last request from a slower one before it.
    private var request = 0

    private let position: Locating

    init(settings: Settings, position: Locating? = nil, fetch: @escaping (URL) async -> [String: Any]? = Weather.json) {
        self.settings = settings
        self.position = position ?? Position()
        self.fetch = fetch
    }

    /// For the dashboard's colours.
    var light: Daylight { settings.sky == .still ? .still : daylight }

    /// Without the tile the weather only serves the colours: read as Settings says, or not at all.
    func refreshSky(at time: Date = Date()) {
        switch settings.sky {
        case .estimated, .still: position.stop()
        case .city, .location: refresh(for: settings.sky, at: time)
        }
    }

    /// A city typed in Settings wins; otherwise the Mac's location, and the time zone's city if location is refused.
    /// - sky: only for the colours, from the city or from the location whatever the other says.
    /// Every 15 minutes, or at once when the city changed; sooner after a failure, waiting longer each time.
    func refresh(for sky: SkySource? = nil, at time: Date = Date()) {
        var city = sky == .location ? "" : settings.city.trimmingCharacters(in: .whitespaces)
        var here: Position.Here?
        if city.isEmpty, sky != .city { here = position.current() } else { position.stop() }
        if city.isEmpty { city = TimeZone.current.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "" }
        let key = here?.key ?? city
        guard !key.isEmpty else { now = nil; return }
        if key == asked {
            guard !reading, time >= next else { return }
        } else {
            asked = key
            failures = 0
        }
        reading = true
        request += 1
        let number = request
        let known = here.map { Spot(key: $0.key, name: $0.name, latitude: $0.latitude, longitude: $0.longitude) }
            ?? (located?.key == key ? located : nil)
        Task {
            let answer = await read(city, known, key)
            guard number == request else { return }
            reading = false
            switch answer {
            case .success(let found):
                failures = 0
                next = time.addingTimeInterval(900)
                (located, place, problem, updated) = (found.spot, found.spot.name, nil, time)
                show(found.root)
            case .failure(let failure):
                Log.failed(.network, "Weather not read")
                next = time.addingTimeInterval(min(60 * pow(2, Double(failures)), 900))
                failures += 1
                problem = failure.text
                // The last weather stays, unless it is the one of another place.
                if located?.key != key, failure.spot?.name != place { now = nil }
            }
        }
    }

    private struct Failure: Error { let text: String; var spot: Spot? }

    private func read(_ city: String, _ known: Spot?, _ key: String) async -> Result<(spot: Spot, root: [String: Any]), Failure> {
        var spot = known
        if spot == nil {
            var search = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
            search.queryItems = [.init(name: "name", value: city), .init(name: "count", value: "1"),
                                 .init(name: "language", value: isItalian ? "it" : "en")]
            guard let root = await fetch(search.url!) else { return .failure(Failure(text: Self.unavailable)) }
            guard let first = (root["results"] as? [[String: Any]])?.first,
                  let latitude = first["latitude"] as? Double, let longitude = first["longitude"] as? Double else {
                return .failure(Failure(text: L("Città non trovata: \(city)", "City not found: \(city)")))
            }
            spot = Spot(key: key, name: first["name"] as? String ?? city, latitude: latitude, longitude: longitude)
        }
        guard let spot else { return .failure(Failure(text: Self.unavailable)) }
        var forecast = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        forecast.queryItems = [
            .init(name: "latitude", value: "\(spot.latitude)"), .init(name: "longitude", value: "\(spot.longitude)"),
            .init(name: "current", value: "temperature_2m,relative_humidity_2m,weather_code,wind_speed_10m,is_day"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,sunrise,sunset"),
            .init(name: "hourly", value: "temperature_2m,weather_code,is_day"), .init(name: "timeformat", value: "unixtime"),
            .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "2"),
        ]
        guard let root = await fetch(forecast.url!), root["current"] is [String: Any], root["daily"] is [String: Any] else {
            return .failure(Failure(text: Self.unavailable, spot: spot))
        }
        return .success((spot, root))
    }

    private static var unavailable: String { L("Meteo non disponibile", "Weather unavailable") }

    private func show(_ root: [String: Any]) {
        guard let current = root["current"] as? [String: Any], let daily = root["daily"] as? [String: Any] else { return }
        func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? 0 }
        func numbers(_ value: Any?) -> [Double] { (value as? [Any])?.map(number) ?? [] }
        let highs = numbers(daily["temperature_2m_max"]), lows = numbers(daily["temperature_2m_min"])
        let shift = (root["utc_offset_seconds"] as? NSNumber)?.doubleValue ?? 0
        let sunset = numbers(daily["sunset"]).first.map { set in
            let minutes = Int((set + shift) / 60) % 1440
            return String(format: "%d:%02d", minutes / 60, minutes % 60)
        } ?? ""
        now = Conditions(temperature: number(current["temperature_2m"]),
                         high: highs.first ?? 0,
                         low: lows.first ?? 0,
                         humidity: Int(number(current["relative_humidity_2m"])),
                         wind: number(current["wind_speed_10m"]),
                         code: Int(number(current["weather_code"])),
                         isDay: number(current["is_day"]) == 1,
                         hours: hours(root), sunset: sunset, tomorrow: highs.count > 1 && lows.count > 1 ? (highs[1], lows[1]) : nil)
        // No sunrise or sunset where the sun stays up, or down, all day: the last ones are kept.
        if let rise = numbers(daily["sunrise"]).first, let set = numbers(daily["sunset"]).first, rise > 0, set > rise {
            daylight = Daylight(sunrise: Date(timeIntervalSince1970: rise), sunset: Date(timeIntervalSince1970: set))
            UserDefaults.standard.set(rise, forKey: "sunrise")
            UserDefaults.standard.set(set, forKey: "sunset")
        }
    }

    private func hours(_ root: [String: Any]) -> [Conditions.Hour] {
        guard let hourly = root["hourly"] as? [String: Any] else { return [] }
        func numbers(_ key: String) -> [Double] { (hourly[key] as? [Any])?.map { ($0 as? NSNumber)?.doubleValue ?? 0 } ?? [] }
        let times = numbers("time"), degrees = numbers("temperature_2m"), codes = numbers("weather_code"), days = numbers("is_day")
        guard degrees.count == times.count, codes.count == times.count, days.count == times.count else { return [] }
        let shift = (root["utc_offset_seconds"] as? NSNumber)?.doubleValue ?? 0
        let now = Date().timeIntervalSince1970
        return times.indices.filter { times[$0] > now }.prefix(10).map { index in
            let hour = Int((times[index] + shift) / 3600) % 24
            return Conditions.Hour(id: times[index], name: "\(hour)", temperature: degrees[index],
                                   symbol: Conditions.symbol(Int(codes[index]), isDay: days[index] == 1))
        }
    }

    nonisolated static func json(_ url: URL) async -> [String: Any]? {
        let result = await send(URLRequest(url: url))
        return result.status == 200 ? result.json as? [String: Any] : nil
    }
}

@MainActor
protocol Locating {
    /// Starts reading the location; nil until one arrives, or for good if access is refused.
    func current() -> Position.Here?
    func stop()
}

/// The Mac's approximate location, asked once and then kept up to date by Location Services while it is needed.
@MainActor
final class Position: NSObject, CLLocationManagerDelegate, Locating {
    struct Here { let key: String; let latitude: Double; let longitude: Double; let name: String }
    private let manager = CLLocationManager()
    private var here: Here?
    private var started = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.distanceFilter = 2000
    }

    func stop() {
        guard started else { return }
        started = false
        here = nil
        manager.stopUpdatingLocation()
    }

    func current() -> Here? {
        if !started {
            started = true
            manager.requestWhenInUseAuthorization()
            manager.startUpdatingLocation()
        }
        return here
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        CLGeocoder().reverseGeocodeLocation(location) { marks, _ in
            let name = marks?.first.flatMap { $0.locality ?? $0.name } ?? L("Qui", "Here")
            let point = location.coordinate
            Task { @MainActor in
                // Rounded to about 1 km, so small moves keep the same reading.
                let key = String(format: "%.2f,%.2f", point.latitude, point.longitude)
                guard self.started, self.here?.key != key else { return }
                self.here = Here(key: key, latitude: point.latitude, longitude: point.longitude, name: name)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
