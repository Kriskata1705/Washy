import Foundation

// What the weather of one day "feels like", so the home screen can paint a
// matching background: blue sky, grey rain, cold snow, a dusty haze, or night.
//
// Hashable = can be compared with == and used as a dictionary key or view id.
// It is a plain value (struct) built from the day's hourly data: no network,
// no SwiftUI. That keeps the rules easy to read and to test, like a small
// pure Python function: mood_for(day, now) -> WeatherMood.
struct WeatherMood: Hashable {
    // "enum" = a fixed list of choices, like Python's enum.Enum.
    enum Sky: Hashable {
        case clear    // sunny / mostly dry
        case cloudy   // some chance of rain, nothing serious
        case rain     // a real chance of rain
        case snow     // precipitation while it is around freezing
        case frost    // dry but freezing: water would freeze on the car
        case dust     // Saharan dust in the air
    }

    let sky: Sky
    // Night look: only for today, when it is dark outside right now.
    // A future day is always shown in daylight: we show what that day will be like.
    let isNight: Bool

    // The thresholds match the server (backend/app/services/wash_score.py),
    // so the picture tells the same story as the score.
    static let rainChance = 60.0        // % chance; at or above -> rainy look
    static let cloudChance = 30.0       // % chance; at or above -> cloudy look
    static let wetMillimetres = 0.3     // the server's "dry day" limit (DRY_DAY_MAX_MM)
    static let dustLevel = 50.0         // µg/m³, the server's DUST_MODERATE

    // Builds the mood of one day. "now" is a parameter (with today as the
    // default) so previews and tests can pretend it is any time they like.
    init(day: DayScore, now: Date = .now) {
        sky = WeatherMood.sky(for: day)
        isNight = WeatherMood.isToday(day, now: now) && WeatherMood.isDark(at: now)
    }

    // A memberwise init for previews: WeatherMood(sky: .rain, isNight: true)
    init(sky: Sky, isNight: Bool = false) {
        self.sky = sky
        self.isNight = isNight
    }

    // MARK: - Rules

    private static func sky(for day: DayScore) -> Sky {
        // Look at the daytime hours (8:00–18:00): that is the weather people
        // notice and when most people wash. ".filter" = a Python list comprehension with "if".
        let daytime = day.hourly.filter { (8...18).contains($0.hour) }
        guard !daytime.isEmpty else {
            // Forecast saved by an older app version: no hours, so guess from the reasons
            return sky(fromReasons: day.reasons)
        }

        // ".map { $0.x }" = [h.x for h in daytime]; "$0" is the item, like "h" in Python.
        // "?? 0" = "or 0" in Python: max() returns nil for an empty list.
        let maxChance = daytime.map(\.precipitationProbability).max() ?? 0
        let totalRain = daytime.map(\.precipitation).reduce(0, +)   // = sum(...)
        let coldest = daytime.map(\.temperature).min() ?? 0
        let maxDust = daytime.map(\.dust).max() ?? 0
        let wet = maxChance >= rainChance || totalRain > wetMillimetres

        // The order matters: the first rule that matches wins (like if/elif/else).
        if wet && coldest <= 1 { return .snow }        // rain around 0°C falls as snow
        if wet { return .rain }
        if maxDust >= dustLevel { return .dust }
        if coldest <= 0 { return .frost }
        if maxChance >= cloudChance { return .cloudy }
        return .clear
    }

    private static func sky(fromReasons reasons: [Reason]) -> Sky {
        // "Set(...)" for a quick "is this code in there" check, like a Python set
        let codes = Set(reasons.map(\.code))
        if codes.contains("snow_ahead") { return .snow }
        if codes.contains("freezing") { return .frost }
        if codes.contains("dust") { return .dust }
        if codes.contains("rain_risk") || codes.contains("expected_precipitation_mm") { return .rain }
        if codes.contains("wet_roads") { return .cloudy }
        return .clear
    }

    private static let sofia = TimeZone(identifier: "Europe/Sofia")!

    private static func isToday(_ day: DayScore, now: Date) -> Bool {
        guard let date = day.day else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = sofia
        return calendar.isDate(date, inSameDayAs: now)
    }

    // Roughly dark in Bulgaria: the sun sets around 17:00 in winter and
    // around 21:00 in summer. Close enough for a background picture.
    static func isDark(at now: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = sofia
        let hour = calendar.component(.hour, from: now)
        let month = calendar.component(.month, from: now)
        // A "switch" on ranges, like Python's match/case with guards.
        // The pair is (first dark hour in the evening, first light hour in the morning).
        let (evening, morning): (Int, Int) = switch month {
        case 11, 12, 1, 2: (17, 7)   // winter
        case 5, 6, 7, 8: (21, 6)     // summer
        default: (19, 7)             // spring and autumn
        }
        return hour >= evening || hour < morning
    }
}

// MARK: - Words and symbols

extension WeatherMood.Sky {
    // SF Symbol for the weather of the day (the "...fill" versions look
    // better in colour; see .symbolRenderingMode(.multicolor) where they are used).
    var symbol: String {
        switch self {
        case .clear: "sun.max.fill"
        case .cloudy: "cloud.sun.fill"
        case .rain: "cloud.rain.fill"
        case .snow: "cloud.snow.fill"
        case .frost: "thermometer.snowflake"
        case .dust: "sun.dust.fill"
        }
    }

    // Word for VoiceOver (localized) ("Утре, слънчево, оценка 82")
    var spokenName: String {
        switch self {
        case .clear: String(localized: "слънчево")
        case .cloudy: String(localized: "облачно")
        case .rain: String(localized: "дъжд")
        case .snow: String(localized: "сняг")
        case .frost: String(localized: "студено")
        case .dust: String(localized: "прашно")
        }
    }
}

extension WeatherMood {
    // The night look keeps rain and snow (they matter for washing), but turns
    // the sun into a moon and the blue sky into a dark one.
    var symbol: String {
        guard isNight else { return sky.symbol }
        switch sky {
        case .clear, .dust: return "moon.stars.fill"
        case .cloudy: return "cloud.moon.fill"
        default: return sky.symbol
        }
    }
}
