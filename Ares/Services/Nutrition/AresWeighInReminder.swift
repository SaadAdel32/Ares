import Foundation
import UserNotifications

/// Sprint 4 – Saad: weekly weigh-in reminder.
///
/// A local notification (no server needed) repeats every week on the weekday
/// the member turned it on, at 8:00 AM. The Home screen also shows a
/// "Time to weigh in" card when the last weigh-in is 7 or more days old.
enum AresWeighInReminder {

    static let enabledKey = "ares.weighInReminder.enabled"
    private static let notificationID = "ares.weighInReminder"

    /// Days without a weigh-in before Home shows the reminder card.
    static let reminderAfterDays = 7

    /// Asks for permission if needed and schedules the weekly notification.
    /// Returns false when the member has not allowed notifications.
    @discardableResult
    static func enable(hour: Int = 8) async -> Bool {
        let center = UNUserNotificationCenter.current()

        let granted: Bool
        do {
            granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            granted = false
        }
        guard granted else {
            UserDefaults.standard.set(false, forKey: enabledKey)
            return false
        }

        let content = UNMutableNotificationContent()
        content.title = AresL10n.tr("Time to weigh in")
        content.body = AresL10n.tr("Log your weight in Ares to keep your progress chart up to date.")
        content.sound = .default

        var when = DateComponents()
        when.weekday = Calendar.current.component(.weekday, from: Date())
        when.hour = hour
        when.minute = 0

        let request = UNNotificationRequest(
            identifier: notificationID,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
        )

        center.removePendingNotificationRequests(withIdentifiers: [notificationID])
        do {
            try await center.add(request)
            UserDefaults.standard.set(true, forKey: enabledKey)
            return true
        } catch {
            print("Weigh-in reminder failed:", error.localizedDescription)
            UserDefaults.standard.set(false, forKey: enabledKey)
            return false
        }
    }

    static func disable() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [notificationID])
        UserDefaults.standard.set(false, forKey: enabledKey)
    }

    /// Whole days since the newest weigh-in, or nil when there is none.
    static func daysSinceLastWeighIn(_ entries: [WeightEntry]) -> Int? {
        guard let last = entries.map(\.date).max() else { return nil }
        let calendar = Calendar.current
        return calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: last),
            to: calendar.startOfDay(for: Date())
        ).day
    }
}

extension Notification.Name {
    /// Sprint 4: posted after a weigh-in is logged or deleted.
    static let aresWeightsChanged = Notification.Name("ares.weightsChanged")
}
