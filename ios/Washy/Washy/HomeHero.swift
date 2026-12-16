import SwiftUI

// The big card at the top of the home screen: the score ring of the selected
// day, a word for it, when to wash, and how long the car stays clean.
// The whole card is a button that opens the hourly details (DayDetailView).
struct HomeHero: View {
    let day: DayScore
    let isBest: Bool       // this is the recommended day of the week
    let mood: WeatherMood

    var body: some View {
        VStack(spacing: 14) {
            // Top row: why this day is shown, plus its weather symbol
            HStack(alignment: .firstTextBaseline) {
                if isBest {
                    Label("Най-добрият ден за миене", systemImage: "star.fill")
                        .labelStyle(BadgeLabelStyle())
                } else {
                    Text(longDate(day).capitalized(with: Locale(identifier: "bg_BG")))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: mood.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.title2)
                    .accessibilityLabel(mood.sky.spokenName)
            }

            ScoreRing(score: day.score, isWashable: day.isWashable)

            VStack(spacing: 4) {
                Text(scoreWord(day))
                    .font(.title.bold())
                // When to wash: "събота, 5 декември, в 8:00"
                if day.isWashable, let hour = day.bestHour {
                    Text(isBest ? "\(longDate(day)), в \(hour):00" : "Най-добре в \(hour):00")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)

            if let clean = cleanDaysText(day) {
                HStack(spacing: 12) {
                    CarBadge(mood: mood, isGoodDay: day.isWashable && day.score >= 75)
                    Text(clean)
                        .font(.subheadline.weight(.medium))
                        // Allows the text to wrap onto more lines at large text sizes
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(.white.opacity(0.10), in: .rect(cornerRadius: 16))
            }

            // Far-ahead days: say why the card looks less sure
            if day.confidence == .low {
                Label("Денят е далеч напред – прогнозата може да се промени.",
                      systemImage: "questionmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Looks like a button; the real button is the whole card (see ForecastView)
            HStack(spacing: 4) {
                Text("Детайли по часове")
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.white.opacity(0.18), in: .capsule)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity)
        .homeCard(cornerRadius: 28)
    }
}

// The car "illustration": a side view of a car with a small weather sign over it
// (sparkles on a great day, rain drops, snowflakes...). SF Symbols only.
struct CarBadge: View {
    let mood: WeatherMood
    let isGoodDay: Bool

    // Grows with Dynamic Type like the text next to it
    @ScaledMetric(relativeTo: .title) private var size = 30.0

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
            .foregroundStyle(.white)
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

// A label drawn as a small pill: yellow star + text, used for "the best day"
private struct BadgeLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(.yellow)
            configuration.title
        }
        .font(.subheadline.weight(.semibold))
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
