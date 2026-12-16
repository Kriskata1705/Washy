import Foundation

// Talks to our FastAPI server. Kept separate from the views, so the screen
// does not need to know about URLs, HTTP or JSON.
struct ForecastService {
    // Which server to talk to depends on the build (Debug or Release), see AppConfig.
    // It's a "var" with a default, so a test or preview can pass another address:
    // ForecastService(baseURL: someURL), like a default argument in Python.
    var baseURL = AppConfig.serverURL

    // "async" = this function waits for the network without freezing the app
    // (like "async def" in Python). "throws" = it can fail with an error,
    // which the caller handles with do/catch (like try/except).
    func fetchForecast(latitude: Double, longitude: Double, includeNight: Bool = true) async throws -> [DayScore] {
        // Build /api/v1/forecast?lat=...&lon=...&include_night=...
        var components = URLComponents(
            url: baseURL.appending(path: "api/v1/forecast"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "lat", value: String(latitude)),
            URLQueryItem(name: "lon", value: String(longitude)),
            URLQueryItem(name: "include_night", value: includeNight ? "true" : "false"),
        ]

        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15  // don't spin forever if the server is down

        // "await" pauses here until the response arrives (like "await" in Python)
        let (data, response) = try await URLSession.shared.data(for: request)

        // Our server answers 502 when Open-Meteo is down, 422 for bad coordinates, ...
        // "as?" tries to treat the response as an HTTP response; "guard" exits early
        // when the condition is false.
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw ForecastError.badStatus(status)
        }

        let decoder = JSONDecoder()
        // "best_hour" in JSON -> "bestHour" in Swift, for every field
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([DayScore].self, from: data)
    }
}

enum ForecastError: Error {
    case badStatus(Int)
}
