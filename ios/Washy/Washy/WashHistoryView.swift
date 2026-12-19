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
    @State private var editingWash: WashEntry?   // the row that was tapped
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
                // Pushes the statistics screen inside this sheet's NavigationStack
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        WashStatsView(tracker: tracker)
                    } label: {
                        Label("Статистика", systemImage: "chart.bar")
                    }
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
            // Tap a row: change its price, place and note
            .sheet(item: $editingWash) { wash in
                WashAddSheet(tracker: tracker, editing: wash)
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
                            .contentShape(Rectangle())   // the whole row is tappable
                            .onTapGesture { editingWash = item.wash }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint("Отваря редактиране на цената и мястото")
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
            return String(localized: "Средното ще се появи след второто миене")
        }
        // "4", "3,5" (decimal comma in Bulgarian), at most one decimal
        let number = average.formatted(.number.precision(.fractionLength(0...1)).locale(WashClock.locale))
        if average == 1 { return String(localized: "Средно \(number) ден чиста") }
        return String(localized: "Средно \(number) дни чиста")
    }

    private var countText: String {
        String(localized: "\(items.count) миения")   // plural forms in the catalog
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
                // "Автомивка Лозенец · 12,00 €", only what exists
                if let extraText {
                    Text(extraText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            // The number of clean days, big enough to scan the list quickly
            VStack(spacing: 0) {
                Text("\(item.cleanDays)")
                    .font(.title2.weight(.semibold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                Text(item.cleanDays == 1 ? String(localized: "ден") : String(localized: "дни"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)   // the label below says it in words
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(extraText.map { "\(dateText). \(detailText). \($0)" } ?? "\(dateText). \(detailText)")
    }

    // Place and price joined with a dot; nil when the wash has neither
    private var extraText: String? {
        var parts: [String] = []
        if let place = item.wash.placeName { parts.append(place) }
        if let price = item.wash.price { parts.append(WashPriceFormat.text(price)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
                return String(localized: "Сега: \(Int(percent.rounded()))%, \(level.title.lowercased())")
            }
            return String(localized: "Беше чиста \(days), сега е \(level.title.lowercased())")
        }
        if item.washedAgainWhileClean {
            return String(localized: "Още беше чиста при следващото миене")
        }
        return item.cleanDays == 0 ? String(localized: "Изцапа се още първия ден") : String(localized: "Остана чиста \(days)")
    }
}

// MARK: - Adding or editing a wash

// Euro amounts in the app language: "12,50 €" / "€12.50"
enum WashPriceFormat {
    static func text(_ price: Double) -> String {
        price.formatted(.currency(code: "EUR").locale(WashClock.locale))
    }
}

// A small sheet with a calendar: "I washed it on Sunday, I just forgot to tap".
// Also used by the card's empty state (CleanlinessCard.swift).
// With `editing` set it edits that wash instead: no calendar (the date stays),
// only price, place and note.
struct WashAddSheet: View {
    var tracker: WashTracker = .shared
    var editing: WashEntry? = nil

    @Environment(\.dismiss) private var dismiss
    // Starts at "now"; the picker below only allows the past
    @State private var date = Date.now
    // The price as typed. A plain String (not Double?): a number field only saves
    // its value when editing ends, and the decimal pad has no Return key, so
    // tapping "Запази" right after typing would lose the price.
    @State private var priceText = ""
    @State private var place = ""
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                if editing == nil {
                    DatePicker("Кога", selection: $date, in: ...Date.now,
                               displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.graphical)
                        // Month names and week start in the app language
                        .environment(\.locale, WashClock.locale)
                        .environment(\.calendar, WashClock.calendar)
                }
                Section {
                    // Optional: empty means "no price"
                    TextField("Цена (€)", text: $priceText)
                        .keyboardType(.decimalPad)
                    TextField("Място", text: $place, prompt: Text("напр. Автомивка Лозенец"))
                    if editing != nil {
                        TextField("Бележка", text: $note)
                    }
                }
            }
            .navigationTitle(editing == nil ? "Кога я изми?" : "Миене")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отказ") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Запази") {
                        save()
                        dismiss()
                    }
                }
            }
            .onAppear {
                // Fill the fields once, when editing an existing wash
                if let editing {
                    priceText = editing.price.map { WashPriceInput.text($0) } ?? ""
                    place = editing.placeName ?? ""
                    note = editing.note ?? ""
                }
            }
        }
        .presentationDetents([.large])
    }

    private func save() {
        let trimmedPlace = place.trimmingCharacters(in: .whitespacesAndNewlines)
        if let editing {
            tracker.updateWash(id: editing.id, price: WashPriceInput.parse(priceText),
                               placeName: trimmedPlace, note: note)
        } else {
            // The card's "success" vibration fires on its own (it watches the washes)
            tracker.addWash(at: date, price: WashPriceInput.parse(priceText),
                            placeName: trimmedPlace.isEmpty ? nil : trimmedPlace)
        }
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

// Turning the typed price text into a number and back.
enum WashPriceInput {
    // "12", "12,50", "12.5", " 8 € " -> a number; empty or nonsense -> nil.
    // Both "," and "." work: the decimal pad shows the phone region's separator,
    // which may differ from the app language.
    static func parse(_ text: String) -> Double? {
        let cleaned = text
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(cleaned), value >= 0 else { return nil }
        return value
    }

    // 12.5 -> "12.5" (or "12,5" in Bulgarian), for filling the field when editing
    static func text(_ price: Double) -> String {
        price.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(WashClock.locale))
    }
}
