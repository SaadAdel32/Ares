# AI Coach: counting each arm independently

## Problem
The coach followed one arm at a time. Auto mode picked whichever side it judged best and
fed one counter, so alternating or two-arm sets favoured one arm.

## Change
- **New "Both" tracking mode:** the default for curl, hammer curl, shoulder press, triceps
  extension, lateral raise, front raise and seated leg extension.
  - Each side has its own `CoachRepCounter`: its own start → full range → return cycle,
    timing checks and cooldown (`CoachSideBySideCounter` in `Services/CoachRepCounter.swift`).
  - Alternating reps count on the arm that moved.
  - Moving both arms together counts one rep for each arm.
  - One arm resting, moving at a different pace, or briefly hidden doesn't affect the
    other arm.
  - The rep card shows **L** and **R** counts under the total. Feedback names the side
    ("Left arm rep counted ✓"), and the skeleton highlights both sides.
- **Other modes:** Auto, Left and Right still work as before. Bilateral exercises
  (push-up, squat, lunge, calf raise, glute bridge) aren't offered "Both", because each rep
  uses both limbs.
- **Left/right labels fixed:** the camera image is mirrored like a selfie, so Vision's
  "left" joints are the member's **right** side. Labels, the manual Left/Right choice,
  the angle tiles and the skeleton highlight now use the member's own left and right
  (`CoachSides`).

## Tests
- **Run here:** a Python port of `CoachRepCounter` and the per-side counter, with synthetic
  curls at 15 processed frames per second. Results:
  - alternating: 5 / 5
  - both arms together: 10 / 10
  - one arm only: 10 / 0
  - different paces: 15 / 10
  - brief occlusion: 10 / 10
  - half reps: 0 / 0, with 10 partial reps per side
- **Same cases in Swift:** `Tests/CoachSideBySideCounterSmokeTests.swift` (standalone
  `swiftc`, like the existing smoke tests).
- **On an iPhone:** do 5 alternating curls (expect L 5 · R 5), then 5 two-arm curls
  (expect L 10 · R 10). Raise your real left arm and check that the left count and
  skeleton respond.

## Update: single-arm or both-arms choice
For one-limb exercises, the member chooses under the exercise picker before starting:
- **Single arm / Single leg:** each side counts on its own. Use for alternating or one-arm
  sets. The rep card shows L and R counts.
- **Both arms / Both legs:** a rep counts **once**, only when both sides complete it within
  1 second of each other.
  - An arm that finishes alone isn't counted. It's added to "incomplete", with the prompt
    "Only your left arm finished — move both arms together".
  - While one arm waits, the coach says "Finish the rep with your right arm too".
- **Changing mode** restarts the totals, because a rep means something different in each
  mode. The choice is locked while the camera is running, like the exercise picker.
- **Tracking options:** the Auto/Left/Right picker is now shown only for bilateral
  exercises.

Simulated: both arms together ×10 → 10; together with a 0.8 s lag → 10; one arm only → 0
(10 incomplete); alternating in Both mode → 0; Single mode: together → 20 (10 per arm),
alternating → 10.
