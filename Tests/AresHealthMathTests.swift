// Apple Health activity maths – Sprint 2 (Tariq Alyasi)
//
// Compile outside Xcode on a Mac with Xcode 26 (Swift 6.2) installed:
// cp Tests/AresHealthMathTests.swift /tmp/main.swift
// swiftc IndvidualProject-main/AresAdditions/Health/AresHealthModels.swift /tmp/main.swift -o /tmp/ares-health-check && /tmp/ares-health-check
import Foundation

// The app's real translator lives in Utilities/AresLanguage.swift (SwiftUI).
// This stub keeps the test independent of the UI layer.
nonisolated enum AresL10n {
    static func tr(_ text: String) -> String { text }
}

func expect(_ value: Bool, _ name: String) {
    guard value else { fatalError("FAILED: \(name)") }
    print("PASS: \(name)")
}

let calendar = Calendar.current
let today = calendar.startOfDay(for: Date())

func day(_ offset: Int, steps: Int, energy: Double = 0) -> AresDailyActivity {
    AresDailyActivity(date: calendar.date(byAdding: .day, value: offset, to: today)!,
                      steps: steps, activeEnergy: energy)
}

// Progress
expect(AresActivityMath.progress(4_000, goal: 8_000) == 0.5, "half way to goal")
expect(AresActivityMath.progress(12_000, goal: 8_000) == 1, "progress is capped at 100%")
expect(AresActivityMath.progress(500, goal: 0) == 0, "zero goal gives zero progress")
expect(AresActivityMath.progress(-10, goal: 8_000) == 0, "negative value gives zero progress")

// Step goal limits
expect(AresActivityMath.clampedStepGoal(100) == 2_000, "goal below range is raised")
expect(AresActivityMath.clampedStepGoal(99_999) == 30_000, "goal above range is lowered")
expect(AresActivityMath.clampedStepGoal(8_250) == 8_000, "goal snaps to 500-step boundary")

// Streaks
let week = [day(-6, steps: 2_000), day(-5, steps: 9_000), day(-4, steps: 9_500),
            day(-3, steps: 8_000), day(-2, steps: 10_000), day(-1, steps: 8_100), day(0, steps: 3_000)]
expect(AresActivityMath.streak(in: week, goal: 8_000) == 5, "today not finished: streak counts from yesterday")
var weekGoalToday = week
weekGoalToday[6].steps = 8_000
expect(AresActivityMath.streak(in: weekGoalToday, goal: 8_000) == 6, "today reaching goal extends streak")
var brokenYesterday = week
brokenYesterday[5].steps = 100
expect(AresActivityMath.streak(in: brokenYesterday, goal: 8_000) == 0, "missed yesterday resets streak")
expect(AresActivityMath.streak(in: week.shuffled(), goal: 8_000) == 5, "streak does not depend on input order")
expect(AresActivityMath.streak(in: [], goal: 8_000) == 0, "no days means no streak")

// Averages and best day
expect(AresActivityMath.averageSteps([day(0, steps: 1_000), day(-1, steps: 2_000)]) == 1_500, "average steps")
expect(AresActivityMath.averageSteps([]) == 0, "average of no days is zero")
expect(AresActivityMath.bestDay(week)?.steps == 10_000, "best day is the highest step count")
expect(AresActivityMath.bestDay([day(0, steps: 0)]) == nil, "no best day when every day is zero")

// Net calories (Meals minus Health)
expect(AresActivityMath.netCalories(eaten: 2_000, burned: 450.4) == 1_550, "net calories")
expect(AresActivityMath.netCalories(eaten: 0, burned: 300) == -300, "net calories can be negative")

// Filling missing days for the chart
let sparse = [day(-3, steps: 5_000), day(0, steps: 1_200)]
let filled = AresActivityMath.filledWeek(from: sparse, endingOn: Date())
expect(filled.count == 7, "chart always has 7 days")
expect(filled.first?.date == calendar.date(byAdding: .day, value: -6, to: today), "first day is 6 days ago")
expect(filled.last?.steps == 1_200 && filled[3].steps == 5_000, "known days keep their values")
expect(filled.filter { $0.steps == 0 }.count == 5, "missing days are zero")

// Summary helpers
let empty = AresHealthSummary(week: AresActivityMath.filledWeek(from: [], endingOn: Date()),
                              workouts: [], restingHeartRate: nil, updatedAt: Date())
expect(!empty.hasAnyData, "refused or empty Health access shows as no data")
expect(empty.today.steps == 0, "today exists even with no data")
let withHR = AresHealthSummary(week: empty.week, workouts: [], restingHeartRate: 58, updatedAt: Date())
expect(withHR.hasAnyData, "heart rate alone counts as data")

// Share draft
let draft = AresActivityMath.shareDraft(for: day(0, steps: 9_000, energy: 420), goal: 8_000, streak: 3)
expect(draft.contains("steps") && draft.contains("kcal"), "share draft lists steps and energy")
expect(draft.contains("Step goal reached"), "share draft celebrates reaching the goal")
expect(draft.contains("3-day step streak"), "share draft mentions the streak")
expect(!draft.contains("min exercise"), "share draft skips empty metrics")
expect(draft.count <= 500, "share draft fits the 500-character post limit")

// Sharing when today has no data yet: falls back to the last 7 days
let quietToday = AresHealthSummary(week: AresActivityMath.filledWeek(from: [day(-2, steps: 9_000, energy: 300), day(-1, steps: 6_000)], endingOn: Date()),
                                   workouts: [], restingHeartRate: nil, updatedAt: Date())
let weekDraft = AresActivityMath.shareDraft(for: quietToday, goal: 8_000)
expect(weekDraft.contains("last 7 days") && (weekDraft.contains("15,000") || weekDraft.contains("15000")), "week draft totals the steps")
expect(weekDraft.contains("1 of 7 days"), "week draft counts goal days")
let busyToday = AresHealthSummary(week: AresActivityMath.filledWeek(from: [day(0, steps: 4_000)], endingOn: Date()),
                                  workouts: [], restingHeartRate: nil, updatedAt: Date())
expect(AresActivityMath.shareDraft(for: busyToday, goal: 8_000).contains("Today's activity"), "today's draft is used when today has data")

// Choosing what to share: 30 days and all of it
let monthDays = AresActivityMath.filledWeek(from: [day(-20, steps: 10_000), day(-1, steps: 2_000)], endingOn: Date(), count: 30)
let monthDraft = AresActivityMath.periodShareDraft(AresPeriodActivity(period: .month, days: monthDays, workouts: 3), goal: 8_000, streak: 0)
expect(monthDraft.contains("last 30 days") && monthDraft.contains("1 of 30 days") && monthDraft.contains("3 workouts"), "30-day draft")
let allDays = AresActivityMath.filledWeek(from: [day(-1, steps: 4_000), day(0, steps: 6_000)], endingOn: Date(), count: 7)
let allDraft = AresActivityMath.periodShareDraft(AresPeriodActivity(period: .allTime, days: allDays, workouts: 0), goal: 5_000, streak: 0)
expect(allDraft.contains("All my activity") && (allDraft.contains("5,000") || allDraft.contains("5000")), "all-time average skips days before the first data")
expect(allDraft.contains("1 of 2 days"), "all-time goal days count only days since the first data")
expect(AresActivityMath.periodShareDraft(AresPeriodActivity(period: .today, days: [day(0, steps: 7_000)], workouts: 0), goal: 8_000, streak: 0).contains("Today's activity"), "today period uses today's draft")

// History window chosen on the Connect screen
let longAgo = calendar.date(byAdding: .year, value: -5, to: today)!
let start30 = AresActivityMath.readStart(for: .last30Days, now: Date(), earliest: longAgo)
expect(start30 == calendar.date(byAdding: .day, value: -29, to: today), "30-day window starts 29 days before today")
expect(AresActivityMath.readStart(for: .all, now: Date(), earliest: longAgo) == calendar.startOfDay(for: longAgo), "full history starts at the earliest Health date")
let recent = calendar.date(byAdding: .day, value: -3, to: today)!
expect(AresActivityMath.readStart(for: .last30Days, now: Date(), earliest: recent) == recent, "30-day window never starts before Health allows")
expect(!AresActivityMath.sharePeriods(for: .last30Days).contains(.allTime), "All is not offered with a 30-day window")
expect(AresActivityMath.sharePeriods(for: .all).contains(.allTime), "All is offered with full history")

// Sprint 3: step badges
let streakDays = [day(-5, steps: 9_000), day(-4, steps: 9_000), day(-3, steps: 2_000),
                  day(-2, steps: 9_000), day(-1, steps: 9_000), day(0, steps: 9_000)]
expect(AresBadgeMath.longestStreak(in: streakDays, goal: 8_000) == 3, "longest streak finds the best run")
expect(AresBadgeMath.longestStreak(in: [day(-3, steps: 9_000), day(-1, steps: 9_000)], goal: 8_000) == 1, "a missing day breaks a streak")
let lastMonth = calendar.date(byAdding: .day, value: -1, to: calendar.dateInterval(of: .month, for: Date())!.start)!
let monthDaysForBadge = [AresDailyActivity(date: lastMonth, steps: 50_000), day(0, steps: 12_000)]
expect(AresBadgeMath.monthSteps(in: monthDaysForBadge, now: Date()) == 12_000, "month steps count only this calendar month")
let badgeNow = Date()
let badges = AresBadgeMath.progress(days: streakDays, goal: 8_000, alreadyEarned: [:], now: badgeNow)
func badge(_ b: AresStepBadge, in list: [AresBadgeProgress]) -> AresBadgeProgress { list.first { $0.badge == b }! }
expect(badge(.firstGoal, in: badges).isEarned, "first goal is earned once the goal is reached")
expect(badge(.streak3, in: badges).isEarned && !badge(.streak7, in: badges).isEarned, "3-day streak earned, 7-day not yet")
expect(badge(.streak7, in: badges).current == 3, "7-day badge shows current best streak")
expect(!badge(.tenThousand, in: badges).isEarned && badge(.tenThousand, in: badges).current == 9_000, "10K badge tracks the best day")
let keptEarlier = AresBadgeMath.progress(days: [], goal: 8_000,
                                         alreadyEarned: [AresStepBadge.streak30.rawValue: longAgo], now: badgeNow)
expect(badge(.streak30, in: keptEarlier).earnedOn == longAgo, "earned badges stay earned when their days leave the window")
expect(AresBadgeMath.shareDraft(for: badge(.streak3, in: badges)).contains("3-Day Streak"), "badge share draft names the badge")

// Sprint 3: Home card metrics
expect(AresHomeMetric.decode(nil) == AresHomeMetric.defaults, "no saved choice uses the defaults")
expect(AresHomeMetric.decode("distance,steps") == [.steps, .distance], "saved choice is read in display order")
expect(AresHomeMetric.decode("unknown") == AresHomeMetric.defaults, "unknown values fall back to the defaults")
expect(AresHomeMetric.toggled(.steps, in: [.steps]) == [.steps], "the last metric can't be turned off")
expect(AresHomeMetric.toggled(.distance, in: [.steps]) == [.steps, .distance], "turning a metric on adds it in order")
expect(AresHomeMetric.encode([.netCalories, .steps]) == "steps,netCalories", "choice is saved in display order")

// Sprint 4: weekly summary
let fortnight = (0..<14).map { day(-$0, steps: $0 < 7 ? 11_000 : 10_000) }
let weekly = AresActivityMath.weeklySummary(days: fortnight, workouts: 3, now: Date(), comparisonAvailable: true)
expect(weekly.days.count == 7 && weekly.totalSteps == 77_000, "weekly summary covers the last 7 days")
expect(weekly.previousSteps == 70_000, "weekly summary totals the 7 days before")
expect(weekly.stepChangePercent == 10, "weekly change is 10% more steps")
expect(AresActivityMath.weeklyChangeText(weekly) == "10% more steps than the week before", "weekly change text")
expect(weekly.goalDays(goal: 10_500) == 7 && weekly.goalDays(goal: 12_000) == 0, "weekly goal days")
let noComparison = AresActivityMath.weeklySummary(days: fortnight, workouts: 0, now: Date(), comparisonAvailable: false)
expect(noComparison.previousSteps == nil && noComparison.stepChangePercent == nil, "no comparison outside the history window")
let quietWeek = AresActivityMath.weeklySummary(days: [day(-8, steps: 5_000)], workouts: 0, now: Date(), comparisonAvailable: true)
expect(quietWeek.stepChangePercent == -100, "a week with no steps is 100% fewer")
expect(AresActivityMath.weeklySummary(days: [], workouts: 0, now: Date(), comparisonAvailable: true).stepChangePercent == nil,
       "no change when the week before had no steps")
let weeklyDraft = AresActivityMath.weeklyShareDraft(weekly, goal: 10_500)
expect(weeklyDraft.contains("77,000") || weeklyDraft.contains("77000") || weeklyDraft.contains("77 000"), "weekly draft has the total")
expect(weeklyDraft.contains("3 workouts") && weeklyDraft.contains("7 of 7 days"), "weekly draft has workouts and goal days")
expect(weeklyDraft.count <= 500, "weekly draft fits in a post")

// Sprint 4: step goal reminder
let tenAM = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: today)!
let elevenPM = calendar.date(bySettingHour: 23, minute: 0, second: 0, of: today)!
let sevenAM = calendar.date(bySettingHour: 7, minute: 30, second: 0, of: today)!
expect(AresGoalReminderMath.shouldRemind(steps: 6_400, goal: 8_000, now: tenAM, lastReminder: nil), "reminder at 80% of the goal")
expect(!AresGoalReminderMath.shouldRemind(steps: 6_399, goal: 8_000, now: tenAM, lastReminder: nil), "no reminder below 80%")
expect(!AresGoalReminderMath.shouldRemind(steps: 8_000, goal: 8_000, now: tenAM, lastReminder: nil), "no reminder once the goal is reached")
expect(!AresGoalReminderMath.shouldRemind(steps: 7_000, goal: 8_000, now: elevenPM, lastReminder: nil), "no reminder at night")
expect(!AresGoalReminderMath.shouldRemind(steps: 7_000, goal: 8_000, now: sevenAM, lastReminder: nil), "no reminder before 8 AM")
expect(!AresGoalReminderMath.shouldRemind(steps: 7_000, goal: 8_000, now: tenAM, lastReminder: tenAM), "only one reminder a day")
let yesterdayReminder = calendar.date(byAdding: .day, value: -1, to: tenAM)!
expect(AresGoalReminderMath.shouldRemind(steps: 7_000, goal: 8_000, now: tenAM, lastReminder: yesterdayReminder), "a new day allows a new reminder")
expect(!AresGoalReminderMath.shouldRemind(steps: 100, goal: 0, now: tenAM, lastReminder: nil), "no reminder without a goal")
expect(AresGoalReminderMath.remainingSteps(steps: 6_500, goal: 8_000) == 1_500, "remaining steps")
expect(AresGoalReminderMath.remainingSteps(steps: 9_000, goal: 8_000) == 0, "remaining steps never negative")

print("All Apple Health maths tests passed.")
