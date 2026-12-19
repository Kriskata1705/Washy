import SwiftUI

// The "Колко е чиста колата" card for the home screen.
//
// Usage: CleanlinessCard(days: forecast.days, appColorScheme: colorScheme)
// It loads and saves its own data (WashTracker.shared), records the weather of
// the hours that are over, and opens the wash history by itself, so the
// screen that shows it only has to pass in the forecast.
//
// The card already has its padding and the home screen's glass background
// (.homeCard() from WeatherBackground.swift): do not add another one around it.
struct CleanlinessCard: View {
    let days: [DayScore]
    // The phone's real light/dark setting, for the history sheet. The home
    // screen forces dark mode on everything on the sky, and a sheet inherits
    // that; passing the real scheme in gives the sheet the normal look.
    // nil = keep whatever the surroundings use.
    var appColorScheme: ColorScheme? = nil
    // A plain property is enough: @Observable classes are watched by SwiftUI
    // wherever they are read, no @State or @ObservedObject needed.
    var tracker: WashTracker = .shared

    // The wash that can still be undone, for a few seconds after the tap
    @State private var undoableWash: WashEntry?
    @State private var showHistory = false
    @State private var showAddWash = false
    @State private var priceWash: WashEntry?   // the new wash, while "Добави цена" is open
    // Настройки → "Паркирам в гараж": the weather dirties the car more slowly
    @AppStorage(SettingsKey.parksInGarage) private var parksInGarage = SettingsDefault.parksInGarage
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Redraw every 5 minutes, so "Измита днес" becomes "Измита вчера"
        // and the percentage drops while the app stays open
        TimelineView(.periodic(from: .now, by: 5 * 60)) { context in
            content(now: context.date)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .homeCard()
        // The glass is always dark, so the text must always be light, even
        // when the phone is in light mode (black text on dark glass is unreadable)
        .environment(\.colorScheme, .dark)
        // Recording is cheap and safe to repeat (a recorded hour is replaced,
        // never added twice), so: now, and again every 15 minutes while the
        // card is on screen. "id:" restarts the loop when a new forecast arrives.
        .task(id: forecastFingerprint) {
            while !Task.isCancelled {
                tracker.record(days)
                try? await Task.sleep(for: .seconds(15 * 60))
            }
        }
        // A short "success" vibration when a wash is saved
        .sensoryFeedback(.success, trigger: tracker.log.washes.count) { old, new in new > old }
        .sheet(isPresented: $showHistory) {
            WashHistoryView(tracker: tracker)
                .environment(\.colorScheme, appColorScheme ?? colorScheme)
        }
        .sheet(item: $priceWash) { wash in
            WashAddSheet(tracker: tracker, editing: wash)
                .environment(\.colorScheme, appColorScheme ?? colorScheme)
        }
        .sheet(isPresented: $showAddWash) {
            WashAddSheet(tracker: tracker)
                .environment(\.colorScheme, appColorScheme ?? colorScheme)
        }
    }

    // Changes whenever the forecast does (another day, more hours, a new score)
    private var forecastFingerprint: String {
        days.map { "\($0.date)/\($0.hourly.count)/\($0.score)" }.joined(separator: ",")
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if let wash = tracker.log.lastWash {
                let weather = tracker.log.weather
                let report = Cleanliness.report(washedAt: wash.date, now: now, weather: weather,
                                                inGarage: parksInGarage)
                let prediction = Cleanliness.predict(percent: report.percent, now: now,
                                                     forecast: WeatherHour.all(in: days),
                                                     inGarage: parksInGarage)
                CleanlinessSummary(report: report, now: now)
                ReasonLines(report: report, prediction: prediction, now: now)
                washButton(lastWash: wash, now: now)
            } else {
                emptyState
                washButton(lastWash: nil, now: now)
                // Washed a few days ago? Then start from that day
                Button("Измих я по-рано…") { showAddWash = true }
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity)
                    .accessibilityHint("Избери деня, в който е измита колата")
            }
        }
    }

    private var header: some View {
        // Side by side; under each other at the largest text sizes, so the
        // words are not broken in the middle ("Чист-ота")
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout())
        return layout {
            Text("Чистота на колата")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if !typeSize.isAccessibilitySize { Spacer() }   // a Spacer in a VStack would push down
            if !tracker.log.washes.isEmpty {
                Button {
                    showHistory = true
                } label: {
                    Label("История", systemImage: "clock.arrow.circlepath")
                        .font(.subheadline)
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Показва всички миения")
            }
        }
    }

    // Never washed: invite the user to start
    private var emptyState: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        return layout {
            CarBadge(percent: 100, level: nil)
            VStack(alignment: .leading, spacing: 4) {
                Text("Кога я изми за последно?")
                    .font(.title3.bold())
                Text("Кажи ни, когато измиеш колата, и Washy ще следи колко дълго остава чиста според времето.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Wash button and undo

    @ViewBuilder
    private func washButton(lastWash: WashEntry?, now: Date) -> some View {
        if let undoableWash {
            // Just saved: say so, and offer a way back
            HStack {
                Label("Записахме миенето", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Button("Добави цена") {
                    priceWash = undoableWash
                    self.undoableWash = nil   // the undo is no longer needed
                }
                .buttonStyle(.bordered)
                .controlSize(.small)   // three items share one row
                .accessibilityHint("Отваря полетата за цена и място")
                Button("Отмени") {
                    withAnimation { tracker.removeWash(id: undoableWash.id) }
                    self.undoableWash = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityHint("Изтрива току-що записаното миене")
            }
            .frame(minHeight: 44)
            .transition(.opacity)
            // Hide the undo after 6 seconds. ".task(id:)" is cancelled if the
            // view goes away first, so nothing runs on a closed screen.
            .task(id: undoableWash.id) {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { withAnimation { self.undoableWash = nil } }
            }
        } else if let lastWash, WashClock.daysAgo(lastWash.date, now: now) == 0 {
            // Already washed today: nothing to press
            Label("Измита днес – браво!", systemImage: "sparkles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
        } else {
            Button {
                withAnimation { undoableWash = tracker.addWash() }
            } label: {
                Label("Измих я днес", systemImage: "drop.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            // A normal filled button: Apple keeps Liquid Glass for floating bars
            // and controls, not for buttons inside content cards
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .accessibilityHint("Записва, че колата е измита сега")
        }
    }
}

// MARK: - Pieces of the card

// The car badge, the percentage with its word, and "Измита преди 2 дни",
// then the meter underneath.
private struct CleanlinessSummary: View {
    let report: Cleanliness.Report
    let now: Date

    @ScaledMetric(relativeTo: .largeTitle) private var percentSize = 44.0
    @Environment(\.dynamicTypeSize) private var typeSize

    // Side by side; under each other at the largest text sizes
    private var layout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
    }

    // "25 %" and "Мръсна" on one baseline; the word goes under the number
    // at the largest text sizes, so it is not split ("Мръс-на")
    private var numberLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            layout {
                CarBadge(percent: report.percent, level: report.level)
                VStack(alignment: .leading, spacing: 2) {
                    numberLayout {
                        Text("\(Int(report.percent.rounded()))%")
                            .font(.system(size: percentSize, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text(report.level.title)
                            .font(.title3.bold())
                            .foregroundStyle(report.level.color)
                    }
                    Text(WashClock.washedText(report.washedAt, now: now))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            CleanMeter(percent: report.percent, color: report.level.color)
        }
        // VoiceOver: one sentence instead of five separate pieces
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Чистота \(Int(report.percent.rounded())) процента, \(report.level.title). \(WashClock.washedText(report.washedAt, now: now))")
    }
}

// Why it is dirty, and what comes next
private struct ReasonLines: View {
    let report: Cleanliness.Report
    let prediction: Cleanliness.Prediction
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Only worth saying once the car has visibly lost some shine
            if report.percent < 97 {
                if let hit = report.mainHit {
                    Label(hit.cause.pastText(on: hit.day, now: now), systemImage: hit.cause.symbol)
                } else {
                    Label("Само обичайният прах от пътя", systemImage: "road.lanes")
                }
            }
            if let headline = prediction.headline(now: now) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(headline)
                        if let detail = prediction.detail(now: now) {
                            Text(detail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: prediction.symbol)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.subheadline)
        .symbolRenderingMode(.hierarchical)
    }
}

// A horizontal bar: full = just washed, empty = very dirty.
// A small tick shows where "Чиста" ends (70 %).
private struct CleanMeter: View {
    let percent: Double
    let color: Color

    var body: some View {
        // GeometryReader tells us the available width, so the fill can be
        // exactly "percent" of it
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(color.gradient)
                    .frame(width: max(10, width * percent / 100))
                Rectangle()
                    .fill(.secondary)
                    .frame(width: 2, height: 14)
                    .offset(x: width * Cleanliness.cleanThreshold / 100 - 1)
            }
        }
        .frame(height: 10)
        .animation(.smooth, value: percent)
        .accessibilityHidden(true)   // the summary above already says the number
    }
}

// A car symbol in a tinted circle: sparkles when it shines, dirt spots
// that grow more visible as it gets dirtier. SF Symbols + shapes only.
private struct CarBadge: View {
    let percent: Double
    let level: CleanLevel?    // nil = never washed (neutral look)

    @ScaledMetric(relativeTo: .largeTitle) private var size = 64.0

    // Where the spots go, as fractions of the badge (x, y, size): all on the
    // car's body. A tuple is like a Python tuple: (0.33, 0.52, 0.09)
    private static let spots: [(Double, Double, Double)] = [
        (0.33, 0.52, 0.09), (0.50, 0.47, 0.07), (0.64, 0.54, 0.08),
        (0.42, 0.56, 0.06), (0.58, 0.44, 0.05), (0.72, 0.50, 0.05),
    ]
    // Dark mud: stands out on the light car
    private static let mud = Color(red: 0.36, green: 0.24, blue: 0.13)

    private var tint: Color { level?.color ?? .accentColor }
    private var dirt: Double { (100 - percent) / 100 }   // 0 = clean, 1 = filthy

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.28))
            // The car itself is light; the circle around it carries the colour
            Image(systemName: "car.side.fill")
                .font(.system(size: size * 0.42))
                .foregroundStyle(.white.opacity(0.92))
            // Dirt: more spots and darker as cleanliness drops
            ForEach(Self.spots.indices, id: \.self) { index in
                let spot = Self.spots[index]
                if dirt > Double(index) * 0.1 {
                    Circle()
                        .fill(Self.mud.opacity(0.45 + dirt * 0.5))
                        .frame(width: size * spot.2, height: size * spot.2)
                        .position(x: size * spot.0, y: size * spot.1)
                }
            }
            if level == .sparkling {
                Image(systemName: "sparkles")
                    .font(.system(size: size * 0.24, weight: .semibold))
                    .foregroundStyle(.yellow)
                    .offset(x: size * 0.28, y: -size * 0.26)
                    .symbolEffect(.pulse, options: .repeat(2))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)   // decoration: the text says the same
    }
}

extension CleanLevel {
    var color: Color {
        switch self {
        case .sparkling: .mint
        case .clean: .green
        case .dusty: .orange
        case .dirty: .brown
        }
    }
}

// MARK: - Previews

// Example logs for the previews, relative to "now" so they always make sense
private enum CleanlinessPreviewData {
    static let now = Date.now

    static func hours(daysAgo: Int, millimetres: Double = 0, dust: Double = 0) -> [WeatherHour] {
        let day = WashClock.calendar.startOfDay(for: now.addingTimeInterval(-Double(daysAgo) * 86_400))
        return (0..<24).map { hour in
            WeatherHour(start: day.addingTimeInterval(Double(hour) * 3600), temperature: 9,
                        precipitationProbability: millimetres > 0 ? 90 : 5,
                        precipitation: (8..<14).contains(hour) ? millimetres : 0,
                        windSpeed: 10, dust: dust)
        }
    }

    static func log(washedDaysAgo: [Double], weather: [[WeatherHour]]) -> WashLog {
        var log = WashLog()
        for days in washedDaysAgo {
            _ = log.addWash(at: now.addingTimeInterval(-days * 86_400))
        }
        // Recording a fake "day" whose hours are all over: wrap them in a DayScore
        let days = weather.flatMap { $0 }.map { hour -> DayScore in
            let dayText = DayScore.dateParser.string(from: hour.start)
            let index = WashClock.calendar.component(.hour, from: hour.start)
            return DayScore(date: dayText, score: 0, bestHour: nil, cleanDays: nil,
                            cleanDaysIsMinimum: false, confidence: .high, reasons: [],
                            hours: [HourScore(hour: index, score: nil, temperature: hour.temperature,
                                              precipitationProbability: hour.precipitationProbability,
                                              precipitation: hour.precipitation,
                                              windSpeed: hour.windSpeed, dust: hour.dust)])
        }
        log.record(days, now: now)
        return log
    }
}

private struct PreviewBackground<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            content.padding()
        }
        .background(LinearGradient(colors: [.blue, .teal], startPoint: .top, endPoint: .bottom))
    }
}

#Preview("Никога не е мита") {
    PreviewBackground {
        CleanlinessCard(days: DayScore.examples, tracker: WashTracker(previewLog: WashLog()))
    }
}

#Preview("Току-що измита") {
    PreviewBackground {
        CleanlinessCard(days: DayScore.examples,
                        tracker: WashTracker(previewLog: CleanlinessPreviewData.log(washedDaysAgo: [9, 0.1], weather: [])))
    }
}

#Preview("Мръсна след дъжд") {
    PreviewBackground {
        CleanlinessCard(days: DayScore.examples,
                        tracker: WashTracker(previewLog: CleanlinessPreviewData.log(
                            washedDaysAgo: [12, 5],
                            weather: [CleanlinessPreviewData.hours(daysAgo: 3, millimetres: 1.2),
                                      CleanlinessPreviewData.hours(daysAgo: 2, dust: 80)])))
    }
    .preferredColorScheme(.dark)
}
