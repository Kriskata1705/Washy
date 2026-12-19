import SwiftUI

// The big card at the top of the home screen: the score ring of the selected
// day, a word for it, when to wash, and how long the car stays clean.
// The whole card is a button that opens the hourly details (DayDetailView).
struct HomeHero: View {
    let day: DayScore
    let isBest: Bool       // this is the recommended day of the week
    let mood: WeatherMood
    // The whole week and the allowed weekdays, only used for the "why" text.
    // Defaults keep old call sites compiling (no week = no advice text).
    var week: [DayScore] = []
    var allowedWeekdays: WashWeekdays = .all

    // The user's text size. At the biggest (accessibility) sizes the top row
    // stacks vertically, so the words get the full width.
    @Environment(\.dynamicTypeSize) private var typeSize

    // The explanation text; nil when there is no week or nothing to say
    private var advice: String? {
        week.isEmpty ? nil : washAdvice(for: day, in: week, allowed: allowedWeekdays)
    }

    var body: some View {
        VStack(spacing: 16) {
            // Top row: why this day is shown, plus its weather symbol.
            // AnyLayout lets us switch between a row and a column without
            // rebuilding the views inside (so the switch can animate).
            let topLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .center))
            topLayout {
                if isBest {
                    Label("Най-добрият ден за миене", systemImage: "star.fill")
                        .labelStyle(BadgeLabelStyle())
                } else {
                    Text(capitalizedFirst(longDate(day)))
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.16), in: .capsule)
                }
                Spacer(minLength: 8)
                Image(systemName: mood.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.largeTitle)
                    .accessibilityLabel(mood.sky.spokenName)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ScoreRing(score: day.score, isWashable: day.isWashable)

            VStack(spacing: 4) {
                Text(heroScoreWord(day))
                    .font(.largeTitle.bold())
                // When to wash: "събота, 5 декември, в 8:00"
                if day.isWashable, let hour = day.bestHour {
                    Text(isBest ? String(localized: "\(longDate(day)), в \(hour):00") : String(localized: "Най-добре в \(hour):00"))
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.85))
                } else if advice == nil, let reason = day.reasons.first {
                    // Not washable: say the main reason ("Замръзване: -3 °C" ...)
                    Text(reason.text)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .multilineTextAlignment(.center)
            // Allows the text to wrap onto more lines at large text sizes
            .fixedSize(horizontal: false, vertical: true)

            // "Защо не днес?": the score in plain words. One Text = one VoiceOver label.
            if let advice {
                Text(advice)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(advice)
            }

            if let clean = cleanDaysText(day) {
                HStack(spacing: 14) {
                    HeroCar(mood: mood, isGoodDay: day.isWashable && day.score >= 75)
                    Text(clean)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .homeCard(cornerRadius: 18)
            }

            // Far-ahead days: say why the card looks less sure
            if day.confidence == .low {
                Label("Денят е далеч напред – прогнозата може да се промени.",
                      systemImage: "questionmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Looks like a button; the real button is the whole hero (see ForecastView)
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.xaxis")
                Text("Детайли по часове")
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .homeCard(cornerRadius: 100)   // a big radius = a capsule
        }
        .foregroundStyle(.white)
        .onSky()
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        // The whole hero is tappable, also the empty space between the parts
        .contentShape(.rect)
    }
}

// The car "illustration": a side view of a car with a small weather sign over it
// (sparkles on a great day, rain drops, snowflakes...). SF Symbols only.
struct HeroCar: View {
    let mood: WeatherMood
    let isGoodDay: Bool

    // Grows with Dynamic Type like the text next to it
    @ScaledMetric(relativeTo: .title) private var size = 30.0

    // Настройки → "Цвят на колата". Saved as text ("red"); CarColor(rawValue:)
    // turns it back into the enum, with white for anything unknown.
    @AppStorage(SettingsKey.carColor) private var carColorName = SettingsDefault.carColor
    private var carColor: CarColor { CarColor(rawValue: carColorName) ?? .white }

    // The small sign above the car, or nil for none
    private var sign: (symbol: String, color: Color)? {
        if isGoodDay { return ("sparkles", .yellow) }
        switch mood.sky {
        case .rain: return ("drop.fill", .cyan)
        case .snow, .frost: return ("snowflake", .white)
        case .dust: return ("aqi.medium", .orange)
        case .clear, .cloudy: return nil
        }
    }

    var body: some View {
        Image(systemName: "car.side.fill")
            .font(.system(size: size))
            .foregroundStyle(carColor.color)
            // Dark cars get a thin light outline (the same symbol, not filled)
            // drawn on top, so they don't vanish on the dark glass card
            .overlay {
                if let outline = carColor.outline {
                    Image(systemName: "car.side")
                        .font(.system(size: size))
                        .foregroundStyle(outline)
                }
            }
            // "overlay(alignment:)" places a view on top, here in the top-right corner
            .overlay(alignment: .topTrailing) {
                // "if let" with a tuple: only when there is a sign
                if let sign {
                    Image(systemName: sign.symbol)
                        .font(.system(size: size * 0.5, weight: .bold))
                        .foregroundStyle(sign.color)
                        .offset(x: size * 0.25, y: -size * 0.45)
                }
            }
            .padding(.top, size * 0.3)
            .accessibilityHidden(true)   // decoration: the text next to it says it all
    }
}

// "събота, 5 декември" -> "Събота, 5 декември": only the first letter.
// (".capitalized" would also give "Декември", wrong in Bulgarian.)
// Python: text[:1].upper() + text[1:]
private func capitalizedFirst(_ text: String) -> String {
    text.prefix(1).uppercased() + text.dropFirst()
}

// A label drawn as a small pill: yellow star + text, used for "the best day"
private struct BadgeLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(.yellow)
            configuration.title
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.white.opacity(0.16), in: .capsule)
    }
}

#Preview("Най-добър ден") {
    HomeHero(day: DayScore.examples[2], isBest: true, mood: WeatherMood(sky: .clear))
        .padding()
        .background { WeatherBackground(mood: WeatherMood(sky: .clear)) }
        .environment(\.colorScheme, .dark)
}

#Preview("Дъжд, несигурен") {
    HomeHero(day: DayScore.examples[6], isBest: false, mood: WeatherMood(sky: .rain))
        .padding()
        .background { WeatherBackground(mood: WeatherMood(sky: .rain)) }
        .environment(\.colorScheme, .dark)
}

#Preview("Защо: лош ден") {
    HomeHero(day: DayScore.examples[0], isBest: false, mood: WeatherMood(sky: .rain), week: DayScore.examples)
        .padding()
        .background { WeatherBackground(mood: WeatherMood(sky: .rain)) }
        .environment(\.colorScheme, .dark)
}

#Preview("Защо: добър ден") {
    HomeHero(day: DayScore.examples[2], isBest: true, mood: WeatherMood(sky: .clear), week: DayScore.examples)
        .padding()
        .background { WeatherBackground(mood: WeatherMood(sky: .clear)) }
        .environment(\.colorScheme, .dark)
}

#Preview("Защо: късно за днес") {
    let late = DayScore(date: "2026-12-03", score: 0, bestHour: nil, cleanDays: nil, cleanDaysIsMinimum: false,
                        confidence: .high, reasons: [Reason(code: "too_late_today", value: nil, daysAhead: nil)])
    HomeHero(day: late, isBest: false, mood: WeatherMood(sky: .cloudy),
             week: [late] + DayScore.examples.dropFirst())
        .padding()
        .background { WeatherBackground(mood: WeatherMood(sky: .cloudy)) }
        .environment(\.colorScheme, .dark)
}
