import Foundation

// One day of the forecast, exactly as the FastAPI server sends it in JSON.
// "Codable" lets JSONDecoder build these structs from JSON automatically
// (like a Pydantic model in Python). The property names are camelCase;
// the decoder turns "best_hour" into "bestHour" for us (see ForecastResponse).
struct DayScore: Codable, Identifiable {
    let date: String              // e.g. "2026-12-03"
    let score: Int                // 0...100
    let bestHour: Int?            // "?" = may be missing (nil), like "int | None"
    let cleanDays: Int?
    let cleanDaysIsMinimum: Bool  // true -> "at least N days"
    let confidence: Confidence
    let reasons: [Reason]
    // Every hour of the day, for the hourly chart (see DayDetailView).
    // Optional because forecasts saved on the phone by an older app version
    // (ForecastStore) have no "hours" in their JSON: then it is nil instead of
    // a decoding error. "var" (not "let") so the examples below may leave it out:
    // an optional "var" gets "= nil" as its default, like "hours: list | None = None".
    var hours: [HourScore]?
    // A hail or thunderstorm warning for this day, or nil (no storm, or an
    // older server / saved forecast that doesn't know the field).
    var stormWarning: StormWarning?

    // The hours, or an empty list when there are none: the views use this,
    // so they never have to deal with nil. Python: day.hours or []
    var hourly: [HourScore] { hours ?? [] }

    // Identifiable: every item in a list needs a unique id, so SwiftUI can tell
    // the items apart. A date appears only once in the forecast, so it works.
    var id: String { date }

    // The date as a real Date value, for formatting ("чт, 3 декември").
    var day: Date? { DayScore.dateParser.date(from: date) }

    // Washing this day makes sense: there is an hour, and it is not blocked
    // (score 0 means e.g. freezing all day or no hours left today).
    var isWashable: Bool { bestHour != nil && score > 0 }

    // One shared parser: creating a DateFormatter is slow, so we make it once.
    // "static" = belongs to the type, like a class attribute in Python.
    static let dateParser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "Europe/Sofia")
        formatter.locale = Locale(identifier: "en_US_POSIX")  // fixed format, ignore user settings
        return formatter
    }()
}

// "enum ...: String" = a fixed set of allowed values, stored as text in JSON.
// If the server ever sends something else, decoding fails loudly instead of
// silently accepting a typo.
enum Confidence: String, Codable {
    case high, medium, low
}

// One hour of a day: the Wash Score washing at that hour would get, plus the
// weather that explains it. Matches HourScore in the server's wash_score.py.
struct HourScore: Codable, Identifiable {
    let hour: Int                       // 0...23, Bulgarian time
    let score: Int?                     // nil = not a candidate (already past, or night with night washing off)
    let temperature: Double             // °C
    let precipitationProbability: Double  // %
    let precipitation: Double           // mm
    let windSpeed: Double               // km/h
    let dust: Double                    // µg/m³
    // Pollen grains per m³. Optional: older servers and saved forecasts don't
    // send it (nil), and the server sends 0 when unknown. "var" so the
    // examples may leave it out (default nil).
    var pollen: Double?

    // The hour is unique within one day, so it works as the id for charts and lists
    var id: Int { hour }
}

// A storm expected on a day: "hail" or "thunderstorm", around `hour` (0...23, Sofia time).
// The kind stays a plain String, so a new kind from the server never breaks decoding.
struct StormWarning: Codable, Hashable {
    let kind: String
    let hour: Int

    var isHail: Bool { kind == "hail" }
}

// Why a score is what it is. The server sends only a code; the app shows
// the Bulgarian text (see ReasonText.swift).
struct Reason: Codable, Hashable {
    let code: String
    let value: Double?
    let daysAhead: Int?
}

// Example data for SwiftUI previews, so the canvas works without the server.
extension DayScore {
    static let examples: [DayScore] = [
        // "Today": it is 10:00, so earlier hours are already past (no score)
        DayScore(date: "2026-12-03", score: 46, bestHour: 10, cleanDays: 1, cleanDaysIsMinimum: false, confidence: .high,
                 reasons: [Reason(code: "rain_risk", value: 70, daysAhead: 2),
                           Reason(code: "expected_precipitation_mm", value: 3.2, daysAhead: nil)],
                 hours: exampleHours(score: 46, bestHour: 10, coldest: 2, warmest: 9, rainChance: 20, firstCandidate: 10)),
        DayScore(date: "2026-12-04", score: 38, bestHour: 12, cleanDays: 0, cleanDaysIsMinimum: false, confidence: .high,
                 reasons: [Reason(code: "wet_roads", value: 1.4, daysAhead: nil)],
                 hours: exampleHours(score: 38, bestHour: 12, coldest: 4, warmest: 8, rainChance: 70),
                 stormWarning: StormWarning(kind: "hail", hour: 15)),
        DayScore(date: "2026-12-05", score: 82, bestHour: 8, cleanDays: 3, cleanDaysIsMinimum: false, confidence: .high,
                 reasons: [Reason(code: "dry_ahead", value: nil, daysAhead: nil)],
                 hours: exampleHours(score: 82, bestHour: 8, coldest: -1, warmest: 7, rainChance: 5)),
        DayScore(date: "2026-12-06", score: 0, bestHour: nil, cleanDays: nil, cleanDaysIsMinimum: false, confidence: .high,
                 reasons: [Reason(code: "freezing", value: -3.1, daysAhead: nil)],
                 hours: exampleHours(score: 0, bestHour: nil, coldest: -7, warmest: -1, rainChance: 0)),
        DayScore(date: "2026-12-07", score: 74, bestHour: 21, cleanDays: 2, cleanDaysIsMinimum: true, confidence: .medium,
                 reasons: [Reason(code: "dry_ahead", value: nil, daysAhead: nil),
                           Reason(code: "night_wash", value: nil, daysAhead: nil)],
                 hours: exampleHours(score: 74, bestHour: 21, coldest: 1, warmest: 6, rainChance: 10)),
        DayScore(date: "2026-12-08", score: 66, bestHour: 11, cleanDays: 1, cleanDaysIsMinimum: true, confidence: .medium,
                 reasons: [Reason(code: "windy", value: 24, daysAhead: nil),
                           Reason(code: "limited_forecast", value: 60, daysAhead: nil)],
                 hours: exampleHours(score: 66, bestHour: 11, coldest: 3, warmest: 11, rainChance: 15)),
        DayScore(date: "2026-12-09", score: 58, bestHour: 13, cleanDays: 0, cleanDaysIsMinimum: true, confidence: .low,
                 reasons: [Reason(code: "limited_forecast", value: 10, daysAhead: nil)],
                 hours: exampleHours(score: 58, bestHour: 13, coldest: 5, warmest: 12, rainChance: 25)),
    ]

    // Builds 24 believable hours for the previews: the score is highest at
    // bestHour and drops 3 points per hour away from it; the temperature is
    // lowest at night and highest at 14:00; the rain chance grows during the day.
    // Hours before firstCandidate get no score (as if they were already past).
    static func exampleHours(score: Int, bestHour: Int?, coldest: Double, warmest: Double,
                             rainChance: Double, firstCandidate: Int = 0) -> [HourScore] {
        // "(0..<24).map { ... }" = Python's [... for hour in range(24)]
        (0..<24).map { hour in
            let distance = abs(hour - (bestHour ?? hour))
            // A cosine wave: 1.0 at 14:00, 0.0 at 02:00
            let warmth = (cos(Double(hour - 14) / 24 * 2 * .pi) + 1) / 2
            let rain = min(100, rainChance * (0.7 + 0.6 * Double(hour) / 23))
            return HourScore(
                hour: hour,
                score: hour >= firstCandidate ? max(0, score - distance * 3) : nil,
                temperature: ((coldest + (warmest - coldest) * warmth) * 10).rounded() / 10,
                precipitationProbability: rain.rounded(),
                precipitation: rain >= 50 ? 0.4 : 0,
                windSpeed: 8,
                dust: 0
            )
        }
    }
}
