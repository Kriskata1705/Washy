import Foundation

// Dates in Sofia time and the Bulgarian sentences of "Измих колата":
// "Измита преди 3 дни", "Валя във вторник", "Ще остане чиста до неделя".

// MARK: - Dates and Bulgarian texts

// Sofia time and Bulgarian names, used by every date text of this feature
enum WashClock {
    static let timeZone = TimeZone(identifier: "Europe/Sofia")!
    static let locale = Locale(identifier: "bg_BG")
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        return calendar
    }()

    // Whole calendar days from `date` to `now`: 0 = today, 1 = yesterday
    static func daysAgo(_ date: Date, now: Date) -> Int {
        let from = calendar.startOfDay(for: date), to = calendar.startOfDay(for: now)
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    // "понеделник", "вторник", …
    static func weekday(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.wide))
    }

    // "днес", "вчера", "утре", "във вторник", "в петък", or "на 3 декември"
    // when it is more than 6 days away
    static func onDay(_ date: Date, now: Date) -> String {
        let offset = -daysAgo(date, now: now)   // positive = in the future
        switch offset {
        case 0: return "днес"
        case -1: return "вчера"
        case 1: return "утре"
        case -6...6:
            let name = weekday(date)
            // Bulgarian says "във" before a word that starts with "в" or "ф"
            return (name.hasPrefix("в") || name.hasPrefix("ф") ? "във " : "в ") + name
        default:
            return "на " + date.formatted(
                Date.FormatStyle(locale: locale, timeZone: timeZone).day().month(.wide))
        }
    }

    // "Измита днес", "Измита вчера", "Измита преди 3 дни"
    static func washedText(_ date: Date, now: Date) -> String {
        switch daysAgo(date, now: now) {
        case ...0: "Измита днес"
        case 1: "Измита вчера"
        case let days: "Измита преди \(days) дни"
        }
    }

    // "1 ден", "4 дни"
    static func days(_ count: Int) -> String {
        count == 1 ? "1 ден" : "\(count) дни"
    }
}

extension DirtCause {
    // What happened, for the past: "Валя във вторник"
    func pastText(on day: Date, now: Date) -> String {
        let when = WashClock.onDay(day, now: now)
        switch self {
        case .rain: return "Валя \(when)"
        case .snow: return "Сняг и сол по пътищата \(when)"
        case .dust: return "Прах от Сахара \(when)"
        case .wind: return "Силен вятър \(when)"
        }
    }

    // Who will do it, for the future: "Дъждът в петък ще я изцапа"
    func futureText(on day: Date, now: Date) -> String {
        let when = WashClock.onDay(day, now: now)
        switch self {
        case .rain: return "Дъждът \(when) ще я изцапа"
        case .snow: return "Снегът и солта \(when) ще я изцапат"
        case .dust: return "Прахът от Сахара \(when) ще я изцапа"
        case .wind: return "Силният вятър \(when) ще я напраши"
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
            return "Време е за миене"
        case .cleanThroughForecast(let lastDay):
            return "Ще остане чиста поне до \(Self.untilText(lastDay, now: now))"
        case .cleanUntil(let lastCleanDay, _, _):
            if WashClock.daysAgo(lastCleanDay, now: now) > 0 {
                return "Ще се изцапа още днес"   // the line is crossed today
            }
            return "Ще остане чиста до \(Self.untilText(lastCleanDay, now: now))"
        }
    }

    // A second line with the reason, e.g. "Дъждът в петък ще я изцапа"
    func detail(now: Date) -> String? {
        switch self {
        case .cleanUntil(_, let dirtyDay, let cause?):
            return cause.futureText(on: dirtyDay, now: now)
        case .cleanUntil:
            return "После прахът от пътя ще си каже думата"
        case .cleanThroughForecast:
            return "Не се очаква дъжд, сняг или прах"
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
        case 0: "края на деня"
        case 1: "утре"
        case 2...6: WashClock.weekday(day)
        default: day.formatted(Date.FormatStyle(locale: WashClock.locale,
                                                timeZone: WashClock.timeZone).day().month(.wide))
        }
    }
}
