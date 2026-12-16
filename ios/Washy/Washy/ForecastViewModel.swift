import CoreLocation
import Foundation
import Observation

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
    }

    private(set) var state: State = .loading  // views can read it, only we can change it
    private(set) var place = Place()
    // Set when loading failed and we show the forecast saved on the phone instead,
    // e.g. "Няма връзка със сървъра — показваме последната запазена прогноза."
    private(set) var offlineNote: String?

    private let service = ForecastService()
    private let locationService = LocationService()
    private let store = ForecastStore()

    // includeNight: the user's setting (24/7 car washes, or daytime only).
    // showSpinner: true when the old days no longer match (e.g. the setting changed).
    // On pull-to-refresh it is false: the old days stay on screen, because replacing
    // the list with a spinner would remove the view that started the refresh,
    // and SwiftUI would cancel the request.
    func load(includeNight: Bool, showSpinner: Bool = false) async {
        if showSpinner {
            state = .loading
        } else if case .loaded = state {
            // keep showing the old days while the new ones load
        } else {
            state = .loading
        }

        // Nothing on screen yet (e.g. the app just started): show the forecast
        // saved on the phone right away, while the fresh one loads
        if case .loading = state, let saved = store.load(includeNight: includeNight) {
            place = saved.place
            state = .loaded(saved.response)
        }

        let (coordinate, newPlace) = await resolveLocation()

        do {
            let forecast = try await service.fetchForecast(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                includeNight: includeNight
            )
            place = newPlace
            state = .loaded(forecast)
            offlineNote = nil
            // Remember it for the next time there is no internet
            store.save(SavedForecast(response: forecast, place: newPlace, includeNight: includeNight))
        } catch is CancellationError {
            // The screen went away mid-request: nothing to show, keep the old state
        } catch let error as URLError where error.code == .cancelled {
            // Same, reported by URLSession instead of Swift's Task
        } catch ForecastError.badStatus(502) {
            showSavedOrFail(
                message: "Метеорологичната услуга не отговаря. Опитай пак след малко.",
                offlineNote: "Метеорологичната услуга не отговаря — показваме последната запазена прогноза.",
                includeNight: includeNight)
        } catch is DecodingError {
            showSavedOrFail(
                message: "Сървърът върна неочакван отговор.",
                offlineNote: "Сървърът върна неочакван отговор — показваме последната запазена прогноза.",
                includeNight: includeNight)
        } catch {
            showSavedOrFail(
                message: "Няма връзка със сървъра.",
                offlineNote: "Няма връзка — показваме последната запазена прогноза.",
                includeNight: includeNight)
        }
    }

    // Loading failed: an older forecast is better than an error screen,
    // so show the saved one with a note. The error screen only when nothing is saved.
    private func showSavedOrFail(message: String, offlineNote note: String, includeNight: Bool) {
        if let saved = store.load(includeNight: includeNight) {
            place = saved.place
            state = .loaded(saved.response)
            offlineNote = note
        } else {
            state = .failed(message)
            offlineNote = nil
        }
    }

    // The user's location when we have it and it is inside Bulgaria; Sofia otherwise.
    // Never fails: a missing location must not block the forecast.
    private func resolveLocation() async -> (CLLocationCoordinate2D, Place) {
        let fallbackName = "София"
        do {
            let location = try await locationService.currentLocation()
            guard LocationService.isInBulgaria(location.coordinate) else {
                return (LocationService.sofia,
                        Place(name: fallbackName, note: "Washy работи само в България, затова показваме София."))
            }
            let name = await locationService.placeName(for: location)
            return (location.coordinate, Place(name: name ?? "Твоето местоположение", note: nil))
        } catch LocationError.denied {
            return (LocationService.sofia,
                    Place(name: fallbackName, note: "Нямаме достъп до местоположението ти. Можеш да го разрешиш от Настройки."))
        } catch {
            return (LocationService.sofia,
                    Place(name: fallbackName, note: "Не успяхме да намерим местоположението ти."))
        }
    }

    // The main recommendation: the highest score among days we can trust.
    // Low-confidence days (end of the forecast) are shown in the list,
    // but never picked as "the best day".
    // Python: max((d for d in days if ...), key=lambda d: d.score, default=None)
    static func bestDay(in days: [DayScore]) -> DayScore? {
        days
            .filter { $0.confidence != .low && $0.isWashable }
            .max { $0.score < $1.score }  // on ties keeps the earlier day
    }
}
