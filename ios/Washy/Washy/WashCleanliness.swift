import Foundation

// The cleanliness rules of "Измих колата": pure functions from the weather
// since a wash to "82 %", plus the prediction and the history numbers.
// The stored data and saving are in WashLog.swift, the Bulgarian texts in WashTexts.swift.

// MARK: - Cleanliness rules

// What made the car dirty
enum DirtCause: String, Codable {
    case rain, snow, dust, wind
}

// One dirt "hit" on one day: e.g. rain on Tuesday took 30 points
struct DirtHit: Equatable {
    let day: Date        // midnight of that day, Sofia time
    let cause: DirtCause
    let amount: Double   // percentage points
}

// How clean the car is: 0...100. A namespace of pure functions (enum with no
// cases, like a Python module): same input, same output, no saving, no clock.
// That is what makes the rules easy to check with a small script.
//
// The formula, from 100 right after a wash:
//   cleanliness = 100 − base decay − the dirt hits of every day since the wash
//
//   base decay  3 points per day, always (road grime, pollen, normal dust).
//               A dry week → 79 %, still String(localized: "Чиста"). Days the app never saw count only this.
//   rain        a day with ≥ 0.3 mm (the server's "dry day" limit):
//               12 + 6 per mm, at most 45. Rain itself is not dirty, but the drops
//               dry into spots and the wheels throw road water on the body.
//               1 mm → 18, 3 mm → 30, 5.5 mm or more → 45 (it can't get "more spotted").
//   snow/salt   precipitation at ≤ 1 °C: +25 more that day. Snow means salted,
//               slushy roads, which dirty a car much more than rain.
//   dust        per hour: 1.5 at ≥ 50 µg/m³, 3 at ≥ 100 µg/m³, at most 30 a day.
//               Rain on a dusty day ("кален дъжд") adds +10 more.
//   wind        1 per dry hour with ≥ 40 km/h wind (it blows dust and leaves on
//               the car), at most 8 a day.
//
// For forecast days (predictions) the rain and snow hits are multiplied by the
// chance of rain (at least 30 %): a 50 % chance counts as half a rain.
//
// Garage (Настройки → "Паркирам в гараж"): every weather hit (rain, snow, dust,
// wind) counts half (× 0.5). A car in a garage is out of the weather at night
// and most of the day, but it still drives on wet, salty roads, so not zero.
// The base decay stays: road grime does not care where you park.
// The functions get it as a parameter (inGarage, default false) instead of
// reading the setting themselves, so they stay pure and easy to test.
enum Cleanliness {
    static let baseDecayPerDay = 3.0
    static let wetDayMinimumMm = 0.3
    static let rainBase = 12.0, rainPerMm = 6.0, rainMax = 45.0
    static let snowMaxTemperature = 1.0, snowExtra = 25.0
    static let dustModerate = 50.0, dustHigh = 100.0
    static let dustModeratePerHour = 1.5, dustHighPerHour = 3.0, dustMax = 30.0
    static let muddyRainExtra = 10.0
    static let strongWind = 40.0, windPerHour = 1.0, windMax = 8.0
    static let minimumForecastChance = 0.3
    static let garageWeatherFactor = 0.5

    // At or above this the car counts as "clean" (the word String(localized: "Чиста"))
    static let cleanThreshold = 70.0

    // The dirt hits of each day in `hours`, biggest first within a day.
    static func hits(in hours: [WeatherHour], isForecast: Bool = false, inGarage: Bool = false) -> [DirtHit] {
        // Python: itertools.groupby by day (Dictionary(grouping:) does the same)
        let byDay = Dictionary(grouping: hours) { WashClock.calendar.startOfDay(for: $0.start) }
        return byDay.keys.sorted().flatMap { day in
            hits(onDay: day, hours: byDay[day]!, isForecast: isForecast, inGarage: inGarage)
        }
    }

    private static func hits(onDay day: Date, hours: [WeatherHour], isForecast: Bool,
                             inGarage: Bool) -> [DirtHit] {
        var result: [DirtHit] = []
        let wetHours = hours.filter { $0.precipitation > 0 }
        let millimetres = wetHours.reduce(0) { $0 + $1.precipitation }   // Python: sum(...)
        let isWet = millimetres >= wetDayMinimumMm

        // A forecast is only a chance: weigh rain and snow by it
        var chance = 1.0
        if isForecast {
            let highest = wetHours.map(\.precipitationProbability).max() ?? 0
            chance = max(minimumForecastChance, min(1, highest / 100))
        }

        if isWet {
            result.append(DirtHit(day: day, cause: .rain,
                                  amount: min(rainMax, rainBase + rainPerMm * millimetres) * chance))
            if wetHours.contains(where: { $0.temperature <= snowMaxTemperature }) {
                result.append(DirtHit(day: day, cause: .snow, amount: snowExtra * chance))
            }
        }

        let dustPerHour = hours.map { hour -> Double in
            if hour.dust >= dustHigh { return dustHighPerHour }
            if hour.dust >= dustModerate { return dustModeratePerHour }
            return 0
        }
        var dust = min(dustMax, dustPerHour.reduce(0, +))
        if isWet && dust > 0 { dust += muddyRainExtra * chance }
        if dust > 0 { result.append(DirtHit(day: day, cause: .dust, amount: dust)) }

        let windyHours = hours.filter { $0.windSpeed >= strongWind && $0.precipitation == 0 }
        let wind = min(windMax, Double(windyHours.count) * windPerHour)
        if wind > 0 { result.append(DirtHit(day: day, cause: .wind, amount: wind)) }

        // In a garage every weather hit is smaller (see the note at the top)
        if inGarage {
            result = result.map { DirtHit(day: $0.day, cause: $0.cause, amount: $0.amount * garageWeatherFactor) }
        }
        return result.sorted { $0.amount > $1.amount }
    }

    // The base decay between two moments
    static func baseDecay(from start: Date, to end: Date) -> Double {
        max(0, end.timeIntervalSince(start)) / 86_400 * baseDecayPerDay
    }

    // Cleanliness at `now` of a car washed at `washedAt`, given the observed weather.
    // Only the hours that started after the wash and ended by `now` count.
    static func level(washedAt: Date, now: Date, weather: [WeatherHour], inGarage: Bool = false) -> Double {
        let hits = hits(in: hoursBetween(washedAt, now, in: weather), inGarage: inGarage)
        let dirt = baseDecay(from: washedAt, to: now) + hits.reduce(0) { $0 + $1.amount }
        return min(100, max(0, 100 - dirt))
    }

    static func hoursBetween(_ start: Date, _ end: Date, in weather: [WeatherHour]) -> [WeatherHour] {
        weather.filter { $0.start >= start && $0.end <= end }
    }

    // Everything the card shows about the current wash
    struct Report: Equatable {
        let washedAt: Date
        let percent: Double
        let mainHit: DirtHit?    // the biggest dirt hit since the wash, if any
        var level: CleanLevel { CleanLevel(percent: percent) }
    }

    static func report(washedAt: Date, now: Date, weather: [WeatherHour], inGarage: Bool = false) -> Report {
        let hits = hits(in: hoursBetween(washedAt, now, in: weather), inGarage: inGarage)
        return Report(washedAt: washedAt,
                      percent: level(washedAt: washedAt, now: now, weather: weather, inGarage: inGarage),
                      mainHit: hits.max { $0.amount < $1.amount })
    }

    // What the forecast says will happen to a car that is `percent` clean now.
    enum Prediction: Equatable {
        case noForecast
        case alreadyDirty                                  // below the "clean" line already
        case cleanThroughForecast(lastDay: Date)            // clean until the forecast ends
        case cleanUntil(lastCleanDay: Date, dirtyDay: Date, cause: DirtCause?)  // nil = slowly, just time
    }

    static func predict(percent: Double, now: Date, forecast: [WeatherHour],
                        inGarage: Bool = false) -> Prediction {
        let future = forecast.filter { $0.end > now }
        guard !future.isEmpty else { return .noForecast }
        guard percent >= cleanThreshold else { return .alreadyDirty }

        let calendar = WashClock.calendar
        let byDay = Dictionary(grouping: future) { calendar.startOfDay(for: $0.start) }
        var running = percent
        var clock = now
        for day in byDay.keys.sorted() {
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            let decayed = running - baseDecay(from: clock, to: dayEnd)
            let dayHits = hits(onDay: day, hours: byDay[day]!, isForecast: true, inGarage: inGarage)
            let after = decayed - dayHits.reduce(0) { $0 + $1.amount }
            if after < cleanThreshold {
                // Did the weather push it over the line, or just time?
                let cause = decayed >= cleanThreshold ? dayHits.first?.cause : nil
                let previous = calendar.date(byAdding: .day, value: -1, to: day) ?? day
                return .cleanUntil(lastCleanDay: previous, dirtyDay: day, cause: cause)
            }
            running = after
            clock = dayEnd
        }
        return .cleanThroughForecast(lastDay: byDay.keys.max()!)
    }

    // One row of the wash history
    struct HistoryItem: Identifiable, Equatable {
        let wash: WashEntry
        let cleanDays: Int       // whole days it stayed at or above the "clean" line
        let isOngoing: Bool      // the latest wash: the car is still that "wash"
        let washedAgainWhileClean: Bool  // washed again (or now) before it got dirty
        var id: WashEntry.ID { wash.id }
    }

    // For each wash: how many days it stayed clean (until the next wash at most).
    // Checked once per 24 hours after the wash, which is precise enough for "4 дни".
    static func history(of washes: [WashEntry], now: Date, weather: [WeatherHour],
                        inGarage: Bool = false) -> [HistoryItem] {
        washes.enumerated().map { index, wash in
            let isLast = index == washes.count - 1
            // A finished wash has its result saved: do not recompute it from
            // weather that may have been deleted already (see WashLog.record)
            if let saved = wash.savedResult(inGarage: inGarage) {
                return HistoryItem(wash: wash, cleanDays: saved.cleanDays, isOngoing: isLast,
                                   washedAgainWhileClean: saved.washedAgainWhileClean)
            }
            let end = isLast ? now : washes[index + 1].date
            let wholeDays = Int(max(0, end.timeIntervalSince(wash.date)) / 86_400)
            // The first day whose end is below the line; nil = it never was
            let firstDirtyDay = wholeDays > 0
                ? (1...wholeDays).first { day in
                    let moment = wash.date.addingTimeInterval(Double(day) * 86_400)
                    return level(washedAt: wash.date, now: moment, weather: weather,
                                 inGarage: inGarage) < cleanThreshold
                }
                : nil
            return HistoryItem(wash: wash,
                               cleanDays: firstDirtyDay.map { $0 - 1 } ?? wholeDays,
                               isOngoing: isLast,
                               washedAgainWhileClean: firstDirtyDay == nil)
        }
    }

    // "Средно 4 дни чиста": the average over the washes that are finished
    // (washed again since). nil when there is nothing to average yet.
    // A car washed again while it was still clean never showed how long it
    // CAN stay clean (we only know "at least N days"), so those washes are left
    // out, unless there are no others.
    static func averageCleanDays(_ items: [HistoryItem]) -> Double? {
        let finished = items.filter { !$0.isOngoing }
        let gotDirty = finished.filter { !$0.washedAgainWhileClean }
        let counted = gotDirty.isEmpty ? finished : gotDirty
        guard !counted.isEmpty else { return nil }
        // Python: sum(i.clean_days for i in counted) / len(counted)
        return Double(counted.reduce(0) { $0 + $1.cleanDays }) / Double(counted.count)
    }
}

// The word for a cleanliness percent. The word always goes next to the
// color, so the meaning never depends on color alone.
enum CleanLevel: Equatable {
    case sparkling, clean, dusty, dirty

    init(percent: Double) {
        switch percent {
        case 90...: self = .sparkling
        case Cleanliness.cleanThreshold...: self = .clean
        case 45...: self = .dusty
        default: self = .dirty
        }
    }

    var title: String {
        switch self {
        case .sparkling: String(localized: "Блести")
        case .clean: String(localized: "Чиста")
        case .dusty: String(localized: "Леко прашна")
        case .dirty: String(localized: "Мръсна")
        }
    }
}
