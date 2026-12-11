// Compile outside Xcode (macOS or Linux):
// cp Tests/CoachProgressionEngineSmokeTests.swift /tmp/main.swift
// swiftc IndvidualProject-main/Services/CoachProgressionEngine.swift /tmp/main.swift -o /tmp/progression-check && /tmp/progression-check
import Foundation

var failures = 0
func check(_ condition: Bool, _ label: String) {
    if !condition { failures += 1; print("FAIL:", label) }
}

let t0 = Date(timeIntervalSince1970: 1_793_000_000)
func session(_ exercise: String, day: Int, _ sets: [(Double, Int)], id: UUID = UUID()) -> [CoachTrainingSet] {
    sets.map { CoachTrainingSet(exercise: exercise, date: t0.addingTimeInterval(Double(day) * 86_400),
                                sessionID: id, weight: $0.0, reps: $0.1) }
}
func suggest(_ exercise: String, _ sessions: [[CoachTrainingSet]], reps: String?, sets: Int = 3) -> CoachOverloadSuggestion {
    let history = CoachHistory.performances(from: sessions.flatMap { $0 })[CoachMath.key(exercise)] ?? []
    let plan = reps.map { CoachPrescription(exercise: exercise, sets: sets, repsText: $0) }
    return CoachProgressiveOverload.suggestion(exercise: exercise, history: history, prescription: plan)
}

// Rep ranges
check(CoachRepRange.parse("8-12") == CoachRepRange(min: 8, max: 12), "parse 8-12")
check(CoachRepRange.parse("10") == CoachRepRange(min: 10, max: 10), "parse 10")
check(CoachRepRange.parse("12–15 each side") == CoachRepRange(min: 12, max: 15), "parse en dash")
check(CoachRepRange.parse("30-45 sec") == nil, "timed: sec")
check(CoachRepRange.parse("20–30 min") == nil, "timed: min")
check(CoachRepRange.parse("45s") == nil, "timed: 45s")
check(CoachRepRange.parse("AMRAP") == nil, "no numbers")

// Double progression
var s = suggest("Dumbbell Bench Press", [session("Dumbbell Bench Press", day: 0, Array(repeating: (40, 12), count: 3))], reps: "8-12")
check(s.action == .increaseWeight && s.targetWeight == 42 && s.targetReps == 8, "top of range → +2 kg dumbbell")
s = suggest("Barbell Squats", [session("Barbell Squats", day: 0, Array(repeating: (100, 10), count: 3))], reps: "8-10")
check(s.action == .increaseWeight && s.targetWeight == 105 && s.targetReps == 8, "lower body +5%")
s = suggest("Overhead Press", [session("Overhead Press", day: 0, Array(repeating: (30, 12), count: 3))], reps: "8-12")
check(s.targetWeight == 32.5, "minimum 2.5 kg step")
s = suggest("Dumbbell Bench Press", [session("Dumbbell Bench Press", day: 0, [(40, 12), (40, 11), (40, 10)])], reps: "8-12")
check(s.action == .addReps && s.targetWeight == 40 && s.targetReps == 11, "add a rep")
s = suggest("Dumbbell Bench Press", [session("Dumbbell Bench Press", day: 0, [(40, 9), (40, 7), (40, 6)])], reps: "8-12")
check(s.action == .repeatTarget && s.targetWeight == 40 && s.targetReps == 8, "missed bottom of range")
s = suggest("Lat Pulldown", [session("Lat Pulldown", day: 0, [(50, 12), (50, 12)])], reps: "8-12")
check(s.action == .addReps && s.targetWeight == 50, "incomplete sets don't progress")
s = suggest("Lat Pulldown", [session("Lat Pulldown", day: 0, [(20, 10), (50, 12), (50, 12), (50, 12)])], reps: nil)
check(s.action == .increaseWeight && s.targetWeight == 52.5, "warm-up set ignored")

// Trends
s = suggest("Lat Pulldown", [0, 3, 7, 10].map { session("Lat Pulldown", day: $0, Array(repeating: (50, 10), count: 3)) }, reps: "8-12")
check(s.analysis.trend == .plateau && s.action == .deload && s.targetWeight == 45 && s.targetReps == 12, "plateau → reset")
s = suggest("Barbell Bench Press", [session("Barbell Bench Press", day: 0, Array(repeating: (60, 8), count: 3)),
                                    session("Barbell Bench Press", day: 3, Array(repeating: (62.5, 8), count: 3)),
                                    session("Barbell Bench Press", day: 7, Array(repeating: (57.5, 8), count: 3)),
                                    session("Barbell Bench Press", day: 10, Array(repeating: (57.5, 7), count: 3))], reps: "6-8")
check(s.analysis.trend == .declining && s.action == .deload && s.targetWeight == 52.5, "declining → deload")
s = suggest("Goblet Squats", [(0, 16.0), (4, 18.0), (8, 20.0)].map { session("Goblet Squats", day: $0.0, Array(repeating: ($0.1, 10), count: 3)) }, reps: "8-12")
check(s.analysis.trend == .improving && s.action == .addReps && s.targetReps == 11, "improving")
s = suggest("Push-ups", [session("Push-ups", day: 0, Array(repeating: (0, 15), count: 3))], reps: "8-15")
check(s.action == .progressVariation && s.targetWeight == nil && s.targetReps == 17, "bodyweight at top")
s = suggest("Leg Press", [], reps: "10-12")
check(s.action == .establishBaseline && s.targetWeight == nil && s.targetReps == nil, "new user baseline")
s = suggest("Leg Press", [session("Leg Press", day: 0, [(100, 0), (100, 0)])], reps: "8-12")
check(s.action == .establishBaseline, "unlogged sets ignored")

// Timed plan items are skipped
let timed = CoachProgressiveOverload.suggestions(history: [], prescriptions: [
    CoachPrescription(exercise: "Easy walk", sets: 1, repsText: "20–30 min"),
    CoachPrescription(exercise: "Plank", sets: 3, repsText: "30-45 sec"),
    CoachPrescription(exercise: "Push-ups", sets: 3, repsText: "8-15")], now: t0)
check(timed.map(\.exercise) == ["Push-ups"], "timed exercises skipped")

// Weekly report
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "UTC")!
calendar.firstWeekday = 2
let monday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 0))!
func day(_ n: Int) -> Date { monday.addingTimeInterval(Double(n) * 86_400 + 18 * 3600) }
var sets: [CoachTrainingSet] = []
var sessions: [CoachSessionSummary] = []
func log(_ n: Int, _ minutes: Int, _ items: [(String, Double, Int)]) {
    let id = UUID()
    sessions.append(CoachSessionSummary(id: id, date: day(n), durationSeconds: minutes * 60, completedSets: items.count))
    sets += items.map { CoachTrainingSet(exercise: $0.0, date: day(n), sessionID: id, weight: $0.1, reps: $0.2) }
}
log(-6, 50, Array(repeating: ("Bench", 60, 8), count: 3) + Array(repeating: ("Squat", 100, 5), count: 3))
log(-3, 40, Array(repeating: ("Bench", 60, 8), count: 3) + Array(repeating: ("Push-ups", 0, 12), count: 2) + Array(repeating: ("Row", 50, 10), count: 3))
log(0, 60, Array(repeating: ("Bench", 62.5, 8), count: 3) + Array(repeating: ("Squat", 100, 6), count: 3))
log(2, 45, [("Push-ups", 0, 15), ("Push-ups", 0, 13), ("Curl", 12, 10), ("Curl", 12, 10)])
log(4, 30, [])
log(7, 25, [("Bench", 70, 8)])
let facts = CoachWeeklyReportBuilder.build(weekContaining: day(3), sessions: sessions, sets: sets, plannedWorkouts: 4, calendar: calendar)
let volume = 62.5 * 24 + 100 * 18 + 12 * 20
let previous = 60.0 * 48 + 100 * 15 + 50 * 30
check(facts.workoutsCompleted == 3 && facts.plannedWorkouts == 4, "weekly workouts")
check(facts.totalSets == 10 && facts.totalReps == 90, "weekly sets/reps")
check(abs(facts.totalVolumeKg - volume) < 0.01 && abs(facts.previousWeekVolumeKg - previous) < 0.01, "weekly volume")
check(facts.totalMinutes == 135, "weekly minutes")
check(facts.volumeChangePercent == ((volume - previous) / previous * 1000).rounded() / 10, "volume change")
check(Set(facts.personalRecords.map { "\($0.exercise)/\($0.kind.rawValue)" }) ==
      ["Bench/heaviestWeight", "Push-ups/mostReps", "Squat/estimatedOneRepMax"], "personal records")
check(facts.firstTimeExercises == ["Curl"], "first-time exercises")
check(facts.sessionsWithoutSetData == 1, "session without set data")
let empty = CoachWeeklyReportBuilder.build(weekContaining: day(3), sessions: [], sets: [], plannedWorkouts: nil, calendar: calendar)
check(!empty.hasTrainingData && empty.volumeChangePercent == nil && empty.exercises.isEmpty, "new user: empty week")

print(failures == 0 ? "All progression engine checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
