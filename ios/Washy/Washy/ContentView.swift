import SwiftUI

struct ContentView: View {
    // @State keeps the view model alive while the screen exists
    // (the struct itself is recreated on every redraw).
    @State private var model = ForecastViewModel()

    // The user's settings, saved on the phone (UserDefaults) and remembered
    // after the app is closed. They are changed in SettingsView; @AppStorage
    // redraws this view whenever one of them changes. The keys and defaults
    // live in AppSettings.swift.
    @AppStorage(SettingsKey.includeNight) private var includeNight = SettingsDefault.includeNight
    @AppStorage(SettingsKey.washStartHour) private var washStartHour = SettingsDefault.washStartHour
    @AppStorage(SettingsKey.washEndHour) private var washEndHour = SettingsDefault.washEndHour
    @AppStorage(SettingsKey.washWeekdays) private var washWeekdays = SettingsDefault.washWeekdays
    // false until the 3 welcome pages (OnboardingView) are finished or skipped
    @AppStorage(SettingsKey.hasSeenOnboarding) private var hasSeenOnboarding = SettingsDefault.hasSeenOnboarding

    // true while the city search sheet is open
    @State private var isPickingPlace = false
    // true while the settings screen is pushed on top
    @State private var isShowingSettings = false

    // The three hour settings as one value: what we ask the server for
    private var hours: WashHours {
        WashHours(includeNight: includeNight, startHour: washStartHour, endHour: washEndHour)
    }

    private var weekdays: WashWeekdays { WashWeekdays(rawValue: washWeekdays) ?? .all }

    var body: some View {
        NavigationStack {
            // "switch" over the state: one view per situation
            Group {
                switch model.state {
                case .loading:
                    LoadingView(isCovered: isShowingSettings)
                case .failed(let message):
                    ErrorView(message: message, isCovered: isShowingSettings) {
                        // Button actions are not async, so we start a Task for the network call
                        Task { await model.load(hours: hours) }
                    }
                case .loaded(let forecast):
                    ForecastView(forecast: forecast, place: model.place,
                                 hours: hours, weekdays: weekdays,
                                 offlineNote: model.offlineNote,
                                 isCovered: isShowingSettings,
                                 onChangePlace: { isPickingPlace = true })
                        .refreshable { await model.load(hours: hours) }  // pull down to reload
                }
            }
            .navigationTitle("Washy")
            // A small title in the bar: the big text at the top is the place name
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Gear button in the top-right corner: opens the settings screen
                Button("Настройки", systemImage: "gearshape") {
                    isShowingSettings = true
                }
            }
            // The settings slide in from the right, like the hourly details
            .navigationDestination(isPresented: $isShowingSettings) {
                SettingsView(model: model)
            }
        }
        // Runs when the screen appears, and again every time "id" changes,
        // so changing the washing hours reloads the forecast. A still-running
        // previous load is cancelled automatically.
        // The old days were calculated with other hours, so show the spinner.
        // (The weekdays don't need a reload: the best day is picked on the phone.)
        .task(id: hours) {
            // Not before the welcome pages are done: loading asks for the location,
            // and that question must come on the "Локация" page, not on top of page 1
            guard hasSeenOnboarding else { return }
            await model.load(hours: hours, showSpinner: true)
        }
        // First launch: the welcome pages cover the whole screen. The binding is
        // read-only on purpose: only OnboardingView's own buttons can close it.
        .fullScreenCover(isPresented: Binding(get: { !hasSeenOnboarding }, set: { _ in })) {
            OnboardingView {
                hasSeenOnboarding = true
                // The first load also plans the reminders the user may have just allowed
                Task { await model.load(hours: hours, showSpinner: true) }
            }
        }
        // A wash was logged, undone or deleted: the "Колата ти е мръсна" reminder
        // depends on the last wash, so plan the notifications again
        .onChange(of: WashTracker.shared.log.washes.map(\.id)) {
            Task { await model.rescheduleNotifications() }
        }
        // The city search slides up from the bottom. Full height (the default),
        // so the keyboard and the suggestions have room.
        .sheet(isPresented: $isPickingPlace) {
            CitySearchView(model: model)
        }
    }
}

// MARK: - Loaded state

struct ForecastView: View {
    let forecast: ForecastResponse
    var place = ForecastViewModel.Place()
    var hours = WashHours.allDay          // the washing hours the forecast was asked for
    var weekdays = WashWeekdays.all       // the days the user washes on
    var offlineNote: String?   // set when this is the forecast saved on the phone
    // true while another screen (the settings) is pushed on top by ContentView
    var isCovered = false
    // The current time, for the night look. A parameter only so previews can
    // pretend it is 22:00; the app always uses the real time (.now).
    var now: Date = .now
    // Called by the "Смени" button next to the place name; nil = no button (previews).
    // A function stored in a variable, like passing a callback in Python.
    var onChangePlace: (() -> Void)?

    // The day shown in the hero; nil = none tapped yet, so the best day is shown.
    @State private var selectedID: String?
    // The day whose hourly details are open; nil = none (we are on the home screen)
    @State private var detailID: String?
    // false while another screen is pushed on top of this one (see onDisappear)
    @State private var isOnTop = true
    // true while the car wash map is pushed on top
    @State private var isShowingMap = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // A hand-written init, only because of the last parameter: previews can
    // start with a given day selected. "_selectedID" is the @State box itself;
    // State(initialValue:) fills it once, when the screen is created.
    // (Python analogy: __init__ with default arguments.)
    init(forecast: ForecastResponse, place: ForecastViewModel.Place = .init(),
         hours: WashHours = .allDay, weekdays: WashWeekdays = .all,
         offlineNote: String? = nil, isCovered: Bool = false,
         now: Date = .now, selectedID: String? = nil,
         onChangePlace: (() -> Void)? = nil) {
        self.forecast = forecast
        self.place = place
        self.hours = hours
        self.weekdays = weekdays
        self.offlineNote = offlineNote
        self.isCovered = isCovered
        self.now = now
        _selectedID = State(initialValue: selectedID)
        self.onChangePlace = onChangePlace
    }

    // A computed property: a shortcut, so the code below can keep saying "days"
    var days: [DayScore] { forecast.days }

    // Computed properties: recalculated on every redraw, like @property in Python
    // Only on the weekdays the user washes on
    private var best: DayScore? { ForecastViewModel.bestDay(in: days, allowed: weekdays) }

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
            VStack(spacing: 20) {
                PlaceHeader(place: place, updatedAt: forecast.updatedAt, onChange: onChangePlace)

                if let note = place.note {
                    NoticeCard(text: note, symbol: "location.slash")
                }
                if let offlineNote {
                    NoticeCard(text: offlineNote, symbol: "wifi.slash", isWarning: true)
                }

                // Hail or a thunderstorm today/tomorrow: a safety warning, so it goes first
                if let stormDay = StormWarningBanner.upcoming(in: days) {
                    StormWarningBanner(day: stormDay)
                }

                if best == nil {
                    // e.g. a freezing week: no day is worth washing
                    NoGoodDayCard(isLimitedToSomeDays: weekdays.isLimited)
                }

                if let selected {
                    // Tapping the hero opens the hourly details. A Button that
                    // sets detailID (instead of a NavigationLink) lets us know
                    // right away that the details are opening (see
                    // preferredColorScheme below).
                    Button {
                        detailID = selected.id
                    } label: {
                        // week + weekdays: for the "why not today?" sentence under the score
                        HomeHero(day: selected, isBest: selected.id == best?.id, mood: mood,
                                 week: days, allowedWeekdays: weekdays)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Отваря прогнозата по часове")

                    // "Колко чиста е колата": the "Измих я днес" button and the
                    // cleanliness meter. It already has its own card background.
                    CleanlinessCard(days: days)

                    WeekStrip(days: days, bestID: best?.id,
                              selectedID: Binding(get: { selected.id }, set: { selectedID = $0 }),
                              allowedWeekdays: weekdays)
                        // The strip scrolls from edge to edge of the screen
                        .padding(.horizontal, -16)

                    ReasonsCard(day: selected)
                } else {
                    ContentUnavailableView("Няма прогноза", systemImage: "calendar.badge.exclamationmark")
                }

                // Opens the car wash map around the place of the forecast
                // (Sofia when we don't know the coordinates, e.g. an old saved forecast)
                Button {
                    isShowingMap = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "car.2.fill")
                        Text("Автомивки наблизо")
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .homeCard(cornerRadius: 100)   // a capsule, like "Детайли по часове"
                }
                .buttonStyle(.plain)
                .accessibilityHint("Показва автомивките около \(place.name ?? String(localized: "теб")) на картата")

                // Reminds the user which hours the suggestions come from
                Label(hours.summary,
                      systemImage: hours.includesNight ? "moon.stars" : "sun.max")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            // Keep the cards dark-styled even while the details slide in
            .environment(\.colorScheme, .dark)
        }
        // The pushed screen for the hourly details. "item:" = open while
        // detailID is not nil; tapping "back" sets it to nil again.
        .navigationDestination(item: $detailID) { id in
            if let day = days.first(where: { $0.id == id }) {
                DayDetailView(day: day)
            }
        }
        // The car wash map, pushed like the details (see preferredColorScheme below)
        .navigationDestination(isPresented: $isShowingMap) {
            CarWashMapView(center: place.coordinate ?? LocationService.sofia)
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
        // The home screen is always on a coloured sky, so it is drawn in dark
        // mode (white text, white status bar and title) even when the phone is
        // in light mode. Pushed screens (the details, later the map) get the
        // phone's own mode back: nil = "no preference, use the system setting".
        .preferredColorScheme(detailID == nil && !isShowingMap && !isCovered && isOnTop ? .dark : nil)
        // onAppear/onDisappear also run when another screen is pushed on top
        // and when the user comes back
        .onAppear { isOnTop = true }
        .onDisappear { isOnTop = false }
    }
}

// The big place name at the top, right on the sky, with how fresh the forecast is.
private struct PlaceHeader: View {
    let place: ForecastViewModel.Place
    let updatedAt: Date
    var onChange: (() -> Void)?

    // GPS arrow for "my location", a pin for a chosen city,
    // a crossed-out arrow when we fell back to Sofia
    private var symbol: String {
        if place.note != nil { return "location.slash" }
        return place.isCurrentLocation ? "location.fill" : "mappin.circle.fill"
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                if let name = place.name {
                    // A Text inside a Text, like an f-string: one text with two
                    // styles (a small arrow, a big name) that wraps as one.
                    let arrow = Text(Image(systemName: symbol))
                        .font(.title3)
                    Text("\(arrow) \(Text(name).font(.largeTitle.bold()))")
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(.isHeader)
                }
                // "Обновено преди 5 мин" — how fresh the forecast is
                UpdatedText(date: updatedAt)
            }
            Spacer(minLength: 0)
            // Opens the city search ("if let" = only when a callback was given)
            if let onChange {
                Button("Смени", systemImage: "magnifyingglass", action: onChange)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .homeCard(cornerRadius: 100)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Смени мястото")
            }
        }
        .foregroundStyle(.white)
        .onSky()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }
}

// A small card for a warning: no location access, or showing a saved forecast offline
private struct NoticeCard: View {
    let text: String
    let symbol: String
    var isWarning = false

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(isWarning ? .orange : .white)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .homeCard(cornerRadius: 16)
    }
}

// Shown above the hero when no day of the week is worth washing
private struct NoGoodDayCard: View {
    var isLimitedToSomeDays = false   // the user washes only on some weekdays

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("Няма подходящ ден")
                    .font(.headline)
                // Ternary of two literals: wrap in String(localized:) so each gets translated
                Text(isLimitedToSomeDays
                     ? String(localized: "В дните, в които миеш, времето не е подходящо за миене.")
                     : String(localized: "Тази седмица времето не е подходящо за миене."))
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
                // Not ".secondary": that grey is too faint on a bright sky
                .foregroundStyle(isStale ? .orange : .white.opacity(0.8))
        }
    }
}

// MARK: - Loading and failed states

// The spinner, on the same sky as the loaded screen
struct LoadingView: View {
    // true while the settings are pushed on top: give them the phone's own mode
    var isCovered = false

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            Text("Гледаме към небето…")
                .font(.headline)
            Text("Зареждаме прогнозата за следващите 7 дни.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .onSky()
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { WeatherBackground(mood: WeatherMood(sky: .clear, isNight: WeatherMood.isDark(at: .now))) }
        // VoiceOver reads the whole block as one sentence
        .accessibilityElement(children: .combine)
        .preferredColorScheme(isCovered ? nil : .dark)   // white title and status bar on the sky
    }
}

struct ErrorView: View {
    let message: String
    var isCovered = false   // see LoadingView
    let retry: () -> Void   // a function passed in from outside, like a callback

    var body: some View {
        ContentUnavailableView {
            Label("Нещо се обърка", systemImage: "cloud.bolt.fill")
                .foregroundStyle(.white)
        } description: {
            Text(message)
                .foregroundStyle(.white.opacity(0.85))
        } actions: {
            Button(action: retry) {
                Label("Опитай пак", systemImage: "arrow.clockwise")
                    .font(.headline)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            // A white pill with dark text: stands out on the grey storm sky
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(.white)
            .foregroundStyle(.black)
        }
        .symbolRenderingMode(.hierarchical)
        .onSky()
        .background { WeatherBackground(mood: WeatherMood(sky: .rain)) }
        .preferredColorScheme(isCovered ? nil : .dark)
    }
}

// MARK: - Helpers

// Green 75+, orange 50-74, red below 50.
func scoreColor(_ score: Int) -> Color {
    if score >= 75 { return .green }
    if score >= 50 { return .orange }
    return .red
}

// The language the app is shown in (computed, so it is read fresh each time)
private var appLocale: Locale { WashClock.locale }
private let sofia = TimeZone(identifier: "Europe/Sofia")!

// "четвъртък, 3 декември"
func longDate(_ day: DayScore) -> String {
    guard let date = day.day else { return day.date }
    var style = Date.FormatStyle(locale: appLocale, timeZone: sofia)
    style = style.weekday(.wide).day().month(.wide)
    return date.formatted(style)
}

// "чт, 3 дек" — and "Днес"/"Утре" for the first two days
func shortDate(_ day: DayScore) -> String {
    guard let date = day.day else { return day.date }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = sofia
    if calendar.isDateInToday(date) { return String(localized: "Днес") }
    if calendar.isDateInTomorrow(date) { return String(localized: "Утре") }
    return date.formatted(Date.FormatStyle(locale: appLocale, timeZone: sofia).weekday(.abbreviated).day().month(.abbreviated))
}

// "Обновено преди 5 мин", "Обновено преди 3 ч", "Обновено вчера"
func updatedText(_ date: Date, now: Date = .now) -> String {
    // A forecast from the "future" (phone clock slightly behind) counts as "now"
    let shown = min(date, now)
    let relative = shown.formatted(
        .relative(presentation: .named, unitsStyle: .abbreviated).locale(appLocale))
    return String(localized: "Обновено \(relative)")
}

// "Колата остава чиста поне 5 дни" / "… 1 ден"
func cleanDaysText(_ day: DayScore) -> String? {
    guard let n = day.cleanDays, n > 0 else { return nil }
    let count = WashClock.days(n)   // "1 ден" / "5 дни" (plural forms in the catalog)
    if day.cleanDaysIsMinimum {
        return String(localized: "Колата остава чиста поне \(count)")
    }
    return String(localized: "Колата остава чиста \(count)")
}

// MARK: - Previews

// Example weeks for the previews, each with a different weather of the best day.
// "#if DEBUG": this code is left out of the App Store build.
#if DEBUG
extension ForecastResponse {
    // The example week, with the hours of day 3 (the best day) replaced, so
    // the hero and the sky show the given weather.
    // "score" (optional) also changes the day's score, with matching reasons:
    // 0 = not washable (snow), anything else = a rainy, weak day.
    static func preview(coldest: Double, warmest: Double, rainChance: Double, score: Int? = nil,
                        firstDate: String? = nil, updatedAgo: TimeInterval = 5 * 60) -> ForecastResponse {
        var days = DayScore.examples
        let best = days[2]
        let newScore = score ?? best.score
        let bestHour = newScore == 0 ? nil : best.bestHour
        let reasons = switch score {
        case nil: best.reasons
        case 0: [Reason(code: "snow_ahead", value: nil, daysAhead: 1),
                 Reason(code: "freezing", value: -2, daysAhead: nil)]
        default: [Reason(code: "rain_risk", value: rainChance, daysAhead: 0),
                  Reason(code: "expected_precipitation_mm", value: 4.1, daysAhead: nil)]
        }
        days[2] = DayScore(date: best.date, score: newScore, bestHour: bestHour,
                           cleanDays: score == nil ? best.cleanDays : 0,
                           cleanDaysIsMinimum: best.cleanDaysIsMinimum,
                           confidence: best.confidence, reasons: reasons,
                           hours: DayScore.exampleHours(score: newScore, bestHour: bestHour,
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
            .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Дъжд") {
    NavigationStack {
        ForecastView(forecast: .preview(coldest: 6, warmest: 11, rainChance: 80, score: 34),
                     place: .init(name: "Варна"), selectedID: "2026-12-05")
            .navigationTitle("Washy")
            .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Сняг") {
    NavigationStack {
        ForecastView(forecast: .preview(coldest: -2, warmest: 1, rainChance: 75, score: 0),
                     place: .init(name: "Банско"), selectedID: "2026-12-05")
            .navigationTitle("Washy")
            .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Нощ") {
    NavigationStack {
        ForecastView(forecast: .preview(coldest: 2, warmest: 8, rainChance: 5, firstDate: ForecastResponse.todayText),
                     place: .init(name: "София"), now: ForecastResponse.tonight)
            .navigationTitle("Washy")
            .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Без връзка") {
    NavigationStack {
        // Saved 5 hours ago: the update time is shown in orange
        ForecastView(forecast: .preview(coldest: 3, warmest: 9, rainChance: 40, updatedAgo: 5 * 60 * 60),
                     place: .init(name: "Пловдив"),
                     offlineNote: String(localized: "Няма връзка — показваме последната запазена прогноза."))
            .navigationTitle("Washy")
            .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Голям текст") {
    NavigationStack {
        ForecastView(forecast: .example, place: .init(name: "Пловдив"))
            .navigationTitle("Washy")
            .navigationBarTitleDisplayMode(.inline)
    }
    .dynamicTypeSize(.accessibility3)
}

#Preview("Зареждане") {
    NavigationStack {
        LoadingView()
            .navigationTitle("Washy")
            .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Грешка") {
    NavigationStack {
        ErrorView(message: "Няма връзка със сървъра.") {}
            .navigationTitle("Washy")
            .navigationBarTitleDisplayMode(.inline)
    }
}
