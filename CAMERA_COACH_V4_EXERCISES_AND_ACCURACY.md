# Ares Camera Coach v4 — exercise expansion, symmetric arm tracking and squat tuning

Base project: `Ares_Camera_Coach_UI_Refined_v3.zip`. The original internal project/folder structure, Ares theme and all other app features have been retained.

## Changes

1. **Four additional pose-based movements, for 12 total:** Hammer curl (elbow angle), front raise (shoulder angle), seated leg extension (knee angle), and glute bridge (hip angle). These are heuristic 2D-rep modes using the selected exercise's angle thresholds and technique cues — **no newly trained AI classifier** is included.
2. **Quick access:** The AI Coach tab now has a small `Camera Coach` entry point; within Camera Coach, the exercise can be changed using a menu **while the camera is stopped**. Changing the exercise resets that session's rep totals to prevent mixing counts.
3. **Arm neutrality:** Automatic tracking now uses separate movement scores for each side. If the currently selected arm is resting while the other arm moves, Auto can switch to that moving arm after two frames rather than waiting for the original arm to be occluded. Quality-only switching still requires seven stable frames and a compatible angle. If a side disappears, it may switch safely when the previous tracked arm was near rest; otherwise it pauses. Manual Left / Right remain available.
4. **Squat detection:** Combines the two knee angles when the readings agree, scales hip descent to the observed leg length, and calibrates an approximate standing reference. A full squat must show **both** meaningful knee flexion **and** hip descent, then return to the start. A distinct cue indicates when the knee moved but the hips have not dropped enough. Partial reps still never add to valid counts.
5. **Classifier decoupling:** The exercise is explicitly selected by the user, so reps are determined by visible pose, complete range and stable tempo; intermittent/missing offline AI exercise classification no longer blocks otherwise valid reps. The AI panel remains available for experimental supplemental recognition. This prevents the previous classifier gate from rejecting completed squats.

## Changed / added source

- `IndvidualProject-main/Views/Main/CameraCoachView.swift` — extended exercise enum, processing, UI, and tracking.
- `IndvidualProject-main/Views/Main/AICoachView.swift` — single Camera Coach navigation entry.
- `IndvidualProject-main/Services/CoachMotionLogic.swift` — new Foundation-only deterministic arm/squat helpers, auto-added to the Xcode project through its synchronized source group.
- `Tests/CoachMovementRegressionTests.swift` — new offline synthetic movement tests, not included in the app target.
- Prior `CoachRepCounter.swift` left unchanged.

## Validation completed

- All app Swift files parsed successfully with the Swift compiler (syntax only).
- The 7 existing deterministic rep-counter smoke checks passed.
- The 13 new simulated movement checks passed for balanced arm selection, squat depth/partial detection, squat reset and pose-based counts without a classifier match.
- **Not tested:** An Xcode iOS build, actual rep precision, arm orientation, skeleton overlay and new exercises on an iPhone. No physical iPhone/macOS build environment was available. These changes are expected improvements, not field-verified accuracy claims.

## Recommended on-iPhone test

1. Start Camera Coach in Auto mode. Curl **only left arm** 5 times, then **only right arm** 5 times. Ensure each set counts correctly; watch the selected-side label. Repeat with baggy sleeves and varied light.
2. Manually select Left and Right and test both. Front-camera mirroring may affect which side Vision labels; verify the on-screen side corresponds to the intended anatomical side.
3. Start squat **upright for at least one second** before moving. Perform five clearly deep squats and five shallow squats, with the phone side-on and hips/knees/ankles visible. Check valid versus incomplete counts.
4. Repeat squats with loose pants and from both left- and right-facing profiles. Compare results with both legs visible versus one leg occluded.
5. Test new exercises individually: hammer curl, front raise, seated leg extension and glute bridge. Confirm each requires full range then a return. For the glute bridge, put the camera near floor height so shoulder, hip and knee are visible.
6. Check camera controls and exercise selector at small text / large accessibility text sizes and confirm start/stop and manual side switching do not reset the completed count unexpectedly.

## Limitations

Pose landmarks can be unreliable with thick clothing, occlusion and oblique camera perspectives. Symmetric tracking and body-scale squat heuristics reduce some errors but cannot guarantee correct counts. Exercise-specific thresholds may need tuning from device footage. The pose-based movement check is not professional injury-prevention or medical form assessment, and new exercises have **not** received additional classifier training.

## Run standalone tests

From `IndvidualProject-main_RepFix` on macOS or Linux with Swift installed:

```bash
cp Tests/CoachRepCounterSmokeTests.swift /tmp/main.swift
swiftc IndvidualProject-main/Services/CoachRepCounter.swift /tmp/main.swift -o /tmp/ares-existing-tests
/tmp/ares-existing-tests

cp Tests/CoachMovementRegressionTests.swift /tmp/main.swift
swiftc IndvidualProject-main/Services/CoachMotionLogic.swift IndvidualProject-main/Services/CoachRepCounter.swift /tmp/main.swift -o /tmp/ares-v4-tests
/tmp/ares-v4-tests
```
