import Foundation

// The numbers of the statistics screen. Pure calculations (no SwiftUI, no saving):
// give it the washes and the time, get numbers back. `now` and `calendar` are
// parameters so the results can be checked with fixed dates.
struct WashStats {
    let washes: [WashEntry]          // oldest first
    let weather: [WeatherHour]
    let inGarage: Bool
    let now: Date
    let calendar: Calendar

    init(washes: [WashEntry], weather: [WeatherHour] = [], inGarage: Bool = false,
         now: Date = .now, calendar: Calendar = WashClock.calendar) {
        self.washes = washes.sorted { $0.date < $1.date }
        self.weather = weather
        self.inGarage = inGarage
        self.now = now
        self.calendar = calendar
    }

    // One bar of the chart: the first day of a month and how many washes it had
    struct MonthCount: Identifiable, Equatable {
        let month: Date
        let count: Int
        var id: Date { month }
    }

    var isEmpty: Bool { washes.isEmpty }

    // MARK: Counts

    var washesThisMonth: Int { count(in: .month) }
    var washesThisYear: Int { count(in: .year) }

    private func count(in component: Calendar.Component) -> Int {
        washes.filter { calendar.isDate($0.date, equalTo: now, toGranularity: component) }.count
    }

    // The last 12 months, oldest first, the current month last (months with no wash count 0)
    var washesPerMonth: [MonthCount] {
        guard let thisMonth = calendar.dateInterval(of: .month, for: now)?.start else { return [] }
        return (0..<12).reversed().compactMap { back in
            guard let month = calendar.date(byAdding: .month, value: -back, to: thisMonth) else { return nil }
            let count = washes.filter { calendar.isDate($0.date, equalTo: month, toGranularity: .month) }.count
            return MonthCount(month: month, count: count)
        }
    }

    // MARK: Time between washes and clean days

    // Average days between two washes in a row (nil with fewer than 2 washes)
    var averageDaysBetweenWashes: Double? {
        guard washes.count >= 2, let first = washes.first, let last = washes.last else { return nil }
        let days = last.date.timeIntervalSince(first.date) / 86_400
        return days / Double(washes.count - 1)
    }

    // How long each wash stayed clean (the last one is the wash that is still going)
    private var history: [Cleanliness.HistoryItem] {
        Cleanliness.history(of: washes, now: now, weather: weather, inGarage: inGarage)
    }

    // Average clean days over the finished washes (nil when there is none yet)
    // Same rule as the history screen, so both show the same number
    var averageCleanDays: Double? { Cleanliness.averageCleanDays(history) }

    // Days the car has been clean since the last wash ("чиста от N дни")
    // nil once the car got dirty: cleanDays then means "stayed clean N days", not "clean now"
    var currentStreak: Int? {
        guard let current = history.last(where: \.isOngoing), current.washedAgainWhileClean else { return nil }
        return current.cleanDays
    }

    // The best clean stretch of any wash
    var longestCleanStretch: Int? { history.map(\.cleanDays).max() }

    // MARK: Money (only washes that have a price)

    private var pricedWashes: [(date: Date, price: Double)] {
        washes.compactMap { wash in wash.price.map { (wash.date, $0) } }
    }

    var hasPrices: Bool { !pricedWashes.isEmpty }

    var spentThisMonth: Double { pricedWashes.filter { calendar.isDate($0.date, equalTo: now, toGranularity: .month) }.map(\.price).reduce(0, +) }
    var spentThisYear: Double { pricedWashes.filter { calendar.isDate($0.date, equalTo: now, toGranularity: .year) }.map(\.price).reduce(0, +) }

    var averagePrice: Double? {
        let prices = pricedWashes.map(\.price)
        return prices.isEmpty ? nil : prices.reduce(0, +) / Double(prices.count)
    }

    // The place used most often (ties: the one used most recently)
    var favouritePlace: (name: String, count: Int)? {
        var counts: [String: Int] = [:]
        var order: [String] = []   // by last use, oldest first
        for wash in washes {
            guard let name = wash.placeName?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { continue }
            counts[name, default: 0] += 1
            order.removeAll { $0 == name }
            order.append(name)
        }
        guard let best = order.reversed().max(by: { counts[$0]! < counts[$1]! }) else { return nil }
        return (best, counts[best]!)
    }
}
