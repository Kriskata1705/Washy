import Foundation

// The whole answer of GET /api/v1/forecast:
// { "updated_at": "2026-12-16T10:15:30.123456Z", "days": [ ... ] }
// Codable works in both directions: the server's JSON -> struct (decode),
// and struct -> JSON file on the phone for offline mode (encode, see ForecastStore).
struct ForecastResponse: Codable {
    // When the server downloaded this forecast from Open-Meteo.
    // Usually minutes ago; hours ago when Open-Meteo is down and the server
    // gives us its last saved copy.
    let updatedAt: Date
    let days: [DayScore]

    // A forecast older than this is shown with a warning (orange text).
    // "static let" = a constant that belongs to the type, like a class attribute.
    static let staleAfter: TimeInterval = 2 * 60 * 60  // 2 hours, in seconds

    // A JSONDecoder set up for our server's JSON.
    // "static func" = called on the type itself: ForecastResponse.makeDecoder()
    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        // "best_hour" in JSON -> "bestHour" in Swift, for every field
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        // FastAPI sends dates as ISO 8601 text, e.g. "2026-12-16T10:15:30.123456Z".
        // The built-in .iso8601 strategy rejects the fractional part (".123456"),
        // so we parse the text ourselves: first with fractions, then without
        // (FastAPI leaves them out when they are exactly zero).
        // The { decoder in ... } block is a closure, like a Python lambda
        // that can span several lines.
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) {
                return date
            }
            if let date = try? Date.ISO8601FormatStyle().parse(text) {
                return date
            }
            // Like "raise ValueError(...)" in Python: decoding fails with a clear message
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Not an ISO 8601 date: \(text)")
        }
        return decoder
    }
}

// Example data for SwiftUI previews: downloaded 5 minutes ago.
extension ForecastResponse {
    static let example = ForecastResponse(updatedAt: .now.addingTimeInterval(-5 * 60), days: DayScore.examples)
}
