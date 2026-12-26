import Foundation

// MARK: - Apple Health data used by Ares (Sprint 2 – Feature 11)
//
// These value types hold the activity Ares reads from Apple Health. They do not
// import HealthKit, so the maths below can be tested on its own (see
// Tests/AresHealthMathTests.swift). Nothing here is ever written to Firebase:
// Health data stays on the member's iPhone unless they choose to share a post.

/// One calendar day of activity.
nonisolated struct AresDailyActivity: Identifiable, Equatable, Sendable {
    /// Start of the day (midnight, device time zone).
    var date: Date
    var steps: Int = 0
    /// Active energy burned, in kilocalories.
    var activeEnergy: Double = 0
    /// Apple Exercise Time, in minutes.
    var exerciseMinutes: Double = 0
    /// Walking and running distance, in kilometres.
    var distanceKm: Double = 0

    var id: Date { date }

    var hasData: Bool {
        steps > 0 || activeEnergy > 0 || exerciseMinutes > 0 || distanceKm > 0
    }
}

/// A workout recorded in Apple Health (by Apple Watch, the Fitness app or another app).
nonisolated struct AresWorkoutSummary: Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var symbolName: String
    var start: Date
    var duration: TimeInterval
    var activeEnergy: Double?
    var distanceKm: Double?
}

/// Everything the Home card and the Activity Summary screen need.
nonisolated struct AresHealthSummary: Equatable, Sendable {
    /// Last 7 days, oldest first. The last element is today.
    var week: [AresDailyActivity]
    var workouts: [AresWorkoutSummary]
    var restingHeartRate: Double?
    var updatedAt: Date

    var today: AresDailyActivity {
        week.last ?? AresDailyActivity(date: Calendar.current.startOfDay(for: updatedAt))
    }

    /// False when Health returned nothing at all. This is what members see when
    /// they turned read access off, because iOS never tells apps that read
    /// access was refused (to protect privacy).
    var hasAnyData: Bool {
        week.contains(where: \.hasData) || !workouts.isEmpty || restingHeartRate != nil
    }
}

// MARK: - How much Health history Ares may read

/// Chosen on the Connect Apple Health screen before the iOS permission sheet.
/// Ares never reads Health data from before this window.
nonisolated enum AresHealthHistoryAccess: String, CaseIterable, Identifiable, Sendable {
    case last30Days, all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .last30Days: return "Last 30 days"
        case .all: return "All of my history"
        }
    }

    var detail: String {
        switch self {
        case .last30Days: return "Only the past 30 days. Older data stays private."
        case .all: return "Everything, for all-time totals."
        }
    }

    var symbol: String {
        switch self {
        case .last30Days: return "calendar"
        case .all: return "clock.arrow.circlepath"
        }
    }
}

// MARK: - Sharing to Community

/// How much activity a member chooses to share.
nonisolated enum AresSharePeriod: String, CaseIterable, Identifiable, Sendable {
    case today, week, month, allTime

    var id: String { rawValue }

    /// Short title for the segmented picker.
    var pickerTitle: String {
        switch self {
        case .today: return "Today"
        case .week: return "7 Days"
        case .month: return "30 Days"
        case .allTime: return "All"
        }
    }

    /// Title of the share button, naming exactly what will be posted.
    var buttonTitle: String {
        switch self {
        case .today: return "Share Today's Activity"
        case .week: return "Share Last 7 Days"
        case .month: return "Share Last 30 Days"
        case .allTime: return "Share All My Activity"
        }
    }

    /// First line of the post.
    var draftHeader: String {
        switch self {
        case .today: return "Today's activity from Apple Health:"
        case .week: return "My last 7 days from Apple Health:"
        case .month: return "My last 30 days from Apple Health:"
        case .allTime: return "All my activity in Apple Health:"
        }
    }
}

/// Daily activity for the chosen period, oldest first, plus its workout count.
nonisolated struct AresPeriodActivity: Equatable, Sendable {
    var period: AresSharePeriod
    var days: [AresDailyActivity]
    var workouts: Int
}

// MARK: - Activity maths

nonisolated enum AresActivityMath {

    static let defaultStepGoal = 8_000
    static let stepGoalRange = 2_000...30_000
    static let stepGoalStep = 500

    /// The earliest date Ares may read, given the member's history choice.
    /// `earliest` is the oldest date HealthKit allows any app to read.
    static func readStart(
        for access: AresHealthHistoryAccess,
        now: Date,
        earliest: Date,
        calendar: Calendar = .current
    ) -> Date {
        let earliestDay = calendar.startOfDay(for: earliest)
        switch access {
        case .all:
            return earliestDay
        case .last30Days:
            let today = calendar.startOfDay(for: now)
            let start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
            return max(start, earliestDay)
        }
    }

    /// The share choices that fit inside the history the member allowed.
    static func sharePeriods(for access: AresHealthHistoryAccess?) -> [AresSharePeriod] {
        access == .all ? AresSharePeriod.allCases : [.today, .week, .month]
    }

    /// Progress from 0 to 1. Returns 0 for a missing or non-positive goal.
    static func progress(_ value: Double, goal: Double) -> Double {
        guard goal > 0, value > 0 else { return 0 }
        return min(value / goal, 1)
    }

    /// Keeps a saved or typed goal inside the allowed range and on a 500-step boundary.
    static func clampedStepGoal(_ goal: Int) -> Int {
        let bounded = min(max(goal, stepGoalRange.lowerBound), stepGoalRange.upperBound)
        return (bounded / stepGoalStep) * stepGoalStep
    }

    /// Consecutive days, ending today, on which the step goal was met.
    /// If today's goal has not been reached yet, the streak counts back from
    /// yesterday so it does not reset to zero every morning.
    static func streak(in days: [AresDailyActivity], goal: Int) -> Int {
        guard goal > 0 else { return 0 }
        var remaining = days.sorted { $0.date < $1.date }
        if let last = remaining.last, last.steps < goal {
            remaining.removeLast()
        }
        var count = 0
        for day in remaining.reversed() {
            guard day.steps >= goal else { break }
            count += 1
        }
        return count
    }

    /// Average daily steps across the days that are passed in.
    static func averageSteps(_ days: [AresDailyActivity]) -> Int {
        guard !days.isEmpty else { return 0 }
        let total = days.reduce(0) { $0 + $1.steps }
        return Int((Double(total) / Double(days.count)).rounded())
    }

    /// The day with the most steps, or nil if every day has zero steps.
    static func bestDay(_ days: [AresDailyActivity]) -> AresDailyActivity? {
        guard let best = days.max(by: { $0.steps < $1.steps }), best.steps > 0 else { return nil }
        return best
    }

    /// Food eaten (from Meals) minus active energy burned (from Health).
    static func netCalories(eaten: Double, burned: Double) -> Int {
        Int((max(eaten, 0) - max(burned, 0)).rounded())
    }

    /// Fills in missing days with zeros so charts always show exactly `count` days,
    /// oldest first, ending on the day that contains `today`.
    static func filledWeek(
        from days: [AresDailyActivity],
        endingOn today: Date,
        count: Int = 7,
        calendar: Calendar = .current
    ) -> [AresDailyActivity] {
        let end = calendar.startOfDay(for: today)
        var byDay: [Date: AresDailyActivity] = [:]
        for day in days {
            byDay[calendar.startOfDay(for: day.date)] = day
        }
        return (0..<count).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: end) else { return nil }
            var day = byDay[date] ?? AresDailyActivity(date: date)
            day.date = date
            return day
        }
    }

    /// The draft for sharing: today's activity when there is any, otherwise a
    /// summary of the last 7 days, so the share button always has something to post.
    static func shareDraft(for summary: AresHealthSummary, goal: Int) -> String {
        let currentStreak = Self.streak(in: summary.week, goal: goal)
        if summary.today.hasData {
            return shareDraft(for: summary.today, goal: goal, streak: currentStreak)
        }
        return weekShareDraft(summary.week, workouts: summary.workouts.count, goal: goal, streak: currentStreak)
    }

    /// A summary of the last 7 days. Always under the 500-character post limit.
    static func weekShareDraft(_ days: [AresDailyActivity], workouts: Int, goal: Int, streak: Int) -> String {
        periodShareDraft(AresPeriodActivity(period: .week, days: days, workouts: workouts), goal: goal, streak: streak)
    }

    /// The draft for whichever period the member chose to share.
    /// Always under the 500-character post limit.
    static func periodShareDraft(_ activity: AresPeriodActivity, goal: Int, streak: Int) -> String {
        if activity.period == .today {
            let today = activity.days.last ?? AresDailyActivity(date: Calendar.current.startOfDay(for: Date()))
            return shareDraft(for: today, goal: goal, streak: streak)
        }
        // "All" starts from the first day that has any Health data, so the
        // average is not pulled down by years before the member had an iPhone.
        let days = activity.period == .allTime
            ? Array(activity.days.drop(while: { !$0.hasData }))
            : activity.days
        let totalSteps = days.reduce(0) { $0 + $1.steps }
        let energy = Int(days.reduce(0) { $0 + $1.activeEnergy }.rounded())
        let goalDays = goal > 0 ? days.filter { $0.steps >= goal }.count : 0

        var lines: [String] = [AresL10n.tr(activity.period.draftHeader)]
        lines.append("• " + String(format: AresL10n.tr("%@ steps in total"), totalSteps.formatted()))
        lines.append("• " + String(format: AresL10n.tr("%@ steps a day on average"), Self.averageSteps(days).formatted()))
        if energy > 0 {
            lines.append("• " + String(format: AresL10n.tr("%@ kcal active energy"), energy.formatted()))
        }
        if activity.workouts > 0 {
            lines.append("• " + String(format: AresL10n.tr("%@ workouts"), activity.workouts.formatted()))
        }
        if goalDays > 0 {
            lines.append(String(format: AresL10n.tr("Step goal reached on %@ of %@ days 🎯"),
                                goalDays.formatted(), days.count.formatted()))
        }
        if activity.period == .week, streak > 1 {
            lines.append(String(format: AresL10n.tr("%@-day step streak 🔥"), streak.formatted()))
        }
        return String(lines.joined(separator: "\n").prefix(500))
    }

    /// The draft used when a member shares today's activity to Community.
    /// Always under the 500-character post limit.
    static func shareDraft(for day: AresDailyActivity, goal: Int, streak: Int) -> String {
        var lines: [String] = []
        lines.append(AresL10n.tr("Today's activity from Apple Health:"))
        lines.append("• " + String(format: AresL10n.tr("%@ steps"), day.steps.formatted()))
        if day.activeEnergy > 0 {
            lines.append("• " + String(format: AresL10n.tr("%@ kcal active energy"), Int(day.activeEnergy.rounded()).formatted()))
        }
        if day.exerciseMinutes > 0 {
            lines.append("• " + String(format: AresL10n.tr("%@ min exercise"), Int(day.exerciseMinutes.rounded()).formatted()))
        }
        if day.distanceKm > 0 {
            lines.append("• " + String(format: AresL10n.tr("%@ km walked or run"), day.distanceKm.formatted(.number.precision(.fractionLength(1)))))
        }
        if goal > 0, day.steps >= goal {
            lines.append(AresL10n.tr("Step goal reached! 🎯"))
        }
        if streak > 1 {
            lines.append(String(format: AresL10n.tr("%@-day step streak 🔥"), streak.formatted()))
        }
        return String(lines.joined(separator: "\n").prefix(500))
    }
}

// MARK: - Sprint 3: Home card metrics

/// Metrics a member can choose to show on the Home dashboard's activity card.
nonisolated enum AresHomeMetric: String, CaseIterable, Identifiable, Sendable {
    case steps, activeEnergy, exercise, distance, restingHeartRate, netCalories, latestWorkout

    var id: String { rawValue }

    var title: String {
        switch self {
        case .steps: return "Steps and goal ring"
        case .activeEnergy: return "Active energy"
        case .exercise: return "Exercise minutes"
        case .distance: return "Walking + running distance"
        case .restingHeartRate: return "Resting heart rate"
        case .netCalories: return "Net calories"
        case .latestWorkout: return "Latest workout"
        }
    }

    var detail: String {
        switch self {
        case .steps: return "Today's steps against your daily goal."
        case .activeEnergy: return "Calories burned through activity today."
        case .exercise: return "Minutes of brisk activity today."
        case .distance: return "Kilometres walked or run today."
        case .restingHeartRate: return "Your latest resting heart rate."
        case .netCalories: return "Calories eaten in Meals minus active energy."
        case .latestWorkout: return "Your most recent workout this week."
        }
    }

    var symbol: String {
        switch self {
        case .steps: return "figure.walk"
        case .activeEnergy: return "flame.fill"
        case .exercise: return "figure.run"
        case .distance: return "map"
        case .restingHeartRate: return "heart.fill"
        case .netCalories: return "fork.knife"
        case .latestWorkout: return "figure.mixed.cardio"
        }
    }

    /// What the card showed in Sprint 2, used until the member chooses.
    static let defaults: [AresHomeMetric] = [.steps, .activeEnergy, .exercise, .netCalories]

    /// Reads a saved choice ("steps,distance"), in the fixed display order.
    /// Unknown or empty values fall back to the defaults.
    static func decode(_ saved: String?) -> [AresHomeMetric] {
        guard let saved, !saved.isEmpty else { return defaults }
        let chosen = Set(saved.split(separator: ",").compactMap { AresHomeMetric(rawValue: String($0)) })
        let ordered = allCases.filter { chosen.contains($0) }
        return ordered.isEmpty ? defaults : ordered
    }

    static func encode(_ metrics: [AresHomeMetric]) -> String {
        allCases.filter { metrics.contains($0) }.map(\.rawValue).joined(separator: ",")
    }

    /// Turns one metric on or off. The card always keeps at least one metric.
    static func toggled(_ metric: AresHomeMetric, in current: [AresHomeMetric]) -> [AresHomeMetric] {
        var chosen = Set(current)
        if chosen.contains(metric) {
            guard chosen.count > 1 else { return current }
            chosen.remove(metric)
        } else {
            chosen.insert(metric)
        }
        return allCases.filter { chosen.contains($0) }
    }
}

// MARK: - Sprint 3: Step badges (with Humood's Achievements tab)

/// Personal badges earned from Apple Health steps. They appear in the
/// Achievements tab next to the monthly challenge.
nonisolated enum AresStepBadge: String, CaseIterable, Identifiable, Sendable {
    case firstGoal, tenThousand, streak3, streak7, streak14, streak30, month100k

    var id: String { rawValue }

    var title: String {
        switch self {
        case .firstGoal: return "First Goal"
        case .tenThousand: return "10K Day"
        case .streak3: return "3-Day Streak"
        case .streak7: return "7-Day Streak"
        case .streak14: return "14-Day Streak"
        case .streak30: return "30-Day Streak"
        case .month100k: return "100K Month"
        }
    }

    var detail: String {
        switch self {
        case .firstGoal: return "Reach your daily step goal once."
        case .tenThousand: return "Walk 10,000 steps in one day."
        case .streak3: return "Reach your step goal 3 days in a row."
        case .streak7: return "Reach your step goal 7 days in a row."
        case .streak14: return "Reach your step goal 14 days in a row."
        case .streak30: return "Reach your step goal 30 days in a row."
        case .month100k: return "Walk 100,000 steps in one calendar month."
        }
    }

    var symbol: String {
        switch self {
        case .firstGoal: return "flag.checkered"
        case .tenThousand: return "figure.walk.motion"
        case .streak3, .streak7, .streak14, .streak30: return "flame.fill"
        case .month100k: return "calendar.badge.checkmark"
        }
    }

    /// The number the member has to reach.
    var target: Int {
        switch self {
        case .firstGoal: return 1
        case .tenThousand: return 10_000
        case .streak3: return 3
        case .streak7: return 7
        case .streak14: return 14
        case .streak30: return 30
        case .month100k: return 100_000
        }
    }

    /// Unit shown under the progress bar ("4 / 7 days").
    var unit: String {
        switch self {
        case .firstGoal: return "goal"
        case .tenThousand, .month100k: return "steps"
        case .streak3, .streak7, .streak14, .streak30: return "days"
        }
    }
}

/// Progress towards one badge. `earnedOn` is set once the badge has been earned
/// and stays set, even after the days that earned it leave the history window.
nonisolated struct AresBadgeProgress: Identifiable, Equatable, Sendable {
    var badge: AresStepBadge
    var current: Int
    var earnedOn: Date?

    var id: String { badge.rawValue }
    var isEarned: Bool { earnedOn != nil }
    var fraction: Double { isEarned ? 1 : min(Double(current) / Double(badge.target), 1) }
}

/// This calendar month's totals, used to fill in Humood's monthly challenges.
nonisolated struct AresMonthTotals: Equatable, Sendable {
    var steps: Int
    var distanceKm: Double
    var workouts: Int
}

nonisolated enum AresBadgeMath {

    /// Longest run of consecutive days (anywhere in the history) at or above the goal.
    static func longestStreak(in days: [AresDailyActivity], goal: Int, calendar: Calendar = .current) -> Int {
        guard goal > 0 else { return 0 }
        let sorted = days.sorted { $0.date < $1.date }
        var best = 0
        var run = 0
        var previous: Date?
        for day in sorted {
            let start = calendar.startOfDay(for: day.date)
            let followsPrevious = previous.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } == start
            if day.steps >= goal {
                run = followsPrevious ? run + 1 : 1
            } else {
                run = 0
            }
            best = max(best, run)
            previous = start
        }
        return best
    }

    /// Steps in the calendar month that contains `now`.
    static func monthSteps(in days: [AresDailyActivity], now: Date, calendar: Calendar = .current) -> Int {
        days.filter { calendar.isDate($0.date, equalTo: now, toGranularity: .month) }
            .reduce(0) { $0 + $1.steps }
    }

    /// Progress for every badge from day-by-day history. `alreadyEarned` keeps
    /// badges earned earlier; newly reached badges get `now` as their date.
    static func progress(
        days: [AresDailyActivity],
        goal: Int,
        alreadyEarned: [String: Date],
        now: Date,
        calendar: Calendar = .current
    ) -> [AresBadgeProgress] {
        let goalDays = goal > 0 ? days.filter { $0.steps >= goal }.count : 0
        let bestDay = days.map(\.steps).max() ?? 0
        let streak = longestStreak(in: days, goal: goal, calendar: calendar)
        let month = monthSteps(in: days, now: now, calendar: calendar)

        return AresStepBadge.allCases.map { badge in
            let current: Int
            switch badge {
            case .firstGoal: current = min(goalDays, 1)
            case .tenThousand: current = bestDay
            case .streak3, .streak7, .streak14, .streak30: current = streak
            case .month100k: current = month
            }
            let earned = alreadyEarned[badge.rawValue] ?? (current >= badge.target ? now : nil)
            return AresBadgeProgress(badge: badge, current: current, earnedOn: earned)
        }
    }

    /// The draft used when a member shares a badge to Community.
    static func shareDraft(for progress: AresBadgeProgress) -> String {
        var lines = [String(format: AresL10n.tr("I earned the %@ badge on Ares! 🏅"), AresL10n.tr(progress.badge.title))]
        lines.append(AresL10n.tr(progress.badge.detail))
        lines.append(AresL10n.tr("Tracked with Apple Health."))
        return String(lines.joined(separator: "\n").prefix(500))
    }
}

// MARK: - Sprint 4: weekly activity summary

/// The last 7 days (today included) compared with the 7 days before them.
nonisolated struct AresWeeklySummary: Equatable, Sendable {
    /// The last 7 days, oldest first. The last element is today.
    var days: [AresDailyActivity]
    /// Total steps in the 7 days before `days`, or nil when Ares may not read
    /// that far back (the member's history window or iOS limits).
    var previousSteps: Int?
    /// Workouts recorded in the last 7 days.
    var workouts: Int

    var totalSteps: Int { days.reduce(0) { $0 + $1.steps } }
    var averageSteps: Int { AresActivityMath.averageSteps(days) }
    var activeEnergy: Int { Int(days.reduce(0) { $0 + $1.activeEnergy }.rounded()) }
    var exerciseMinutes: Int { Int(days.reduce(0) { $0 + $1.exerciseMinutes }.rounded()) }
    var distanceKm: Double { days.reduce(0) { $0 + $1.distanceKm } }
    var bestDay: AresDailyActivity? { AresActivityMath.bestDay(days) }
    var firstDay: Date? { days.first?.date }
    var lastDay: Date? { days.last?.date }

    func goalDays(goal: Int) -> Int {
        goal > 0 ? days.filter { $0.steps >= goal }.count : 0
    }

    /// Change in total steps against the 7 days before, as a whole percentage
    /// (12 means 12% more, -8 means 8% fewer). Nil when there is nothing to
    /// compare with.
    var stepChangePercent: Int? {
        guard let previousSteps, previousSteps > 0 else { return nil }
        let change = (Double(totalSteps) - Double(previousSteps)) / Double(previousSteps) * 100
        return Int(change.rounded())
    }
}

extension AresActivityMath {

    /// Builds the weekly summary from up to 14 days of activity (any order,
    /// missing days count as zero). `comparisonAvailable` is false when the
    /// 7 days before this week fall outside what Ares may read.
    static func weeklySummary(
        days: [AresDailyActivity],
        workouts: Int,
        now: Date,
        comparisonAvailable: Bool,
        calendar: Calendar = .current
    ) -> AresWeeklySummary {
        let thisWeek = filledWeek(from: days, endingOn: now, count: 7, calendar: calendar)
        var previousSteps: Int?
        if comparisonAvailable,
           let previousEnd = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now)) {
            let previousWeek = filledWeek(from: days, endingOn: previousEnd, count: 7, calendar: calendar)
            previousSteps = previousWeek.reduce(0) { $0 + $1.steps }
        }
        return AresWeeklySummary(days: thisWeek, previousSteps: previousSteps, workouts: workouts)
    }

    /// "12% more steps than the week before", or nil when there is nothing to compare.
    static func weeklyChangeText(_ summary: AresWeeklySummary) -> String? {
        guard let change = summary.stepChangePercent else { return nil }
        if change > 0 {
            return String(format: AresL10n.tr("%@ more steps than the week before"), "\(change)%")
        }
        if change < 0 {
            return String(format: AresL10n.tr("%@ fewer steps than the week before"), "\(-change)%")
        }
        return AresL10n.tr("Same steps as the week before")
    }

    /// The post a member shares from the weekly summary. Always under the
    /// 500-character post limit.
    static func weeklyShareDraft(_ summary: AresWeeklySummary, goal: Int) -> String {
        var lines: [String] = []
        if let first = summary.firstDay, let last = summary.lastDay {
            let range = first.formatted(.dateTime.day().month(.abbreviated))
                + " – " + last.formatted(.dateTime.day().month(.abbreviated))
            lines.append(String(format: AresL10n.tr("My week in Apple Health (%@):"), range))
        } else {
            lines.append(AresL10n.tr("My last 7 days from Apple Health:"))
        }
        lines.append("• " + String(format: AresL10n.tr("%@ steps in total"), summary.totalSteps.formatted()))
        if let change = weeklyChangeText(summary) {
            lines.append("• " + change)
        }
        lines.append("• " + String(format: AresL10n.tr("%@ steps a day on average"), summary.averageSteps.formatted()))
        if summary.exerciseMinutes > 0 {
            lines.append("• " + String(format: AresL10n.tr("%@ min exercise"), summary.exerciseMinutes.formatted()))
        }
        if summary.distanceKm > 0 {
            lines.append("• " + String(format: AresL10n.tr("%@ km walked or run"),
                                       summary.distanceKm.formatted(.number.precision(.fractionLength(1)))))
        }
        if summary.activeEnergy > 0 {
            lines.append("• " + String(format: AresL10n.tr("%@ kcal active energy"), summary.activeEnergy.formatted()))
        }
        if summary.workouts > 0 {
            lines.append("• " + String(format: AresL10n.tr("%@ workouts"), summary.workouts.formatted()))
        }
        let goalDays = summary.goalDays(goal: goal)
        if goalDays > 0 {
            lines.append(String(format: AresL10n.tr("Step goal reached on %@ of %@ days 🎯"),
                                goalDays.formatted(), summary.days.count.formatted()))
        }
        if let best = summary.bestDay {
            lines.append(String(format: AresL10n.tr("Best day: %@ · %@ steps"),
                                best.date.formatted(.dateTime.weekday(.wide)), best.steps.formatted()))
        }
        return String(lines.joined(separator: "\n").prefix(500))
    }
}

// MARK: - Sprint 4: step goal reminder

/// When Ares sends the "almost at your goal" notification.
nonisolated enum AresGoalReminderMath {
    /// The reminder is sent once steps reach this share of the goal (80%).
    static let thresholdPercent = 80
    /// Reminders are only sent from 8:00 until 21:59, never at night.
    static let earliestHour = 8
    static let latestHour = 21

    /// True when the member is close to, but not yet at, their goal, it is
    /// daytime, and no reminder was sent yet today.
    static func shouldRemind(
        steps: Int,
        goal: Int,
        now: Date,
        lastReminder: Date?,
        calendar: Calendar = .current
    ) -> Bool {
        guard goal > 0, steps < goal, steps * 100 >= goal * thresholdPercent else { return false }
        let hour = calendar.component(.hour, from: now)
        guard hour >= earliestHour, hour <= latestHour else { return false }
        if let lastReminder, calendar.isDate(lastReminder, inSameDayAs: now) { return false }
        return true
    }

    /// Steps still needed to reach the goal (never negative).
    static func remainingSteps(steps: Int, goal: Int) -> Int {
        max(goal - steps, 0)
    }
}
