# Sprint 3 (Humood): Achievements

| Feature | Where | How it works |
|---|---|---|
| **Hall of Fame** | Achievements → Hall of Fame | The winner of every finished month (same score as the live ranking: 60% votes + 40% AI) plus the top 3 members by XP |
| **XP and levels** | Profile, Members, Hall of Fame | Approved achievement +100, Bronze +50, Silver +100, Gold +200, each vote +10, monthly win +500. Levels: Recruit, Trainee, Warrior, Champion, Spartan, Hero, Legend |
| **Streaks** 🔥 | Profile, Members | Months in a row with an approved achievement |
| **Rank arrows** ▲▼ | Ranking cards | Yesterday's ranking is saved on the device and compared with today's |
| **Badge collection** | Profile → Badges | 10 badges (First Step, Golden, Gold Rush, Podium, Champion, On Fire, Crowd Favourite, All-Rounder, Completionist, Spartan), with locked ones greyed out |
| **Unlock celebration** | Opens automatically | Confetti, an animation and haptic feedback for new badges. Respects Reduce Motion |
| **Share card** | Achievement Details → Share | `ImageRenderer` draws a branded card that you can share with `ShareLink` (Instagram, WhatsApp and more) |
| **AI monthly recap** | Your profile → Monthly recap | A swipeable, Wrapped-style recap. The last page is an AI coach message, with a local message if the AI is unavailable |
| **Challenge progress synced** | Challenges | Joined challenges and progress logs are saved in Firestore (`challengeProgress/<uid>_<month>`), with a copy on the device for offline use |
| **Crown for winners** | Profile | Achievement of the Month winners get a crown on their avatar |

## Files

- **New:** `IndvidualProject-main/Views/Achievements/AchievementsSprint3.swift`
- **Changed:** `Views/Achievements/AchievementsHub.swift`, `Views/Main/AchievementsView.swift`, `Views/Challenges/ChallengesViews.swift`, `Localizable.xcstrings` (Arabic)
- **Changed:** `firestore.rules`, `Firebase/firestore.rules` (new `challengeProgress` rule)

## Before testing

1. Publish `Firebase/firestore.rules` in Firebase Console → Firestore → Rules.
2. The AI recap uses the same AI key as Sprint 2 (`AresSecrets.swift` or More → AI Settings).

## AI backend

All AI requests go through the `aresAI` Cloud Function (`functions/index.js`). It checks the Firebase sign-in, limits each member to 150 requests a day and adds the OpenRouter key from Secret Manager. The key is no longer inside the app. See ARES_AI_BACKEND.md.

## Ares Pro subscription

- StoreKit 2 subscription with monthly and yearly plans (`Services/AresSubscription.swift`, `Ares.storekit`).
- An "Ares Pro" row in Profile and More shows the status and opens Apple's subscription screen, with Restore Purchases, terms and Manage Subscription.
- AI features stay visible for everyone with a PRO tag. Without Pro, tapping one opens Ares Pro instead.
- Locked: AI workout plans, AI exercise swaps, AI food scan (photo and text), AI weekly review, AI proof check, AI Achievement of the Month and the AI monthly recap.

## Opening animation in light mode

The cut-out mask in `Resources/AresSplash.mp4` was a rough traced blob, which showed as lumpy black edges on a white background. It was rebuilt from the drawing itself, so the outline now follows the Spartan's own black line work. The Reduce Motion poster image was updated to match.

## People search, follows and public profiles

- A search bar on Home, Community and Achievements finds members (by name or @username) and community groups.
- Members can follow and unfollow each other. Every profile shows followers and following, and both lists open.
- Each member has a public profile with photo, name, @username and a bio they write themselves (Edit profile).
- Home starts with the signed-in member's own card: their photo, name, bio, follower counts and a link to their posts.
- The Community profile shows the real profile photo, bio, Follow button and "My posts". The Achievements profile shows the same follow controls.
- Firestore: `publicProfiles/{uid}` and `follows/{follower}_{following}` with new security rules. Counts use count() queries.
- AI Settings was removed from the More menu.
- The account sa9879824@gmail.com gets every Ares Pro feature for free.
