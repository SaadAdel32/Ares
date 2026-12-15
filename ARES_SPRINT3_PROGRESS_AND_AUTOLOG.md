# Sprint 3 (Abdulaziz): Camera Coach auto-logging and progress charts

Both features sit in the AI Coach tab and reuse the Sprint 2 progression engine.
No other team member's module was changed.

## 1. Camera Coach auto-logging
Workout screen → an exercise → **Count and log sets with camera**.

- A **Workout log** card under the rep counter shows the next open set ("Set 2 of 4").
- The camera's count is suggested; a stepper lets the member correct it before logging.
  - Both-arms mode: the paired count.
  - Single-arm mode with both arms working: the count is per arm (the higher arm).
  - Incomplete reps are never included.
- **Log set** writes the reps into that set, keeps the weight typed for it (or the weight of
  the set before), ticks the set off, starts the rest timer and resets the counter for the next set.
- Camera-counted sets show a camera icon in the workout. Typing over the reps removes the icon.
- Saved sets carry `cameraVerified: true` (`CoachSetLog`), so history knows which reps the
  camera checked. Older sessions load unchanged (the field is optional).

## 2. Progress charts
AI Coach → Smart coaching → **Progress charts** (Swift Charts).

- **Weekly training volume**: weight × reps per week for the last 12 weeks, this week highlighted,
  change vs last week. Weeks without workouts show as 0.
- **Strength by exercise**: list with a trend badge and sparkline; each opens a chart of
  estimated one-rep max (Epley) per session. Bodyweight exercises chart best-set reps.
  - Personal bests are marked, the best so far is a dashed line.
  - When Progressive Overload's analyzer flags a plateau, the flat sessions are shaded,
    so the chart and the recommendation always agree.
- **Sets counted by the camera**: how many logged sets came from auto-logging.

## Files
| File | Change |
|---|---|
| `IndvidualProject-main/Services/CoachProgressSeries.swift` | New. Chart data (strength series, weekly volume) and auto-log rules |
| `IndvidualProject-main/Views/Main/CoachProgressViews.swift` | New. Progress Charts, volume chart, exercise progress screen |
| `IndvidualProject-main/Views/Main/CameraCoachView.swift` | Changed. `CameraCoachLogContext` and the Workout log card |
| `IndvidualProject-main/Views/Main/AICoachView.swift` | Changed. `cameraVerified` on sets, logging from the camera, Progress charts link |
| `IndvidualProject-main/Views/Main/CoachInsightsViews.swift` | Changed. `TrendBadge` and `StatTile` shared with the charts |
| `Tests/CoachProgressSeriesSmokeTests.swift` | New. 39 checks |

## Tests
```
cp Tests/CoachProgressSeriesSmokeTests.swift /tmp/main.swift
swiftc IndvidualProject-main/Services/CoachProgressionEngine.swift IndvidualProject-main/Services/CoachRepCounter.swift \
  IndvidualProject-main/Services/CoachProgressSeries.swift /tmp/main.swift -o /tmp/progress-check && /tmp/progress-check
```
