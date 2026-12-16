import CoreLocation
import MapKit

// Finds where the user is, once per call (no continuous tracking, to save battery).
// The backend snaps coordinates to ~11 km grid cells anyway, so an approximate
// location is plenty.
struct LocationService {
    // The backend accepts only coordinates inside Bulgaria (it answers 422 otherwise),
    // so the app checks before asking for a forecast.
    // The same box the backend uses (all of Bulgaria plus bits of its neighbours):
    // a quick first check before the precise one.
    static let bulgariaLatitudes = 41.2...44.3   // "..." = closed range, like 41.2 <= x <= 44.3
    static let bulgariaLongitudes = 22.3...28.7

    // Used when we can't (or may not) use the real location
    static let sofia = CLLocationCoordinate2D(latitude: 42.6977, longitude: 23.3219)

    static func isInBulgaria(_ coordinate: CLLocationCoordinate2D) -> Bool {
        // Far away (outside the box)? Then no need for the precise check.
        guard bulgariaLatitudes.contains(coordinate.latitude),
              bulgariaLongitudes.contains(coordinate.longitude) else { return false }
        // Inside the box: check against the real outline of the country
        return BulgariaBorder.contains(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    // Returns the first location iOS gives us. Asks for permission the first time
    // (iOS shows its own dialog with the text from the project settings).
    func currentLocation(timeout: Duration = .seconds(30)) async throws -> CLLocation {
        // While this "session" object exists, iOS knows we need "when in use" access
        // and shows the permission dialog if the user hasn't decided yet.
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }  // "defer" runs when the function ends, like "finally"

        // Run two tasks side by side: wait for a location, and a timer.
        // Whichever finishes first wins; the other one is cancelled.
        return try await withThrowingTaskGroup(of: CLLocation.self) { group in
            group.addTask {
                // A stream of location updates; we only need the first useful one
                for try await update in CLLocationUpdate.liveUpdates() {
                    if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted {
                        throw LocationError.denied
                    }
                    if let location = update.location {
                        return location
                    }
                    // No location yet (e.g. the permission dialog is still open): keep waiting
                }
                throw LocationError.unavailable
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw LocationError.timedOut
            }
            // "!" is safe: the group has two tasks, so next() always returns something
            let first = try await group.next()!
            group.cancelAll()
            return first
        }
    }

    // "Пловдив" for a location, or nil if Apple's servers can't tell.
    // Only for display: the forecast never depends on it.
    func placeName(for location: CLLocation) async -> String? {
        guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
        request.preferredLocale = Locale(identifier: "bg_BG")  // city names in Bulgarian
        // "try?" turns an error into nil: a missing city name is not worth an error message
        let items = try? await request.mapItems
        return items?.first?.addressRepresentations?.cityName
    }
}

enum LocationError: Error {
    case denied       // the user said no (or location is off for the whole phone)
    case unavailable  // iOS couldn't find a location
    case timedOut     // no answer in time
}
