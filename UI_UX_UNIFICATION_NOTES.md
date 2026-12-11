# App-wide UI/UX update

**Brand colour.** The accent colour is now the Ares logo red: #B0341E in light mode and #D64E2E
in dark mode, set in `Assets.xcassets/AccentColor`. Every main button, the selected tab, links,
toggles and the hero panels use it. Destructive actions such as Delete and Stop camera keep
Apple's system red with the destructive role.

**Apple Human Interface Guidelines**
- Main actions use Apple's standard filled button style. Profile Setup's hand-drawn button was
  replaced with it.
- Cards have one shape everywhere: 16 pt corners with the iOS continuous curve. Red hero panels
  use 20 pt and small inner tiles use 12 pt.
- No pop-up alerts after a successful action (vote, submit, approve, remove, join group, delete
  post). The screen updates instead. Alerts now appear only for problems.

**Less text.** About 50 long explanations across AI Coach, Camera Coach, Community, Moderation,
Sign Up, Account Settings, Achievements and Challenges were shortened or removed. Safety and
privacy lines were kept, but made short: delete warnings, the medical disclaimer, camera privacy
and where the API key is stored. The old "NutriPlan" name is gone from Profile Setup. Each new
or shortened line has an Arabic translation in `Localizable.xcstrings`.

## Update 2: same look on every tab, new Achievements tab, member profiles

**Same look on every tab.** `aresGlobalNavigationControls()` now sets the look for all five tabs:
the same grouped background, a large title, the brand-red tint, and the same More and Profile
buttons at the top right. The buttons use the system symbol size and are always red. Before,
some tabs showed them white and others coloured. The Add (+) buttons in Community and
Achievements use the same style (`AresToolbarIcon`).

**New Achievements tab** (`Views/Achievements/AchievementsHub.swift`), with a segmented control:
- **This Month:** a red hero with the month, days left, verified entries, votes and your rank;
  then a podium for the top 3, the AI Achievement of the Month, the full ranking, and your
  submissions.
- **Challenges:** the challenge list, shown in the tab.
- **Members:** a leaderboard of every member, with search.

**Instagram-style member profiles.** Tap any avatar or name in the podium, ranking, Members or the
AI winner to open a profile. It shows the avatar, name, and counts of achievements, votes and
active months; Gold, Silver and Bronze badge counts; a last-month summary; a performance chart
for the last 6 months (votes, AI score or achievements); and a 3-column grid of proof photos,
grouped by month. Tap a photo to see the achievement's details.

**Achievements AI key.** The key is in `Utilities/AresSecrets.swift` and is used by the AI proof
check and the Achievement of the Month. A key saved in More → AI Settings takes priority. Keep
the repository private.
