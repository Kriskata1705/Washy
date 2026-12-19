import Foundation

// Dates in Sofia time and the Bulgarian sentences of "Измих колата":
// "Измита преди 3 дни", "Валя във вторник", "Ще остане чиста до неделя".

// MARK: - Dates and texts

// Sofia time and the app's language, used by every date text of this feature.
// Texts here are built with String(localized:): the key is the Bulgarian
// sentence, and Localizable.xcstrings holds the English version.
enum WashClock {
    static let timeZone = TimeZone(identifier: "Europe/Sofia")!
    // The language the app is actually shown in ("bg" or "en"), NOT the phone's
    // region: it is used for every date, number and currency format in the app.
    static var locale: Locale {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? "bg")
    }
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        return calendar
    }

    // Whole calendar days from `date` to `now`: 0 = today, 1 = yesterday
    static func daysAgo(_ date: Date, now: Date) -> Int {
        let from = calendar.startOfDay(for: date), to = calendar.startOfDay(for: now)
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    // "понеделник" / "Monday", …
    static func weekday(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.wide))
    }

    // "днес", "вчера", "утре", "във вторник", "в петък", or "на 3 декември"
    // when it is more than 6 days away. In English: "today", "on Friday", "on 3 December".
    static func onDay(_ date: Date, now: Date) -> String {
        let offset = -daysAgo(date, now: now)   // positive = in the future
        switch offset {
        case 0: return String(localized: "днес")
        case -1: return String(localized: "вчера")
        case 1: return String(localized: "утре")
        case -6...6:
            return inWeekday(weekday(date))
        default:
            let day = date.formatted(
                Date.FormatStyle(locale: locale, timeZone: timeZone).day().month(.wide))
            return String(localized: "на \(day)")
        }
    }

    // "в петък" or "във вторник" (English: "on Friday").
    // Bulgarian says "във" before a word that starts with "в" or "ф";
    // both keys are "on %@" in English.
    static func inWeekday(_ name: String) -> String {
        if name.hasPrefix("в") || name.hasPrefix("ф") {
            return String(localized: "във \(name)")
        }
        return String(localized: "в \(name)")
    }

    // "Измита днес", "Измита вчера", "Измита преди 3 дни"
    static func washedText(_ date: Date, now: Date) -> String {
        switch daysAgo(date, now: now) {
        case ...0: String(localized: "Измита днес")
        case 1: String(localized: "Измита вчера")
        // "%lld дни" has plural forms in the catalog
        case let days: String(localized: "Измита преди \(days) дни")
        }
    }

    // "1 ден", "4 дни" (the catalog picks the right plural form)
    static func days(_ count: Int) -> String {
        String(localized: "\(count) дни")
    }
}

extension DirtCause {
    // What happened, for the past: "Валя във вторник"
    func pastText(on day: Date, now: Date) -> String {
        let when = WashClock.onDay(day, now: now)
        switch self {
        case .rain: return String(localized: "Валя \(when)")
        case .snow: return String(localized: "Сняг и сол по пътищата \(when)")
        case .dust: return String(localized: "Прах от Сахара \(when)")
        case .wind: return String(localized: "Силен вятър \(when)")
        }
    }

    // Who will do it, for the future: "Дъждът в петък ще я изцапа"
    func futureText(on day: Date, now: Date) -> String {
        let when = WashClock.onDay(day, now: now)
        switch self {
        case .rain: return String(localized: "Дъждът \(when) ще я изцапа")
        case .snow: return String(localized: "Снегът и солта \(when) ще я изцапат")
        case .dust: return String(localized: "Прахът от Сахара \(when) ще я изцапа")
        case .wind: return String(localized: "Силният вятър \(when) ще я напраши")
        }
    }

    var symbol: String {
        switch self {
        case .rain: "cloud.rain"
        case .snow: "cloud.snow"
        case .dust: "sun.dust"
        case .wind: "wind"
        }
    }
}

extension Cleanliness.Prediction {
    // The main sentence, e.g. "Ще остане чиста до неделя"; nil = nothing to say
    func headline(now: Date) -> String? {
        switch self {
        case .noForecast:
            return nil
        case .alreadyDirty:
            return String(localized: "Време е за миене")
        case .cleanThroughForecast(let lastDay):
            let until = Self.untilText(lastDay, now: now)
            return String(localized: "Ще остане чиста поне до \(until)")
        case .cleanUntil(let lastCleanDay, _, _):
            if WashClock.daysAgo(lastCleanDay, now: now) > 0 {
                return String(localized: "Ще се изцапа още днес")   // the line is crossed today
            }
            let until = Self.untilText(lastCleanDay, now: now)
            return String(localized: "Ще остане чиста до \(until)")
        }
    }

    // A second line with the reason, e.g. "Дъждът в петък ще я изцапа"
    func detail(now: Date) -> String? {
        switch self {
        case .cleanUntil(_, let dirtyDay, let cause?):
            return cause.futureText(on: dirtyDay, now: now)
        case .cleanUntil:
            return String(localized: "После прахът от пътя ще си каже думата")
        case .cleanThroughForecast:
            return String(localized: "Не се очаква дъжд, сняг или прах")
        default:
            return nil
        }
    }

    var symbol: String {
        switch self {
        case .cleanUntil(_, _, let cause?): cause.symbol
        case .alreadyDirty: "drop.triangle"
        default: "calendar"
        }
    }

    // "до края на деня", "до утре", "до неделя"
    private static func untilText(_ day: Date, now: Date) -> String {
        switch -WashClock.daysAgo(day, now: now) {
        case 0: String(localized: "края на деня")
        case 1: String(localized: "утре")
        case 2...6: WashClock.weekday(day)
        default: day.formatted(Date.FormatStyle(locale: WashClock.locale,
                                                timeZone: WashClock.timeZone).day().month(.wide))
        }
    }
}
