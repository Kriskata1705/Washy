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
        DayScore(date: "2026-12-03", score: 46, bestHour: 10, cleanDays: 1, cleanDaysIsMinimum: false, confidence: .high,
                 reasons: [Reason(code: "rain_risk", value: 70, daysAhead: 2)]),
        DayScore(date: "2026-12-04", score: 38, bestHour: 12, cleanDays: 0, cleanDaysIsMinimum: false, confidence: .high,
                 reasons: [Reason(code: "wet_roads", value: 1.4, daysAhead: nil)]),
        DayScore(date: "2026-12-05", score: 82, bestHour: 8, cleanDays: 3, cleanDaysIsMinimum: false, confidence: .high,
                 reasons: [Reason(code: "dry_ahead", value: nil, daysAhead: nil)]),
        DayScore(date: "2026-12-06", score: 0, bestHour: 0, cleanDays: 2, cleanDaysIsMinimum: false, confidence: .high,
                 reasons: [Reason(code: "freezing", value: -3.1, daysAhead: nil)]),
        DayScore(date: "2026-12-07", score: 74, bestHour: 21, cleanDays: 2, cleanDaysIsMinimum: true, confidence: .medium,
                 reasons: [Reason(code: "night_wash", value: nil, daysAhead: nil)]),
        DayScore(date: "2026-12-08", score: 66, bestHour: 11, cleanDays: 1, cleanDaysIsMinimum: true, confidence: .medium,
                 reasons: [Reason(code: "windy", value: 24, daysAhead: nil)]),
        DayScore(date: "2026-12-09", score: 58, bestHour: 13, cleanDays: 0, cleanDaysIsMinimum: true, confidence: .low,
                 reasons: [Reason(code: "limited_forecast", value: 10, daysAhead: nil)]),
    ]
}
