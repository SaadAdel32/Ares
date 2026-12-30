import SwiftUI
import UIKit

// Sprint 4 (Abdulaziz): workout reminders settings, under AI Coach → Smart coaching.

struct WorkoutRemindersView: View {
    @ObservedObject private var scheduler = CoachReminderScheduler.shared
    @ObservedObject private var coach = CoachStore.shared
    @Environment(\.scenePhase) private var scenePhase

    /// Weekdays in the order the phone's calendar shows them.
    private var orderedWeekdays: [Int] {
        let first = Calendar.current.firstWeekday
        return (0..<7).map { ((first - 1 + $0) % 7) + 1 }
    }

    var body: some View {
        let settings = scheduler.settings
        Form {
            Section {
                Toggle(isOn: binding(\.isEnabled)) {
                    Label("Remind me to train", systemImage: "bell.badge")
                }
            } footer: {
                Text("Get a nudge on your training days.")
            }

            if settings.isEnabled && !scheduler.isAuthorized && scheduler.authorization != .notDetermined {
                Section {
                    Label("Notifications are turned off for Ares.", systemImage: "bell.slash")
                        .foregroundStyle(AresPalette.destructive)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                } footer: {
                    Text("Turn on notifications for Ares in Settings.")
                }
            }

            if settings.isEnabled {
                Section {
                    HStack(spacing: 6) {
                        ForEach(orderedWeekdays, id: \.self) { weekday in
                            let isOn = settings.weekdays.contains(weekday)
                            Button {
                                toggleWeekday(weekday)
                            } label: {
                                Text(CoachText.calendar.veryShortWeekdaySymbols[weekday - 1])
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .foregroundStyle(isOn ? AresPalette.onAccent : AresPalette.label)
                                    .background(isOn ? AresPalette.accent : AresPalette.cardInset, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(CoachText.calendar.weekdaySymbols[weekday - 1])
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                    DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
                    if let plan = coach.active {
                        Button(CoachText.t("Match my plan (%@ days)", String(plan.days.count))) {
                            var next = settings
                            next.weekdays = CoachReminderSettings.suggestedWeekdays(forDays: plan.days.count)
                            apply(next)
                        }
                    }
                } header: {
                    Text("Training days")
                } footer: {
                    Text(plannedDaysText(settings))
                }

                Section {
                    Toggle("Nudge me if I miss a day", isOn: binding(\.catchUpEnabled))
                } footer: {
                    Text(CoachText.t("Next morning at %@, only if you didn't train.", scheduler.timeText(hour: settings.catchUpHour, minute: 0)))
                }

                if !scheduler.scheduled.isEmpty {
                    Section("Coming up") {
                        ForEach(CoachReminderPlanner.upcoming(scheduler.scheduled, now: Date(), calendar: .current)) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.request.title).font(.subheadline.weight(.semibold))
                                Text(CoachText.weekdayTime(item.date))
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .task { await scheduler.refresh() }
        .onChange(of: scenePhase) { _, phase in
            // Back from Settings after allowing notifications.
            if phase == .active { Task { await scheduler.refresh() } }
        }
    }

    private func apply(_ next: CoachReminderSettings) {
        Task { await scheduler.update(next) }
    }

    private func binding(_ path: WritableKeyPath<CoachReminderSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { scheduler.settings[keyPath: path] },
            set: { value in
                var next = scheduler.settings
                next[keyPath: path] = value
                apply(next)
            }
        )
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: scheduler.settings.hour, minute: scheduler.settings.minute,
                                      second: 0, of: Date()) ?? Date()
            },
            set: { date in
                var next = scheduler.settings
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                next.hour = parts.hour ?? next.hour
                next.minute = parts.minute ?? next.minute
                apply(next)
            }
        )
    }

    private func toggleWeekday(_ weekday: Int) {
        var next = scheduler.settings
        if let index = next.weekdays.firstIndex(of: weekday) {
            next.weekdays.remove(at: index)
        } else {
            next.weekdays.append(weekday)
        }
        apply(next)
    }

    private func plannedDaysText(_ settings: CoachReminderSettings) -> String {
        let weekdays = settings.normalized().weekdays
        guard !weekdays.isEmpty else { return CoachText.t("Pick at least one day.") }
        guard let plan = coach.active, !plan.days.isEmpty else {
            return CoachText.t("No plan yet.")
        }
        let names = plan.days.map(\.name)
        let symbols = CoachText.calendar.shortWeekdaySymbols
        let lines = weekdays.compactMap { weekday -> String? in
            guard let name = CoachReminderPlanner.dayName(forWeekday: weekday, weekdays: weekdays, dayNames: names) else { return nil }
            return CoachText.t("%@: %@", symbols[weekday - 1], CoachText.t(name))
        }
        return lines.joined(separator: " · ")
    }
}
