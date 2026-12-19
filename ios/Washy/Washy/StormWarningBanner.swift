import SwiftUI

// A warning card for the home screen: hail or a thunderstorm today or tomorrow.
// Usage in ContentView: if let day = StormWarningBanner.upcoming(in: days) { StormWarningBanner(day: day) }
struct StormWarningBanner: View {
    let day: DayScore
    // "Now" is a parameter only so the previews can pick a fixed moment
    var now: Date = .now

    // The first of today / tomorrow that has a storm warning (nil = none).
    // Today's warning is skipped when its hour is already well past.
    static func upcoming(in days: [DayScore], now: Date = .now) -> DayScore? {
        let hourNow = WashClock.calendar.component(.hour, from: now)
        return days.sorted { $0.date < $1.date }.first { day in
            guard let warning = day.stormWarning, let midnight = day.day else { return false }
            switch WashClock.daysAgo(midnight, now: now) {
            case 0: return warning.hour >= hourNow - 1   // today, not long gone
            case -1: return true                          // tomorrow
            default: return false
            }
        }
    }

    // "Градушка утре около 15:00 — прибери колата на закрито"
    var message: String {
        guard let warning = day.stormWarning else { return "" }
        let word = WashClock.daysAgo(day.day ?? now, now: now) == 0 ? String(localized: "днес") : String(localized: "утре")
        let time = String(format: "%02d:00", warning.hour)
        if warning.isHail {
            return String(localized: "Градушка \(word) около \(time) — прибери колата на закрито")
        }
        return String(localized: "Гръмотевична буря \(word) около \(time)")
    }

    private var symbol: String {
        day.stormWarning?.isHail == true ? "cloud.hail.fill" : "cloud.bolt.rain.fill"
    }

    var body: some View {
        if day.stormWarning != nil {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .homeCard()
            // A yellow rim, so the warning stands out from the other cards
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.yellow.opacity(0.7), lineWidth: 1.5))
            // VoiceOver reads the card as one sentence
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "Предупреждение: \(message)"))
        }
    }
}

#Preview("Градушка утре") {
    let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
    let day = DayScore(date: DayScore.dateParser.string(from: tomorrow), score: 40, bestHour: 12, cleanDays: 0,
                       cleanDaysIsMinimum: false, confidence: .high, reasons: [],
                       stormWarning: StormWarning(kind: "hail", hour: 15))
    return ZStack {
        WeatherBackground(mood: .init(sky: .rain))
        StormWarningBanner(day: day).padding()
    }
}

#Preview("Буря днес") {
    let day = DayScore(date: DayScore.dateParser.string(from: .now), score: 40, bestHour: 12, cleanDays: 0,
                       cleanDaysIsMinimum: false, confidence: .high, reasons: [],
                       stormWarning: StormWarning(kind: "thunderstorm", hour: 23))
    return ZStack {
        WeatherBackground(mood: .init(sky: .rain))
        StormWarningBanner(day: day).padding()
    }
}
