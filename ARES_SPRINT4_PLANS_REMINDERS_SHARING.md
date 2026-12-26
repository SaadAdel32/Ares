# Sprint 4 (Abdulaziz): custom plans, workout reminders, sharing a personal best

All three features live in the AI Coach tab and build on Sprints 1–3.

## 1. Custom workout plans
AI Coach → **Create your own plan** (and **Edit** on any saved plan).

- Name the plan and up to 7 days; each day gets a name, a focus and up to 15 exercises.
- **Add exercises** opens the Exercise Library with muscle and equipment filters and search; tick
  several and add them at once. Exercises already in the day are marked "Added". An exercise that
  isn't in the library can be typed in.
- Each exercise starts with sensible sets, reps and rest for its movement (for example 4 × 6-10, 120 s
  for gym compound lifts, 3 × 30-45 sec for core holds). Tap it to change them, watch its video or swap it.
- Touch and hold to move an exercise up or down; swipe to delete; remove a day with confirmation.
- Save checks the plan first and lists anything to fix (no name, empty day, missing reps…).
  Leaving with unsaved changes asks before discarding.
- A custom plan is an ordinary plan (`CoachPlan.isCustom = true`), so videos, the Camera Coach,
  auto-logging, Progressive Overload, the Weekly Review, charts and reminders all work with it.
- AI-generated plans can now be edited after saving too.

## 2. Workout reminders
AI Coach → Smart coaching → **Workout reminders**.

- Choose training days and a time; **Match my plan** spreads the plan's days across the week.
- On each training day a notification names that day's workout from the active plan
  (title "Push Day at 6:00 PM", body "Your planned workout for today: 5 exercises"). Plan days are matched to the chosen weekdays in order.
- Optional next-morning reminder (09:00) when a planned day passes without a logged workout.
  It is skipped if a workout was logged, or when the next day is itself a training day.
- Reminders are rescheduled whenever settings change, a workout is logged or the active plan changes.
- If notifications are off for Ares, the screen says so with a button to open Settings.

## 3. Share a personal best as proof
Progress charts → an exercise → **Share personal best** (or swipe a starred session).

- Builds a card with the result, the improvement on the previous best, the chart and how the reps
  were counted ("2 of 3 sets counted by the Ares Camera Coach", or "Reps logged in the Ares workout log").
- **Submit as achievement proof** opens the normal Submit Achievement screen with the
  "Set a personal record" challenge, a description and the card as the proof image. The AI proof
  check and moderator review are unchanged.
- **Post to Community** opens the normal Create Post screen with the text, the "Personal Record"
  category and the card attached. The member can edit everything before sending.
- Only real personal bests can be shared: the first session of an exercise can't be.

## Files
| File | Change |
|---|---|
| `Services/CoachPlanRules.swift` | New. Plan checks and starting sets/reps/rest |
| `Services/CoachReminderPlanner.swift` | New. Which reminders to schedule and when |
| `Services/CoachReminderScheduler.swift` | New. Saves settings and schedules local notifications |
| `Services/CoachPersonalBestShare.swift` | New. Personal-best facts and the shared text |
| `Views/Main/CoachCustomPlanViews.swift` | New. Plan builder and library picker |
| `Views/Main/WorkoutRemindersView.swift` | New. Reminders screen |
| `Views/Main/CoachPersonalBestViews.swift` | New. Personal-best card and share screen |
| `Views/Main/AICoachView.swift` | Changed. `isCustom`, save/update plans, Edit button, new links |
| `Views/Main/CoachProgressViews.swift` | Changed. Share section; times on the axis when all sessions are on one day |
| `Views/Main/AchievementsView.swift` | Changed (Humood's): optional description and proof image when opening Submit Achievement |
| `AresAdditions/Community/AresCommunityHub.swift` | Changed (Tariq's): optional image when opening Create Post |
| `Tests/CoachSprint4SmokeTests.swift` | New. 71 checks |

The two changes in teammates' files only add optional parameters with defaults; every existing
call works exactly as before.

## Tests
```
cp Tests/CoachSprint4SmokeTests.swift /tmp/main.swift
swiftc IndvidualProject-main/Services/CoachProgressionEngine.swift IndvidualProject-main/Services/CoachRepCounter.swift \
  IndvidualProject-main/Services/CoachProgressSeries.swift IndvidualProject-main/Services/CoachPlanRules.swift \
  IndvidualProject-main/Services/CoachReminderPlanner.swift IndvidualProject-main/Services/CoachPersonalBestShare.swift \
  /tmp/main.swift -o /tmp/sprint4-check && /tmp/sprint4-check
```
