import SwiftUI

// "Миения" (the wash history): every wash, newest first, with how many days the car
// stayed clean after it. Opened from the cleanliness card (CleanlinessCard.swift).
//
// Usage: WashHistoryView(tracker: tracker)   (shown as a sheet)
// Swipe a row to the left to delete it; "+" adds a wash on an earlier date.
struct WashHistoryView: View {
    // @Observable class: reading tracker.log below is enough for SwiftUI to
    // redraw when a wash is added or deleted
    var tracker: WashTracker = .shared

    @Environment(\.dismiss) private var dismiss   // closes the sheet
    @State private var showAddWash = false
    // Same setting as the home card, so both show the same percentages
    @AppStorage(SettingsKey.parksInGarage) private var parksInGarage = SettingsDefault.parksInGarage

    var body: some View {
        NavigationStack {
            // Redraw every 5 minutes, like the card: "Все още чиста" can change
            TimelineView(.periodic(from: .now, by: 5 * 60)) { context in
                content(now: context.date)
            }
            // Short, so it fits next to the toolbar buttons ("История на миенията" was cut off)
            .navigationTitle("Миения")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                // Nothing to save on this screen, so a plain "close" (✕) button,
                // not "Готово" (Apple pairs "Done" with "Cancel" for edits)
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showAddWash = true
                    } label: {
                        Label("Добави миене", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showAddWash) {
                WashAddSheet(tracker: tracker)
            }
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        // Python: history = Cleanliness.history(...); newest = list(reversed(history))
        let items = Cleanliness.history(of: tracker.log.washes, now: now, weather: tracker.log.weather,
                                        inGarage: parksInGarage)
        if items.isEmpty {
            ContentUnavailableView {
                Label("Още няма миения", systemImage: "drop")
            } description: {
                Text("Натисни „Измих я днес“ на главния екран след всяко миене и тук ще видиш колко дълго е оставала чиста колата.")
            } actions: {
                Button("Добави миене от по-рано") { showAddWash = true }
                    .buttonStyle(.bordered)
            }
        } else {
            List {
                Section {
                    WashStatsRow(items: items)
                }
                Section {
                    ForEach(items.reversed()) { item in
                        WashHistoryRow(item: item, now: now, weather: tracker.log.weather,
                                       inGarage: parksInGarage)
                            // Swipe left to delete. A Button with role .destructive
                            // gets the red colour; VoiceOver offers it as an action too.
                            .swipeActions {
                                Button(role: .destructive) {
                                    withAnimation { tracker.removeWash(id: item.id) }
                                } label: {
                                    Label("Изтрий", systemImage: "trash")
                                }
                            }
                    }
                } header: {
                    Text("Всички миения")
                } footer: {
                    Text("Плъзни наляво, за да изтриеш миене.")
                }
            }
            .listStyle(.insetGrouped)
        }
    }
}

// MARK: - Rows

// The small summary at the top: "Средно 4 дни чиста" and how many washes
private struct WashStatsRow: View {
    let items: [Cleanliness.HistoryItem]

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "chart.bar.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(averageText)
                    .font(.title3.bold())
                Text(countText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var averageText: String {
        guard let average = Cleanliness.averageCleanDays(items) else {
            return "Средното ще се появи след второто миене"
        }
        // "4", "3,5" (Bulgarian decimal comma), at most one decimal
        let number = average.formatted(.number.precision(.fractionLength(0...1)).locale(WashClock.locale))
        return "Средно \(number) \(average == 1 ? "ден" : "дни") чиста"
    }

    private var countText: String {
        items.count == 1 ? "1 миене" : "\(items.count) миения"
    }
}

// One wash: the date, and how long the car stayed clean after it
private struct WashHistoryRow: View {
    let item: Cleanliness.HistoryItem
    let now: Date
    let weather: [WeatherHour]
    let inGarage: Bool   // "Паркирам в гараж": weather dirt counts less

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: item.isOngoing ? "drop.fill" : "drop")
                .font(.title3)
                .foregroundStyle(item.isOngoing ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(dateText)
                    .font(.body.weight(.medium))
                Text(detailText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            // The number of clean days, big enough to scan the list quickly
            VStack(spacing: 0) {
                Text("\(item.cleanDays)")
                    .font(.title2.weight(.semibold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                Text(item.cleanDays == 1 ? "ден" : "дни")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)   // the label below says it in words
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(dateText). \(detailText)")
    }

    // "четвъртък, 3 декември" (plus the year when it is not this year)
    private var dateText: String {
        let calendar = WashClock.calendar
        var style = Date.FormatStyle(locale: WashClock.locale, timeZone: WashClock.timeZone)
            .weekday(.wide).day().month(.wide)
        if calendar.component(.year, from: item.wash.date) != calendar.component(.year, from: now) {
            style = style.year()
        }
        return item.wash.date.formatted(style)
    }

    private var detailText: String {
        let days = WashClock.days(item.cleanDays)
        if item.isOngoing {
            let percent = Cleanliness.level(washedAt: item.wash.date, now: now, weather: weather,
                                            inGarage: inGarage)
            let level = CleanLevel(percent: percent)
            if item.washedAgainWhileClean {   // for the latest wash: it is still clean
                return "Сега: \(Int(percent.rounded()))%, \(level.title.lowercased())"
            }
            return "Беше чиста \(days), сега е \(level.title.lowercased())"
        }
        if item.washedAgainWhileClean {
            return "Още беше чиста при следващото миене"
        }
        return item.cleanDays == 0 ? "Изцапа се още първия ден" : "Остана чиста \(days)"
    }
}

// MARK: - Adding a wash from an earlier day

// A small sheet with a calendar: "I washed it on Sunday, I just forgot to tap".
// Also used by the card's empty state (CleanlinessCard.swift).
struct WashAddSheet: View {
    var tracker: WashTracker = .shared

    @Environment(\.dismiss) private var dismiss
    // Starts at "now"; the picker below only allows the past
    @State private var date = Date.now

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Кога", selection: $date, in: ...Date.now,
                           displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.graphical)
                    // Bulgarian month names, weeks starting on Monday
                    .environment(\.locale, WashClock.locale)
                    .environment(\.calendar, WashClock.calendar)
            }
            .navigationTitle("Кога я изми?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отказ") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Запази") {
                        // The card's "success" vibration fires on its own (it watches the washes)
                        tracker.addWash(at: date)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - Previews

#Preview("История") {
    let now = Date.now
    var log = WashLog()
    // Four washes over the last month; the weather is unknown, so only the base decay counts
    for daysAgo in [30.0, 21, 12, 2] {
        log.addWash(at: now.addingTimeInterval(-daysAgo * 86_400))
    }
    return WashHistoryView(tracker: WashTracker(previewLog: log))
}

#Preview("Празна") {
    WashHistoryView(tracker: WashTracker(previewLog: WashLog()))
}

#Preview("Добави миене") {
    WashAddSheet(tracker: WashTracker(previewLog: WashLog()))
}
