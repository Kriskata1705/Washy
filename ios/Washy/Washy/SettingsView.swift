import SwiftUI

// The settings screen, pushed from the gear button on the home screen.
// Every control writes straight into UserDefaults through @AppStorage, so
// there is no "Save" button: the home screen sees the change at once
// (ContentView reloads the forecast when the hours change).
// The keys and defaults are in AppSettings.swift.
//
// Unlike the home screen, this screen uses the phone's own light/dark mode
// (ContentView turns the forced dark mode off while it is on top).
struct SettingsView: View {
    let model: ForecastViewModel           // for the favourite places sheet
    var tracker: WashTracker = .shared     // for deleting the wash history

    // "Кога мия"
    @AppStorage(SettingsKey.includeNight) private var includeNight = SettingsDefault.includeNight
    @AppStorage(SettingsKey.washStartHour) private var washStartHour = SettingsDefault.washStartHour
    @AppStorage(SettingsKey.washEndHour) private var washEndHour = SettingsDefault.washEndHour
    @AppStorage(SettingsKey.washWeekdays) private var washWeekdays = SettingsDefault.washWeekdays
    // "Моята кола"
    @AppStorage(SettingsKey.carColor) private var carColor = SettingsDefault.carColor
    @AppStorage(SettingsKey.parksInGarage) private var parksInGarage = SettingsDefault.parksInGarage
    // "Известия"
    @AppStorage(SettingsKey.notifyGoodDay) private var notifyGoodDay = SettingsDefault.notifyGoodDay
    @AppStorage(SettingsKey.notifyGoodDayHour) private var notifyGoodDayHour = SettingsDefault.notifyGoodDayHour
    @AppStorage(SettingsKey.notifyMinScore) private var notifyMinScore = SettingsDefault.notifyMinScore
    @AppStorage(SettingsKey.notifyDirty) private var notifyDirty = SettingsDefault.notifyDirty

    @State private var isPickingPlace = false        // the favourite places sheet is open
    @State private var isConfirmingDelete = false    // the "delete history?" question is shown

    var body: some View {
        Form {
            whenSection
            carSection
            notificationsSection
            placesSection
            aboutSection
        }
        .navigationTitle("Настройки")
        // A big title, like the iPhone's own Settings (the small one was cut off: "Настро…")
        .navigationBarTitleDisplayMode(.large)
        // The rows that appear/disappear (e.g. the hour pickers) slide in
        .animation(.default, value: includeNight)
        .animation(.default, value: notifyGoodDay)
        .sheet(isPresented: $isPickingPlace) {
            CitySearchView(model: model)
        }
        // Any notification setting changed: plan the notifications again.
        // (Hours reload the forecast, which reschedules after loading. Weekdays and
        // the garage do NOT reload it, so they are part of the fingerprint too.)
        .onChange(of: notificationFingerprint) {
            // Button/onChange actions are not async, so we start a Task
            Task { await model.rescheduleNotifications() }
        }
    }

    // Changes whenever a setting that the notifications depend on changes
    // (one value to watch instead of six)
    private var notificationFingerprint: String {
        "\(notifyGoodDay)/\(notifyGoodDayHour)/\(notifyMinScore)/\(notifyDirty)/\(washWeekdays)/\(parksInGarage)"
    }

    // MARK: - Кога мия

    private var whenSection: some View {
        Section {
            // A Toggle with two texts: the second one is shown as a smaller subtitle
            Toggle(isOn: $includeNight) {
                Text("Нощно миене")
                Text("Автомивките на самообслужване работят 24/7")
            }

            if !includeNight {
                // "selection:" takes a Binding; startBinding also moves the end hour
                // when the start would pass it (see below)
                Picker("От", selection: startBinding) {
                    ForEach(0..<24, id: \.self) { hour in
                        Text(hourText(hour)).tag(hour)
                    }
                }
                Picker("До", selection: endBinding) {
                    // Only hours after the start: the end is always later
                    ForEach((washStartHour + 1)...24, id: \.self) { hour in
                        Text(hourText(hour)).tag(hour)
                    }
                }
            }

            WeekdayChips(selection: weekdaysBinding)
        } header: {
            Text("Кога мия")
        } footer: {
            Text(whenFooter)
        }
    }

    private var whenFooter: String {
        let hours = includeNight
            ? String(localized: "Търсим най-добрия час през цялото денонощие.")
            : String(localized: "Търсим най-добрия час само от \(hourText(washStartHour)) до \(hourText(washEndHour)).")
        return hours + " " + String(localized: "„Най-добрият ден“ се избира само измежду отбелязаните дни.")
    }

    // A Binding made by hand: get = read the value, set = what happens on a change.
    // Like a Python @property with a setter. Moving the start past the end
    // pushes the end one hour after it, so the window is never empty.
    private var startBinding: Binding<Int> {
        Binding {
            washStartHour
        } set: { newStart in
            washStartHour = newStart
            if washEndHour <= newStart { washEndHour = min(24, newStart + 1) }
        }
    }

    // Shows a valid end even if an odd value was saved (the picker needs one of its tags)
    private var endBinding: Binding<Int> {
        Binding {
            min(24, max(washEndHour, washStartHour + 1))
        } set: { washEndHour = $0 }
    }

    // The saved text "23456" <-> the WashWeekdays value the chips work with
    private var weekdaysBinding: Binding<WashWeekdays> {
        Binding {
            WashWeekdays(rawValue: washWeekdays) ?? .all
        } set: { washWeekdays = $0.rawValue }
    }

    // MARK: - Моята кола

    private var carSection: some View {
        Section {
            CarColorPicker(selection: carColorBinding)
            Toggle("Паркирам в гараж", isOn: $parksInGarage)
        } header: {
            Text("Моята кола")
        } footer: {
            Text("В гараж колата се цапа по-бавно: дъждът, прахът и вятърът се броят наполовина в „Чистота на колата“.")
        }
    }

    private var carColorBinding: Binding<CarColor> {
        Binding {
            CarColor(rawValue: carColor) ?? .white
        } set: { carColor = $0.rawValue }
    }

    // MARK: - Известия

    private var notificationsSection: some View {
        Section {
            Toggle(isOn: $notifyGoodDay) {
                Text("Утре е чудесен ден за миене")
                Text("Вечерта преди хубав ден")
            }
            .onChange(of: notifyGoodDay) { _, isOn in
                if isOn { askForPermission() }
            }

            if notifyGoodDay {
                Picker("Час на известието", selection: $notifyGoodDayHour) {
                    ForEach(0..<24, id: \.self) { hour in
                        Text(hourText(hour)).tag(hour)
                    }
                }
                // A Stepper: the − and + buttons change the number by 5
                Stepper(value: $notifyMinScore, in: 50...95, step: 5) {
                    LabeledContent("Само при оценка поне", value: "\(notifyMinScore)")
                }
            }

            Toggle(isOn: $notifyDirty) {
                Text("Колата ти е мръсна")
                Text("Когато чистотата падне под „Чиста“")
            }
            .onChange(of: notifyDirty) { _, isOn in
                if isOn { askForPermission() }
            }
        } header: {
            Text("Известия")
        } footer: {
            if notifyGoodDay {
                Text("Ще те известим в \(hourText(notifyGoodDayHour)), ако утрешният ден е от твоите дни за миене и има оценка поне \(notifyMinScore).")
            }
        }
    }

    // Turning a notification on: iOS must ask the user once whether the app may
    // send notifications.
    private func askForPermission() {
        // iOS shows its dialog only the first time; later calls just return the answer
        Task {
            if await NotificationScheduler.requestAuthorization() {
                await model.rescheduleNotifications()
            } else {
                // Not allowed: switch the toggles back off, so they don't lie
                notifyGoodDay = false
                notifyDirty = false
            }
        }
    }

    // MARK: - Места и данни

    private var placesSection: some View {
        Section {
            Button {
                isPickingPlace = true
            } label: {
                // LabeledContent = a label on the left and a value on the right
                LabeledContent {
                    // The count only when there is something to count ("0" says nothing)
                    if !model.favourites.isEmpty {
                        Text("\(model.favourites.count)")
                    }
                } label: {
                    Label("Любими места", systemImage: "star")
                }
                // Looks like a normal row, not like blue button text
                .foregroundStyle(Color.primary)
            }

            Button("Изтрий историята на миенията", role: .destructive) {
                isConfirmingDelete = true
            }
            .disabled(tracker.log.washes.isEmpty)
            // Asks before deleting. On iPhone it slides up from the bottom.
            .confirmationDialog("Да изтрия ли историята?", isPresented: $isConfirmingDelete,
                                titleVisibility: .visible) {
                Button("Изтрий \(washesText(tracker.log.washes.count))", role: .destructive) {
                    tracker.removeAllWashes()
                }
            } message: {
                Text("Всички записани миения ще бъдат изтрити. Това не може да се отмени.")
            }
        } header: {
            Text("Места и данни")
        } footer: {
            // Also says why the delete row is grey when there is nothing to delete
            Text(tracker.log.washes.isEmpty
                 ? String(localized: "Още няма записани миения. Те се пазят само на този телефон.")
                 : String(localized: "Миенията се пазят само на този телефон."))
        }
    }

    // MARK: - За Washy

    private var aboutSection: some View {
        Section {
            LabeledContent("Версия", value: appVersion)
            NavigationLink("Как се изчислява оценката") {
                ScoreExplanationView()
            }
            // Link opens the address in Safari. The attribution is required by
            // the licence of the free weather data (CC BY 4.0).
            Link(destination: URL(string: "https://open-meteo.com/")!) {
                AttributionRow(title: "Данни за времето", source: "Open-Meteo.com (CC BY 4.0)")
            }
            Link(destination: URL(string: "https://open-meteo.com/en/docs/air-quality-api")!) {
                AttributionRow(title: "Прах", source: "Open-Meteo Air Quality (CAMS)")
            }
        } header: {
            Text("За Washy")
        }
    }

    // "1.0 (1)" from the app's Info.plist (MARKETING_VERSION and the build number)
    private var appVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

// MARK: - Small helpers

// "8:00"; 24 is shown as "24:00" (midnight at the end of the day)
private func hourText(_ hour: Int) -> String { "\(hour):00" }

// "1 миене", "5 миения"
private func washesText(_ count: Int) -> String {
    String(localized: "\(count) миения")   // plural forms in the catalog
}

// Seven round buttons, Monday first. Tapping one turns that day on or off.
private struct WeekdayChips: View {
    @Binding var selection: WashWeekdays

    // Grows with the user's text size
    @ScaledMetric(relativeTo: .body) private var chipSize = 40.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Дни")
            // ViewThatFits: the one row if it fits, otherwise a grid that wraps
            // (at the biggest text sizes seven chips are too wide for one row)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { chips }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: chipSize), spacing: 8)],
                          alignment: .leading, spacing: 8) { chips }
            }
        }
        .padding(.vertical, 4)
        // A light "tick" in the hand on every change
        .sensoryFeedback(.selection, trigger: selection)
    }

    // The chips themselves, shared by both layouts above
    private var chips: some View {
        ForEach(WashWeekdays.mondayFirst, id: \.self) { weekday in
            let isOn = selection.allows(weekday: weekday)
            Button {
                toggle(weekday)
            } label: {
                Text(WashWeekdays.shortName(weekday))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: chipSize, minHeight: chipSize)
                    .foregroundStyle(isOn ? Color.white : Color.primary)
                    .background(isOn ? Color.accentColor : Color(.tertiarySystemFill), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(WashWeekdays.fullName(weekday))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityHint(isOn ? String(localized: "Махни деня") : String(localized: "Добави деня"))
        }
    }

    private func toggle(_ weekday: Int) {
        // An empty set means "all days" (see WashWeekdays), so start from the full week
        var days = selection.days.isEmpty ? Set(1...7) : selection.days
        if days.contains(weekday) {
            // Keep at least one day: "never wash" makes no sense
            guard days.count > 1 else { return }
            days.remove(weekday)
        } else {
            days.insert(weekday)
        }
        selection = WashWeekdays(days: days)
    }
}

// The car colours as round swatches, with the chosen one ticked
private struct CarColorPicker: View {
    @Binding var selection: CarColor

    @ScaledMetric(relativeTo: .body) private var swatchSize = 30.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // "Цвят" on the left, the chosen colour's name and a small car on the right
            LabeledContent("Цвят") {
                HStack(spacing: 8) {
                    Text(selection.name)
                    Image(systemName: "car.side.fill")
                        .foregroundStyle(selection.color)
                        // A thin outline, so the white car is visible on white
                        .overlay { Image(systemName: "car.side").foregroundStyle(.secondary.opacity(0.6)) }
                        .accessibilityHidden(true)
                }
            }
            // All seven in one row when they fit, otherwise a grid that wraps
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    ForEach(CarColor.allCases) { color in
                        swatch(color).frame(maxWidth: .infinity)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], alignment: .leading, spacing: 8) {
                    ForEach(CarColor.allCases) { color in
                        swatch(color)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func swatch(_ color: CarColor) -> some View {
        let isOn = color == selection
        return Button {
            selection = color
        } label: {
            Circle()
                .fill(color.color)
                // Every swatch has a thin edge, so white shows on a white list
                .overlay { Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 1) }
                .overlay {
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            // Dark tick on light colours, white tick on dark ones
                            .foregroundStyle(color.isLight ? Color.black : Color.white)
                    }
                }
                .frame(width: swatchSize, height: swatchSize)
                // The chosen one also gets a ring around it (not only the tick)
                .padding(3)
                .overlay { Circle().strokeBorder(isOn ? Color.accentColor : .clear, lineWidth: 2) }
                .frame(minWidth: 44, minHeight: 44)   // Apple's minimum tap size
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(color.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private extension CarColor {
    // Colours light enough for a black tick
    var isLight: Bool {
        switch self {
        case .white, .silver, .yellow, .green: true
        case .black, .red, .blue: false
        }
    }
}

// "Данни за времето" with the source under it, and the "opens in Safari" arrow
private struct AttributionRow: View {
    let title: LocalizedStringKey   // translated by Text
    let source: String              // a website name: not translated

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(Color.primary)
                Text(source)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "arrow.up.right.square")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Отваря сайта в Safari")
    }
}

#Preview("Настройки") {
    NavigationStack {
        SettingsView(model: ForecastViewModel(), tracker: WashTracker(previewLog: WashLog()))
    }
}

#Preview("Тъмен режим") {
    NavigationStack {
        SettingsView(model: ForecastViewModel(), tracker: WashTracker(previewLog: WashLog()))
    }
    .preferredColorScheme(.dark)
}
