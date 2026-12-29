import Foundation

/// Where the dashboard's colours take sunrise and sunset from, when the Weather tile is not there to ask anyway.
enum SkySource: String, CaseIterable {
    case estimated, city, location, still

    var title: String {
        switch self {
        case .estimated: return L("Ore stimate", "Estimated times")
        case .city: return L("Città del meteo", "Weather city")
        case .location: return L("Posizione del Mac", "This Mac's location")
        case .still: return L("Sempre giorno", "Always day")
        }
    }

    var note: String {
        switch self {
        case .estimated: return L("Non contatta nessuno: gli ultimi orari ricevuti dal riquadro Meteo, oppure 6:30 e 19:30.",
                                  "Contacts no one: the last times received by the Weather tile, or 6:30 and 19:30.")
        case .city: return L("Invia a Open-Meteo la città qui sopra o, se è vuota, quella del fuso orario. Non legge la posizione.",
                             "Sends Open-Meteo the city above or, if empty, the time zone's. Does not read the location.")
        case .location: return L("Chiede la posizione a macOS e la invia a Open-Meteo.", "Asks macOS for the location and sends it to Open-Meteo.")
        case .still: return L("Non contatta nessuno: i colori non cambiano con l'ora.", "Contacts no one: the colours do not change with the hour.")
        }
    }
}

/// The part of the day the dashboard's colours stand for.
enum Moment: CaseIterable { case dawn, day, dusk, night }

/// Sunrise and sunset, as Open-Meteo gives them for the weather's city.
struct Daylight: Equatable {
    let sunrise: Date
    let sunset: Date

    /// The light of the day, at any hour.
    static let still = Daylight(sunrise: .distantPast, sunset: .distantPast)

    /// Half past six and half past seven, until the first forecast arrives.
    static func usual(_ calendar: Calendar = .current, now: Date = Date()) -> Daylight {
        let start = calendar.startOfDay(for: now)
        return Daylight(sunrise: start.addingTimeInterval(6.5 * 3600), sunset: start.addingTimeInterval(19.5 * 3600))
    }

    /// The two moments the light is between, and how far it is towards the second: 0 at the first, 1 at the second.
    /// The times of an earlier day are used as if they were today's: they move by a minute or two a day.
    func light(at now: Date) -> (from: Moment, to: Moment, share: Double) {
        if self == .still { return (.day, .day, 0) }
        let day = 86_400.0
        let length = min(max(sunset.timeIntervalSince(sunrise), 60), day - 60)
        var time = now.timeIntervalSince(sunrise).truncatingRemainder(dividingBy: day)
        if time < 0 { time += day }
        // Dawn turns into day in an hour and a half, dusk into night in an hour; less where days or nights are very short.
        let morning = min(5400, length / 3), evening = min(3600, (day - length) / 3)
        let steps: [(at: Double, moment: Moment)] = [(0, .dawn), (morning, .day), (length - morning, .day), (length, .dusk),
                                                     (length + evening, .night), (day - evening, .night), (day, .dawn)]
        let next = steps.firstIndex { $0.at > time } ?? steps.count - 1
        let a = steps[next - 1], b = steps[next]
        return (a.moment, b.moment, (time - a.at) / (b.at - a.at))
    }
}
