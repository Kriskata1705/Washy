import SwiftUI

// All user settings live in UserDefaults (a small key-value store on the phone,
// like a dict saved to disk). Views read and write them with @AppStorage(key),
// so every screen that uses a setting redraws when it changes.
// This file is the single list of keys and defaults, so different screens can
// never disagree about a name or a default value.
enum SettingsKey {
    // "Кога мия"
    static let includeNight = "includeNight"            // Bool, default true (24/7 car washes)
    static let washStartHour = "washStartHour"          // Int 0...23, default 8 (used when includeNight is false)
    static let washEndHour = "washEndHour"              // Int 1...24, default 18, exclusive (18 = until 17:59)
    static let washWeekdays = "washWeekdays"            // String, see WashWeekdays; default all days

    // "Моята кола"
    static let carColor = "carColor"                    // String, CarColor.rawValue, default "white"
    static let parksInGarage = "parksInGarage"          // Bool, default false

    // "Известия"
    static let notifyGoodDay = "notifyGoodDay"          // Bool, default false
    static let notifyGoodDayHour = "notifyGoodDayHour"  // Int 0...23, default 19 (the evening before)
    static let notifyMinScore = "notifyMinScore"        // Int, default 75
    static let notifyDirty = "notifyDirty"              // Bool, default false

    // First launch
    static let hasSeenOnboarding = "hasSeenOnboarding"  // Bool, default false (true after the intro)
}

// Default values in one place, used as `@AppStorage(SettingsKey.x) var x = SettingsDefault.x`
enum SettingsDefault {
    static let includeNight = true
    static let washStartHour = 8
    static let washEndHour = 18
    static let washWeekdays = WashWeekdays.all.rawValue
    static let carColor = CarColor.white.rawValue
    static let parksInGarage = false
    static let notifyGoodDay = false
    static let notifyGoodDayHour = 19
    static let notifyMinScore = 75
    static let notifyDirty = false
    static let hasSeenOnboarding = false
}

// The weekdays the user can wash on, saved as a short text like "1234567".
// The digits are Calendar weekdays: 1 = Sunday, 2 = Monday ... 7 = Saturday
// (Apple's numbering, the same as Calendar.component(.weekday, from:)).
// @AppStorage can't store a Set directly, so we keep a String and convert.
struct WashWeekdays: RawRepresentable, Equatable {
    var days: Set<Int>

    static let all = WashWeekdays(days: Set(1...7))

    init(days: Set<Int>) { self.days = days }

    // String -> set, e.g. "17" -> {1, 7} (weekend). Unknown characters are ignored.
    init?(rawValue: String) {
        days = Set(rawValue.compactMap { Int(String($0)) }.filter { (1...7).contains($0) })
    }

    // Set -> String, sorted so the same set always gives the same text
    var rawValue: String { days.sorted().map(String.init).joined() }

    // An empty choice would mean "never wash", which makes no sense: treat it as all days
    func allows(weekday: Int) -> Bool { days.isEmpty || days.contains(weekday) }
}

// The colour of the car drawn on the home screen
enum CarColor: String, CaseIterable, Identifiable {
    case white, silver, black, red, blue, green, yellow

    var id: String { rawValue }

    var name: String {
        switch self {
        case .white: String(localized: "Бяла")
        case .silver: String(localized: "Сребриста")
        case .black: String(localized: "Черна")
        case .red: String(localized: "Червена")
        case .blue: String(localized: "Синя")
        case .green: String(localized: "Зелена")
        case .yellow: String(localized: "Жълта")
        }
    }

    var color: Color {
        switch self {
        case .white: .white
        case .silver: Color(white: 0.75)
        case .black: Color(white: 0.15)
        case .red: .red
        case .blue: .blue
        case .green: .green
        case .yellow: .yellow
        }
    }
}

// MARK: - Helpers built on the settings above

// Reading a setting outside a view (where @AppStorage is not available),
// e.g. in ForecastViewModel. "object(forKey:) as? Int" is nil when the user
// never changed the setting, so we fall back to the default
// (Python: settings.get(key, default)).
extension UserDefaults {
    func setting<T>(_ key: String, default value: T) -> T {
        object(forKey: key) as? T ?? value
    }
}

// Which hours of the day the forecast should look at. It is what we send to the
// server and what a saved offline forecast must match.
// nil hours = the whole day, night included (24/7 car washes).
// Equatable lets `.task(id:)` restart the loading whenever it changes;
// Codable lets it be saved with the offline forecast.
struct WashHours: Codable, Equatable {
    let startHour: Int?   // 0...23, inclusive
    let endHour: Int?     // 1...24, exclusive: 18 = until 17:59

    static let allDay = WashHours(startHour: nil, endHour: nil)
    // What the server used for "include_night=false" before custom hours existed.
    // Needed to understand forecasts saved by older app versions.
    static let oldDaytime = WashHours(startHour: 8, endHour: 18)

    private init(startHour: Int?, endHour: Int?) {
        self.startHour = startHour
        self.endHour = endHour
    }

    // Built from the three settings. With night washing on, the hour pickers
    // don't matter, so they are dropped: the same choice always gives an equal value.
    // The hours are also made safe: start 0...23 and end always after start.
    init(includeNight: Bool, startHour: Int, endHour: Int) {
        if includeNight {
            self = .allDay
        } else {
            let start = min(max(startHour, 0), 23)
            let end = min(max(endHour, start + 1), 24)
            self.init(startHour: start, endHour: end)
        }
    }

    var includesNight: Bool { startHour == nil }

    // The current settings, for code that is not a view
    static var current: WashHours {
        let defaults = UserDefaults.standard
        return WashHours(
            includeNight: defaults.setting(SettingsKey.includeNight, default: SettingsDefault.includeNight),
            startHour: defaults.setting(SettingsKey.washStartHour, default: SettingsDefault.washStartHour),
            endHour: defaults.setting(SettingsKey.washEndHour, default: SettingsDefault.washEndHour))
    }

    // "Само от 8:00 до 18:00." for the home screen
    var summary: String {
        guard let startHour, let endHour else { return String(localized: "Включени са и нощните часове (автомивки 24/7).") }
        return String(localized: "Само часовете от \(startHour):00 до \(endHour):00.")
    }
}

extension WashWeekdays {
    // Calendar weekday numbers in Bulgarian order: Monday first, Sunday last
    static let mondayFirst = [2, 3, 4, 5, 6, 7, 1]

    // The current setting, for code that is not a view
    static var current: WashWeekdays {
        let raw = UserDefaults.standard.setting(SettingsKey.washWeekdays, default: SettingsDefault.washWeekdays)
        return WashWeekdays(rawValue: raw) ?? .all
    }

    // true when the user picked only some days (an empty choice means all days)
    var isLimited: Bool { !days.isEmpty && days.count < 7 }

    // May the user wash on this forecast day? Days with an unreadable date are allowed.
    func allows(_ day: DayScore) -> Bool {
        guard let date = day.day else { return true }
        return allows(weekday: WashClock.calendar.component(.weekday, from: date))
    }

    // "Пн" / "Mon" for the chips and "понеделник" / "Monday" for VoiceOver (weekday 1 = Sunday).
    static func shortName(_ weekday: Int) -> String {
        // The system's own short names ("пн" / "Mon"), first letter capital
        let name = WashClock.calendar.shortStandaloneWeekdaySymbols[weekday - 1]
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    static func fullName(_ weekday: Int) -> String {
        WashClock.calendar.standaloneWeekdaySymbols[weekday - 1]
    }
}

extension CarColor {
    // The car is drawn on a dark glass card over the sky. Dark colours almost
    // disappear there, so they get a thin light outline (nil = no outline needed).
    var outline: Color? {
        switch self {
        case .black, .blue: .white.opacity(0.6)
        case .white, .silver, .red, .green, .yellow: nil
        }
    }
}
