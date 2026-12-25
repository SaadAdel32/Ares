// Tests for the numbers on the Steps History screen (AresTrackingInsights.swift).
// They need no Firebase, so they run outside Xcode on any Swift installation:
//
//   cp Tests/AresTrackingInsightsTests.swift /tmp/main.swift
//   swiftc IndvidualProject-main/AresAdditions/Tracking/AresTrackingModels.swift IndvidualProject-main/AresAdditions/Tracking/AresTrackingInsights.swift /tmp/main.swift -o /tmp/ares-insights-check && /tmp/ares-insights-check
import Foundation

var failures = 0
var passed = 0

func check(_ condition: Bool, _ name: String, line: Int = #line) {
    if condition {
        passed += 1
    } else {
        failures += 1
        print("FAIL line \(line): \(name)")
    }
}

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!

// MARK: Day keys back to dates

check(AresDayKey.date(from: "2026-12-25", calendar: utc) == utc.date(from: DateComponents(year: 2026, month: 12, day: 25)),
      "a day key gives midnight of that day")
check(AresDayKey.date(from: "2026-02-31", calendar: utc) == nil, "a day that doesn't exist is rejected")
check(AresDayKey.date(from: "today", calendar: utc) == nil, "text is rejected")
let keys = AresDayKey.lastDays(30, endingAt: utc.date(from: DateComponents(year: 2026, month: 12, day: 25))!, calendar: utc)
check(keys.count == 30 && keys.first == "2026-11-26" && keys.last == "2026-12-25", "30 days end today")
check(keys.allSatisfy { AresDayKey.make(for: AresDayKey.date(from: $0, calendar: utc)!, calendar: utc) == $0 },
      "every key survives a round trip")

// MARK: Typed numbers

check(AresNumberInput.wholeNumber("250") == 250, "plain number")
check(AresNumberInput.wholeNumber(" 1,250 ") == 1_250, "spaces and thousands separator")
check(AresNumberInput.wholeNumber("٢٥٠") == 250, "Arabic digits")
check(AresNumberInput.wholeNumber("") == nil, "empty text")
check(AresNumberInput.wholeNumber(",") == nil, "separator only")
check(AresNumberInput.wholeNumber("-5") == nil, "negative number")
check(AresNumberInput.wholeNumber("2.5") == nil, "decimal number")
check(AresNumberInput.wholeNumber("250ml") == nil, "letters")
check(AresNumberInput.wholeNumber(String(repeating: "9", count: 40)) == nil, "a huge number doesn't overflow")

// MARK: Step history

let steps = AresStepHistory(days: [("2026-12-23", 8_000), ("2026-12-24", 0), ("2026-12-25", 12_001)])
check(steps.total == 20_001, "total steps")
check(steps.roundedAverage == 6_667, "step average")
check(steps.bestDay?.dayKey == "2026-12-25" && steps.bestDay?.steps == 12_001, "best day")
check(steps.daysAtGoal(8_000) == 2, "a day exactly at the goal counts")
check(steps.steps(on: "2026-12-23") == 8_000, "steps on one day")
check(steps.steps(on: "2026-01-01") == nil, "a day outside the range has no value")
check(steps.replacing("2026-12-24", with: 500).days.map { $0.steps } == [8_000, 500, 12_001], "replacing one day")
check(steps.replacing("2026-01-01", with: 500) == steps, "replacing a day outside the range changes nothing")
check(AresStepHistory(days: [("2026-12-25", 0)]).bestDay == nil, "no best day when every day is 0")
check(AresStepHistory(days: []).roundedAverage == 0, "average of no steps is 0")

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
