import Accessibility
import Charts
import SwiftUI

// The screen that opens when you tap a day: the score, every reason,
// and hour-by-hour charts of the Wash Score, rain chance and temperature.
struct DayDetailView: View {
    let day: DayScore

    // The hour the user is touching in a chart; nil = not touching.
    // All three charts share it, so a finger on one chart moves the
    // line on all of them (like one shared variable in Python).
    @State private var selectedHour: Int?

    // The hour shown in the summary above the charts: the touched hour,
    // otherwise the best hour, otherwise the first hour of the day.
    private var shownHour: HourScore? {
        let hours = day.hourly
        // ".first { ... }" = Python's next((h for h in hours if ...), None)
        if let selectedHour, let hour = hours.first(where: { $0.hour == selectedHour }) {
            return hour
        }
        return hours.first { $0.hour == day.bestHour } ?? hours.first
    }

    var body: some View {
        List {
            Section {
                DayHeader(day: day)
            }

            Section {
                if day.hourly.isEmpty {
                    // A forecast saved by an older app version has no hours
                    Text("Почасовата прогноза ще се появи след обновяване.")
                        .foregroundStyle(.secondary)
                } else {
                    if let shownHour {
                        HourSummary(hour: shownHour, isBest: shownHour.hour == day.bestHour)
                    }
                    ScoreChart(hours: day.hourly, bestHour: day.bestHour, selectedHour: $selectedHour)
                    RainChart(hours: day.hourly, selectedHour: $selectedHour)
                    TemperatureChart(hours: day.hourly, selectedHour: $selectedHour)
                }
            } header: {
                Text("По часове")
            } footer: {
                if !day.hourly.isEmpty {
                    Text("Докосни или плъзни пръст по графиките, за да видиш всеки час. Часовете без стълб вече са минали или са извън избраните часове за миене.")
                }
            }

            // Hail or thunderstorm expected on this day
            if let warning = day.stormWarning {
                Section {
                    Label(stormText(warning), systemImage: warning.isHail ? "cloud.hail.fill" : "cloud.bolt.rain.fill")
                        .foregroundStyle(.orange)
                }
            }

            Section("Защо такава оценка") {
                // "id: \.self" works because Reason is Hashable (see DayScore.swift)
                ForEach(day.reasons, id: \.self) { reason in
                    Label(reason.text, systemImage: reason.symbol)
                }
            }
        }
        // A light "tick" in the hand each time the touched hour changes
        .sensoryFeedback(.selection, trigger: selectedHour)
        .navigationTitle(shortDate(day))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Header

private struct DayHeader: View {
    let day: DayScore

    // @ScaledMetric grows the number with the user's text size setting
    // (Dynamic Type), starting from 64 points at the default size.
    @ScaledMetric(relativeTo: .largeTitle) private var scoreSize = 64.0
    // The user's text size setting, read from the environment
    @Environment(\.dynamicTypeSize) private var typeSize

    // Number and word side by side; under each other at the largest text
    // sizes, where they no longer fit in one row. AnyLayout lets us switch
    // between the two layouts without rebuilding the views inside.
    private var scoreLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(longDate(day))
                .font(.headline)

            // The number AND a word: the color alone must never carry the meaning
            scoreLayout {
                if day.isWashable {
                    Text("\(day.score)")
                        .font(.system(size: scoreSize, weight: .bold, design: .rounded))
                        .foregroundStyle(scoreColor(day.score))
                } else {
                    // A "no" sign instead of a score of 0
                    Image(systemName: "nosign")
                        .font(.system(size: scoreSize * 0.6))
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading) {
                    Text(scoreWord(day))
                        .font(.title3.bold())
                    if day.isWashable {
                        Text("от 100")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            // VoiceOver reads the group as one sentence: "Оценка 82 от 100, Добър ден за миене"
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(day.isWashable
                                ? String(localized: "Оценка \(day.score) от 100, \(scoreWord(day))")
                                : scoreWord(day))

            VStack(alignment: .leading, spacing: 8) {
                if day.isWashable, let hour = day.bestHour {
                    Label("Най-добър час: \(hour):00", systemImage: "clock")
                }
                if let clean = cleanDaysText(day) {
                    Label(clean, systemImage: "sparkles")
                }
                Label(confidenceTitle(day.confidence), systemImage: confidenceSymbol(day.confidence))
                if let explanation = confidenceExplanation(day.confidence) {
                    Text(explanation)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Hour summary

// The values of one hour, shown above the charts and updated while
// the user drags a finger across them.
private struct HourSummary: View {
    let hour: HourScore
    let isBest: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(hour.hour):00")
                    .font(.headline)
                if isBest {
                    Text("Най-добрият час")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            // " · " joins the values into one line that wraps at large text sizes.
            // Python: " · ".join([...])
            Text([scoreText, rainText, temperatureText, windText, pollenText]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline)
                .monospacedDigit()  // digits of equal width: the text doesn't jump while dragging
        }
        .accessibilityElement(children: .combine)
    }

    private var scoreText: String {
        if let score = hour.score { String(localized: "Оценка \(score)") } else { String(localized: "Без оценка") }
    }
    private var rainText: String { String(localized: "Валеж \(Int(hour.precipitationProbability))%") }
    private var temperatureText: String { "\(oneDecimal(hour.temperature)) °C" }
    private var windText: String { String(localized: "Вятър \(Int(hour.windSpeed)) км/ч") }
    // Only when there is pollen at all (nil or 0 = unknown or none: say nothing)
    private var pollenText: String? {
        guard let pollen = hour.pollen, pollen > 0 else { return nil }
        return String(localized: "Прашец \(Int(pollen))/м³")
    }
}

// MARK: - Charts

// Every chart uses the same hour axis (0:00 ... 23:00), so the hours line up
// vertically and the user can compare the three charts at a glance.
// Rain and temperature get their own small charts instead of extra lines on
// the score chart: one chart = one unit (points, %, °C), never two y-axes.

// Wash Score per hour, as columns. Only the best hour is colored (the accent
// color, plus a "Най-добър" label), the others are gray: the point of this
// chart is "which hour", not every exact number.
private struct ScoreChart: View {
    let hours: [HourScore]
    let bestHour: Int?
    // @Binding = a variable owned by the parent view (DayDetailView) that this
    // view can read AND change, like passing a mutable object in Python.
    @Binding var selectedHour: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChartTitle("Оценка за миене (0–100)")
            // e.g. freezing all day: every column would be 0, i.e. invisible
            if !hours.contains(where: { ($0.score ?? 0) > 0 }) {
                Text("Нито един час от този ден не е подходящ за миене.")
                    .font(.footnote)
            }

            // Chart { ... } describes WHAT to draw ("marks"); Swift Charts
            // works out the axes, scales and layout, a bit like matplotlib's
            // plt.bar(...) but declarative.
            Chart {
                ForEach(hours) { hour in
                    // "if let" skips the hours without a score (past or night):
                    // they stay an empty gap on the axis
                    if let score = hour.score {
                        let isBest = hour.hour == bestHour
                        // RectangleMark = a box from (xStart, yStart) to (xEnd, yEnd):
                        // here one column around the hour, from 0 up to the score
                        RectangleMark(
                            xStart: .value("Час", barStart(hour.hour)),
                            xEnd: .value("Час", barEnd(hour.hour)),
                            yStart: .value("Оценка", 0),
                            yEnd: .value("Оценка", score)
                        )
                        // systemGray3 is a system color: it has its own light, dark and
                        // Increase Contrast variants, so it stays visible everywhere
                        .foregroundStyle(isBest ? Color.accentColor : Color(uiColor: .systemGray3))
                        .cornerRadius(2)
                        .annotation(position: .top, spacing: 2) {
                            if isBest {
                                Text("Най-добър")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        // What VoiceOver says for this column
                        .accessibilityLabel("\(hour.hour):00")
                        .accessibilityValue(isBest ? String(localized: "Оценка \(score), най-добрият час") : String(localized: "Оценка \(score)"))
                    }
                }
                SelectionRule(hour: selectedHour)
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(values: [0, 50, 100]) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let score = value.as(Int.self) { YAxisText("\(score)") }
                    }
                }
            }
            .hourAxis()
            .chartXSelection(value: $selectedHour)
            .accessibilityChartDescriptor(HourlyChartDescriptor(
                title: String(localized: "Оценка за миене по часове"),
                summary: summary,
                valueName: String(localized: "Оценка"),
                unit: "",
                range: 0...100,
                points: hours.compactMap { hour in
                    // compactMap = map + drop the nils: only hours with a score
                    hour.score.map { (hour: hour.hour, value: Double($0)) }
                }))
            .frame(height: 170)
        }
        .padding(.vertical, 4)
    }
}

extension ScoreChart {
    // "Най-добрият час е 8:00, с оценка 82."
    var summary: String {
        guard let bestHour, let best = hours.first(where: { $0.hour == bestHour }),
              let score = best.score
        else { return String(localized: "Нито един час от този ден не е подходящ за миене.") }
        return String(localized: "Най-добрият час е \(bestHour):00, с оценка \(score).")
    }
}

// Chance of rain per hour, 0–100 %.
private struct RainChart: View {
    let hours: [HourScore]
    @Binding var selectedHour: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChartTitle("Шанс за валеж (%)")
            Chart {
                ForEach(hours) { hour in
                    RectangleMark(
                        xStart: .value("Час", barStart(hour.hour)),
                        xEnd: .value("Час", barEnd(hour.hour)),
                        yStart: .value("Шанс за валеж", 0),
                        yEnd: .value("Шанс за валеж", hour.precipitationProbability)
                    )
                    .foregroundStyle(Color.teal)
                    .cornerRadius(2)
                    .accessibilityLabel("\(hour.hour):00")
                    .accessibilityValue(String(localized: "\(Int(hour.precipitationProbability)) процента"))
                }
                SelectionRule(hour: selectedHour)
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(values: [0, 50, 100]) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let percent = value.as(Int.self) { YAxisText("\(percent)%") }
                    }
                }
            }
            .hourAxis()
            .chartXSelection(value: $selectedHour)
            .accessibilityChartDescriptor(HourlyChartDescriptor(
                title: String(localized: "Шанс за валеж по часове"),
                summary: summary,
                valueName: String(localized: "Шанс за валеж"),
                unit: " %",
                range: 0...100,
                points: hours.map { (hour: $0.hour, value: $0.precipitationProbability) }))
            .frame(height: 100)
        }
        .padding(.vertical, 4)
    }

    // "Най-висок шанс за валеж: 40 % в 15:00."
    private var summary: String {
        guard let wettest = hours.max(by: { $0.precipitationProbability < $1.precipitationProbability })
        else { return "" }
        return String(localized: "Най-висок шанс за валеж: \(Int(wettest.precipitationProbability)) % в \(wettest.hour):00.")
    }
}

// Temperature per hour, as a line, with a dashed 0 °C line when it is
// near freezing (washing is blocked at 0 °C or below).
private struct TemperatureChart: View {
    let hours: [HourScore]
    @Binding var selectedHour: Int?

    // Show the 0 °C line only when it matters: on cold days
    private var showsFreezingLine: Bool {
        // ".min()" = Python's min(...); "?? 0" = "or 0" when the list is empty
        (hours.map(\.temperature).min() ?? 0) <= 3
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChartTitle("Температура (°C)")
            Chart {
                if showsFreezingLine {
                    // RuleMark = a straight line across the whole chart
                    RuleMark(y: .value("Замръзване", 0))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .foregroundStyle(Color.secondary)
                        .annotation(position: .top, alignment: .leading) {
                            Text("0 °C")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel(String(localized: "Граница на замръзване, 0 градуса"))
                }
                ForEach(hours) { hour in
                    // LineMark connects the points in order of x
                    LineMark(
                        x: .value("Час", hour.hour),
                        y: .value("Температура", hour.temperature)
                    )
                    .foregroundStyle(Color.orange)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.monotone)  // a smooth curve without fake peaks
                    .accessibilityLabel("\(hour.hour):00")
                    .accessibilityValue(String(localized: "\(oneDecimal(hour.temperature)) градуса"))
                }
                SelectionRule(hour: selectedHour)
            }
            // Always include 0, so cold and warm days are drawn on comparable scales
            .chartYScale(domain: .automatic(includesZero: true))
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let degrees = value.as(Double.self) { YAxisText("\(Int(degrees))°") }
                    }
                }
            }
            .hourAxis()
            .chartXSelection(value: $selectedHour)
            .accessibilityChartDescriptor(HourlyChartDescriptor(
                title: String(localized: "Температура по часове"),
                summary: summary,
                valueName: String(localized: "Температура"),
                unit: " °C",
                range: temperatureRange,
                points: hours.map { (hour: $0.hour, value: $0.temperature) }))
            .frame(height: 100)
        }
        .padding(.vertical, 4)
    }

    private var temperatureRange: ClosedRange<Double> {
        let values = hours.map(\.temperature)
        return (values.min() ?? 0)...(values.max() ?? 0)
    }

    // "От -7,0 до -1,0 °C."
    private var summary: String {
        String(localized: "От \(oneDecimal(temperatureRange.lowerBound)) до \(oneDecimal(temperatureRange.upperBound)) °C.")
    }
}

// Audio Graphs: VoiceOver can play a chart as rising and falling tones and
// read its title and summary. This struct describes one chart's data for it.
// (A "protocol" like AXChartDescriptorRepresentable is a list of required
// methods, similar to an abstract base class in Python.)
private struct HourlyChartDescriptor: AXChartDescriptorRepresentable {
    let title: String
    let summary: String
    let valueName: String
    let unit: String                     // added after each value, e.g. " °C"
    let range: ClosedRange<Double>
    let points: [(hour: Int, value: Double)]

    func makeChartDescriptor() -> AXChartDescriptor {
        // Copy to a local constant, so the closure below captures only a String
        let unit = unit
        let xAxis = AXNumericDataAxisDescriptor(
            title: String(localized: "Час"), range: 0...23, gridlinePositions: []
        ) { hour in "\(Int(hour)):00" }
        let yAxis = AXNumericDataAxisDescriptor(
            title: valueName, range: range, gridlinePositions: []
        ) { value in "\(Int(value.rounded()))\(unit)" }
        let series = AXDataSeriesDescriptor(
            name: title,
            isContinuous: false,
            dataPoints: points.map { AXDataPoint(x: Double($0.hour), y: $0.value) }
        )
        return AXChartDescriptor(
            title: title, summary: summary,
            xAxis: xAxis, yAxis: yAxis, additionalAxes: [], series: [series]
        )
    }
}

// The vertical line at the hour the user is touching.
// "ChartContent" is to Chart what "View" is to the screen: a reusable piece.
private struct SelectionRule: ChartContent {
    let hour: Int?

    var body: some ChartContent {
        if let hour {
            RuleMark(x: .value("Час", hour))
                // Color.secondary = gray text color; plain ".secondary" here
                // would be a lighter shade of the accent color (blue)
                .foregroundStyle(Color.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1))
                // Only a touch helper: VoiceOver users get the values per column
                .accessibilityHidden(true)
        }
    }
}

// A y-axis number in a box of the same width in every chart. Without it,
// "100%" is wider than "100", the plot areas get different widths, and the
// hours of the three charts no longer line up under each other.
private struct YAxisText: View {
    let text: String
    // Grows with the text size setting, like the text itself
    @ScaledMetric(relativeTo: .caption2) private var width = 34.0

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .frame(width: width, alignment: .leading)
    }
}

private struct ChartTitle: View {
    // LocalizedStringKey: a literal like ChartTitle("...") gets translated by Text
    let title: LocalizedStringKey

    // "_ title" = no argument label, so we can write ChartTitle("...")
    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            // VoiceOver users can jump between the chart titles (rotor: "Headings")
            .accessibilityAddTraits(.isHeader)
    }
}

// "extension View" adds a method to every view, so each chart can say
// .hourAxis() instead of repeating the same axis code three times.
private extension View {
    func hourAxis() -> some View {
        self
            // Hours 0...23, plus half an hour on each side for the first and last columns
            .chartXScale(domain: -0.5...23.5)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18]) { value in
                    AxisGridLine()
                    // Spacing 0: the label starts right at its grid line, so
                    // "6:00" is not mistaken for the column next to it
                    AxisValueLabel(horizontalSpacing: 0) {
                        if let hour = value.as(Int.self) { Text("\(hour):00") }
                    }
                }
            }
    }
}

// MARK: - Helpers

// Each column is drawn from 0.3 hours before to 0.3 hours after its hour,
// so it takes 60% of its slot and leaves a gap to the next one.
// (On a number axis, BarMark's "width: .ratio(...)" draws nothing, so we
// draw the columns as RectangleMarks with an explicit start and end.)
private func barStart(_ hour: Int) -> Double { Double(hour) - 0.3 }
private func barEnd(_ hour: Int) -> Double { Double(hour) + 0.3 }

// A word next to the score, so the meaning never depends on color alone
// (same limits as scoreColor: 75+ green, 50–74 orange, below 50 red).
func scoreWord(_ day: DayScore) -> String {
    guard day.isWashable else { return String(localized: "Не е за миене") }
    if day.score >= 75 { return String(localized: "Добър ден за миене") }
    if day.score >= 50 { return String(localized: "Става за миене") }
    return String(localized: "Лош ден за миене")
}

private func confidenceTitle(_ confidence: Confidence) -> String {
    switch confidence {
    case .high: String(localized: "Висока сигурност")
    case .medium: String(localized: "Средна сигурност")
    case .low: String(localized: "Ниска сигурност")
    }
}

private func confidenceSymbol(_ confidence: Confidence) -> String {
    switch confidence {
    case .high: "checkmark.seal"
    case .medium: "exclamationmark.circle"
    case .low: "questionmark.circle"
    }
}

// Plain-language explanation; nil for high confidence (nothing to explain).
private func confidenceExplanation(_ confidence: Confidence) -> String? {
    switch confidence {
    case .high:
        nil
    case .medium:
        String(localized: "Прогнозата вижда само 1–2 дни след миенето, затова оценката може леко да се промени.")
    case .low:
        String(localized: "Това е краят на 7-дневната прогноза: още не знаем какво ще е времето в дните след миенето. Оценката може да се промени, затова не предлагаме този ден като най-добър.")
    }
}

// "Градушка около 15:00" / "Гръмотевична буря около 18:00"
private func stormText(_ warning: StormWarning) -> String {
    let time = String(format: "%02d:00", warning.hour)
    return warning.isHail ? String(localized: "Градушка около \(time)") : String(localized: "Гръмотевична буря около \(time)")
}

// 7.25 -> "7,3" in Bulgarian, "7.3" in English
private func oneDecimal(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1)).locale(WashClock.locale))
}

#Preview("Добър ден") {
    NavigationStack {
        DayDetailView(day: DayScore.examples[2])
    }
}

#Preview("Днес, минали часове") {
    NavigationStack {
        DayDetailView(day: DayScore.examples[0])
    }
}

#Preview("Студ") {
    NavigationStack {
        DayDetailView(day: DayScore.examples[3])
    }
}

#Preview("Без почасови данни") {
    NavigationStack {
        DayDetailView(day: DayScore(date: "2026-12-05", score: 82, bestHour: 8, cleanDays: 3,
                                    cleanDaysIsMinimum: false, confidence: .low,
                                    reasons: [Reason(code: "dry_ahead", value: nil, daysAhead: nil)]))
    }
}
