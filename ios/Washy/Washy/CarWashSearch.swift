import CoreLocation
import MapKit

// One car wash found on Apple Maps, already prepared for the screen.
// Identifiable = has an "id", so SwiftUI's ForEach and the map can tell items apart
// (like giving each dict in a Python list a unique key).
struct CarWash: Identifiable {
    let id: String
    let name: String
    let address: String?
    let phoneNumber: String?
    let coordinate: CLLocationCoordinate2D
    let distance: CLLocationDistance   // metres from the point the screen was opened for
    let isSelfService: Bool            // read from the name only, see CarWashSearch.isSelfService
    let isOpen24h: Bool                // the name says "24/7" / "денонощна"; see CarWashSearch.isOpen24h
    let mapItem: MKMapItem             // Apple's original object, needed to open Apple Maps

    // This place in Google Maps (reviews and photos), see CarWashGoogleMaps.placeURL
    var googleMapsURL: URL? {
        // The full address ("бул. Витоша 1, 1000 София, България") finds the right place
        // more reliably than the short one, which has no city
        CarWashGoogleMaps.placeURL(name: name,
                                   address: mapItem.address?.fullAddress ?? address,
                                   coordinate: coordinate)
    }

    // "850 м" or "1,2 км"
    var distanceText: String { Self.format(distance: distance) }

    static func format(distance meters: CLLocationDistance) -> String {
        // Round to 10 m: "850 м", not "847 м" (GPS isn't that precise anyway)
        let rounded = Int((meters / 10).rounded()) * 10
        if rounded < 1_000 {   // checked after rounding, so 997 m becomes "1,0 км", not "1000 м"
            return String(localized: "\(rounded) м")
        }
        // Decimal comma in Bulgarian, point in English: "1,2 км" / "1.2 km"
        let km = (meters / 1_000).formatted(
            .number.precision(.fractionLength(1)).locale(WashClock.locale))
        return String(localized: "\(km) км")
    }
}

// Looks for car washes around a point using Apple Maps (no backend needed).
//
// Why a text search and not a category search:
// MapKit has no "car wash" category (MKPointOfInterestCategory has gasStation and
// automotiveRepair, but nothing for car washes), so MKLocalPointsOfInterestRequest
// can't ask for them. A text search ("naturalLanguageQuery") is the only way.
// A test in Sofia (December 2026) gave about 24 places per query. "автомивка" finds the
// Bulgarian-named places ("Автомивка на самообслужване"), and "car wash" finds the
// English-named ones ("Elephant Car Wash"). Each query returns at most ~25 results, so
// running both and merging them gives about 40 different car washes instead of 24.
struct CarWashSearch {
    // Only show places this close to the searched point
    static let radius: CLLocationDistance = 10_000
    static let queries = ["автомивка", "car wash"]

    enum SearchError: Error {
        case failed   // every query failed (usually: no internet)
    }

    // searchCenter: where to look (the map's centre).
    // origin: where distances are measured from (the point the screen was opened for),
    // so "1,2 км" keeps meaning the same thing after the user moves the map.
    func search(around searchCenter: CLLocationCoordinate2D,
                measuringFrom origin: CLLocationCoordinate2D) async throws -> [CarWash] {
        // "async let" starts both searches at the same time, like asyncio.gather in Python;
        // "await" below waits for each result.
        async let bulgarian = run(query: Self.queries[0], around: searchCenter)
        async let english = run(query: Self.queries[1], around: searchCenter)
        let results = await [bulgarian, english]

        // If one query fails, still show what the other one found.
        // Only when both fail do we report an error.
        var items: [MKMapItem] = []
        for result in results {
            if case .success(let found) = result {
                items += found
            }
        }
        if results.allSatisfy({ if case .failure = $0 { true } else { false } }) {
            throw SearchError.failed
        }

        let center = CLLocation(latitude: searchCenter.latitude, longitude: searchCenter.longitude)
        let originLocation = CLLocation(latitude: origin.latitude, longitude: origin.longitude)

        let nearby = items.filter { $0.location.distance(from: center) <= Self.radius }
        return Self.removeDuplicates(nearby)
            .map { item in
                let name = item.name ?? String(localized: "Автомивка")
                return CarWash(
                    id: Self.key(for: item),
                    name: name,
                    address: item.address?.shortAddress
                        ?? item.addressRepresentations?.fullAddress(includingRegion: false, singleLine: true),
                    phoneNumber: item.phoneNumber,
                    coordinate: item.location.coordinate,
                    distance: item.location.distance(from: originLocation),
                    isSelfService: Self.isSelfService(name: name),
                    isOpen24h: Self.isOpen24h(name: name),
                    mapItem: item
                )
            }
            // Closest first, like Python's sorted(key=lambda w: w.distance)
            .sorted { $0.distance < $1.distance }
    }

    // One text search. Returns a Result (success or failure) instead of throwing,
    // so one failed query doesn't throw away the other one's results.
    private func run(query: String, around center: CLLocationCoordinate2D) async -> Result<[MKMapItem], Error> {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        // The search prefers results inside this region (a 20 × 20 km square)
        request.region = MKCoordinateRegion(center: center,
                                            latitudinalMeters: Self.radius * 2,
                                            longitudinalMeters: Self.radius * 2)
        request.resultTypes = .pointOfInterest   // places only, no street addresses
        do {
            let response = try await MKLocalSearch(request: request).start()
            return .success(response.mapItems)
        } catch let error as MKError where error.code == .placemarkNotFound {
            // MapKit reports "nothing found" as an error; for us it is just an empty list
            return .success([])
        } catch {
            return .failure(error)
        }
    }

    // The same place often comes back from both queries. Apple gives most places a
    // stable identifier; for the rest, the same name within 100 m counts as a duplicate.
    static func removeDuplicates(_ items: [MKMapItem]) -> [MKMapItem] {
        var seenKeys = Set<String>()   // a Swift Set works like a Python set
        var kept: [MKMapItem] = []
        for item in items {
            let key = key(for: item)
            if seenKeys.contains(key) { continue }
            let sameNameNearby = kept.contains { other in
                other.name?.lowercased() == item.name?.lowercased()
                    && other.location.distance(from: item.location) < 100
            }
            if sameNameNearby { continue }
            seenKeys.insert(key)
            kept.append(item)
        }
        return kept
    }

    // A unique text key for a place: Apple's identifier if there is one,
    // otherwise name + rounded coordinates
    static func key(for item: MKMapItem) -> String {
        if let identifier = item.identifier {
            return identifier.rawValue
        }
        let c = item.location.coordinate
        return "\(item.name ?? "")@\((c.latitude * 10_000).rounded()),\((c.longitude * 10_000).rounded())"
    }

    // MapKit doesn't expose opening hours, so we can't say "24/7".
    // What we can say honestly is what the place's own name says.
    static func isSelfService(name: String) -> Bool {
        let lower = name.lowercased()
        return ["самообслужване", "self-service", "self service"].contains { lower.contains($0) }
    }

    // Same idea for "open day and night": only when the name itself says so
    // (e.g. "24/7 Self-Service Car Wash" in Varna). Unknown hours stay unknown.
    static func isOpen24h(name: String) -> Bool {
        let lower = name.lowercased()
        return ["24/7", "24 часа", "денонощ", "non stop", "nonstop", "non-stop"].contains { lower.contains($0) }
    }
}

// Links that open Google Maps (the app if it is installed, otherwise the website).
//
// Why links and not Google's data inside our map:
// Google Maps knows more car washes in Bulgaria and has reviews and photos, but its
// Places API needs a paid account, and Google's terms for Europe (EEA) don't allow
// showing that data on a non-Google map. So the map stays Apple's, and these buttons
// simply hand the user over to Google Maps.
//
// The links use Google's documented "Maps URLs" format
// (https://developers.google.com/maps/documentation/urls/get-started):
//   https://www.google.com/maps/search/?api=1&query=<text>
// "api=1" is required. iOS opens such https links in the Google Maps app when it is
// installed (a "universal link"), so we need no Info.plist entry and no canOpenURL.
// These are pure functions (text in, URL out), so they are easy to test, like a
// plain Python function without side effects.
enum CarWashGoogleMaps {
    static let searchBase = "https://www.google.com/maps/search/"

    // One car wash: "<name>, <address>" finds the place card with reviews and photos.
    // Without an address we add "near <lat>,<lng>" so Google doesn't pick a same-named
    // place in another town. (Google also has "query_place_id", but that needs a Google
    // place id, which only the paid Places API can give us.)
    static func placeURL(name: String, address: String?,
                         coordinate: CLLocationCoordinate2D) -> URL? {
        let query: String
        if let address, !address.isEmpty {
            query = "\(name), \(address)"
        } else {
            query = "\(name) near \(coordinateText(coordinate))"
        }
        return searchURL(query: query)
    }

    // A search for "автомивка" around a point (the centre of our map).
    // The documented search link has no "centre" or "zoom" parameter (those exist only
    // for map_action=map, which can't search). Google understands "<what> near <lat>,<lng>"
    // in the query text and shows results around that point, so we use that.
    // (The undocumented "/maps/search/автомивка/@42.69,23.32,14z" form also works on
    // the website, but Google may change it at any time.)
    static func nearbySearchURL(around coordinate: CLLocationCoordinate2D) -> URL? {
        searchURL(query: "автомивка near \(coordinateText(coordinate))")
    }

    // "42.69770,23.32190": 5 decimals is about 1 m, plenty for a search.
    // A dot as decimal separator on purpose (not the Bulgarian comma), because the
    // comma already separates latitude from longitude.
    static func coordinateText(_ c: CLLocationCoordinate2D) -> String {
        String(format: "%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"),
               c.latitude, c.longitude)
    }

    // The only characters left as they are (RFC 3986 "unreserved"); a plain ASCII list,
    // because CharacterSet.alphanumerics would also let Cyrillic letters through unencoded
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    // Builds ".../search/?api=1&query=<percent-encoded text>".
    // We encode every character except letters, digits and "-._~" ourselves:
    // URLComponents.queryItems would leave "+" and "&" as they are, and Google would
    // read a "+" in "Wash+Go" as a space. Cyrillic becomes UTF-8 bytes,
    // e.g. "а" -> "%D0%B0" (like Python's urllib.parse.quote(text, safe="")).
    static func searchURL(query: String) -> URL? {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: unreserved) else {
            return nil
        }
        return URL(string: "\(searchBase)?api=1&query=\(encoded)")
    }
}
