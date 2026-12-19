import CoreLocation
import Foundation
import Observation
import SwiftUI  // only for Array.move(fromOffsets:toOffset:), used when reordering favourites

// Holds the screen's data and loads it from the server.
// @Observable: whenever a property changes, SwiftUI redraws the views that use it.
@Observable
final class ForecastViewModel {
    // The screen is always in exactly one of these situations.
    // An enum with associated values: .loaded carries the forecast,
    // .failed carries the message to show.
    enum State {
        case loading
        case loaded(ForecastResponse)
        case failed(String)
    }

    // Where the shown forecast is for, and why, if it is not the user's location.
    // Codable, so it can be saved together with the forecast (see ForecastStore).
    struct Place: Codable {
        var name: String?    // "Пловдив"; nil while unknown
        var note: String?    // e.g. "Нямаме достъп до местоположението…"; nil when all is fine
        // true = the GPS location (or the Sofia fallback), false = a place picked by hand.
        // Lets the screen show a GPS arrow or a map pin.
        var isCurrentLocation: Bool = true
        // Where the forecast is for. Optional because forecasts saved by older
        // versions of the app don't have it.
        var latitude: Double?
        var longitude: Double?

        init(name: String? = nil, note: String? = nil, isCurrentLocation: Bool = true,
             latitude: Double? = nil, longitude: Double? = nil) {
            self.name = name
            self.note = note
            self.isCurrentLocation = isCurrentLocation
            self.latitude = latitude
            self.longitude = longitude
        }

        init(name: String?, note: String?, isCurrentLocation: Bool = true,
             coordinate: CLLocationCoordinate2D) {
            self.init(name: name, note: note, isCurrentLocation: isCurrentLocation,
                      latitude: coordinate.latitude, longitude: coordinate.longitude)
        }

        var coordinate: CLLocationCoordinate2D? {
            guard let latitude, let longitude else { return nil }
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }

        // Written by hand so the JSON saved by older app versions (only "name" and
        // "note") still loads: decodeIfPresent returns nil for a missing key instead
        // of failing, like Python's dict.get(key, default).
        // (Encoding is still generated automatically.)
        private enum CodingKeys: String, CodingKey {
            case name, note, isCurrentLocation, latitude, longitude
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decodeIfPresent(String.self, forKey: .name)
            note = try container.decodeIfPresent(String.self, forKey: .note)
            isCurrentLocation = try container.decodeIfPresent(Bool.self, forKey: .isCurrentLocation) ?? true
            latitude = try container.decodeIfPresent(Double.self, forKey: .latitude)
            longitude = try container.decodeIfPresent(Double.self, forKey: .longitude)
        }
    }

    private(set) var state: State = .loading  // views can read it, only we can change it
    private(set) var place = Place()
    // Set when loading failed and we show the forecast saved on the phone instead,
    // e.g. "Няма връзка със сървъра — показваме последната запазена прогноза."
    private(set) var offlineNote: String?
    // Where the forecast on screen is for (the car wash map starts there).
    // nil when unknown, e.g. an offline forecast saved by an older app version.
    private(set) var coordinate: CLLocationCoordinate2D?

    // The place the user picked in the city search; nil = "Моето местоположение" (GPS)
    private(set) var selectedPlace: SavedPlace?
    // The user's starred places, in their chosen order
    private(set) var favourites: [SavedPlace]

    private let service = ForecastService()
    private let locationService = LocationService()
    private let store = ForecastStore()
    private let placesStore = SavedPlacesStore()
    // Goes up by one on every load. A load that finishes after a newer one has started
    // (e.g. the user picked another city meanwhile) sees a different number and
    // throws its result away instead of overwriting the newer forecast.
    private var loadGeneration = 0

    init() {
        favourites = placesStore.loadFavourites()
        selectedPlace = placesStore.loadSelected()
    }

    // hours: the user's washing hours (24/7, or e.g. only 8:00-18:00).
    // showSpinner: true when the old days no longer match (e.g. the setting changed).
    // On pull-to-refresh it is false: the old days stay on screen, because replacing
    // the list with a spinner would remove the view that started the refresh,
    // and SwiftUI would cancel the request.
    func load(hours: WashHours, showSpinner: Bool = false) async {
        loadGeneration += 1
        let generation = loadGeneration

        if showSpinner {
            state = .loading
        } else if case .loaded = state {
            // keep showing the old days while the new ones load
        } else {
            state = .loading
        }

        // Nothing on screen yet (e.g. the app just started): show the forecast
        // saved on the phone right away, while the fresh one loads
        // (only if it is for the place we are about to load, not e.g. the old city)
        if case .loading = state, let saved = store.load(hours: hours),
           isForCurrentSelection(saved.place) {
            show(saved)
        }

        let (newCoordinate, newPlace) = await resolveLocation()

        do {
            let forecast = try await service.fetchForecast(
                latitude: newCoordinate.latitude,
                longitude: newCoordinate.longitude,
                hours: hours
            )
            // A newer load started while we waited: its result wins
            guard generation == loadGeneration else { return }
            place = newPlace
            coordinate = newCoordinate
            state = .loaded(forecast)
            offlineNote = nil
            // Remember it for the next time there is no internet
            store.save(SavedForecast(response: forecast, place: newPlace, hours: hours))
            // Write the hours that just ended (e.g. this morning's rain) into the wash log
            // first, so the "car is dirty" reminder is planned from up-to-date weather
            WashTracker.shared.record(forecast.days)
            // New forecast = new good days: plan the reminders again
            await rescheduleNotifications()
        } catch is CancellationError {
            // The screen went away mid-request: nothing to show, keep the old state
        } catch let error as URLError where error.code == .cancelled {
            // Same, reported by URLSession instead of Swift's Task
        } catch {
            guard generation == loadGeneration else { return }
            handleLoadError(error, hours: hours)
        }
    }

    // Picks the message for a failed load. Split out of load() so the
    // "is this load still the newest?" check above is written only once.
    private func handleLoadError(_ error: Error, hours: WashHours) {
        switch error {
        case ForecastError.badStatus(502):
            showSavedOrFail(
                message: String(localized: "Метеорологичната услуга не отговаря. Опитай пак след малко."),
                offlineNote: String(localized: "Метеорологичната услуга не отговаря — показваме последната запазена прогноза."),
                hours: hours)
        case is DecodingError:
            showSavedOrFail(
                message: String(localized: "Сървърът върна неочакван отговор."),
                offlineNote: String(localized: "Сървърът върна неочакван отговор — показваме последната запазена прогноза."),
                hours: hours)
        default:
            showSavedOrFail(
                message: String(localized: "Няма връзка със сървъра."),
                offlineNote: String(localized: "Няма връзка — показваме последната запазена прогноза."),
                hours: hours)
        }
    }

    // Loading failed: an older forecast is better than an error screen,
    // so show the saved one with a note. The error screen only when nothing is saved.
    private func showSavedOrFail(message: String, offlineNote note: String, hours: WashHours) {
        // Only a forecast of the place the user picked: showing another city's
        // forecast under the new city's name would be wrong
        if let saved = store.load(hours: hours), isForCurrentSelection(saved.place) {
            show(saved)
            offlineNote = note
        } else {
            state = .failed(message)
            offlineNote = nil
        }
    }

    // Puts a forecast saved on the phone on screen
    private func show(_ saved: SavedForecast) {
        place = saved.place
        coordinate = saved.place.coordinate
        state = .loaded(saved.response)
    }

    // Is a saved forecast for the place we want now? With GPS we can't know the exact
    // spot before asking iOS, so any GPS forecast counts.
    private func isForCurrentSelection(_ savedPlace: Place) -> Bool {
        guard let selectedPlace else { return savedPlace.isCurrentLocation }
        guard !savedPlace.isCurrentLocation,
              let latitude = savedPlace.latitude, let longitude = savedPlace.longitude
        else { return false }
        let savedSpot = SavedPlace(name: "", latitude: latitude, longitude: longitude)
        return savedSpot.isSameSpot(as: selectedPlace)
    }

    // The place picked in the city search, if any. Otherwise the user's location when
    // we have it and it is inside Bulgaria; Sofia otherwise.
    // Never fails: a missing location must not block the forecast.
    private func resolveLocation() async -> (CLLocationCoordinate2D, Place) {
        if let selectedPlace {
            // Picked by hand: no note, the user knows why this place is shown
            return (selectedPlace.coordinate,
                    Place(name: selectedPlace.displayName, note: nil, isCurrentLocation: false,
                          coordinate: selectedPlace.coordinate))
        }

        // Our own fallback label (a plain word, so it is translated: "Sofia")
        let fallbackName = String(localized: "София")
        let sofia = LocationService.sofia
        do {
            let location = try await locationService.currentLocation()
            guard LocationService.isInBulgaria(location.coordinate) else {
                return (sofia,
                        Place(name: fallbackName, note: String(localized: "Washy работи само в България, затова показваме София."),
                              coordinate: sofia))
            }
            let name = await locationService.placeName(for: location)
            return (location.coordinate,
                    Place(name: name ?? String(localized: "Твоето местоположение"), note: nil, coordinate: location.coordinate))
        } catch LocationError.denied {
            return (sofia,
                    Place(name: fallbackName, note: String(localized: "Нямаме достъп до местоположението ти. Можеш да го разрешиш от Настройки."),
                          coordinate: sofia))
        } catch {
            return (sofia,
                    Place(name: fallbackName, note: String(localized: "Не успяхме да намерим местоположението ти."),
                          coordinate: sofia))
        }
    }

    // MARK: - Choosing a place (used by CitySearchView)

    // place: a city from the search or a favourite; nil = back to "Моето местоположение".
    // Saves the choice (so it survives an app restart) and loads its forecast,
    // with the spinner, because the old days belong to another place.
    func select(_ place: SavedPlace?, hours: WashHours) async {
        selectedPlace = place
        placesStore.saveSelected(place)
        await load(hours: hours, showSpinner: true)
    }

    // Is this place (e.g. a search result) already among the favourites?
    func isFavourite(_ place: SavedPlace) -> Bool {
        favourites.contains { $0.isSameSpot(as: place) }
    }

    // Adds to the end of the list; does nothing if that spot is already a favourite
    func addFavourite(_ place: SavedPlace) {
        guard !isFavourite(place) else { return }
        favourites.append(place)
        placesStore.saveFavourites(favourites)
    }

    func removeFavourite(_ place: SavedPlace) {
        favourites.removeAll { $0.id == place.id || $0.isSameSpot(as: place) }
        placesStore.saveFavourites(favourites)
    }

    // For SwiftUI's swipe-to-delete (.onDelete), which gives row positions
    func removeFavourites(at offsets: IndexSet) {
        favourites.remove(atOffsets: offsets)
        placesStore.saveFavourites(favourites)
    }

    // label: "Вилата"; nil or empty = go back to the city's own name
    func renameFavourite(_ place: SavedPlace, to label: String?) {
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        let newLabel = (trimmed?.isEmpty ?? true) ? nil : trimmed
        guard let index = favourites.firstIndex(where: { $0.id == place.id }) else { return }
        favourites[index].label = newLabel
        placesStore.saveFavourites(favourites)

        // Renamed the place that is on screen right now: update its name there too
        if selectedPlace?.id == place.id {
            selectedPlace?.label = newLabel
            placesStore.saveSelected(selectedPlace)
            if let selectedPlace, !self.place.isCurrentLocation {
                self.place.name = selectedPlace.displayName
            }
        }
    }

    // For SwiftUI's drag-to-reorder (.onMove)
    func moveFavourites(from source: IndexSet, to destination: Int) {
        favourites.move(fromOffsets: source, toOffset: destination)
        placesStore.saveFavourites(favourites)
    }

    // The main recommendation: the highest score among days we can trust.
    // Low-confidence days (end of the forecast) are shown in the list,
    // but never picked as "the best day". Neither are the weekdays the user
    // does not wash on (Настройки → Дни).
    // "allowed" has a default that reads the setting, so bestDay(in: days) still
    // works; previews and tests can pass their own days.
    // Python: max((d for d in days if ...), key=lambda d: d.score, default=None)
    static func bestDay(in days: [DayScore], allowed weekdays: WashWeekdays = .current) -> DayScore? {
        days
            .filter { $0.confidence != .low && $0.isWashable && weekdays.allows($0) }
            .max { $0.score < $1.score }  // on ties keeps the earlier day
    }

    // Plans the local notifications ("Утре е чудесен ден", "Колата ти е мръсна")
    // again from the forecast on screen. Called after a load, when a notification
    // setting changes and when a wash is logged. Does nothing without a forecast.
    func rescheduleNotifications() async {
        guard case .loaded(let forecast) = state else { return }
        await NotificationScheduler.reschedule(days: forecast.days, placeName: place.name)
    }
}
