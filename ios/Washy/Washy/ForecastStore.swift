import Foundation

// Everything needed to show the last forecast again without internet.
struct SavedForecast: Codable {
    let response: ForecastResponse
    let place: ForecastViewModel.Place
    // The washing hours change the scores, so a forecast saved with other
    // hours must not be shown.
    // includeNight is what older app versions saved; "hours" was added later and
    // is nil (missing) in their files. Both are kept, see `savedHours`.
    let includeNight: Bool
    var hours: WashHours?

    init(response: ForecastResponse, place: ForecastViewModel.Place, hours: WashHours) {
        self.response = response
        self.place = place
        self.includeNight = hours.includesNight
        self.hours = hours
    }

    // The hours this forecast was made for. An old file without "hours" was made
    // either for the whole day or for the server's old fixed 8:00-18:00.
    var savedHours: WashHours {
        hours ?? (includeNight ? .allDay : .oldDaytime)
    }
}

// Keeps the last successful forecast in a JSON file on the phone (offline mode).
// Like Python's json.dump()/json.load() with a file: no database needed for one item.
struct ForecastStore {
    // Application Support = the app's private folder for its own data files.
    // (Unlike Caches, iOS does not delete it when the phone runs low on space.)
    var fileURL = URL.applicationSupportDirectory.appending(path: "last-forecast.json")

    // "try?" turns an error into nil and ignores it: if saving fails, the app
    // still works, it just has no offline copy next time.
    func save(_ saved: SavedForecast) {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        // The folder does not exist on a fresh install, so create it first
        // (like os.makedirs(path, exist_ok=True))
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // .atomic: write to a temp file, then swap, so a crash never leaves half a file
        try? data.write(to: fileURL, options: .atomic)
    }

    // The saved forecast, if there is one for these washing hours,
    // without the days that are already over. nil when there is nothing useful.
    func load(hours: WashHours, now: Date = .now) -> SavedForecast? {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode(SavedForecast.self, from: data),
              saved.savedHours == hours
        else { return nil }

        // "2026-12-16" strings sort like dates, so plain >= keeps today and later.
        // Python: [d for d in saved.days if d.date >= today]
        let today = DayScore.dateParser.string(from: now)
        let upcoming = saved.response.days.filter { $0.date >= today }
        guard !upcoming.isEmpty else { return nil }

        return SavedForecast(
            response: ForecastResponse(updatedAt: saved.response.updatedAt, days: upcoming),
            place: saved.place,
            hours: saved.savedHours
        )
    }
}
