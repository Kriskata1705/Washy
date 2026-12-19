import Foundation

// "Защо не днес?": explains a day's score in one or two plain Bulgarian
// sentences, and says whether waiting for another day is worth it.
// Everything here is a pure function (same input -> same text, no UI),
// like a plain Python function, so it is easy to test and preview.

// The text for `day`, or nil when there is nothing to say.
// - week: the whole forecast (used to find a better upcoming day)
// - allowed: the weekdays the user washes on (from the settings)
func washAdvice(for day: DayScore, in week: [DayScore], allowed: WashWeekdays = .all) -> String? {
    let codes = Set(day.reasons.map(\.code))
    // "Today" is the first day of the forecast; all the words ("утре") count from it.
    let today = week.first?.date ?? day.date
    let betterDay = WashAdviceHelper.bestLater(than: day, in: week, allowed: allowed)

    // 1) Too late for today: suggest the best day that is left.
    if codes.contains("too_late_today") {
        if let betterDay {
            return "За днес вече е късно. Най-добре \(WashAdviceHelper.inWord(betterDay, today: today)) – \(betterDay.score)."
        }
        return "За днес вече е късно, а по-нататък няма подходящ ден."
    }

    // 2) A good day: say it plainly.
    if day.isWashable && day.score >= 75 {
        let name = WashAdviceHelper.capitalized(WashAdviceHelper.dayWord(day, today: today))
        if codes.contains("dry_ahead"), let clean = day.cleanDays, clean >= 2 {
            let atLeast = day.cleanDaysIsMinimum ? "поне " : ""
            return "Сухо \(atLeast)\(clean) дни напред – \(WashAdviceHelper.dayWord(day, today: today)) е отличен ден за миене."
        }
        return "\(name) е отличен ден за миене."
    }

    // 3) Not good: name the 1-2 main problems.
    let problems = WashAdviceHelper.problems(of: day)
    var text = WashAdviceHelper.join(problems)
    if codes.contains("limited_forecast") && text.isEmpty {
        text = "Прогнозата е кратка и не е сигурна."
    }
    if text.isEmpty {
        // No known reasons and no data: nothing honest to say.
        guard day.isWashable else { return nil }
        text = "Денят е само средно подходящ."
    }

    // 4) Does waiting help? Only suggest a day that is clearly better.
    if let betterDay, betterDay.score >= day.score + 8 {
        let until = WashAdviceHelper.untilWord(betterDay, today: today)
        return "\(text) Изчакай до \(until) – тогава е \(betterDay.score)."
    }
    if day.score < 50 {
        return "\(text) Няма по-добър ден през седмицата."
    }
    return "\(text) Другите дни не са по-добри, така че можеш да миеш."
}

// Small helpers, grouped in an enum so they don't clutter the global names.
// (An enum with no cases can't be created: it is just a named box of functions.)
enum WashAdviceHelper {
    // Bulgarian weekday names, indexed by Calendar weekday (1 = Sunday); index 0 is unused.
    private static let weekdayNames = ["", "неделя", "понеделник", "вторник", "сряда", "четвъртък", "петък", "събота"]

    // A calendar that counts days in Bulgarian time
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Sofia") ?? .current
        return calendar
    }()

    // How many days `day` is after `today` (0 = the same day)
    private static func offset(_ day: DayScore, today: String) -> Int {
        guard let from = DayScore.dateParser.date(from: today), let to = day.day else { return 0 }
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    private static func weekdayName(_ day: DayScore) -> String {
        guard let date = day.day else { return "" }
        return weekdayNames[calendar.component(.weekday, from: date)]
    }

    // "днес", "утре", "вдругиден" or the weekday ("четвъртък")
    static func dayWord(_ day: DayScore, today: String) -> String {
        switch offset(day, today: today) {
        case 0: "днес"
        case 1: "утре"
        case 2: "вдругиден"
        default: weekdayName(day)
        }
    }

    // "в четвъртък", "във вторник", "утре": for "Най-добре ..."
    static func inWord(_ day: DayScore, today: String) -> String {
        let word = dayWord(day, today: today)
        if offset(day, today: today) <= 2 { return word }
        return (word == "вторник" ? "във " : "в ") + word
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
            result.append("Навън е под нулата (\(whole(freezing.value))°C)")
        }
        if let snow = reason("snow_ahead") {
            result.append("Очаква се сняг \(when(snow.daysAhead))")
        }
        if let rain = reason("rain_risk") {
            result.append("\(WashAdviceHelper.capitalized(when(rain.daysAhead))) има \(whole(rain.value))% шанс за валеж")
        } else if let mm = reason("expected_precipitation_mm") {
            result.append("Очаква се валеж (около \(whole(mm.value)) мм)")
        }
        if reason("salty_roads") != nil {
            result.append("Пътищата още са солени след сняг")
        } else if reason("wet_roads") != nil {
            result.append("Пътищата още са мокри от валеж")
        }
        if let dust = reason("dust") {
            result.append("Очаква се прах от Сахара \(when(dust.daysAhead))")
        }
        if let pollen = reason("pollen") {
            result.append("Очаква се много прашец \(when(pollen.daysAhead)) – лепне по колата")
        }
        if let wind = reason("strong_wind") {
            result.append("Вятърът е силен (\(whole(wind.value)) км/ч)")
        } else if let wind = reason("windy") {
            result.append("Ветровито е (\(whole(wind.value)) км/ч)")
        }
        return Array(result.prefix(2))
    }

    // One clause: "X." Two clauses: "X, а y." (second starts lowercase)
    static func join(_ problems: [String]) -> String {
        switch problems.count {
        case 0: ""
        case 1: problems[0] + "."
        default: problems[0] + ", а " + problems[1].prefix(1).lowercased() + problems[1].dropFirst() + "."
        }
    }

    // daysAhead counts 24-hour blocks after the wash: 1 = the next 24 hours
    private static func when(_ daysAhead: Int?) -> String {
        switch daysAhead {
        case nil, 1: "в следващите 24 часа"
        case let n?: "в следващите \(n) дни"
        }
    }

    // 70.0 -> "70", nil -> "?"
    private static func whole(_ value: Double?) -> String {
        guard let value else { return "?" }
        return String(Int(value.rounded()))
    }
}
