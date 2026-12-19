import SwiftUI
import Charts

// "Статистика": numbers about the washes. Works pushed in a NavigationStack or in a sheet.
struct WashStatsView: View {
    var tracker: WashTracker = .shared
    @AppStorage(SettingsKey.parksInGarage) private var parksInGarage = SettingsDefault.parksInGarage

    var body: some View {
        // Computed each time the screen is drawn: cheap for a few dozen washes
        let stats = WashStats(washes: tracker.log.washes, weather: tracker.log.weather,
                              inGarage: parksInGarage)
        Group {
            if stats.isEmpty {
                ContentUnavailableView("Още няма миения", systemImage: "chart.bar",
                    description: Text("Отбележи първото си миене и тук ще се появи статистика."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        tiles(stats)
                        chart(stats)
                        if stats.hasPrices { costs(stats) }
                    }
                    .padding()
                }
            }
        }
        .navigationTitle("Статистика")
        .navigationBarTitleDisplayMode(.inline)
        .background(Color(.systemGroupedBackground))
    }

    // MARK: Pieces

    private func tiles(_ stats: WashStats) -> some View {
        // Grid adapts to big text: 3 columns that wrap when they get too wide
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
            StatTile(value: "\(stats.washesThisMonth)", title: String(localized: "Миения този месец"), symbol: "drop.fill")
            StatTile(value: stats.currentStreak.map { "\($0)" } ?? "–",
                     title: stats.currentStreak.map { String(localized: "чиста от \(dayWord($0))") } ?? String(localized: "серия чиста"),
                     symbol: "sparkles")
            if stats.hasPrices {
                StatTile(value: money(stats.spentThisMonth), title: String(localized: "Похарчени този месец"), symbol: "eurosign.circle.fill")
            } else {
                StatTile(value: "\(stats.washesThisYear)", title: String(localized: "Миения тази година"), symbol: "calendar")
            }
        }
    }

    private func chart(_ stats: WashStats) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Миения по месеци").font(.headline)
            Chart(stats.washesPerMonth) { item in
                BarMark(x: .value("Месец", item.month, unit: .month),
                        y: .value("Миения", item.count))
                    .foregroundStyle(.tint)
                    .cornerRadius(4)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
            .frame(height: 180)
            // VoiceOver reads one summary instead of 12 bars
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "Миения по месеци за последната година"))
            .accessibilityValue(chartSummary(stats))
            if let between = stats.averageDaysBetweenWashes {
                Text("Средно на всеки \(oneDecimal(between)) дни")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let clean = stats.averageCleanDays, let best = stats.longestCleanStretch {
                Text("Средно чиста \(oneDecimal(clean)) дни, рекорд \(dayWord(best))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private func costs(_ stats: WashStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Разходи").font(.headline)
            row(String(localized: "Този месец"), money(stats.spentThisMonth))
            row(String(localized: "Тази година"), money(stats.spentThisYear))
            if let average = stats.averagePrice { row(String(localized: "Средно на миене"), money(average)) }
            if let place = stats.favouritePlace {
                row(String(localized: "Любимо място"), "\(place.name) (\(place.count))")
            }
        }
        .card()
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Formatting

    private func money(_ value: Double) -> String {
        value.formatted(.currency(code: "EUR").locale(WashClock.locale))
    }

    private func oneDecimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).locale(WashClock.locale))
    }

    private func dayWord(_ days: Int) -> String { WashClock.days(days) }

    private func chartSummary(_ stats: WashStats) -> String {
        let months = stats.washesPerMonth.map { item -> String in
            let name = item.month.formatted(.dateTime.month(.wide).locale(WashClock.locale))
            return "\(name): \(item.count)"
        }
        return months.joined(separator: ", ")
    }
}

// A small rounded box with a big number and a caption
private struct StatTile: View {
    let value: String
    let title: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(.tint).accessibilityHidden(true)
            Text(value).font(.title2.bold()).minimumScaleFactor(0.7).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        // VoiceOver reads "3, Миения този месец" as one item
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    // The shared look of the boxes
    func card() -> some View {
        padding()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

#Preview("Със данни") {
    var log = WashLog()
    let day: TimeInterval = 86_400
    for (i, offset) in [200.0, 150, 100, 70, 40, 16, 9, 2].enumerated() {
        let price: Double? = i % 2 == 0 ? 12 + Double(i) : nil
        log.addWash(at: Date.now.addingTimeInterval(-offset * day), price: price,
                    placeName: price == nil ? nil : "Автомивка Люлин")
    }
    return NavigationStack { WashStatsView(tracker: WashTracker(previewLog: log)) }
}

#Preview("Празно") {
    NavigationStack { WashStatsView(tracker: WashTracker(previewLog: WashLog())) }
}
