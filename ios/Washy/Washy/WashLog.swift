import Foundation
import Observation

// "Измих колата" + how clean the car still is.
//
// Everything here lives on the phone: no server, no account.
// The file has four parts:
//   1. The stored data: washes and the weather the app has seen (WashLog)
//   2. The cleanliness rules: a pure function from weather to "82 %" (Cleanliness)
//   3. Saving to a JSON file (WashLogStore) and the object the views use (WashTracker)
//   4. Bulgarian texts ("Валя във вторник", "Ще остане чиста до неделя")
//
// Why the app has to RECORD the weather: the server only sends today and the
// coming days. To know that it rained on Tuesday, the app must have written
// Tuesday's hours down while Tuesday was "today". So every time the app gets a
// forecast, it saves the hours that are already over (see WashLog.record).

// MARK: - 1. Stored data

// The weather of one past (or forecast) hour: the part of HourScore the
// cleanliness rules need, plus the exact moment the hour starts.
struct WeatherHour: Codable, Equatable {
    let start: Date                     // the beginning of the hour, e.g. 14:00 Sofia time
    let temperature: Double             // °C
    let precipitationProbability: Double  // %
    let precipitation: Double           // mm (snow counted as melted water)
    let windSpeed: Double               // km/h
    let dust: Double                    // µg/m³

    var end: Date { start.addingTimeInterval(3600) }
}

extension WeatherHour {
    // Builds a WeatherHour from the server's HourScore.
    // A second init in an extension keeps Swift's automatic "memberwise" init
    // (the one with every property) available too.
    init(start: Date, hour: HourScore) {
        self.init(start: start,
                  temperature: hour.temperature,
                  precipitationProbability: hour.precipitationProbability,
                  precipitation: hour.precipitation,
                  windSpeed: hour.windSpeed,
                  dust: hour.dust)
    }

    // Every hour of the given days, with real start times.
    // Python: [WeatherHour(start(day, h), h) for day in days for h in day.hours]
    static func all(in days: [DayScore]) -> [WeatherHour] {
        days.flatMap { day -> [WeatherHour] in
            guard let midnight = day.day else { return [] }
            return day.hourly.compactMap { hour in
                // "Set the hour" (not "add N hours"): on the days the clocks
                // change, 3:00 is still 3:00 on the wall clock
                WashClock.calendar
                    .date(bySettingHour: hour.hour, minute: 0, second: 0, of: midnight)
                    .map { WeatherHour(start: $0, hour: hour) }
            }
        }
    }
}

// One time the user washed the car.
struct WashEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    let date: Date
    var note: String?
}

// Everything the feature saves on the phone.
struct WashLog: Codable, Equatable {
    // Oldest first
    private(set) var washes: [WashEntry] = []
    // The weather the app has seen, one entry per hour.
    // A dictionary keyed by the hour (like a Python dict) means recording the
    // same hour twice just replaces it: the rain is never counted twice.
    private(set) var observedHours: [String: WeatherHour] = [:]

    // Old weather is no longer needed after this (the history only looks this far back)
    static let keepWeatherFor: TimeInterval = 60 * 24 * 3600   // 60 days

    var lastWash: WashEntry? { washes.last }

    // The observed hours as a list, oldest first
    var weather: [WeatherHour] {
        observedHours.values.sorted { $0.start < $1.start }
    }

    // Writes down every hour of `days` that is already over at `now`.
    // Returns true when something changed (so the caller knows to save).
    // "mutating" = this method changes the struct itself (structs are values,
    // so Swift wants that said out loud).
    @discardableResult
    mutating func record(_ days: [DayScore], now: Date = .now) -> Bool {
        var changed = false
        for hour in WeatherHour.all(in: days) where hour.end <= now {
            let key = WashLog.key(for: hour.start)
            // A newer forecast for the same hour is usually more accurate: replace it
            if observedHours[key] != hour {
                observedHours[key] = hour
                changed = true
            }
        }
        let cutoff = now.addingTimeInterval(-WashLog.keepWeatherFor)
        let countBefore = observedHours.count
        // Python: {k: v for k, v in d.items() if v.start >= cutoff}
        observedHours = observedHours.filter { $0.value.start >= cutoff }
        return changed || observedHours.count != countBefore
    }

    mutating func addWash(at date: Date, note: String? = nil) -> WashEntry {
        let entry = WashEntry(date: date, note: note)
        washes.append(entry)
        washes.sort { $0.date < $1.date }   // a past wash may be added later
        return entry
    }

    mutating func removeWash(id: WashEntry.ID) {
        washes.removeAll { $0.id == id }
    }

    // Seconds since 1970 of the hour's start: unique for every hour
    private static func key(for start: Date) -> String {
        String(Int(start.timeIntervalSince1970))
    }
}

// MARK: - 2. Cleanliness rules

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
// That is what makes the rules easy to check (see the test script in the report).
//
// The formula, from 100 right after a wash:
//   cleanliness = 100 − base decay − the dirt hits of every day since the wash
//
//   base decay  3 points per day, always (road grime, pollen, normal dust).
//               A dry week → 79 %, still "Чиста". Days the app never saw count only this.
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

    // At or above this the car counts as "clean" (the word "Чиста")
    static let cleanThreshold = 70.0

    // The dirt hits of each day in `hours`, biggest first within a day.
    static func hits(in hours: [WeatherHour], isForecast: Bool = false) -> [DirtHit] {
        // Python: itertools.groupby by day (Dictionary(grouping:) does the same)
        let byDay = Dictionary(grouping: hours) { WashClock.calendar.startOfDay(for: $0.start) }
        return byDay.keys.sorted().flatMap { day in
            hits(onDay: day, hours: byDay[day]!, isForecast: isForecast)
        }
    }

    private static func hits(onDay day: Date, hours: [WeatherHour], isForecast: Bool) -> [DirtHit] {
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

        return result.sorted { $0.amount > $1.amount }
    }

    // The base decay between two moments
    static func baseDecay(from start: Date, to end: Date) -> Double {
        max(0, end.timeIntervalSince(start)) / 86_400 * baseDecayPerDay
    }

    // Cleanliness at `now` of a car washed at `washedAt`, given the observed weather.
    // Only the hours that started after the wash and ended by `now` count.
    static func level(washedAt: Date, now: Date, weather: [WeatherHour]) -> Double {
        let hits = hits(in: hoursBetween(washedAt, now, in: weather))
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

    static func report(washedAt: Date, now: Date, weather: [WeatherHour]) -> Report {
        let hits = hits(in: hoursBetween(washedAt, now, in: weather))
        return Report(washedAt: washedAt,
                      percent: level(washedAt: washedAt, now: now, weather: weather),
                      mainHit: hits.max { $0.amount < $1.amount })
    }

    // What the forecast says will happen to a car that is `percent` clean now.
    enum Prediction: Equatable {
        case noForecast
        case alreadyDirty                                  // below the "clean" line already
        case cleanThroughForecast(lastDay: Date)            // clean until the forecast ends
        case cleanUntil(lastCleanDay: Date, dirtyDay: Date, cause: DirtCause?)  // nil = slowly, just time
    }

    static func predict(percent: Double, now: Date, forecast: [WeatherHour]) -> Prediction {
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
            let dayHits = hits(onDay: day, hours: byDay[day]!, isForecast: true)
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
    static func history(of washes: [WashEntry], now: Date, weather: [WeatherHour]) -> [HistoryItem] {
        washes.enumerated().map { index, wash in
            let isLast = index == washes.count - 1
            let end = isLast ? now : washes[index + 1].date
            let wholeDays = Int(max(0, end.timeIntervalSince(wash.date)) / 86_400)
            // The first day whose end is below the line; nil = it never was
            let firstDirtyDay = wholeDays > 0
                ? (1...wholeDays).first { day in
                    let moment = wash.date.addingTimeInterval(Double(day) * 86_400)
                    return level(washedAt: wash.date, now: moment, weather: weather) < cleanThreshold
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
    static func averageCleanDays(_ items: [HistoryItem]) -> Double? {
        let finished = items.filter { !$0.isOngoing }
        guard !finished.isEmpty else { return nil }
        return Double(finished.reduce(0) { $0 + $1.cleanDays }) / Double(finished.count)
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
        case .sparkling: "Блести"
        case .clean: "Чиста"
        case .dusty: "Леко прашна"
        case .dirty: "Мръсна"
        }
    }
}

// MARK: - 3. Saving and the object the views use

// Saves the log as JSON in Application Support, like ForecastStore does.
struct WashLogStore {
    var fileURL = URL.applicationSupportDirectory.appending(path: "wash-log.json")

    func load() -> WashLog {
        guard let data = try? Data(contentsOf: fileURL),
              let log = try? JSONDecoder().decode(WashLog.self, from: data)
        else { return WashLog() }   // first start (or a broken file): an empty log
        return log
    }

    func save(_ log: WashLog) {
        guard let data = try? JSONEncoder().encode(log) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

// The one object the card and the history screen share. @Observable: when
// `log` changes, every view that reads it redraws.
@Observable
final class WashTracker {
    // One shared tracker for the whole app (like a module-level object in Python),
    // so the card and the history screen always show the same washes.
    static let shared = WashTracker()

    private(set) var log: WashLog
    private let store: WashLogStore?   // nil = previews: keep everything in memory

    init(store: WashLogStore? = WashLogStore()) {
        self.store = store
        self.log = store?.load() ?? WashLog()
    }

    // For previews: start from a ready-made log and never touch the file
    init(previewLog: WashLog) {
        self.store = nil
        self.log = previewLog
    }

    func record(_ days: [DayScore], now: Date = .now) {
        if log.record(days, now: now) { save() }
    }

    @discardableResult
    func addWash(at date: Date = .now, note: String? = nil) -> WashEntry {
        let entry = log.addWash(at: date, note: note)
        save()
        return entry
    }

    func removeWash(id: WashEntry.ID) {
        log.removeWash(id: id)
        save()
    }

    private func save() { store?.save(log) }
}

// MARK: - 4. Dates and Bulgarian texts

// Sofia time and Bulgarian names, used by every date text of this feature
enum WashClock {
    static let timeZone = TimeZone(identifier: "Europe/Sofia")!
    static let locale = Locale(identifier: "bg_BG")
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        return calendar
    }()

    // Whole calendar days from `date` to `now`: 0 = today, 1 = yesterday
    static func daysAgo(_ date: Date, now: Date) -> Int {
        let from = calendar.startOfDay(for: date), to = calendar.startOfDay(for: now)
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    // "понеделник", "вторник", …
    static func weekday(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.wide))
    }

    // "днес", "вчера", "утре", "във вторник", "в петък", or "на 3 декември"
    // when it is more than 6 days away
    static func onDay(_ date: Date, now: Date) -> String {
        let offset = -daysAgo(date, now: now)   // positive = in the future
        switch offset {
        case 0: return "днес"
        case -1: return "вчера"
        case 1: return "утре"
        case -6...6:
            let name = weekday(date)
            // Bulgarian says "във" before a word that starts with "в" or "ф"
            return (name.hasPrefix("в") || name.hasPrefix("ф") ? "във " : "в ") + name
        default:
            return "на " + date.formatted(
                Date.FormatStyle(locale: locale, timeZone: timeZone).day().month(.wide))
        }
    }

    // "Измита днес", "Измита вчера", "Измита преди 3 дни"
    static func washedText(_ date: Date, now: Date) -> String {
        switch daysAgo(date, now: now) {
        case ...0: "Измита днес"
        case 1: "Измита вчера"
        case let days: "Измита преди \(days) дни"
        }
    }

    // "1 ден", "4 дни"
    static func days(_ count: Int) -> String {
        count == 1 ? "1 ден" : "\(count) дни"
    }
}

extension DirtCause {
    // What happened, for the past: "Валя във вторник"
    func pastText(on day: Date, now: Date) -> String {
        let when = WashClock.onDay(day, now: now)
        switch self {
        case .rain: return "Валя \(when)"
        case .snow: return "Сняг и сол по пътищата \(when)"
        case .dust: return "Прах от Сахара \(when)"
        case .wind: return "Силен вятър \(when)"
        }
    }

    // Who will do it, for the future: "Дъждът в петък ще я изцапа"
    func futureText(on day: Date, now: Date) -> String {
        let when = WashClock.onDay(day, now: now)
        switch self {
        case .rain: return "Дъждът \(when) ще я изцапа"
        case .snow: return "Снегът и солта \(when) ще я изцапат"
        case .dust: return "Прахът от Сахара \(when) ще я изцапа"
        case .wind: return "Силният вятър \(when) ще я напраши"
        }
    }

    var symbol: String {
        switch self {
        case .rain: "cloud.rain"
        case .snow: "cloud.snow"
        case .dust: "sun.dust"
        case .wind: "wind"
        }
    }
}

extension Cleanliness.Prediction {
    // The main sentence, e.g. "Ще остане чиста до неделя"; nil = nothing to say
    func headline(now: Date) -> String? {
        switch self {
        case .noForecast:
            return nil
        case .alreadyDirty:
            return "Време е за миене"
        case .cleanThroughForecast(let lastDay):
            return "Ще остане чиста поне до \(Self.untilText(lastDay, now: now))"
        case .cleanUntil(let lastCleanDay, _, _):
            if WashClock.daysAgo(lastCleanDay, now: now) > 0 {
                return "Ще се изцапа още днес"   // the line is crossed today
            }
            return "Ще остане чиста до \(Self.untilText(lastCleanDay, now: now))"
        }
    }

    // A second line with the reason, e.g. "Дъждът в петък ще я изцапа"
    func detail(now: Date) -> String? {
        switch self {
        case .cleanUntil(_, let dirtyDay, let cause?):
            return cause.futureText(on: dirtyDay, now: now)
        case .cleanUntil:
            return "После прахът от пътя ще си каже думата"
        case .cleanThroughForecast:
            return "Не се очаква дъжд, сняг или прах"
        default:
            return nil
        }
    }

    var symbol: String {
        switch self {
        case .cleanUntil(_, _, let cause?): cause.symbol
        case .alreadyDirty: "drop.triangle"
        default: "calendar"
        }
    }

    // "до края на деня", "до утре", "до неделя"
    private static func untilText(_ day: Date, now: Date) -> String {
        switch -WashClock.daysAgo(day, now: now) {
        case 0: "края на деня"
        case 1: "утре"
        case 2...6: WashClock.weekday(day)
        default: day.formatted(Date.FormatStyle(locale: WashClock.locale,
                                                timeZone: WashClock.timeZone).day().month(.wide))
        }
    }
}
