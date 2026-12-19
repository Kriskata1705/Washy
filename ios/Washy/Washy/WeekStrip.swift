import SwiftUI

// A row of small day cards you can scroll sideways: weekday, weather symbol
// and score. Tapping one makes it the selected day of the hero above.
struct WeekStrip: View {
    let days: [DayScore]
    let bestID: String?
    // @Binding = a two-way link to a @State that lives in the parent view
    // (ForecastView). Writing to it changes the parent's value, and the parent
    // redraws. Python analogy: passing a mutable reference instead of a copy.
    @Binding var selectedID: String?
    // The weekdays the user washes on (Настройки → Дни); the others look faded
    var allowedWeekdays: WashWeekdays = .all

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Следващите 7 дни")
                .font(.headline)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
                .onSky()
                .padding(.horizontal, 20)

            // ScrollViewReader gives us "proxy", which can scroll to an item by its id
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(days) { day in
                            Button {
                                // withAnimation: every change caused by this line
                                // (ring, number, background) is animated, not instant.
                                // nil = no animation, for Reduce Motion.
                                withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) {
                                    selectedID = day.id
                                }
                            } label: {
                                DayChip(day: day, isBest: day.id == bestID, isSelected: day.id == selectedID,
                                        isAllowed: allowedWeekdays.allows(day))
                            }
                            .buttonStyle(.plain)
                            .id(day.id)   // the name proxy.scrollTo uses
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                // The strip itself reaches the screen edges (ForecastView), but
                // the first and last card start 16 points in, lined up with
                // the cards above. The middle ones scroll under the edges.
                .contentMargins(.horizontal, 16, for: .scrollContent)
                // Keep the selected day visible, e.g. when the best day is at the end
                .onChange(of: selectedID, initial: true) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? nil : .smooth) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }

            // Explains the dimmed days, only when there are some
            if days.contains(where: { !allowedWeekdays.allows($0) }) {
                Label("Най-бледи са дните, в които не миеш (виж Настройки).",
                      systemImage: "calendar")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .onSky()
                    .padding(.horizontal, 20)
            }
            if days.contains(where: { $0.confidence == .low }) {
                Label("По-бледите дни са далеч напред и прогнозата за тях е по-несигурна.",
                      systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .onSky()
                    .padding(.horizontal, 20)
            }
        }
    }
}

// One small card of the strip
private struct DayChip: View {
    let day: DayScore
    let isBest: Bool
    let isSelected: Bool
    var isAllowed = true   // false = a weekday the user does not wash on

    @ScaledMetric(relativeTo: .body) private var width = 68.0

    var body: some View {
        let mood = WeatherMood(day: day)

        VStack(spacing: 6) {
            Text(weekdayName(day))
                .font(.subheadline.weight(.semibold))
            // The star marks the best day, next to the date (in a corner it covered the
            // weekday name, e.g. "Tomorrow")
            HStack(spacing: 3) {
                Text(dayAndMonth(day))
                if isBest {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.yellow)
                }
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.75))

            // Daytime symbols in the strip (a sun, not a moon), like a weather app's week
            Image(systemName: mood.sky.symbol)
                .symbolRenderingMode(.multicolor)
                .font(.title2)
                .frame(height: 32)

            Text(day.isWashable ? "\(day.score)" : "–")
                .font(.title3.bold())
                .monospacedDigit()
                .foregroundStyle(day.isWashable ? scoreColor(day.score) : .white.opacity(0.7))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .foregroundStyle(.white)
        .frame(minWidth: width)
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .background {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            // The selected day gets a darker fill and a thick white edge.
            // (A light fill looked nice but made the green/orange/red score
            // unreadable: under 2:1 contrast. On this fill it stays above 3:1.)
            if isSelected {
                shape.fill(.black.opacity(0.38))
                    .overlay(shape.strokeBorder(.white, lineWidth: 2.5))
            } else {
                Color.clear.homeCard(cornerRadius: 20)
            }
        }
        .opacity(fade)
        // VoiceOver: one sentence per card, and "selected" for the chosen one
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenText(mood: mood))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("Показва този ден горе")
    }

    // How see-through the card is. Far-ahead days are less certain, so they
    // are dimmed; days the user does not wash on are even fainter.
    // The selected day is always fully visible.
    private var fade: Double {
        if isSelected { return 1 }
        if !isAllowed { return 0.45 }
        if day.confidence == .low { return 0.6 }
        return 1
    }

    // "Събота, 5 декември, слънчево, оценка 82 от 100, Отличен ден, най-добрият ден"
    private func spokenText(mood: WeatherMood) -> String {
        // An array of parts joined with ", " like Python's ", ".join(parts)
        var parts = [weekdayName(day), longDate(day), mood.sky.spokenName]
        parts.append(day.isWashable ? String(localized: "оценка \(day.score) от 100") : String(localized: "не е подходящ за миене"))
        parts.append(heroScoreWord(day))
        if isBest { parts.append(String(localized: "най-добрият ден")) }
        if !isAllowed { parts.append(String(localized: "не е от твоите дни за миене")) }
        if day.confidence == .low { parts.append(String(localized: "несигурна прогноза")) }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Date helpers for the strip

// The language the app is shown in (computed, so it is read fresh each time)
private var appLocale: Locale { WashClock.locale }
private let sofia = TimeZone(identifier: "Europe/Sofia")!

// "Днес", "Утре", then "Пт", "Сб" ...
private func weekdayName(_ day: DayScore) -> String {
    guard let date = day.day else { return day.date }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = sofia
    if calendar.isDateInToday(date) { return String(localized: "Днес") }
    if calendar.isDateInTomorrow(date) { return String(localized: "Утре") }
    let name = date.formatted(Date.FormatStyle(locale: appLocale, timeZone: sofia).weekday(.abbreviated))
    return name.capitalized(with: appLocale)
}

// "5.12"
private func dayAndMonth(_ day: DayScore) -> String {
    guard let date = day.day else { return "" }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = sofia
    let parts = calendar.dateComponents([.day, .month], from: date)
    return "\(parts.day ?? 0).\(parts.month ?? 0)"
}

#Preview {
    // @Previewable lets a preview have its own @State, so tapping works in the canvas
    @Previewable @State var selected: String? = "2026-12-05"
    WeekStrip(days: DayScore.examples, bestID: "2026-12-05", selectedID: $selected)
        .padding()
        .background { WeatherBackground(mood: WeatherMood(sky: .clear)) }
        .environment(\.colorScheme, .dark)
}
