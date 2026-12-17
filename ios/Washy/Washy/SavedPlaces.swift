import CoreLocation
import Foundation

// A place the user picked by hand (from the city search), e.g. "Варна",
// optionally with their own label like "Вкъщи" or "Вилата".
// Codable = can be turned into JSON and back (like a Python dataclass + json.dumps/loads).
// Identifiable = has an "id", so SwiftUI lists can tell rows apart.
// Hashable = can be compared and put in a Set, like a frozen Python dataclass.
struct SavedPlace: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String        // the real name from Apple Maps: "Велико Търново"
    var label: String?      // the user's own name: "Вилата"; nil = use `name`
    var latitude: Double
    var longitude: Double

    // What to show on screen: the label if there is one, otherwise the city name
    var displayName: String {
        if let label, !label.trimmingCharacters(in: .whitespaces).isEmpty {
            return label
        }
        return name
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    // Two places closer than ~500 m count as the same spot. Used to know whether a
    // search result is already a favourite (search results get a fresh id each time,
    // so comparing ids would not work).
    func isSameSpot(as other: SavedPlace) -> Bool {
        abs(latitude - other.latitude) < 0.005 && abs(longitude - other.longitude) < 0.005
    }
}

// Saves the favourites list and the chosen place on the phone, as JSON inside
// UserDefaults (the app's small key-value store, a bit like a persistent Python dict).
// A few places are tiny, so no file or database is needed.
struct SavedPlacesStore {
    // Injectable so tests/previews could use their own UserDefaults(suiteName:)
    var defaults: UserDefaults = .standard

    private let favouritesKey = "savedPlaces.favourites"
    private let selectedKey = "savedPlaces.selected"

    func loadFavourites() -> [SavedPlace] {
        decode([SavedPlace].self, key: favouritesKey) ?? []
    }

    func saveFavourites(_ places: [SavedPlace]) {
        encode(places, key: favouritesKey)
    }

    // nil = "Моето местоположение" (follow the GPS, the default behaviour)
    func loadSelected() -> SavedPlace? {
        decode(SavedPlace.self, key: selectedKey)
    }

    func saveSelected(_ place: SavedPlace?) {
        if let place {
            encode(place, key: selectedKey)
        } else {
            defaults.removeObject(forKey: selectedKey)  // like `del d[key]`
        }
    }

    // Generic helpers: "T" is any Codable type, like a TypeVar in Python typing.
    // "try?" turns a broken/old value into nil instead of crashing.
    private func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func encode<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
