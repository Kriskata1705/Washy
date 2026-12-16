import SwiftUI

struct ContentView: View {
    // @State keeps the view model alive while the screen exists
    // (the struct itself is recreated on every redraw).
    @State private var model = ForecastViewModel()

    // The user's setting, saved on the phone (UserDefaults) and remembered
    // after the app is closed. Default: night hours allowed (24/7 car washes),
    // the same default as the server.
    @AppStorage("includeNight") private var includeNight = true

    var body: some View {
        NavigationStack {
            // "switch" over the state: one view per situation
            Group {
                switch model.state {
                case .loading:
                    LoadingView()
                case .failed(let message):
                    ErrorView(message: message) {
                        // Button actions are not async, so we start a Task for the network call
                        Task { await model.load(includeNight: includeNight) }
                    }
                case .loaded(let forecast):
                    ForecastView(forecast: forecast, place: model.place,
                                 includeNight: includeNight, offlineNote: model.offlineNote)
                        .refreshable { await model.load(includeNight: includeNight) }  // pull down to reload
                }
            }
            .navigationTitle("Washy")
            // White title and buttons in the top bar: the home screen is always
            // on a coloured sky, in light and in dark mode
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                // Gear button in the top-right corner that opens a small menu
                Menu {
                    // "$includeNight" = a binding: the toggle can read AND change the setting
                    Toggle(isOn: $includeNight) {
                        Text("Нощно миене")
                        Text("Включва автомивките 24/7")
                    }
                } label: {
                    Label("Настройки", systemImage: "gearshape")
                }
            }
        }
        // Runs when the screen appears, and again every time "id" changes,
        // so switching the setting reloads the forecast. A still-running
        // previous load is cancelled automatically.
        // The old days were calculated with the other setting, so show the spinner.
        .task(id: includeNight) { await model.load(includeNight: includeNight, showSpinner: true) }
    }
}

// MARK: - Loaded state

struct ForecastView: View {
    let forecast: ForecastResponse
    var place = ForecastViewModel.Place()
    var includeNight = true
    var offlineNote: String?   // set when this is the forecast saved on the phone
    // The current time, for the night look. A parameter only so previews can
    // pretend it is 22:00; the app always uses the real time (.now).
    var now: Date = .now

    // The day shown in the hero; nil = none tapped yet, so the best day is shown.
    @State private var selectedID: String?

    // The real light/dark setting of the phone. The cards below are always
    // drawn in dark mode (white text on the sky), but the detail screen
    // should open in the user's own mode, so we remember it here.
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // A computed property: a shortcut, so the code below can keep saying "days"
    var days: [DayScore] { forecast.days }

    // Computed properties: recalculated on every redraw, like @property in Python
    private var best: DayScore? { ForecastViewModel.bestDay(in: days) }

    // The tapped day; otherwise the best day; otherwise the first day.
    // Also covers a refresh that no longer has the tapped day.
    private var selected: DayScore? {
        days.first { $0.id == selectedID } ?? best ?? days.first
    }

    private var mood: WeatherMood {
        selected.map { WeatherMood(day: $0, now: now) } ?? WeatherMood(sky: .clear)
    }

    var body: some View {
        ScrollView {
            // LazyVStack would only help with very long lists; ours is short
            VStack(spacing: 16) {
                PlaceCard(place: place, updatedAt: forecast.updatedAt, offlineNote: offlineNote)

                if best == nil {
                    // e.g. a freezing week: no day is worth washing
                    NoGoodDayCard()
                }

                if let selected {
                    // Tapping the hero opens the hourly details, the same screen
                    // as before. The detail screen gets the phone's real colour
                    // scheme back (see colorScheme above).
                    NavigationLink {
                        DayDetailView(day: selected)
                            .environment(\.colorScheme, colorScheme)
                    } label: {
                        HomeHero(day: selected, isBest: selected.id == best?.id, mood: mood)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Отваря прогнозата по часове")

                    // INTEGRATION: cleanliness card ("Колко чиста е колата") goes here,
                    // right under the hero, e.g. CleanlinessCard(...).homeCard().
                    // It is built in CleanlinessCard.swift / WashLog.swift by another task.

                    WeekStrip(days: days, bestID: best?.id,
                              selectedID: Binding(get: { selected.id }, set: { selectedID = $0 }))

                    ReasonsCard(day: selected)
                } else {
                    ContentUnavailableView("Няма прогноза", systemImage: "calendar.badge.exclamationmark")
                }

                // INTEGRATION: "Автомивки наблизо" button that opens the map
                // (CarWashMapView.swift, built by another task) goes here, e.g. a
                // NavigationLink styled like the "Детайли по часове" capsule.

                // Reminds the user which hours the suggestions come from
                Text(includeNight
                     ? "Включени са и нощните часове (автомивки 24/7)."
                     : "Само дневни часове, от 8:00 до 18:00.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
            // Everything on the sky is drawn in dark mode: white text, dark glass
            .environment(\.colorScheme, .dark)
        }
        // A light "tick" in the hand when another day is picked
        .sensoryFeedback(.selection, trigger: selectedID)
        // The sky goes behind the whole screen. ".id(mood)" makes SwiftUI treat
        // every mood as a new view, so the old sky fades out and the new one
        // fades in (the transition) instead of jumping.
        .background {
            ZStack {
                WeatherBackground(mood: mood)
                    .id(mood)
                    .transition(.opacity)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: mood)
        }
    }
}

// Where the forecast is for, how fresh it is, and any warning
private struct PlaceCard: View {
    let place: ForecastViewModel.Place
    let updatedAt: Date
    let offlineNote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let name = place.name {
                    Label(name, systemImage: place.note == nil ? "location.fill" : "location.slash")
                        .font(.title3.weight(.semibold))
                }
                Spacer()
                // INTEGRATION: city picker button (CitySearchView.swift / SavedPlaces.swift,
                // built by another task) goes here, e.g. a "Смени" button that opens
                // the city search as a sheet.
            }
            // "Обновено преди 5 мин" — how fresh the forecast is
            UpdatedText(date: updatedAt)
            if let note = place.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let offlineNote {
                Label(offlineNote, systemImage: "wifi.slash")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.orange)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .homeCard()
    }
}

// Shown above the hero when no day of the week is worth washing
private struct NoGoodDayCard: View {
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("Няма подходящ ден")
                    .font(.headline)
                Text("Тази седмица времето не е подходящо за миене.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "car")
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .homeCard()
    }
}

// Every reason for the selected day's score
private struct ReasonsCard: View {
    let day: DayScore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Защо такава оценка")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            // "id: \.self" works because Reason is Hashable (see DayScore.swift)
            ForEach(day.reasons, id: \.self) { reason in
                Label(reason.text, systemImage: reason.symbol)
                    .font(.subheadline)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .homeCard()
    }
}

// "Обновено преди 5 мин", or in orange with a warning icon when the forecast
// is older than ForecastResponse.staleAfter (e.g. the weather service was down).
struct UpdatedText: View {
    let date: Date

    var body: some View {
        // TimelineView redraws its content every minute, so "преди 5 мин"
        // becomes "преди 6 мин" on its own. "context.date" is the current time.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let age = context.date.timeIntervalSince(date)  // in seconds
            let isStale = age > ForecastResponse.staleAfter
            Label(updatedText(date, now: context.date),
                  systemImage: isStale ? "exclamationmark.triangle.fill" : "clock")
                .font(.footnote)
                .foregroundStyle(isStale ? .orange : .secondary)
        }
    }
}

// MARK: - Loading and failed states

// The spinner, on the same sky as the loaded screen
struct LoadingView: View {
    var body: some View {
        ProgressView("Зареждане на прогнозата…")
            .tint(.white)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { WeatherBackground(mood: WeatherMood(sky: .clear, isNight: WeatherMood.isDark(at: .now))) }
            .environment(\.colorScheme, .dark)
    }
}

struct ErrorView: View {
    let message: String
    let retry: () -> Void   // a function passed in from outside, like a callback

    var body: some View {
        ContentUnavailableView {
            Label("Нещо се обърка", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Опитай пак", action: retry)
                .buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
        .background { WeatherBackground(mood: WeatherMood(sky: .cloudy)) }
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Helpers

// Green 75+, orange 50-74, red below 50.
func scoreColor(_ score: Int) -> Color {
    if score >= 75 { return .green }
    if score >= 50 { return .orange }
    return .red
}

private let bulgarian = Locale(identifier: "bg_BG")
private let sofia = TimeZone(identifier: "Europe/Sofia")!

// "четвъртък, 3 декември"
func longDate(_ day: DayScore) -> String {
    guard let date = day.day else { return day.date }
    var style = Date.FormatStyle(locale: bulgarian, timeZone: sofia)
    style = style.weekday(.wide).day().month(.wide)
    return date.formatted(style)
}

// "чт, 3 дек" — and "Днес"/"Утре" for the first two days
func shortDate(_ day: DayScore) -> String {
    guard let date = day.day else { return day.date }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = sofia
    if calendar.isDateInToday(date) { return "Днес" }
    if calendar.isDateInTomorrow(date) { return "Утре" }
    return date.formatted(Date.FormatStyle(locale: bulgarian, timeZone: sofia).weekday(.abbreviated).day().month(.abbreviated))
}

// "Обновено преди 5 мин", "Обновено преди 3 ч", "Обновено вчера"
func updatedText(_ date: Date, now: Date = .now) -> String {
    // A forecast from the "future" (phone clock slightly behind) counts as "now"
    let shown = min(date, now)
    let relative = shown.formatted(
        .relative(presentation: .named, unitsStyle: .abbreviated).locale(bulgarian))
    return "Обновено \(relative)"
}

// "Колата остава чиста поне 5 дни" / "… 1 ден"
func cleanDaysText(_ day: DayScore) -> String? {
    guard let n = day.cleanDays, n > 0 else { return nil }
    let unit = n == 1 ? "ден" : "дни"
    let prefix = day.cleanDaysIsMinimum ? "поне " : ""
    return "Колата остава чиста \(prefix)\(n) \(unit)"
}

// MARK: - Previews

// Example weeks for the previews, each with a different weather of the best day.
// "#if DEBUG": this code is left out of the App Store build.
#if DEBUG
extension ForecastResponse {
    // The example week, with the hours of day 3 (the best day) replaced, so
    // the hero and the sky show the given weather.
    static func preview(coldest: Double, warmest: Double, rainChance: Double,
                        firstDate: String? = nil, updatedAgo: TimeInterval = 5 * 60) -> ForecastResponse {
        var days = DayScore.examples
        let best = days[2]
        days[2] = DayScore(date: best.date, score: best.score, bestHour: best.bestHour,
                           cleanDays: best.cleanDays, cleanDaysIsMinimum: best.cleanDaysIsMinimum,
                           confidence: best.confidence, reasons: best.reasons,
                           hours: DayScore.exampleHours(score: best.score, bestHour: best.bestHour,
                                                        coldest: coldest, warmest: warmest,
                                                        rainChance: rainChance))
        if let firstDate {
            // Move the best day to "today", for the night look
            days[2] = DayScore(date: firstDate, score: days[2].score, bestHour: days[2].bestHour,
                               cleanDays: days[2].cleanDays, cleanDaysIsMinimum: false,
                               confidence: .high, reasons: days[2].reasons, hours: days[2].hours)
        }
        return ForecastResponse(updatedAt: .now.addingTimeInterval(-updatedAgo), days: days)
    }

    // Today's date as "2026-12-16"
    static var todayText: String { DayScore.dateParser.string(from: .now) }

    // Today at 22:00 in Sofia, to preview the night sky
    static var tonight: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Sofia")!
        return calendar.date(bySettingHour: 22, minute: 0, second: 0, of: .now) ?? .now
    }
}
#endif

#Preview("Слънчево") {
    NavigationStack {
        ForecastView(forecast: .example, place: .init(name: "Пловдив"))
            .navigationTitle("Washy")
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

#Preview("Дъжд") {
    NavigationStack {
        ForecastView(forecast: .preview(coldest: 6, warmest: 11, rainChance: 80), place: .init(name: "Варна"))
            .navigationTitle("Washy")
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

#Preview("Сняг") {
    NavigationStack {
        ForecastView(forecast: .preview(coldest: -2, warmest: 1, rainChance: 75), place: .init(name: "Банско"))
            .navigationTitle("Washy")
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

#Preview("Нощ") {
    NavigationStack {
        ForecastView(forecast: .preview(coldest: 2, warmest: 8, rainChance: 5, firstDate: ForecastResponse.todayText),
                     place: .init(name: "София"), now: ForecastResponse.tonight)
            .navigationTitle("Washy")
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

#Preview("Без връзка") {
    NavigationStack {
        // Saved 5 hours ago: the update time is shown in orange
        ForecastView(forecast: .preview(coldest: 3, warmest: 9, rainChance: 40, updatedAgo: 5 * 60 * 60),
                     place: .init(name: "Пловдив"),
                     offlineNote: "Няма връзка — показваме последната запазена прогноза.")
            .navigationTitle("Washy")
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

#Preview("Голям текст") {
    NavigationStack {
        ForecastView(forecast: .example, place: .init(name: "Пловдив"))
            .navigationTitle("Washy")
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
    .dynamicTypeSize(.accessibility3)
}

#Preview("Зареждане") {
    LoadingView()
}

#Preview("Грешка") {
    ErrorView(message: "Няма връзка със сървъра.") {}
}
