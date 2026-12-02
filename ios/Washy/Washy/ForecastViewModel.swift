import Foundation
import Observation

// Holds the screen's data and loads it from the server.
// @Observable: whenever "state" changes, SwiftUI redraws the views that use it.
@Observable
final class ForecastViewModel {
    // The screen is always in exactly one of these situations.
    // An enum with associated values: .loaded carries the days,
    // .failed carries the message to show.
    enum State {
        case loading
        case loaded([DayScore])
        case failed(String)
    }

    private(set) var state: State = .loading  // views can read it, only we can change it

    private let service = ForecastService()

    // Fixed location for now (Sofia center); CoreLocation comes later
    private let latitude = 42.6977
    private let longitude = 23.3219

    func load() async {
        // Show the spinner only the first time (or after an error). On pull-to-refresh
        // the old days stay on screen: replacing the list with a spinner would remove
        // the view that started the refresh, and SwiftUI would cancel the request.
        if case .loaded = state {} else { state = .loading }
        do {
            let days = try await service.fetchForecast(latitude: latitude, longitude: longitude)
            state = .loaded(days)
        } catch is CancellationError {
            // The screen went away mid-request: nothing to show, keep the old state
        } catch let error as URLError where error.code == .cancelled {
            // Same, reported by URLSession instead of Swift's Task
        } catch ForecastError.badStatus(502) {
            state = .failed("Метеорологичната услуга не отговаря. Опитай пак след малко.")
        } catch is DecodingError {
            state = .failed("Сървърът върна неочакван отговор.")
        } catch {
            state = .failed("Няма връзка със сървъра.")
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
