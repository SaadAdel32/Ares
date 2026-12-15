// Sprint 3: progress charts data and Camera Coach auto-logging.
// Compile outside Xcode (macOS or Linux):
// cp Tests/CoachProgressSeriesSmokeTests.swift /tmp/main.swift
// swiftc IndvidualProject-main/Services/CoachProgressionEngine.swift IndvidualProject-main/Services/CoachRepCounter.swift \
//   IndvidualProject-main/Services/CoachProgressSeries.swift /tmp/main.swift -o /tmp/progress-check && /tmp/progress-check
import Foundation

var failures = 0
func check(_ condition: Bool, _ label: String) {
    if !condition { failures += 1; print("FAIL:", label) }
}
func close(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.05 } ?? false }

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Bahrain")!
calendar.firstWeekday = 1
let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12))!   // Wednesday
func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: now)! }
func session(_ exercise: String, _ offset: Int, _ sets: [(Double, Int)], id: UUID = UUID()) -> [CoachTrainingSet] {
    sets.map { CoachTrainingSet(exercise: exercise, date: day(offset), sessionID: id, weight: $0.0, reps: $0.1) }
}

// MARK: Strength series
var sets: [CoachTrainingSet] = []
sets += session("Barbell Bench Press", -21, [(60, 8), (60, 8), (60, 7)])     // e1RM 76.0
sets += session("Barbell Bench Press", -14, [(60, 10), (60, 9)])             // 80.0  PB
sets += session("barbell bench press ", -7, [(62.5, 8), (40, 15)])           // 79.2 (62.5 top) / 60 → best 79.17
sets += session("Push-ups", -10, [(0, 12), (0, 10)])
sets += session("Push-ups", -3, [(0, 15)])                                    // PB 15 reps
sets += session("Plank", -2, [(0, 0)])                                        // unlogged → ignored

let series = CoachProgressSeries.exercises(from: sets)
check(series.count == 2, "two exercises with data (unlogged ignored)")
check(series.first?.name == "Push-ups", "most recently trained first")
let bench = series.first { $0.key == CoachMath.key("Barbell Bench Press") }!
check(!bench.isBodyweight && bench.unit == "kg", "bench charted in kg")
check(bench.points.count == 3, "one point per session (names merged)")
check(close(bench.points[0].value, 76.0) && close(bench.points[1].value, 80.0), "e1RM values")
check(close(bench.points[2].value, 79.17), "best e1RM across the session's sets")
check(!bench.points[0].isPersonalBest && bench.points[1].isPersonalBest && !bench.points[2].isPersonalBest, "personal bests")
check(close(bench.best, 80) && close(bench.latest, 79.17), "best and latest")
check(close(bench.changeSinceStart, 4.17), "change since first session")
check(bench.name == "barbell bench press", "latest spelling, trimmed")

let push = series.first { $0.key == CoachMath.key("Push-ups") }!
check(push.isBodyweight && push.unit == "reps", "bodyweight charted in reps")
check(push.points.map(\.value) == [12, 15] && push.points[1].isPersonalBest, "best-set reps")

// Mixed: a bodyweight session never pulls a weighted chart down to reps.
var mixed = session("Pull-ups", -9, [(0, 8)])
mixed += session("Pull-ups", -2, [(10, 6)])
let pull = CoachProgressSeries.exercises(from: mixed).first!
check(!pull.isBodyweight && pull.points.count == 1 && close(pull.latest, 12.0), "weighted sessions only when mixed")

// Plateau shading matches the analyzer.
var flat: [CoachTrainingSet] = []
flat += session("Squat", -28, [(100, 5)])
flat += session("Squat", -21, [(110, 5)])
flat += session("Squat", -14, [(110, 5)])
flat += session("Squat", -7, [(110, 5)])
flat += session("Squat", 0, [(110, 5)])
let squat = CoachProgressSeries.exercises(from: flat).first!
check(squat.analysis.trend == .plateau, "plateau detected")
check(squat.plateauStart == day(-14), "plateau shaded from the last three flat sessions")
check(CoachProgressSeries.exercises(from: session("Squat", 0, [(100, 5)])).first?.plateauStart == nil, "no shading with one session")
check(CoachProgressSeries.exercises(from: []).isEmpty, "new user: no charts")

// MARK: Weekly volume
let weeks = CoachProgressSeries.weeklyVolume(from: sets, weeks: 4, now: now, calendar: calendar)
check(weeks.count == 4, "four weeks")
check(weeks.map(\.weekStart) == weeks.map(\.weekStart).sorted(), "oldest first")
check(weeks.last?.weekStart == calendar.dateInterval(of: .weekOfYear, for: now)!.start, "ends this week")
let total = sets.filter { $0.reps > 0 }.reduce(0.0) { $0 + $1.weight * Double($1.reps) }
check(close(weeks.reduce(0) { $0 + $1.volume }, total), "all volume inside the window is counted")
check(weeks.allSatisfy { $0.volume >= 0 }, "no negative weeks")
let empty = CoachProgressSeries.weeklyVolume(from: [], weeks: 12, now: now, calendar: calendar)
check(empty.count == 12 && empty.allSatisfy { $0.volume == 0 && $0.sessions == 0 }, "empty weeks shown as 0")
let old = CoachProgressSeries.weeklyVolume(from: session("Squat", -200, [(100, 5)]), weeks: 12, now: now, calendar: calendar)
check(old.allSatisfy { $0.volume == 0 }, "sessions older than the window are left out")
let thisWeek = CoachProgressSeries.weeklyVolume(from: session("Squat", 0, [(100, 5), (100, 5)]) + session("Squat", 0, [(50, 10)]),
                                                weeks: 1, now: now, calendar: calendar)
check(thisWeek.first?.volume == 1500 && thisWeek.first?.sets == 3 && thisWeek.first?.sessions == 2, "volume, sets and sessions")

// MARK: Camera auto-logging
var r = CoachCameraAutoLog.suggestedReps(total: 10, left: 5, right: 5, countsSidesIndependently: false, handMode: .single)
check(r.reps == 10 && !r.perArm, "two-sided exercise: total")
r = CoachCameraAutoLog.suggestedReps(total: 8, left: 3, right: 5, countsSidesIndependently: true, handMode: .single)
check(r.reps == 5 && r.perArm, "single-arm, both arms: per arm, higher side")
r = CoachCameraAutoLog.suggestedReps(total: 10, left: 10, right: 0, countsSidesIndependently: true, handMode: .single)
check(r.reps == 10 && !r.perArm, "single-arm, one arm only: total")
r = CoachCameraAutoLog.suggestedReps(total: 9, left: 9, right: 9, countsSidesIndependently: true, handMode: .both)
check(r.reps == 9 && !r.perArm, "both-arms mode: paired total")
r = CoachCameraAutoLog.suggestedReps(total: 0, left: 0, right: 0, countsSidesIndependently: true, handMode: .single)
check(r.reps == 0, "nothing counted")

check(CoachCameraAutoLog.nextOpenSet(totalSets: 4, completed: []) == 0, "first set")
check(CoachCameraAutoLog.nextOpenSet(totalSets: 4, completed: [0, 2]) == 1, "fills gaps in order")
check(CoachCameraAutoLog.nextOpenSet(totalSets: 3, completed: [0, 1, 2]) == nil, "all sets done")
check(CoachCameraAutoLog.nextOpenSet(totalSets: 0, completed: []) == nil, "no sets")

check(CoachCameraAutoLog.carriedWeight(forSet: 2, typed: [2: "62.5"]) == "62.5", "own weight kept")
check(CoachCameraAutoLog.carriedWeight(forSet: 2, typed: [0: "60", 1: " "]) == "60", "nearest earlier weight")
check(CoachCameraAutoLog.carriedWeight(forSet: 0, typed: [1: "60"]) == nil, "no earlier weight (bodyweight)")

print(failures == 0 ? "All progress and auto-log checks passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
