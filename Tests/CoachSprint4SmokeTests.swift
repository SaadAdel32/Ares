// Sprint 4: custom plan rules, workout reminders and personal-best sharing.
// Compile outside Xcode (macOS or Linux):
// cp Tests/CoachSprint4SmokeTests.swift /tmp/main.swift
// swiftc IndvidualProject-main/Services/CoachProgressionEngine.swift IndvidualProject-main/Services/CoachRepCounter.swift \
//   IndvidualProject-main/Services/CoachProgressSeries.swift IndvidualProject-main/Services/CoachPlanRules.swift \
//   IndvidualProject-main/Services/CoachReminderPlanner.swift IndvidualProject-main/Services/CoachPersonalBestShare.swift \
//   IndvidualProject-main/Services/CoachText.swift /tmp/main.swift -o /tmp/sprint4-check && /tmp/sprint4-check
import Foundation

var failures = 0
func check(_ condition: Bool, _ label: String) {
    if !condition { failures += 1; print("FAIL:", label) }
}

// MARK: - Custom plan rules
func ex(_ name: String, _ sets: Int = 3, _ reps: String = "8-12") -> CoachPlanDraftExercise {
    CoachPlanDraftExercise(name: name, sets: sets, reps: reps)
}
let goodDay = CoachPlanDraftDay(name: "Push", exercises: [ex("Barbell Bench Press"), ex("Plank", 3, "30-45 sec")])
check(CoachPlanRules.problems(title: "My plan", days: [goodDay]).isEmpty, "valid plan has no problems")
check(CoachPlanRules.problems(title: "   ", days: [goodDay]) == ["Give your plan a name."], "blank name")
check(CoachPlanRules.problems(title: String(repeating: "a", count: 61), days: [goodDay]).count == 1, "name too long")
check(CoachPlanRules.problems(title: "P", days: []) == ["Add at least one day."], "no days")
check(CoachPlanRules.problems(title: "P", days: Array(repeating: goodDay, count: 8)).contains("A plan can have up to 7 days."), "too many days")
check(CoachPlanRules.problems(title: "P", days: [goodDay, CoachPlanDraftDay(name: "Legs", exercises: [])]) == ["Day 2 has no exercises."], "empty day")
check(CoachPlanRules.problems(title: "P", days: [CoachPlanDraftDay(name: " ", exercises: [ex("Squat")])]) == ["Day 1 needs a name."], "unnamed day")
let badExercises = CoachPlanRules.problems(title: "P", days: [CoachPlanDraftDay(name: "A", exercises: [ex(""), ex("Row", 0), ex("Curl", 3, " ")])])
check(badExercises == ["Day 1, exercise 1 needs a name.", "Day 1, exercise 2: sets must be 1 to 12.", "Curl: add reps (like 8-12)."], "exercise problems in order")
check(CoachPlanRules.problems(title: "P", days: [CoachPlanDraftDay(name: "A", exercises: Array(repeating: ex("Row"), count: 16))]) == ["Day 1 has more than 15 exercises."], "too many exercises")

// Next workout on the AI Coach home: the day after the most recent one done.
check(CoachPlanRules.nextDayIndex(dayNames: [], recentSessionDayNames: ["Push"]) == nil, "no plan: no next day")
check(CoachPlanRules.nextDayIndex(dayNames: ["Push", "Pull", "Legs"], recentSessionDayNames: []) == 0, "nothing done yet: day 1")
check(CoachPlanRules.nextDayIndex(dayNames: ["Push", "Pull", "Legs"], recentSessionDayNames: ["Pull", "Push"]) == 2, "after Pull comes Legs")
check(CoachPlanRules.nextDayIndex(dayNames: ["Push", "Pull", "Legs"], recentSessionDayNames: ["Legs"]) == 0, "wraps to day 1")
check(CoachPlanRules.nextDayIndex(dayNames: ["Push", "Pull"], recentSessionDayNames: ["Old day", "Push"]) == 1, "skips days from other plans")

// CoachText fills %@ in order, %1$@ by position and keeps %%.
check(CoachText.fill("%@ of %@", ["2", "3"]) == "2 of 3", "fill in order")
check(CoachText.fill("%2$@ then %1$@", ["a", "b"]) == "b then a", "fill by position")
check(CoachText.fill("up %@%%", ["5"]) == "up 5%", "percent sign")
check(CoachText.t("Day %@", "4") == "Day 4", "t() falls back to the English key")

var start = CoachPlanRules.defaultPrescription(movement: "Squat", equipment: "Gym")
check(start.sets == 4 && start.reps == "6-10" && start.restSeconds == 120, "gym compound")
start = CoachPlanRules.defaultPrescription(movement: "Horizontal push", equipment: "Bodyweight")
check(start.sets == 3 && start.reps == "8-12" && start.restSeconds == 90, "bodyweight compound")
start = CoachPlanRules.defaultPrescription(movement: "Core stability", equipment: "Bodyweight")
check(start.reps == "30-45 sec" && start.restSeconds == 45, "timed core")
start = CoachPlanRules.defaultPrescription(movement: "Elbow flexion", equipment: "Dumbbells")
check(start.reps == "10-12" && start.restSeconds == 60, "arms")
check(CoachRepRange.parse(CoachPlanRules.defaultPrescription(movement: "Squat", equipment: "Gym").reps) == CoachRepRange(min: 6, max: 10),
      "default reps work with Progressive Overload")
check(CoachRepRange.parse("30-45 sec") == nil, "timed default is not treated as reps")
check(CoachPlanRules.dayContains(["Barbell Bench Press"], " barbell bench press "), "duplicate detection ignores case and spaces")
check(!CoachPlanRules.dayContains(["Barbell Bench Press"], "Dumbbell Bench Press"), "different exercise")

// MARK: - Reminders
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Bahrain")!
calendar.firstWeekday = 7
func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}
// Wednesday 23 Dec 2026, 12:00 (weekday 4).
let now = at(2026, 12, 23)
check(calendar.component(.weekday, from: now) == 4, "test date is a Wednesday")

var settings = CoachReminderSettings()
check(CoachReminderPlanner.requests(settings: settings, dayNames: ["Push"], exerciseCounts: [5], sessionDates: [],
                                    timeText: "6:00 PM", now: now, calendar: calendar).isEmpty, "off: nothing scheduled")
settings.isEnabled = true
check(CoachReminderPlanner.requests(settings: settings, dayNames: ["Push"], exerciseCounts: [5], sessionDates: [],
                                    timeText: "6:00 PM", now: now, calendar: calendar).isEmpty, "no days chosen: nothing scheduled")
settings.weekdays = [6, 2, 4, 4, 9]          // unsorted, repeated and invalid
settings.hour = 18
let normalized = settings.normalized()
check(normalized.weekdays == [2, 4, 6], "weekdays cleaned")
check(CoachReminderSettings.suggestedWeekdays(forDays: 3) == [2, 4, 6] && CoachReminderSettings.suggestedWeekdays(forDays: 9).count == 7
      && CoachReminderSettings.suggestedWeekdays(forDays: 0).isEmpty, "suggested days")

let names = ["Push", "Pull"]
check(CoachReminderPlanner.dayName(forWeekday: 2, weekdays: [2, 4, 6], dayNames: names) == "Push", "Mon → Push")
check(CoachReminderPlanner.dayName(forWeekday: 4, weekdays: [2, 4, 6], dayNames: names) == "Pull", "Wed → Pull")
check(CoachReminderPlanner.dayName(forWeekday: 6, weekdays: [2, 4, 6], dayNames: names) == "Push", "Fri → Push (plan repeats)")
check(CoachReminderPlanner.dayName(forWeekday: 3, weekdays: [2, 4, 6], dayNames: names) == nil, "rest day")
check(CoachReminderPlanner.dayName(forWeekday: 2, weekdays: [2], dayNames: []) == nil, "no plan")

// Mon, Wed, Fri at 18:00; trained Monday 21 Dec.
var requests = CoachReminderPlanner.requests(settings: settings, dayNames: names, exerciseCounts: [5, 1],
                                             sessionDates: [at(2026, 12, 21, 18, 30)], timeText: "6:00 PM",
                                             now: now, calendar: calendar)
let training = requests.filter { $0.kind == .training }
check(training.count == 3, "one repeating reminder per training day")
check(training.map(\.weekday) == [2, 4, 6] && training.allSatisfy { $0.hour == 18 && $0.minute == 0 && $0.fireDate == nil }, "training times")
check(training[0].title == "Push at 6:00 PM" && training[0].body.contains("5 exercises"), "names the session")
check(training[1].title == "Pull at 6:00 PM" && training[1].body.contains("1 exercise.") , "singular exercise")
check(Set(requests.map(\.identifier)).count == requests.count, "identifiers are unique")
check(requests.allSatisfy { $0.identifier.hasPrefix(CoachReminderPlanner.identifierPrefix) }, "identifiers use the Ares prefix")

let catchUps = requests.filter { $0.kind == .catchUp }
// Monday was trained → no catch-up. Wednesday (today) not trained yet → Thursday 09:00.
check(!catchUps.contains { $0.identifier.hasSuffix("20261221") }, "no catch-up for a trained day")
let thursday = catchUps.first { $0.identifier.hasSuffix("20261223") }
check(thursday?.fireDate == at(2026, 12, 24, 9), "today's catch-up fires tomorrow 09:00")
check(thursday?.title == "Missed Pull yesterday?", "catch-up names the missed session")
// Friday → Saturday 09:00 (Saturday is not a training day).
check(catchUps.contains { $0.fireDate == at(2026, 12, 26, 9) }, "Friday catch-up on Saturday")
check(catchUps.allSatisfy { $0.fireDate! > now }, "no catch-up in the past")
check(catchUps.allSatisfy { $0.fireDate! <= at(2027, 1, 6, 9) }, "within two weeks")
check(catchUps.count == 6, "two weeks of Wed/Fri/Mon catch-ups (\(catchUps.count))")

// Trained this morning → no catch-up for today.
requests = CoachReminderPlanner.requests(settings: settings, dayNames: names, exerciseCounts: [5, 1],
                                         sessionDates: [at(2026, 12, 23, 7)], timeText: "6:00 PM", now: now, calendar: calendar)
check(!requests.contains { $0.identifier.hasSuffix("20261223") }, "trained today: no catch-up")
// Missed yesterday's plan day: Tue training → catch-up today 09:00 is already past at noon.
var tuesday = settings
tuesday.weekdays = [3]
requests = CoachReminderPlanner.requests(settings: tuesday, dayNames: [], exerciseCounts: [], sessionDates: [],
                                         timeText: "6:00 PM", now: at(2026, 12, 23, 8), calendar: calendar)
let yesterday = requests.first { $0.identifier.hasSuffix("20261222") }
check(yesterday?.fireDate == at(2026, 12, 23, 9), "yesterday's missed day nudges this morning")
check(yesterday?.title == "Missed yesterday's workout?", "generic catch-up without a plan")
check(requests.first { $0.kind == .training }?.title == "Workout at 6:00 PM", "generic training title without a plan")
// Trained late on the missed day's next morning before 09:00 → skipped.
requests = CoachReminderPlanner.requests(settings: tuesday, dayNames: [], exerciseCounts: [], sessionDates: [at(2026, 12, 23, 7)],
                                         timeText: "6:00 PM", now: at(2026, 12, 23, 8), calendar: calendar)
check(!requests.contains { $0.identifier.hasSuffix("20261222") }, "a workout before the nudge cancels it")
// Back-to-back training days: the next day's reminder covers it.
var consecutive = settings
consecutive.weekdays = [4, 5]
requests = CoachReminderPlanner.requests(settings: consecutive, dayNames: names, exerciseCounts: [5, 1], sessionDates: [],
                                         timeText: "6:00 PM", now: now, calendar: calendar)
check(!requests.contains { $0.identifier.hasSuffix("20261223") }, "no catch-up when tomorrow is a training day")
check(requests.contains { $0.identifier.hasSuffix("20261224") }, "catch-up after the last day in a row")
// Catch-ups switched off.
var noCatchUp = settings
noCatchUp.catchUpEnabled = false
requests = CoachReminderPlanner.requests(settings: noCatchUp, dayNames: names, exerciseCounts: [5, 1], sessionDates: [],
                                         timeText: "6:00 PM", now: now, calendar: calendar)
check(requests.allSatisfy { $0.kind == .training } && requests.count == 3, "catch-ups off")

// Upcoming preview.
requests = CoachReminderPlanner.requests(settings: settings, dayNames: names, exerciseCounts: [5, 1],
                                         sessionDates: [], timeText: "6:00 PM", now: now, calendar: calendar)
let upcoming = CoachReminderPlanner.upcoming(requests, now: now, calendar: calendar, limit: 3)
check(upcoming.count == 3, "three upcoming")
check(upcoming.map(\.date) == upcoming.map(\.date).sorted(), "soonest first")
check(upcoming.first?.date == at(2026, 12, 23, 18) && upcoming.first?.request.title == "Pull at 6:00 PM", "next is tonight's workout")
check(upcoming[1].date == at(2026, 12, 24, 9), "then tomorrow's catch-up")
check(CoachReminderPlanner.upcoming(requests, now: now, calendar: calendar, limit: 0).isEmpty, "limit 0")

// MARK: - Personal best sharing
let d0 = at(2026, 12, 1), d1 = at(2026, 12, 8), d2 = at(2026, 12, 15)
let s0 = UUID(), s1 = UUID(), s2 = UUID()
var bench: [CoachTrainingSet] = []
bench += [(60.0, 8), (60.0, 8)].map { CoachTrainingSet(exercise: "Barbell Bench Press", date: d0, sessionID: s0, weight: $0.0, reps: $0.1) }   // 76
bench += [(60.0, 10), (60.0, 9)].map { CoachTrainingSet(exercise: "Barbell Bench Press", date: d1, sessionID: s1, weight: $0.0, reps: $0.1) }  // 80 PB
bench += [(60.0, 9)].map { CoachTrainingSet(exercise: "Barbell Bench Press", date: d2, sessionID: s2, weight: $0.0, reps: $0.1) }               // 78
let progress = CoachProgressSeries.exercises(from: bench).first!
check(CoachPersonalBestShare.bestSessionID(in: progress) == s1, "best personal best session")
check(CoachPersonalBestShare.proof(for: progress, sessionID: s0, cameraCheckedSets: 0, totalSets: 2) == nil, "first session is not shareable")
check(CoachPersonalBestShare.proof(for: progress, sessionID: s2, cameraCheckedSets: 0, totalSets: 1) == nil, "lower session is not shareable")
check(CoachPersonalBestShare.proof(for: progress, sessionID: UUID(), cameraCheckedSets: 0, totalSets: 0) == nil, "unknown session")
let proof = CoachPersonalBestShare.proof(for: progress, sessionID: s1, cameraCheckedSets: 2, totalSets: 2)!
check(proof.value == 80 && proof.previousBest == 76 && proof.sessionID == s1, "proof values")
check(abs((proof.improvementPercent ?? 0) - 5.263) < 0.01, "improvement")
check(CoachPersonalBestShare.valueText(proof) == "80 kg", "value text")
check(CoachPersonalBestShare.cameraLine(proof) == "2 of 2 sets counted by the Ares Camera Coach.", "camera line")
let description = CoachPersonalBestShare.achievementDescription(proof, dateText: "8 Dec 2026")
check(description == "Personal best on Barbell Bench Press (8 Dec 2026): estimated one-rep max 80 kg from 60 kg × 10, 9, up 5.3% on my previous best of 76 kg. 2 of 2 sets counted by the Ares Camera Coach.", "achievement description: \(description)")
check(description.count <= CoachPersonalBestShare.achievementLimit, "description fits")
let post = CoachPersonalBestShare.postText(proof, dateText: "8 Dec 2026")
check(post.hasPrefix("New personal best on Barbell Bench Press! Estimated one-rep max 80 kg") && post.hasSuffix("(8 Dec 2026)"), "post text: \(post)")
let typed = CoachPersonalBestShare.proof(for: progress, sessionID: s1, cameraCheckedSets: 5, totalSets: 2)!
check(typed.cameraCheckedSets == 2, "camera count never above total")
let noCamera = CoachPersonalBestShare.proof(for: progress, sessionID: s1, cameraCheckedSets: 0, totalSets: 2)!
check(CoachPersonalBestShare.cameraLine(noCamera) == "Reps logged in the Ares workout log.", "honest line for typed reps")

let pushes = [12, 15].enumerated().map { CoachTrainingSet(exercise: "Push-ups", date: [d0, d1][$0.offset], sessionID: [s0, s1][$0.offset], weight: 0, reps: $0.element) }
let pushProof = CoachPersonalBestShare.proof(for: CoachProgressSeries.exercises(from: pushes).first!, sessionID: s1, cameraCheckedSets: 1, totalSets: 1)!
check(CoachPersonalBestShare.valueText(pushProof) == "15 reps" && pushProof.metricName == "best set", "bodyweight personal best")
check(CoachPersonalBestShare.cameraLine(pushProof) == "1 of 1 set counted by the Ares Camera Coach.", "singular set")

let long = String(repeating: "word ", count: 120)
let clipped = CoachPersonalBestShare.clipped(long, to: 400)
check(clipped.count <= 400 && clipped.hasSuffix("…") && !clipped.hasSuffix(" …"), "clipped at a word")
check(CoachPersonalBestShare.clipped("short", to: 400) == "short", "short text unchanged")
let longName = CoachPersonalBestProof(exercise: String(repeating: "Very long exercise name ", count: 20), sessionID: s1, isBodyweight: false,
                                      value: 80, previousBest: 76, summary: "60 kg × 10", date: d1, cameraCheckedSets: 0, totalSets: 1)
check(CoachPersonalBestShare.achievementDescription(longName, dateText: "8 Dec").count <= 400
      && CoachPersonalBestShare.postText(longName, dateText: "8 Dec").count <= 500, "limits respected for long names")

print(failures == 0 ? "All Sprint 4 checks passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
