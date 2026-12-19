import Foundation
import UserNotifications

// Local reminders: "Утре е чудесен ден за миене" and "Колата ти е мръсна".
//
// Everything happens on the phone: the app plans the notifications from the
// forecast it already has and hands them to iOS (UNUserNotificationCenter),
// which shows them at the right moment even when the app is closed.
// No server and no push (a free Apple developer account can't send push anyway).
//
// The file has two layers:
//   1. Pure planning (`plan...` functions): forecast + settings + "now" ->
//      a list of PlannedNotification. No clock, no iOS calls, so a small
//      script can check the rules (like testing a plain Python function).
//   2. A thin iOS layer (`requestAuthorization`, `reschedule`): reads the
//      settings, asks the planner, and talks to UNUserNotificationCenter.
//
// Call `reschedule` every time something changes (new forecast, a wash logged,
// a setting toggled): it throws away Washy's old reminders and plans new ones.

// One reminder the planner decided on.
struct PlannedNotification: Equatable {
    let id: String       // fixed per purpose, so planning again replaces, never duplicates
    let date: Date       // when iOS should show it
    let title: String
    let body: String
}

enum NotificationScheduler {
    // MARK: - Rules

    // Every Washy reminder id starts with this, so we can find and remove ours
    // without touching anything else (Python: id.startswith("washy."))
    static let idPrefix = "washy."
    static let goodDayPrefix = "washy.goodDay."   // + the date, e.g. "washy.goodDay.2026-12-20"
    static let dirtyID = "washy.dirty"
    static let hailPrefix = "washy.hail."         // + the date of the hail day

    // At most this many "good day" reminders at once, so we never spam
    static let maxGoodDays = 3
    // "Колата ти е мръсна" comes at this hour, Sofia time
    static let dirtyHour = 18

    // The notification settings, read once from UserDefaults.
    // A struct of plain values, so the planner never touches UserDefaults itself.
    struct Settings: Equatable {
        var notifyGoodDay = SettingsDefault.notifyGoodDay
        var goodDayHour = SettingsDefault.notifyGoodDayHour
        var minScore = SettingsDefault.notifyMinScore
        var notifyDirty = SettingsDefault.notifyDirty
        var weekdays = WashWeekdays(rawValue: SettingsDefault.washWeekdays) ?? .all

        // Reads every value, falling back to the default when the key was
        // never saved. Python: defaults.get(key, default)
        static func load(from defaults: UserDefaults = .standard) -> Settings {
            var settings = Settings()
            if let value = defaults.object(forKey: SettingsKey.notifyGoodDay) as? Bool { settings.notifyGoodDay = value }
            if let value = defaults.object(forKey: SettingsKey.notifyGoodDayHour) as? Int { settings.goodDayHour = value }
            if let value = defaults.object(forKey: SettingsKey.notifyMinScore) as? Int { settings.minScore = value }
            if let value = defaults.object(forKey: SettingsKey.notifyDirty) as? Bool { settings.notifyDirty = value }
            if let text = defaults.string(forKey: SettingsKey.washWeekdays),
               let weekdays = WashWeekdays(rawValue: text) {
                settings.weekdays = weekdays
            }
            return settings
        }
    }

    // What the planner needs to know about the car for "Колата ти е мръсна".
    struct DirtyInput {
        // The cleanliness forecast for the current wash (Cleanliness.predict)
        let prediction: Cleanliness.Prediction
        // True when the reminder for this wash was already shown: it comes only once
        let alreadyNotified: Bool
    }

    // MARK: - Pure planning

    // Everything Washy wants to show, given the forecast and the settings.
    // `dirty` is nil when the user has never logged a wash.
    static func plan(days: [DayScore], placeName: String?, settings: Settings,
                     dirty: DirtyInput?, now: Date) -> [PlannedNotification] {
        var result: [PlannedNotification] = []
        if settings.notifyGoodDay {
            result += planGoodDays(days: days, placeName: placeName, settings: settings, now: now)
        }
        // Hail warning: no setting of its own, it comes with either reminder type
        if settings.notifyGoodDay || settings.notifyDirty {
            result += planHail(days: days, settings: settings, now: now)
        }
        if settings.notifyDirty, let dirty,
           let reminder = planDirty(dirty, days: days, settings: settings, now: now) {
            result.append(reminder)
        }
        return result
    }

    // "Утре се очаква градушка": the evening before a day with a hail warning,
    // at the same hour as the good-day reminder. Only for tomorrow, because the
    // warning is only reliable a day ahead.
    static func planHail(days: [DayScore], settings: Settings, now: Date) -> [PlannedNotification] {
        let calendar = WashClock.calendar
        return days.compactMap { day -> PlannedNotification? in
            guard let warning = day.stormWarning, warning.isHail,
                  let midnight = day.day,
                  WashClock.daysAgo(midnight, now: now) == -1,   // exactly tomorrow
                  let dayBefore = calendar.date(byAdding: .day, value: -1, to: midnight),
                  let fireDate = calendar.date(bySettingHour: settings.goodDayHour, minute: 0,
                                               second: 0, of: dayBefore),
                  fireDate > now
            else { return nil }
            return PlannedNotification(
                id: hailPrefix + day.date, date: fireDate,
                title: String(localized: "Утре се очаква градушка"),
                body: String(localized: "Около \(String(format: "%02d:00", warning.hour)) — ако можеш, прибери колата на закрито."))
        }
    }

    // "Утре е чудесен ден за миене": one reminder the evening before each good day.
    // A good day is: not today, a trusted forecast (high/medium), washable,
    // a score of at least minScore, and a weekday the user washes on.
    static func planGoodDays(days: [DayScore], placeName: String?, settings: Settings,
                             now: Date) -> [PlannedNotification] {
        let calendar = WashClock.calendar
        let planned = days
            .sorted { $0.date < $1.date }   // "yyyy-MM-dd" sorts like dates
            .compactMap { day -> PlannedNotification? in
                guard let midnight = day.day,
                      WashClock.daysAgo(midnight, now: now) <= -1,   // tomorrow or later
                      day.confidence != .low,
                      day.isWashable,
                      day.score >= settings.minScore,
                      settings.weekdays.allows(weekday: calendar.component(.weekday, from: midnight)),
                      // The evening before, e.g. 19:00 the day before (Sofia time)
                      let dayBefore = calendar.date(byAdding: .day, value: -1, to: midnight),
                      let fireDate = calendar.date(bySettingHour: settings.goodDayHour, minute: 0,
                                                   second: 0, of: dayBefore),
                      fireDate > now   // that evening is already over: too late to remind
                else { return nil }
                return PlannedNotification(id: goodDayPrefix + day.date, date: fireDate,
                                           title: String(localized: "Утре е чудесен ден за миене"),
                                           body: goodDayBody(day, placeName: placeName))
            }
        // Python: planned[:maxGoodDays]
        return Array(planned.prefix(maxGoodDays))
    }

    // "Оценка 86 в Пловдив · най-добре в 10:00 · колата остава чиста 4 дни"
    static func goodDayBody(_ day: DayScore, placeName: String?) -> String {
        var parts: [String] = []
        if let placeName, !placeName.isEmpty {
            parts.append(String(localized: "Оценка \(day.score) в \(placeName)"))
        } else {
            parts.append(String(localized: "Оценка \(day.score)"))
        }
        if let hour = day.bestHour {
            // String(format:) works like Python's "%02d" % hour
            parts.append(String(localized: "най-добре в \(String(format: "%02d:00", hour))"))
        }
        if let cleanDays = day.cleanDays, cleanDays > 0 {
            let count = WashClock.days(cleanDays)
            if day.cleanDaysIsMinimum {
                parts.append(String(localized: "колата остава чиста поне \(count)"))
            } else {
                parts.append(String(localized: "колата остава чиста \(count)"))
            }
        }
        return parts.joined(separator: " · ")
    }

    // "Колата ти е мръсна": once per wash, at 18:00 on the day the prediction
    // says the car drops below the "clean" line (Cleanliness.cleanThreshold).
    static func planDirty(_ input: DirtyInput, days: [DayScore], settings: Settings,
                          now: Date) -> PlannedNotification? {
        guard !input.alreadyNotified else { return nil }
        let calendar = WashClock.calendar
        let today = calendar.startOfDay(for: now)

        let fireDate: Date?
        switch input.prediction {
        case .cleanUntil(_, let dirtyDay, _):
            // The day it gets dirty, 18:00. If that is already past (it gets dirty
            // late today), the next planning run sees "already dirty" and handles it.
            fireDate = calendar.date(bySettingHour: dirtyHour, minute: 0, second: 0, of: dirtyDay)
        case .alreadyDirty:
            // Dirty sooner than expected (e.g. rain nobody forecast): today at 18:00,
            // or tomorrow at 18:00 when today's 18:00 is gone
            let todayAt = calendar.date(bySettingHour: dirtyHour, minute: 0, second: 0, of: today)
            if let todayAt, todayAt > now {
                fireDate = todayAt
            } else {
                fireDate = calendar.date(byAdding: .day, value: 1, to: today)
                    .flatMap { calendar.date(bySettingHour: dirtyHour, minute: 0, second: 0, of: $0) }
            }
        case .cleanThroughForecast, .noForecast:
            fireDate = nil   // nothing to warn about (yet)
        }
        guard let fireDate, fireDate > now else { return nil }

        return PlannedNotification(id: dirtyID, date: fireDate,
                                   title: String(localized: "Колата ти е мръсна"),
                                   body: dirtyBody(days: days, settings: settings, fireDate: fireDate))
    }

    // "Колата вече е мръсна — следващият добър ден е събота"
    static func dirtyBody(days: [DayScore], settings: Settings, fireDate: Date) -> String {
        let calendar = WashClock.calendar
        // The first good day after the evening the reminder appears
        let nextGood = days
            .sorted { $0.date < $1.date }
            .first { day in
                guard let midnight = day.day else { return false }
                return WashClock.daysAgo(midnight, now: fireDate) <= -1
                    && day.confidence != .low
                    && day.isWashable
                    && day.score >= settings.minScore
                    && settings.weekdays.allows(weekday: calendar.component(.weekday, from: midnight))
            }
        guard let nextGood, let midnight = nextGood.day else {
            return String(localized: "Колата вече е мръсна — виж в Washy кога е най-добре да я измиеш")
        }
        let name = dayName(midnight, from: fireDate)
        return String(localized: "Колата вече е мръсна — следващият добър ден е \(name)")
    }

    // "утре", "събота", or "3 януари" when it is a week or more away
    static func dayName(_ day: Date, from moment: Date) -> String {
        switch -WashClock.daysAgo(day, now: moment) {
        case 1: String(localized: "утре")
        case 2...6: WashClock.weekday(day)
        default: day.formatted(Date.FormatStyle(locale: WashClock.locale,
                                                timeZone: WashClock.timeZone).day().month(.wide))
        }
    }

    // MARK: - iOS layer

    // Shows the system "Allow notifications?" dialog (only the first time;
    // later iOS just returns the earlier answer). Alerts and sounds, no badge.
    // `async` = the function waits for the user's answer without freezing the
    // screen, like `await` in Python's asyncio. `try?` turns an error into nil,
    // and `?? false` turns nil into "not allowed".
    static func requestAuthorization() async -> Bool {
        let granted = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])
        return granted ?? false
    }

    // Reschedules run one at a time, and only the newest one matters.
    // Without this, two quick calls (e.g. tapping a Stepper 75 -> 80) could mix
    // their steps at each `await` and leave old reminders behind.
    // Everything here runs on the main actor (the project's default), so these
    // two variables are only touched from one place at a time.
    private static var lastTicket = 0                  // number of the newest call
    private static var runningJob: Task<Void, Never>?  // the latest queued job

    // Removes Washy's pending reminders and plans them again from `days`.
    static func reschedule(days: [DayScore], placeName: String?) async {
        lastTicket += 1
        let ticket = lastTicket
        let previous = runningJob
        let job = Task {
            // Wait until the job before this one has fully finished
            await previous?.value
            // A newer call came in while we waited: skip, the newer one wins
            guard ticket == lastTicket else { return }
            await performReschedule(days: days, placeName: placeName)
        }
        runningJob = job
        await job.value
    }

    // The real work: read -> remove -> add. Only ever called from `reschedule`,
    // so two of these never overlap.
    private static func performReschedule(days: [DayScore], placeName: String?) async {
        let center = UNUserNotificationCenter.current()
        let permission = await center.notificationSettings()
        let allowed: Set<UNAuthorizationStatus> = [.authorized, .provisional]
        guard allowed.contains(permission.authorizationStatus) else { return }

        let now = Date.now
        let settings = Settings.load()
        let dirty = dirtyInput(days: days, now: now)

        // 1. Forget our old plan (other apps' or iOS's own requests stay)
        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ours)

        // 2. Hand the new plan to iOS
        let planned = plan(days: days, placeName: placeName, settings: settings, dirty: dirty, now: now)
        for notification in planned {
            try? await center.add(request(for: notification))
        }
        rememberDirtyReminder(planned.first { $0.id == dirtyID }, dirty: dirty)
    }

    // A UNNotificationRequest = what to show (content) + when (trigger) + id.
    private static func request(for notification: PlannedNotification) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default

        // A calendar trigger fires at a wall-clock moment: "20 December, 19:00".
        // We give it the Sofia calendar and time zone, so 19:00 means 19:00 in
        // Bulgaria even if the phone is set to another zone.
        var components = WashClock.calendar.dateComponents(
            [.year, .month, .day, .hour, .minute], from: notification.date)
        components.calendar = WashClock.calendar
        components.timeZone = WashClock.timeZone
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)

        return UNNotificationRequest(identifier: notification.id, content: content, trigger: trigger)
    }

    // MARK: - "Only once" memory for the dirty reminder

    // We save "wash id|fire time" of the dirty reminder we scheduled. If that time
    // is already past for the same wash, iOS has shown it: don't plan it again.
    // (A new wash has a new id, so it gets its own reminder.)
    private static let dirtyMemoryKey = "notificationDirtyReminder"

    private static func dirtyInput(days: [DayScore], now: Date) -> DirtyInput? {
        let log = WashTracker.shared.log
        guard let wash = log.lastWash else { return nil }   // no wash logged: nothing to say
        // "Паркирам в гараж" setting: weather dirt counts less (default false)
        let inGarage = UserDefaults.standard.object(forKey: SettingsKey.parksInGarage) as? Bool
            ?? SettingsDefault.parksInGarage
        // The same two calls the cleanliness card makes
        let report = Cleanliness.report(washedAt: wash.date, now: now, weather: log.weather,
                                        inGarage: inGarage)
        let prediction = Cleanliness.predict(percent: report.percent, now: now,
                                             forecast: WeatherHour.all(in: days),
                                             inGarage: inGarage)
        return DirtyInput(prediction: prediction,
                          alreadyNotified: dirtyReminderShown(washID: wash.id, now: now))
    }

    private static func dirtyReminderShown(washID: UUID, now: Date) -> Bool {
        guard let saved = UserDefaults.standard.string(forKey: dirtyMemoryKey) else { return false }
        // "abc|1766250000" -> ["abc", "1766250000"]  (Python: saved.split("|"))
        let parts = saved.split(separator: "|")
        guard parts.count == 2, let seconds = Double(parts[1]) else { return false }
        return parts[0] == washID.uuidString && Date(timeIntervalSince1970: seconds) <= now
    }

    private static func rememberDirtyReminder(_ reminder: PlannedNotification?, dirty: DirtyInput?) {
        let defaults = UserDefaults.standard
        if let reminder, let wash = WashTracker.shared.log.lastWash {
            defaults.set("\(wash.id.uuidString)|\(Int(reminder.date.timeIntervalSince1970))",
                         forKey: dirtyMemoryKey)
        } else if dirty?.alreadyNotified != true {
            // Nothing planned and nothing shown yet: forget any old plan
            defaults.removeObject(forKey: dirtyMemoryKey)
        }
    }
}
