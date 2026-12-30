import Foundation

// Sprint 4 (Abdulaziz): which workout reminders to schedule. Pure functions,
// tested in Tests/CoachSprint4SmokeTests.swift. CoachReminderScheduler turns
// the result into local notifications.

nonisolated struct CoachReminderSettings: Codable, Equatable {
    var isEnabled = false
    /// Calendar weekdays: 1 = Sunday … 7 = Saturday. Sorted, no repeats.
    var weekdays: [Int] = []
    var hour = 18
    var minute = 0
    /// Next-morning reminder when a planned day passes without a workout.
    var catchUpEnabled = true
    var catchUpHour = 9

    /// Evenly spread training days for a plan with `count` days, starting Monday.
    static func suggestedWeekdays(forDays count: Int) -> [Int] {
        switch count {
        case ...0: return []
        case 1: return [2]                 // Mon
        case 2: return [2, 5]              // Mon, Thu
        case 3: return [2, 4, 6]           // Mon, Wed, Fri
        case 4: return [2, 3, 5, 6]        // Mon, Tue, Thu, Fri
        case 5: return [2, 3, 4, 5, 6]     // Mon–Fri
        case 6: return [2, 3, 4, 5, 6, 7]  // Mon–Sat
        default: return [1, 2, 3, 4, 5, 6, 7]
        }
    }

    /// Cleans values loaded from storage or edited in the UI.
    func normalized() -> CoachReminderSettings {
        var copy = self
        copy.weekdays = Array(Set(weekdays.filter { (1...7).contains($0) })).sorted()
        copy.hour = min(23, max(0, hour))
        copy.minute = min(59, max(0, minute))
        copy.catchUpHour = min(23, max(0, catchUpHour))
        return copy
    }
}

nonisolated struct CoachReminderRequest: Equatable {
    enum Kind: Equatable { case training, catchUp }
    let identifier: String
    let kind: Kind
    let title: String
    let body: String
    /// Training reminders repeat every week on this weekday.
    let weekday: Int?
    let hour: Int
    let minute: Int
    /// Catch-up reminders fire once, at this time.
    let fireDate: Date?
}

nonisolated enum CoachReminderPlanner {
    static let identifierPrefix = "ares.coach.reminder."
    /// How far ahead catch-up reminders are scheduled. The app reschedules on
    /// every launch and after every logged workout, so this only has to cover
    /// a gap in using the app.
    static let horizonDays = 14

    /// The plan day a training weekday stands for: the chosen weekdays are
    /// matched to the plan's days in order, starting again after the last day.
    static func dayName(forWeekday weekday: Int, weekdays: [Int], dayNames: [String]) -> String? {
        guard !dayNames.isEmpty, let position = weekdays.firstIndex(of: weekday) else { return nil }
        return dayNames[position % dayNames.count]
    }

    static func requests(settings rawSettings: CoachReminderSettings,
                         dayNames: [String],
                         exerciseCounts: [Int],
                         sessionDates: [Date],
                         timeText: String,
                         now: Date,
                         calendar: Calendar) -> [CoachReminderRequest] {
        let settings = rawSettings.normalized()
        guard settings.isEnabled, !settings.weekdays.isEmpty else { return [] }
        var result: [CoachReminderRequest] = []

        // 1. One repeating reminder per training weekday.
        for weekday in settings.weekdays {
            let name = dayName(forWeekday: weekday, weekdays: settings.weekdays, dayNames: dayNames)
            let position = settings.weekdays.firstIndex(of: weekday) ?? 0
            let count = exerciseCounts.isEmpty ? 0 : exerciseCounts[position % exerciseCounts.count]
            let title = name.map { CoachText.t("%@ at %@", CoachText.t($0), timeText) }
                ?? CoachText.t("Workout at %@", timeText)
            let body: String
            if name != nil, count > 0 {
                body = count == 1 ? CoachText.t("Today: 1 exercise. Tap to start.")
                                  : CoachText.t("Today: %@ exercises. Tap to start.", String(count))
            } else {
                body = CoachText.t("Training day. Tap to start.")
            }
            result.append(CoachReminderRequest(identifier: identifierPrefix + "training.\(weekday)",
                                               kind: .training, title: title, body: body,
                                               weekday: weekday, hour: settings.hour, minute: settings.minute,
                                               fireDate: nil))
        }

        // 2. Catch-up reminders for planned days that pass without a workout.
        guard settings.catchUpEnabled else { return result }
        let today = calendar.startOfDay(for: now)
        for offset in -1..<horizonDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            guard settings.weekdays.contains(weekday) else { continue }
            // The next day's own training reminder already covers it.
            guard !settings.weekdays.contains(calendar.component(.weekday, from: nextDay)) else { continue }
            guard let fire = calendar.date(bySettingHour: settings.catchUpHour, minute: 0, second: 0, of: nextDay),
                  fire > now else { continue }
            // Any workout from the start of the planned day until the reminder counts.
            guard !sessionDates.contains(where: { $0 >= day && $0 < fire }) else { continue }

            let name = dayName(forWeekday: weekday, weekdays: settings.weekdays, dayNames: dayNames)
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let stamp = String(format: "%04d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            result.append(CoachReminderRequest(
                identifier: identifierPrefix + "catchup.\(stamp)",
                kind: .catchUp,
                title: name.map { CoachText.t("Missed %@ yesterday?", CoachText.t($0)) }
                    ?? CoachText.t("Missed yesterday's workout?"),
                body: CoachText.t("Catch up today to stay on track."),
                weekday: nil, hour: settings.catchUpHour, minute: 0, fireDate: fire))
        }
        return result
    }

    /// The next `limit` times a reminder will appear, soonest first, for the
    /// preview in the reminders screen.
    static func upcoming(_ requests: [CoachReminderRequest], now: Date, calendar: Calendar,
                         limit: Int = 5) -> [CoachUpcomingReminder] {
        var items: [CoachUpcomingReminder] = []
        for request in requests {
            switch request.kind {
            case .catchUp:
                if let fire = request.fireDate, fire > now {
                    items.append(CoachUpcomingReminder(date: fire, request: request))
                }
            case .training:
                guard let weekday = request.weekday else { continue }
                let match = DateComponents(hour: request.hour, minute: request.minute, weekday: weekday)
                if let next = calendar.nextDate(after: now, matching: match, matchingPolicy: .nextTime) {
                    items.append(CoachUpcomingReminder(date: next, request: request))
                }
            }
        }
        return Array(items.sorted { $0.date < $1.date }.prefix(max(0, limit)))
    }
}

nonisolated struct CoachUpcomingReminder: Equatable, Identifiable {
    let date: Date
    let request: CoachReminderRequest
    var id: String { request.identifier }
}
