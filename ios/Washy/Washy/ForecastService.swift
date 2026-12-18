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
    // hours: the user's washing hours (see WashHours in AppSettings.swift).
    func fetchForecast(latitude: Double, longitude: Double, hours: WashHours) async throws -> ForecastResponse {
        // Build /api/v1/forecast?lat=...&lon=...&include_night=true
        //    or /api/v1/forecast?lat=...&lon=...&include_night=false&start_hour=8&end_hour=18
        var components = URLComponents(
            url: baseURL.appending(path: "api/v1/forecast"),
            resolvingAgainstBaseURL: false
        )!
        var query = [
            URLQueryItem(name: "lat", value: String(latitude)),
            URLQueryItem(name: "lon", value: String(longitude)),
            URLQueryItem(name: "include_night", value: hours.includesNight ? "true" : "false"),
        ]
        // Our own hours: the server takes both or none. They win over include_night
        // (which is still sent, so an older server falls back to 8:00-18:00).
        if let start = hours.startHour, let end = hours.endHour {
            query.append(URLQueryItem(name: "start_hour", value: String(start)))
            query.append(URLQueryItem(name: "end_hour", value: String(end)))
        }
        components.queryItems = query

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

        // The decoder knows our JSON's snake_case names and date format
        return try ForecastResponse.makeDecoder().decode(ForecastResponse.self, from: data)
    }
}

enum ForecastError: Error {
    case badStatus(Int)
}
