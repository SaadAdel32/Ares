# AI Coach: Smart Progressive Overload and Weekly AI Performance Review

Both features live in the **AI Coach** tab, under **Smart coaching**. They are built on the
coach's existing data:

- **Workout history:** `CoachStore.sessions` / `CoachSetLog`. The weight and reps logged in
  the workout screen.
- **Active plan:** `CoachStore.active`. Sets and the rep range for each exercise.
- **Records:** the same Epley estimated-1RM formula as the Records & history screen.
- **AI:** `AresOpenRouter.chatCompletion`, using the single OpenRouter key already in AI Settings.

`CoachStore` itself is not changed. The new features only read from it.

## 1. Smart Progressive Overload

**Analysis, per exercise** (the active plan's exercises plus anything logged in the last 60 days):
- **What a session's sets count as:** only sets with reps > 0. Warm-up sets lighter than the
  working weight are ignored.
- **What a session is judged on:** the best estimated 1RM. For bodyweight moves, the best
  set's reps.

**Trend**, over the last 6 sessions:

| Trend | Rule |
|---|---|
| Improving | New best of more than 0.5% |
| Plateau | Last 3 sessions within ±2.5% of each other and no new best |
| Declining | Last 2 sessions more than 5% below the best before them (or the second session more than 5% below the first) |
| Steady | Everything else |
| Baseline / no data | Fewer than 2 sessions |

**Recommendation**, using double progression within the plan's rep range (8–12 if unknown;
8–15 for bodyweight):

| Situation | Recommendation |
|---|---|
| Every prescribed set at the top of the range | Add weight and restart at the bottom of the range |
| Within the range | Same weight, +1 rep |
| A set below the range | Repeat the weight |
| Plateau or decline | ~10% reset, top of the range |
| Bodyweight, all sets at the top | +2 reps, or a harder variation |

**Weight increments:**
- Upper body: +2.5%. Lower body: +5%.
- The result is rounded to a loadable step: 2.5 kg for barbells, machines and cables; 2 kg
  for dumbbells and kettlebells.
- At least one step is always added.

**Timed items** ("30–45 sec", "20–30 min") are skipped.

**Approval:**
- Nothing changes until the member taps **Approve**. They can also **Edit** a target
  (weight and reps steppers) before approving, **Approve all**, or **Dismiss**.
- Approved targets are **pre-filled** in the workout logger and shown as "Approved target:
  3 × 8 @ 42.5 kg". Re-analysing doesn't overwrite them.
- When the next workout with that exercise is logged, the target is marked **met** or
  **missed** (with the sets logged) under **Results**.

**Missing data:** with no history, an exercise gets a "set a baseline" card with no made-up
numbers. With no plan and no logs, the screen shows an empty state.

## 2. Weekly AI Performance Review

**Facts calculated on the device** for the selected week. Weeks follow the phone's
calendar, so the first day of the week follows the region.

- **Volume and workload:**
  - workouts completed out of the plan's strength days
  - sets, reps and volume (kg × reps)
  - minutes trained
  - the change in volume versus the previous week
- **Strength progression:** each exercise's best estimated 1RM (or best reps) compared with
  its best before this week.
- **Personal records:** heaviest weight, estimated 1RM (more than 0.5% higher) or most reps.
  An exercise logged for the first time is labelled a baseline, not a PR.
- **Stalled lifts:** exercises on a plateau or declining.
- **Gaps in the data:** workouts with no sets logged are flagged.

**The written review:**
- **Who writes it:** OpenRouter, sent only those facts plus the app's calculated
  next-session targets.
- **What the prompt forbids:** inventing exercises, weights or PRs.
- **What the app checks in the answer:**
  - Any kg value not found in the data is removed. This handles "62,5 kg" and "3,540 kg".
  - Any recommendation about an exercise that isn't in the data is removed.
  - The review says how many statements were removed.
- **Fallbacks:** without a key, with no workouts that week, or on an error, a review is
  written on the device from the same facts, and the reason is shown. The AI is never
  called for an empty week.
- **Saving:** reports are kept per week (the last 26 weeks). The screen notes when a saved
  review is out of date because workouts have changed since.

## Storage

UserDefaults JSON, the same approach as `CoachStore`:

| Key | Contents |
|---|---|
| `coach.overload.recommendations` | Pending, approved, dismissed and completed recommendations, with outcomes |
| `coach.overload.analyzedAt` | Time of the last analysis |
| `coach.weeklyReports` | Saved weekly reports: facts, review, source and note |

## Files

New:
- `IndvidualProject-main/Services/CoachProgressionEngine.swift`: pure calculations (engine, trends, weekly facts).
- `IndvidualProject-main/Services/CoachInsightsStore.swift`: persistence, approval flow, AI review and validation, fallback writer.
- `IndvidualProject-main/Views/Main/CoachInsightsViews.swift`: Progressive Overload and Weekly Review screens.
- `Tests/CoachProgressionEngineSmokeTests.swift`: standalone `swiftc` checks.

Modified, additive only:
- `IndvidualProject-main/Views/Main/AICoachView.swift`:
  - A **Smart coaching** section with two links and a count of recommendations awaiting approval.
  - In `CoachWorkoutView`: the approved target label and the pre-fill of empty weight and reps fields.
