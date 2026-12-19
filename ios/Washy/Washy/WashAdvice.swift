import Foundation

// "Защо не днес?": explains a day's score in one or two plain Bulgarian
// sentences, and says whether waiting for another day is worth it.
// Everything here is a pure function (same input -> same text, no UI),
// like a plain Python function, so it is easy to test and preview.

// The text for `day`, or nil when there is nothing to say.
// - week: the whole forecast (used to find a better upcoming day)
// - allowed: the weekdays the user washes on (from the settings)
func washAdvice(for day: DayScore, in week: [DayScore], allowed: WashWeekdays = .all,
                now: Date = .now) -> String? {
    let codes = Set(day.reasons.map(\.code))
    // "Today" is the real date, not the first forecast day: an old forecast saved
    // on the phone (shown offline) may start yesterday. The words ("утре") count from it.
    let today = DayScore.dateParser.string(from: now)
    let betterDay = WashAdviceHelper.bestLater(than: day, in: week, allowed: allowed)

    // 1) Too late for today: suggest the best day that is left.
    if codes.contains("too_late_today") {
        if let betterDay {
            let when = WashAdviceHelper.inWord(betterDay, today: today)
            return String(localized: "За днес вече е късно. Най-добре \(when) – \(betterDay.score).")
        }
        return String(localized: "За днес вече е късно, а по-нататък няма подходящ ден.")
    }

    // 2) A good day: say it plainly.
    if day.isWashable && day.score >= 75 {
        let name = WashAdviceHelper.capitalized(WashAdviceHelper.dayWord(day, today: today))
        if codes.contains("dry_ahead"), let clean = day.cleanDays, clean >= 2 {
            let dayWord = WashAdviceHelper.dayWord(day, today: today)
            let count = WashClock.days(clean)   // "3 дни" / "3 days" (plural handled there)
            // Two whole sentences (not "поне " glued in front), so every language can word them naturally.
            if day.cleanDaysIsMinimum {
                return String(localized: "Сухо поне \(count) напред – \(dayWord) е отличен ден за миене.")
            }
            return String(localized: "Сухо \(count) напред – \(dayWord) е отличен ден за миене.")
        }
        return String(localized: "\(name) е отличен ден за миене.")
    }

    // 3) Not good: name the 1-2 main problems.
    let problems = WashAdviceHelper.problems(of: day)
    var text = WashAdviceHelper.join(problems)
    if codes.contains("limited_forecast") && text.isEmpty {
        text = String(localized: "Прогнозата е кратка и не е сигурна.")
    }
    if text.isEmpty {
        // No known reasons and no data: nothing honest to say.
        guard day.isWashable else { return nil }
        text = String(localized: "Денят е само средно подходящ.")
    }

    // 4) Does waiting help? Only suggest a day that is clearly better.
    if let betterDay, betterDay.score >= day.score + 8 {
        let until = WashAdviceHelper.untilWord(betterDay, today: today)
        return String(localized: "\(text) Изчакай до \(until) – тогава е \(betterDay.score).")
    }
    if day.score < 50 {
        return String(localized: "\(text) Няма по-добър ден през седмицата.")
    }
    return String(localized: "\(text) Другите дни не са по-добри, така че можеш да миеш.")
}

// Small helpers, grouped in an enum so they don't clutter the global names.
// (An enum with no cases can't be created: it is just a named box of functions.)
enum WashAdviceHelper {
    // A calendar that counts days in Bulgarian time
    private static var calendar: Calendar { WashClock.calendar }

    // How many days `day` is after `today` (0 = the same day)
    private static func offset(_ day: DayScore, today: String) -> Int {
        guard let from = DayScore.dateParser.date(from: today), let to = day.day else { return 0 }
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    private static func weekdayName(_ day: DayScore) -> String {
        // The weekday name in the app's language (the system knows both Bulgarian and English)
        guard let date = day.day else { return "" }
        return WashClock.weekday(date)
    }

    // "днес", "утре", "вдругиден" or the weekday ("четвъртък")
    static func dayWord(_ day: DayScore, today: String) -> String {
        switch offset(day, today: today) {
        case 0: String(localized: "днес")
        case 1: String(localized: "утре")
        case 2: String(localized: "вдругиден")
        default: weekdayName(day)
        }
    }

    // "в четвъртък", "във вторник", "утре": for "Най-добре ..."
    static func inWord(_ day: DayScore, today: String) -> String {
        let word = dayWord(day, today: today)
        if offset(day, today: today) <= 2 { return word }
        return WashClock.inWeekday(word)
    }

    // "четвъртък", "утре": for "Изчакай до ..."
    static func untilWord(_ day: DayScore, today: String) -> String {
        dayWord(day, today: today)
    }

    // "утре" -> "Утре" (only the first letter; see also capitalizedFirst in HomeHero)
    static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    // The best washable day AFTER `day`, on an allowed weekday.
    // Ties go to the earlier day (max keeps the first one it saw).
    static func bestLater(than day: DayScore, in week: [DayScore], allowed: WashWeekdays) -> DayScore? {
        week.filter { candidate in
            guard candidate.date > day.date, candidate.isWashable, let date = candidate.day else { return false }
            return allowed.allows(weekday: calendar.component(.weekday, from: date))
        }
        .reduce(nil as DayScore?) { best, candidate in
            guard let best else { return candidate }
            return candidate.score > best.score ? candidate : best
        }
    }

    // Up to two short problem clauses, most important first.
    // Rain and expected mm are ONE problem (never two rain sentences).
    static func problems(of day: DayScore) -> [String] {
        func reason(_ code: String) -> Reason? { day.reasons.first { $0.code == code } }
        var result: [String] = []

        if let freezing = reason("freezing") {
            let degrees = whole(freezing.value)
            result.append(String(localized: "Навън е под нулата (\(degrees)°C)"))
        }
        if let snow = reason("snow_ahead") {
            let whenText = when(snow.daysAhead)
            result.append(String(localized: "Очаква се сняг \(whenText)"))
        }
        if let rain = reason("rain_risk") {
            let whenText = WashAdviceHelper.capitalized(when(rain.daysAhead))
            let chance = whole(rain.value)
            result.append(String(localized: "\(whenText) има \(chance)% шанс за валеж"))
        } else if let mm = reason("expected_precipitation_mm") {
            let amount = whole(mm.value)
            result.append(String(localized: "Очаква се валеж (около \(amount) мм)"))
        }
        if reason("salty_roads") != nil {
            result.append(String(localized: "Пътищата още са солени след сняг"))
        } else if reason("wet_roads") != nil {
            result.append(String(localized: "Пътищата още са мокри от валеж"))
        }
        if let dust = reason("dust") {
            let whenText = when(dust.daysAhead)
            result.append(String(localized: "Очаква се прах от Сахара \(whenText)"))
        }
        if let pollen = reason("pollen") {
            let whenText = when(pollen.daysAhead)
            result.append(String(localized: "Очаква се много прашец \(whenText) – лепне по колата"))
        }
        if let wind = reason("strong_wind") {
            let speed = whole(wind.value)
            result.append(String(localized: "Вятърът е силен (\(speed) км/ч)"))
        } else if let wind = reason("windy") {
            let speed = whole(wind.value)
            result.append(String(localized: "Ветровито е (\(speed) км/ч)"))
        }
        return Array(result.prefix(2))
    }

    // One clause: "X." Two clauses: "X, а y." (second starts lowercase)
    static func join(_ problems: [String]) -> String {
        switch problems.count {
        case 0: ""
        case 1: problems[0] + "."
        default:
            // "X, а y." (English: "X, and y."); the second clause starts lowercase
            String(localized: "\(problems[0]), а \(problems[1].prefix(1).lowercased() + problems[1].dropFirst()).")
        }
    }

    // daysAhead counts 24-hour blocks after the wash: 1 = the next 24 hours
    private static func when(_ daysAhead: Int?) -> String {
        switch daysAhead {
        case nil, 1: String(localized: "в следващите 24 часа")
        case let n?: String(localized: "в следващите \(n) дни")
        }
    }

    // 70.0 -> "70", nil -> "?"
    private static func whole(_ value: Double?) -> String {
        guard let value else { return "?" }
        return String(Int(value.rounded()))
    }
}
