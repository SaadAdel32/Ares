# Sprint 2 (Humood): Challenges and AI achievements

## What was added

| # | Feature | Where |
|---|---|---|
| 1 | **Challenges list, Challenge Details and Join** | Achievements → Challenges |
| 2 | **Challenge Progress**: progress ring, 25/50/75/100% badges, a Swift Charts graph, progress log | Challenge Details → View my progress |
| 3 | **Achievement Details**: requirement, % of goal, Bronze/Silver/Gold badge, AI check, votes, Ares score | "View details" on any achievement card |
| 4 | **AI proof check**: the AI checks that the proof supports the claimed result and scores it 0–100 | Runs on Submit; moderators see the verdict in the review queue |
| 5 | **AI Achievement of the Month**: the ranking uses the Ares score (60% votes + 40% AI score), and the AI picks a winner and explains why | Achievements tab, above the ranking |
| 6 | **On-device screenshot reading**: Apple Vision reads the number from a fitness-app screenshot, fills in the result and warns about mismatches | Submit Achievement, after choosing a proof photo |

## Files

| File | Change |
|---|---|
| `IndvidualProject-main/Services/AresProofIntelligence.swift` | **New.** Vision text reading (`AresProofReader`) and the AI proof check and winner pick (`AresAchievementAI`) |
| `IndvidualProject-main/Views/Challenges/ChallengesViews.swift` | **New.** Challenges list, details, join, progress, Achievement Details, AI check badge |
| `IndvidualProject-main/Views/Main/AchievementsView.swift` | **Changed.** New entry fields, Ares score ranking, AI winner section, Challenges link, screenshot reading and AI check in the submit form |
| `firestore.rules`, `Firebase/firestore.rules` | **Changed.** Allow the new optional fields: `aiVerdict`, `aiReason`, `aiScore`, `aiScoreReason`, `screenshotValue` |

## Before testing

1. **Publish the updated Firestore rules.** In Firebase Console, go to Firestore → Rules, paste
   `Firebase/firestore.rules` and click Publish. Without this, submitting an achievement fails
   with "Missing or insufficient permissions", because the old rules reject the new fields.
2. **Add the OpenRouter key** in More → AI Settings, so the AI check and the winner pick can run.
   Without a key, entries are still submitted. They are marked "AI check didn't run" and get a
   simple score from the result vs. the goal.

## How it works (for the in-person explanation)

- **Screenshot reading:** `VNRecognizeTextRequest` runs on the device in a background task.
  A regular expression for the challenge unit (km, steps, workouts, kg) finds the number.
  Nothing leaves the phone.
- **AI proof check:** the challenge, the target, the claimed result, the description and the
  screenshot text go to the AI through `AresOpenRouter`. It replies in strict JSON:
  `{verdict, reason, score, scoreReason}`. The reply is saved with the entry.
- **Ares score:** `0.6 × (votes ÷ most votes × 100) + 0.4 × AI score`.
- **Achievement of the Month:** every approved entry from this month is sent to the AI as a
  short summary. The AI returns `{winnerId, explanation}`. The ID is checked against the list.
- **Joined challenges and progress** are saved on the device per member and per month (UserDefaults).

## Known limits (good answers if asked)

- Challenge progress is stored on the device, not in Firestore, so it doesn't sync between
  devices yet. That's next sprint.
- The AI score is calculated in the app. A determined user could fake it, but a moderator still
  approves every entry, and votes count for 60% of the Ares score.
- The new text is English-only. Arabic translations are still to come.
