import Foundation
import Observation

// "Измих колата" + how clean the car still is.
//
// Everything here lives on the phone: no server, no account.
// The feature is split over several files:
//   WashLog.swift          the stored data (washes + the weather the app has seen),
//                          saving it as JSON, and WashTracker, the object the views use
//   WashCleanliness.swift  the rules: weather since the wash -> "82 %" (Cleanliness)
//   WashTexts.swift        Sofia dates and Bulgarian sentences ("Валя във вторник")
//   CleanlinessCard.swift  the home screen card
//   WashHistoryView.swift  the list of past washes
//
// Why the app has to RECORD the weather: the server only sends today and the
// coming days. To know that it rained on Tuesday, the app must have written
// Tuesday's hours down while Tuesday was "today". So every time the app gets a
// forecast, it saves the hours that are already over (see WashLog.record).

// MARK: - Stored data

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
    // The result of a finished wash, saved while the weather is still known.
    // Without it the history would be recomputed from weather that is deleted
    // after 60 days, and old washes would suddenly look "cleaner".
    // Optional (nil = not saved yet), so JSON saved by older versions still loads.
    var result: WashResult?
    var garageResult: WashResult?   // the same, for "Паркирам в гараж"
    // What the wash cost, in euros (Bulgaria uses the euro since 2026), and where it
    // was. Both optional: the quick "Измих колата" button saves neither.
    var price: Double?
    var placeName: String?

    func savedResult(inGarage: Bool) -> WashResult? {
        inGarage ? garageResult : result
    }
}

// How a wash ended: the numbers the history shows.
struct WashResult: Codable, Equatable {
    let cleanDays: Int
    let washedAgainWhileClean: Bool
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
        // Save the result of finished washes BEFORE the old weather is deleted
        if freezeResults(now: now) { changed = true }
        let cutoff = now.addingTimeInterval(-WashLog.keepWeatherFor)
        let countBefore = observedHours.count
        // Python: {k: v for k, v in d.items() if v.start >= cutoff}
        observedHours = observedHours.filter { $0.value.start >= cutoff }
        return changed || observedHours.count != countBefore
    }

    // Saves the result on every wash that is finished: washed again, or it
    // already got dirty. Returns true when something was saved.
    private mutating func freezeResults(now: Date) -> Bool {
        var changed = false
        for inGarage in [false, true] {
            // history() uses the saved results, so only washes without one are computed
            let items = Cleanliness.history(of: washes, now: now, weather: weather, inGarage: inGarage)
            for (index, item) in items.enumerated() {
                let finished = !item.isOngoing || !item.washedAgainWhileClean
                guard finished, washes[index].savedResult(inGarage: inGarage) == nil else { continue }
                let saved = WashResult(cleanDays: item.cleanDays,
                                       washedAgainWhileClean: item.washedAgainWhileClean)
                if inGarage { washes[index].garageResult = saved } else { washes[index].result = saved }
                changed = true
            }
        }
        return changed
    }

    // The wash before a changed one now ends at a different moment: forget its saved result
    private mutating func forgetResult(at index: Int) {
        guard washes.indices.contains(index) else { return }
        washes[index].result = nil
        washes[index].garageResult = nil
    }

    @discardableResult
    mutating func addWash(at date: Date, note: String? = nil,
                          price: Double? = nil, placeName: String? = nil) -> WashEntry {
        let entry = WashEntry(date: date, note: note, price: price, placeName: placeName)
        washes.append(entry)
        washes.sort { $0.date < $1.date }   // a past wash may be added later
        if let index = washes.firstIndex(where: { $0.id == entry.id }) { forgetResult(at: index - 1) }
        return entry
    }

    // Changes the price, place and note of a wash. The date is not touched, so the
    // saved cleanliness result stays (only the date matters for it).
    // Empty text is stored as nil. Returns false if the wash does not exist.
    @discardableResult
    mutating func updateWash(id: WashEntry.ID, price: Double?, placeName: String?, note: String?) -> Bool {
        guard let index = washes.firstIndex(where: { $0.id == id }) else { return false }
        washes[index].price = price
        washes[index].placeName = Self.cleaned(placeName)
        washes[index].note = Self.cleaned(note)
        return true
    }

    // Trims spaces; "" becomes nil
    private static func cleaned(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    mutating func removeWash(id: WashEntry.ID) {
        if let index = washes.firstIndex(where: { $0.id == id }) {
            washes.remove(at: index)
            forgetResult(at: index - 1)
        }
    }

    // Настройки → "Изтрий историята на миенията". The observed weather stays:
    // it is not personal and the next wash can use it.
    mutating func removeAllWashes() {
        washes.removeAll()
    }

    // Seconds since 1970 of the hour's start: unique for every hour
    private static func key(for start: Date) -> String {
        String(Int(start.timeIntervalSince1970))
    }
}


// MARK: - Saving and the object the views use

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
    func addWash(at date: Date = .now, note: String? = nil,
                 price: Double? = nil, placeName: String? = nil) -> WashEntry {
        let entry = log.addWash(at: date, note: note, price: price, placeName: placeName)
        save()
        return entry
    }

    func updateWash(id: WashEntry.ID, price: Double?, placeName: String?, note: String?) {
        if log.updateWash(id: id, price: price, placeName: placeName, note: note) { save() }
    }

    func removeWash(id: WashEntry.ID) {
        log.removeWash(id: id)
        save()
    }

    func removeAllWashes() {
        log.removeAllWashes()
        save()
    }

    private func save() { store?.save(log) }
}

