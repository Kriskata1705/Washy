import SwiftUI

// A round gauge: a circle that fills up to the Wash Score (82 -> 82% of the way
// round), with the number in the middle. Like the Activity rings on Apple Watch.
struct ScoreRing: View {
    let score: Int
    let isWashable: Bool

    // @ScaledMetric grows these numbers with the user's text size (Dynamic Type).
    // "relativeTo:" = grow like this text style does.
    @ScaledMetric(relativeTo: .largeTitle) private var diameter = 168.0
    @ScaledMetric(relativeTo: .largeTitle) private var lineWidth = 14.0

    // At the biggest text sizes the ring would no longer fit next to the
    // other content, so it stops growing at 240 points (the number inside
    // shrinks a little to fit, see minimumScaleFactor).
    private var size: Double { min(diameter, 240) }
    private var stroke: Double { min(lineWidth, 20) }

    // How full the ring is, 0.0 ... 1.0
    private var progress: Double { isWashable ? Double(score) / 100 : 0 }

    var body: some View {
        ZStack {
            // The empty track, all the way round
            Circle()
                .stroke(.white.opacity(0.18), lineWidth: stroke)

            // The filled part. ".trim(from:to:)" draws only a piece of the circle;
            // when "progress" changes inside withAnimation, SwiftUI animates the
            // ring growing or shrinking on its own.
            Circle()
                .trim(from: 0, to: progress)
                .stroke(scoreColor(score).gradient,
                        style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                // A circle starts drawing at 3 o'clock; turn it to start at 12
                .rotationEffect(.degrees(-90))
                // A soft glow in the ring's colour, as if it shines on the sky
                .shadow(color: scoreColor(score).opacity(0.6), radius: 10)

            VStack(spacing: 0) {
                Text(isWashable ? "\(score)" : "–")
                    .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
                    // The digits roll like a counter when the number changes
                    .contentTransition(.numericText(value: Double(score)))
                    .monospacedDigit()
                Text("от 100")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .minimumScaleFactor(0.6)
        }
        .frame(width: size, height: size)
        .padding(stroke / 2)
        // VoiceOver reads one sentence instead of the separate parts
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isWashable ? String(localized: "Оценка \(score) от 100") : String(localized: "Не е подходящо за миене"))
    }
}

// The score in one or two words for the home screen, so it is never told by
// colour only. The limits match scoreColor(): 75+ green, 50–74 orange, below 50 red.
// (DayDetailView's scoreWord() uses it too, so both screens say the same word.)
func heroScoreWord(_ day: DayScore) -> String {
    guard day.isWashable else { return String(localized: "Не мий") }
    switch day.score {
    case 75...: return String(localized: "Отличен ден")
    case 50..<75: return String(localized: "Добър ден")
    default: return String(localized: "Слаб ден")
    }
}

#Preview {
    HStack {
        ScoreRing(score: 82, isWashable: true)
        ScoreRing(score: 46, isWashable: true)
    }
    .padding()
    .background(.blue.gradient)
    .environment(\.colorScheme, .dark)
}
