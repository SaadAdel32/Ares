// Tests for the water and step tracking logic (AresTrackingModels.swift).
// They need no Firebase, so they run outside Xcode on any Swift installation:
//
//   cp Tests/AresTrackingModelsTests.swift /tmp/main.swift
//   swiftc IndvidualProject-main/AresAdditions/Tracking/AresTrackingModels.swift /tmp/main.swift -o /tmp/ares-tracking-check && /tmp/ares-tracking-check
//
// The live Firestore side (AresTrackingService) is tested from the app:
// More > Developer > Database Test (Debug builds).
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

func throwsError(_ expected: AresTrackingError, _ body: () throws -> Void) -> Bool {
    do { try body(); return false } catch let error as AresTrackingError { return error == expected } catch { return false }
}

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!

func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
    utc.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
}

// MARK: Day keys

check(AresDayKey.make(for: date(2026, 3, 7), calendar: utc) == "2026-03-07", "day key is zero padded")
check(AresDayKey.make(for: date(2026, 12, 31, 23), calendar: utc) == "2026-12-31", "late evening stays on the same day")
check(AresDayKey.isValid("2026-03-07"), "valid day key")
check(!AresDayKey.isValid("2026-3-7"), "unpadded day key is rejected")
check(!AresDayKey.isValid("today"), "text day key is rejected")
check(AresDayKey.lastDays(3, endingAt: date(2026, 3, 1), calendar: utc) == ["2026-02-27", "2026-02-28", "2026-03-01"],
      "last days cross the month, oldest first")
check(AresDayKey.lastDays(0, endingAt: date(2026, 3, 1), calendar: utc).isEmpty, "zero days gives an empty list")
check("2026-02-28" < "2026-03-01", "day keys sort as strings")

// MARK: Water validation

check(!throwsError(.invalidWaterAmount) { try AresWaterLog.validate(amountMl: 250) }, "250 ml is accepted")
check(throwsError(.invalidWaterAmount) { try AresWaterLog.validate(amountMl: 0) }, "0 ml is rejected")
check(throwsError(.invalidWaterAmount) { try AresWaterLog.validate(amountMl: -100) }, "negative ml is rejected")
check(throwsError(.invalidWaterAmount) { try AresWaterLog.validate(amountMl: 5_001) }, "over 5,000 ml is rejected")
check(!throwsError(.invalidWaterAmount) { try AresWaterLog.validate(amountMl: 5_000) }, "exactly 5,000 ml is accepted")

// MARK: Water Firestore round trip

let log = AresWaterLog(id: "abc", userId: "u1", amountMl: 330, dayKey: "2026-03-07", loggedAt: date(2026, 3, 7))
check(AresWaterLog(id: "abc", data: log.firestoreData) == log, "water log survives a round trip")
var storedAsDouble = log.firestoreData
storedAsDouble["amountMl"] = 330.0
check(AresWaterLog(id: "abc", data: storedAsDouble)?.amountMl == 330, "amount stored as a Double is read")
storedAsDouble["amountMl"] = Int64(330)
check(AresWaterLog(id: "abc", data: storedAsDouble)?.amountMl == 330, "amount stored as an Int64 is read")
check(AresWaterLog(id: "x", data: ["userId": "u1", "dayKey": "2026-03-07"]) == nil, "log without amount is ignored")

// MARK: Water summary

let logs = [
    AresWaterLog(id: "1", userId: "u1", amountMl: 500, dayKey: "2026-03-07", loggedAt: date(2026, 3, 7, 8)),
    AresWaterLog(id: "2", userId: "u1", amountMl: 750, dayKey: "2026-03-07", loggedAt: date(2026, 3, 7, 13)),
    AresWaterLog(id: "3", userId: "u1", amountMl: 900, dayKey: "2026-03-06", loggedAt: date(2026, 3, 6, 9))
]
let summary = AresWaterSummary(dayKey: "2026-03-07", logs: logs, goalMl: 2_500)
check(summary.totalMl == 1_250, "total counts only that day")
check(summary.entries == 2, "entries counts only that day")
check(summary.remainingMl == 1_250, "remaining amount")
check(abs(summary.progress - 0.5) < 0.0001, "progress is half")
check(!summary.reachedGoal, "goal not reached yet")
let full = AresWaterSummary(dayKey: "2026-03-07", logs: logs + [
    AresWaterLog(id: "4", userId: "u1", amountMl: 2_000, dayKey: "2026-03-07", loggedAt: date(2026, 3, 7, 18))
], goalMl: 2_500)
check(full.reachedGoal && full.remainingMl == 0 && full.progress == 1, "over the goal is capped at 100%")
check(AresWaterSummary(dayKey: "2026-03-07", logs: [], goalMl: 0).progress == 0, "zero goal gives 0 progress")

// MARK: Steps validation

check(!throwsError(.invalidStepCount) { try AresStepEntry.validate(steps: 8_000, dayKey: "2026-03-07") }, "8,000 steps accepted")
check(!throwsError(.invalidStepCount) { try AresStepEntry.validate(steps: 0, dayKey: "2026-03-07") }, "0 steps accepted")
check(throwsError(.invalidStepCount) { try AresStepEntry.validate(steps: -1, dayKey: "2026-03-07") }, "negative steps rejected")
check(throwsError(.invalidStepCount) { try AresStepEntry.validate(steps: 200_001, dayKey: "2026-03-07") }, "too many steps rejected")
check(throwsError(.invalidDay) { try AresStepEntry.validate(steps: 100, dayKey: "07/03/2026") }, "bad day rejected")

// MARK: Steps record

let entry = AresStepEntry(userId: "u1", dayKey: "2026-03-07", steps: 7_500, goal: 10_000, updatedAt: date(2026, 3, 7))
check(entry.id == "u1_2026-03-07", "one document per member per day")
check(AresStepEntry(data: entry.firestoreData) == entry, "step entry survives a round trip")
check(abs(entry.progress - 0.75) < 0.0001, "step progress")
check(!entry.reachedGoal, "step goal not reached")
check(AresStepEntry(data: ["userId": "u1", "dayKey": "2026-03-07", "steps": 10]).map { $0.goal } == AresTrackingLimits.defaultStepGoal,
      "missing goal uses the default")

// MARK: Steps history

let history = AresStepHistory(
    dayKeys: ["2026-03-05", "2026-03-06", "2026-03-07"],
    entries: [
        AresStepEntry(userId: "u1", dayKey: "2026-03-05", steps: 4_000, goal: 10_000, updatedAt: date(2026, 3, 5)),
        AresStepEntry(userId: "u1", dayKey: "2026-03-07", steps: 11_000, goal: 10_000, updatedAt: date(2026, 3, 7)),
        AresStepEntry(userId: "u1", dayKey: "2026-02-01", steps: 99_999, goal: 10_000, updatedAt: date(2026, 2, 1))
    ]
)
check(history.days.map { $0.steps } == [4_000, 0, 11_000], "missing day counts as 0, old days are left out")
check(history.total == 15_000, "history total")
check(history.average == 5_000, "history average")
check(history.best == 11_000, "history best day")

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
