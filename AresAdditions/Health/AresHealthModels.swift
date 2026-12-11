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
        case .last30Days: return "Ares only reads activity from the past 30 days. Older Health data stays private."
        case .all: return "Ares can read your full Health history, so you can see and share all-time totals."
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
