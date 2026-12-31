import Foundation
import Combine
import UserNotifications

// Sprint 4 (Abdulaziz): workout reminders. Keeps the reminder settings and
// turns CoachReminderPlanner's list into local notifications. Reschedules when
// the settings change, when a workout is logged and when the active plan changes,
// so a missed-day reminder never fires after the member has trained.

@MainActor
final class CoachReminderScheduler: ObservableObject {
    static let shared = CoachReminderScheduler()

    @Published private(set) var settings: CoachReminderSettings
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// Requests currently scheduled (for the preview).
    @Published private(set) var scheduled: [CoachReminderRequest] = []

    private let storageKey = "coach.reminders"
    private let center = UNUserNotificationCenter.current()
    private let coach = CoachStore.shared
    private var cancellables: Set<AnyCancellable> = []
    private var refreshTask: Task<Void, Never>?

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(CoachReminderSettings.self, from: data) {
            settings = saved.normalized()
        } else {
            settings = CoachReminderSettings()
        }
        // @Published sends before the value changes, so wait a moment and read
        // the store afterwards; the delay also merges bursts of changes.
        Publishers.Merge3(coach.$sessions.map { _ in () },
                          coach.$plans.map { _ in () },
                          coach.$activeID.map { _ in () })
            .dropFirst(3)
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] in
                guard let self else { return }
                Task { await self.refresh() }
            }
            .store(in: &cancellables)
    }

    var isAuthorized: Bool {
        authorization == .authorized || authorization == .provisional || authorization == .ephemeral
    }

    /// Short status for the AI Coach screen, e.g. "Mon, Wed, Fri · 6:00 PM".
    var summary: String {
        guard settings.isEnabled, !settings.weekdays.isEmpty else { return CoachText.t("Off") }
        let symbols = CoachText.calendar.shortWeekdaySymbols
        let days = settings.weekdays.map { symbols[$0 - 1] }.joined(separator: ", ")
        return CoachText.t("%@ · %@", days, timeText(hour: settings.hour, minute: settings.minute))
    }

    func timeText(hour: Int, minute: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
        return CoachText.time(date)
    }

    /// Saves new settings. Turning reminders on asks for permission the first time.
    func update(_ newValue: CoachReminderSettings) async {
        var value = newValue.normalized()
        if value.isEnabled && value.weekdays.isEmpty {
            value.weekdays = CoachReminderSettings.suggestedWeekdays(forDays: coach.active?.days.count ?? 3)
        }
        settings = value
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        if value.isEnabled {
            await requestPermissionIfNeeded()
        }
        await refresh()
    }

    func refreshAuthorization() async {
        authorization = await center.notificationSettings().authorizationStatus
    }

    private func requestPermissionIfNeeded() async {
        await refreshAuthorization()
        guard authorization == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        await refreshAuthorization()
    }

    /// Replaces every Ares workout reminder with a fresh set. Calls run one
    /// after another, so a quick series of changes (for example scrolling the
    /// time picker) can never leave reminders from older settings behind.
    func refresh() async {
        let previous = refreshTask
        let task = Task { @MainActor in
            await previous?.value
            await performRefresh()
        }
        refreshTask = task
        await task.value
    }

    private func performRefresh() async {
        await refreshAuthorization()
        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { $0.hasPrefix(CoachReminderPlanner.identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ours)

        guard settings.isEnabled, isAuthorized else {
            scheduled = []
            return
        }
        let plan = coach.active
        let requests = CoachReminderPlanner.requests(
            settings: settings,
            dayNames: plan?.days.map(\.name) ?? [],
            exerciseCounts: plan?.days.map(\.exercises.count) ?? [],
            sessionDates: coach.sessions.map(\.date),
            timeText: timeText(hour: settings.hour, minute: settings.minute),
            now: Date(),
            calendar: .current)

        var added: [CoachReminderRequest] = []
        for request in requests {
            let content = UNMutableNotificationContent()
            content.title = request.title
            content.body = request.body
            content.sound = .default
            content.threadIdentifier = "ares.coach.reminders"

            let trigger: UNNotificationTrigger
            switch request.kind {
            case .training:
                guard let weekday = request.weekday else { continue }
                var match = DateComponents()
                match.weekday = weekday
                match.hour = request.hour
                match.minute = request.minute
                trigger = UNCalendarNotificationTrigger(dateMatching: match, repeats: true)
            case .catchUp:
                guard let fire = request.fireDate else { continue }
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            }
            do {
                try await center.add(UNNotificationRequest(identifier: request.identifier, content: content, trigger: trigger))
                added.append(request)
            } catch {
                continue
            }
        }
        scheduled = added
    }
}
