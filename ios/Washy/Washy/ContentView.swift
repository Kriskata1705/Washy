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
                    ProgressView("Зареждане на прогнозата…")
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

    // A computed property: a shortcut, so the code below can keep saying "days"
    var days: [DayScore] { forecast.days }

    var body: some View {
        List {
            // Where this forecast is for; plus why, if it isn't the user's location
            Section {
                if let name = place.name {
                    Label(name, systemImage: place.note == nil ? "location.fill" : "location.slash")
                        .font(.headline)
                }
                // "Обновено преди 5 мин" — how fresh the forecast is
                UpdatedText(date: forecast.updatedAt)
                if let note = place.note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let offlineNote {
                    Label(offlineNote, systemImage: "wifi.slash")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            Section {
                if let best = ForecastViewModel.bestDay(in: days) {
                    // Tapping the card opens the same detail screen as the list rows
                    NavigationLink {
                        DayDetailView(day: best)
                    } label: {
                        BestDayCard(day: best)
                    }
                } else {
                    // e.g. a freezing week: no day is worth washing
                    ContentUnavailableView(
                        "Няма подходящ ден",
                        systemImage: "car",
                        description: Text("Тази седмица времето не е подходящо за миене.")
                    )
                }
            }

            Section {
                ForEach(days) { day in
                    // NavigationLink makes the row tappable (with a ">" on the right):
                    // the first block is the screen to open, "label" is what the row shows.
                    // It opens inside the NavigationStack from ContentView, which also
                    // adds the "back" button for us.
                    NavigationLink {
                        DayDetailView(day: day)
                    } label: {
                        DayRow(day: day)
                    }
                }
            } header: {
                Text("Следващите 7 дни")
            } footer: {
                // Reminds the user which hours the suggestions come from
                Text(includeNight
                     ? "Включени са и нощните часове (автомивки 24/7)."
                     : "Само дневни часове, от 8:00 до 18:00.")
            }
        }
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

struct BestDayCard: View {
    let day: DayScore

    var body: some View {
        VStack(spacing: 8) {
            Text("Най-добрият ден за миене")
                .foregroundStyle(.secondary)

            Text("\(day.score)")
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .foregroundStyle(scoreColor(day.score))

            // "if let" unwraps an optional: inside, "hour" is a plain Int
            if let hour = day.bestHour {
                Text("\(longDate(day)), в \(hour):00")
                    .font(.headline)
            }

            if let clean = cleanDaysText(day) {
                Text(clean)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(day.reasons, id: \.self) { reason in
                    Label(reason.text, systemImage: reason.symbol)
                        .font(.subheadline)
                }
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

struct DayRow: View {
    let day: DayScore

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(shortDate(day))
                    .font(.headline)
                // Main reason under the date, e.g. "Твърде студено (-4°C)…"
                if let reason = day.reasons.first {
                    Text(reason.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(day.isWashable ? "\(day.score)" : "–")
                    .font(.title3.bold())
                    .foregroundStyle(day.isWashable ? scoreColor(day.score) : .secondary)
                if day.isWashable, let hour = day.bestHour {
                    Text("\(hour):00")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        // Far-ahead days are less certain: show them dimmed
        .opacity(day.confidence == .low ? 0.55 : 1)
    }
}

// MARK: - Failed state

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

#Preview("Данни") {
    NavigationStack {
        ForecastView(forecast: .example, place: .init(name: "Пловдив"))
            .navigationTitle("Washy")
    }
}

#Preview("Без връзка") {
    NavigationStack {
        // Saved 5 hours ago: the update time is shown in orange
        ForecastView(forecast: ForecastResponse(updatedAt: .now.addingTimeInterval(-5 * 60 * 60),
                                                days: DayScore.examples),
                     place: .init(name: "Пловдив"),
                     offlineNote: "Няма връзка — показваме последната запазена прогноза.")
            .navigationTitle("Washy")
    }
}

#Preview("Грешка") {
    ErrorView(message: "Няма връзка със сървъра.") {}
}
