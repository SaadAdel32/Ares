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
                Text("A notification arrives on your training days at the time you choose, naming that day's workout from your active plan.")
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
                    Text("Allow notifications for Ares in Settings to receive workout reminders.")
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
                                Text(Calendar.current.veryShortWeekdaySymbols[weekday - 1])
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .foregroundStyle(isOn ? AresPalette.onAccent : AresPalette.label)
                                    .background(isOn ? AresPalette.accent : AresPalette.cardInset, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Calendar.current.weekdaySymbols[weekday - 1])
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                    DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
                    if let plan = coach.active {
                        Button("Match my plan (\(plan.days.count) days)") {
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
                    Toggle("Remind me the next morning if I miss a day", isOn: binding(\.catchUpEnabled))
                } footer: {
                    Text("Sent at \(scheduler.timeText(hour: settings.catchUpHour, minute: 0)) the day after a planned workout, only if no workout was logged. It is skipped when the next day is a training day.")
                }

                if !scheduler.scheduled.isEmpty {
                    Section("Coming up") {
                        ForEach(CoachReminderPlanner.upcoming(scheduler.scheduled, now: Date(), calendar: .current)) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.request.title).font(.subheadline.weight(.semibold))
                                Text(item.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute()))
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Workout Reminders")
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
        guard !weekdays.isEmpty else { return "Choose at least one training day." }
        guard let plan = coach.active, !plan.days.isEmpty else {
            return "No active plan yet, so reminders won't name a workout."
        }
        let names = plan.days.map(\.name)
        let symbols = Calendar.current.shortWeekdaySymbols
        let lines = weekdays.compactMap { weekday -> String? in
            guard let name = CoachReminderPlanner.dayName(forWeekday: weekday, weekdays: weekdays, dayNames: names) else { return nil }
            return "\(symbols[weekday - 1]): \(name)"
        }
        return lines.joined(separator: " · ")
    }
}
