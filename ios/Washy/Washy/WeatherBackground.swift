import SwiftUI

// The full-screen picture behind the home screen: a sky-coloured gradient,
// plus a light touch that matches the weather (sun glow, rain, snow, dust, stars).
//
// Text never sits directly on the busy parts: everything readable is on a
// dark "glass" card (see homeCard() below), so it stays readable on every sky.
struct WeatherBackground: View {
    let mood: WeatherMood

    // System accessibility settings, read from the "environment"
    // (values SwiftUI passes down to every view, like a global config dict).
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // ZStack = layers on top of each other (first = bottom layer)
        ZStack {
            // A gradient blends from one colour to another, here top to bottom.
            LinearGradient(colors: palette, startPoint: .top, endPoint: .bottom)

            decoration
        }
        // Dark mode: the same sky, a bit dimmer, so it doesn't glare at night
        .overlay(Color.black.opacity(colorScheme == .dark ? 0.25 : 0))
        // Fill the whole screen, also under the status bar and the home indicator
        .ignoresSafeArea()
        // Pure decoration: VoiceOver skips it
        .accessibilityHidden(true)
    }

    // MARK: - Colours

    // Two colours per sky: top and bottom of the gradient. All are dark enough
    // for white text (the cards add more contrast on top).
    private var palette: [Color] {
        if mood.isNight {
            switch mood.sky {
            case .rain, .snow, .cloudy:
                return [Color(red: 0.07, green: 0.09, blue: 0.14), Color(red: 0.17, green: 0.21, blue: 0.28)]
            default:
                return [Color(red: 0.03, green: 0.06, blue: 0.17), Color(red: 0.12, green: 0.18, blue: 0.36)]
            }
        }
        switch mood.sky {
        case .clear:
            return [Color(red: 0.10, green: 0.34, blue: 0.72), Color(red: 0.20, green: 0.46, blue: 0.78)]
        case .cloudy:
            return [Color(red: 0.27, green: 0.34, blue: 0.43), Color(red: 0.38, green: 0.45, blue: 0.53)]
        case .rain:
            return [Color(red: 0.16, green: 0.22, blue: 0.30), Color(red: 0.30, green: 0.36, blue: 0.44)]
        case .snow:
            return [Color(red: 0.27, green: 0.37, blue: 0.50), Color(red: 0.40, green: 0.50, blue: 0.62)]
        case .frost:
            return [Color(red: 0.16, green: 0.30, blue: 0.48), Color(red: 0.32, green: 0.47, blue: 0.64)]
        case .dust:
            return [Color(red: 0.47, green: 0.30, blue: 0.16), Color(red: 0.60, green: 0.40, blue: 0.22)]
        }
    }

    // MARK: - Weather touches

    // "@ViewBuilder" lets a computed property return different kinds of views
    // from an if/switch (normally a function must return one exact type).
    @ViewBuilder
    private var decoration: some View {
        switch mood.sky {
        case .rain:
            Particles(kind: .rain, paused: reduceMotion)
        case .snow:
            Particles(kind: .snow, paused: reduceMotion)
        case .dust:
            Glow(color: .orange, opacity: 0.35, at: .topTrailing)
            Particles(kind: .dust, paused: reduceMotion)
        case .frost:
            Glow(color: .white, opacity: 0.18, at: .top)
        case .clear where mood.isNight, .cloudy where mood.isNight:
            Stars()
        case .clear:
            // A warm white, not yellow: yellow mixed into blue turns olive green
            Glow(color: Color(red: 1, green: 0.9, blue: 0.7), opacity: 0.75, at: .topTrailing)
        case .cloudy:
            Glow(color: .white, opacity: 0.22, at: .topLeading)
        }
    }
}

// A soft round light, e.g. the sun in the top corner.
// A RadialGradient goes from a colour in the centre to transparent at the edge.
private struct Glow: View {
    let color: Color
    let opacity: Double
    let at: UnitPoint   // where the centre is: .topTrailing = top-right corner

    var body: some View {
        RadialGradient(colors: [color.opacity(opacity), .clear],
                       center: at, startRadius: 0, endRadius: 420)
            // "screen" only ever lightens what is below, like light shining
            // through, so the sky's colour stays clean
            .blendMode(.screen)
    }
}

// Small fixed stars for the night sky.
private struct Stars: View {
    var body: some View {
        // Canvas = draw shapes ourselves with code, like an HTML <canvas>.
        // Much faster than hundreds of separate views.
        Canvas { context, size in
            for index in 0..<60 {
                let x = random(index, 1) * size.width
                let y = random(index, 2) * size.height * 0.6   // upper part of the sky only
                let radius = 0.6 + random(index, 3) * 1.2
                let dot = Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2))
                context.fill(dot, with: .color(.white.opacity(0.3 + random(index, 4) * 0.5)))
            }
        }
    }
}

// Falling rain, snow or floating dust, drawn in a Canvas.
private struct Particles: View {
    enum Kind { case rain, snow, dust }

    let kind: Kind
    // Reduce Motion is on: draw one still picture instead of moving it
    let paused: Bool

    var body: some View {
        // TimelineView redraws its content on a schedule. ".animation" means
        // "every screen frame" (here at most 30 times a second, to save battery);
        // "paused: true" stops it, so the particles freeze in place.
        TimelineView(.animation(minimumInterval: 1 / 30, paused: paused)) { timeline in
            // Seconds since a fixed date: grows smoothly, drives the movement
            let time = timeline.date.timeIntervalSinceReferenceDate

            Canvas { context, size in
                for index in 0..<count {
                    draw(index, time: time, in: &context, size: size)
                }
            }
        }
    }

    private var count: Int {
        switch kind {
        case .rain: 70
        case .snow: 55
        case .dust: 40
        }
    }

    // "inout" = the function may change the caller's variable (here: draw into
    // the canvas). Python passes objects by reference anyway; Swift structs are
    // copied unless marked inout and passed with "&".
    private func draw(_ index: Int, time: Double, in context: inout GraphicsContext, size: CGSize) {
        let startX = random(index, 1) * size.width
        let startY = random(index, 2) * size.height
        let speed = 0.5 + random(index, 3)   // each particle has its own speed

        switch kind {
        case .rain:
            // A short slanted line falling fast. "truncatingRemainder" = Python's "%" for decimals:
            // when a drop falls off the bottom it starts again at the top.
            let y = (startY + time * 420 * speed).truncatingRemainder(dividingBy: size.height + 40) - 20
            let x = startX - y * 0.12
            var line = Path()
            line.move(to: CGPoint(x: x, y: y))
            line.addLine(to: CGPoint(x: x - 2.5, y: y + 16))
            context.stroke(line, with: .color(.white.opacity(0.22)), lineWidth: 1.2)

        case .snow:
            // Slow flakes that sway left and right (sin) while falling
            let y = (startY + time * 35 * speed).truncatingRemainder(dividingBy: size.height + 20) - 10
            let x = startX + sin(time * 0.8 + Double(index)) * 12
            let radius = 1.5 + random(index, 4) * 2.5
            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2)),
                         with: .color(.white.opacity(0.7)))

        case .dust:
            // Tiny warm specks drifting sideways
            let x = (startX + time * 12 * speed).truncatingRemainder(dividingBy: size.width + 20) - 10
            let y = startY + sin(time * 0.5 + Double(index)) * 8
            let radius = 1 + random(index, 4) * 1.5
            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2)),
                         with: .color(Color(red: 1, green: 0.85, blue: 0.6).opacity(0.35)))
        }
    }
}

// The same "random" number for the same particle on every frame (0 up to 1),
// so the drops move smoothly instead of jumping around. A classic shader trick:
// the decimal part of a big sine wave looks random enough.
private func random(_ index: Int, _ salt: Int) -> Double {
    let value = sin(Double(index) * 12.9898 + Double(salt) * 78.233) * 43758.5453
    return value - value.rounded(.down)
}

// MARK: - Card style

extension View {
    // The dark "glass" card every block on the home screen sits on.
    // Blurred and see-through, so the weather shows a little behind it.
    func homeCard(cornerRadius: CGFloat = 24) -> some View {
        modifier(HomeCard(cornerRadius: cornerRadius))
    }
}

extension View {
    // A soft dark shadow under white text that sits right on the sky (no card),
    // so it stays readable where the sky is bright, e.g. near the sun glow.
    func onSky() -> some View {
        shadow(color: .black.opacity(0.3), radius: 8, y: 1)
    }
}

// A ViewModifier is a reusable bundle of modifiers (padding, background, ...),
// used above through .homeCard(). Python analogy: a decorator for views.
private struct HomeCard: ViewModifier {
    let cornerRadius: CGFloat
    // "Reduce Transparency" in the iPhone's accessibility settings: no see-through cards then
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    // "Increase Contrast" in the accessibility settings: solid cards and a brighter edge
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isSolid = reduceTransparency || contrast == .increased
        content
            .background {
                if isSolid {
                    shape.fill(Color(red: 0.11, green: 0.13, blue: 0.17))
                } else {
                    // A blur of what is behind ("material"), darkened a little for contrast
                    shape.fill(.ultraThinMaterial)
                        .overlay(shape.fill(Color.black.opacity(0.18)))
                }
            }
            // A thin light edge, like the rim of a glass
            .overlay(shape.strokeBorder(.white.opacity(contrast == .increased ? 0.6 : 0.15), lineWidth: 1))
    }
}

#Preview("Фонове") {
    // A grid of every sky, to compare them side by side
    let moods: [WeatherMood] = [
        .init(sky: .clear), .init(sky: .cloudy), .init(sky: .rain),
        .init(sky: .snow), .init(sky: .frost), .init(sky: .dust),
        .init(sky: .clear, isNight: true), .init(sky: .rain, isNight: true),
    ]
    ScrollView {
        LazyVGrid(columns: [GridItem(), GridItem()]) {
            ForEach(moods.indices, id: \.self) { index in
                WeatherBackground(mood: moods[index])
                    .frame(height: 220)
                    .clipShape(.rect(cornerRadius: 16))
            }
        }
        .padding()
    }
}
