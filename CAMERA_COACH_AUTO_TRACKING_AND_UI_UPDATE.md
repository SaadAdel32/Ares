# Ares Camera Coach — Auto-Tracking + UI Update

This update builds on `Ares_Camera_Coach_UI_and_Tracking_Polished.zip`. Other tabs, account, nutrition, workouts, model assets and Xcode project settings are unchanged.

## Changes

1. **Continuous automatic side tracking** (`Views/Main/CameraCoachView.swift`)
   - Auto chooses the better-visible side from Vision joint confidence, not a fixed left-side priority.
   - When switching, requires a stable confidence advantage or loss of the old side AND plausible continuity between measured joint angles. In the live session, the rep state is now preserved during a compatible automatic side transfer.
   - If both sides disagree too much (particularly in lunges), the counter pauses rather than merging different legs into a false rep. Manual Left/Right changes still restart the current rep but retain totals.
2. **Visible tracking quality and framing guidance**
   - Camera Coach shows a tracking-quality bar, number of freshly detected required joints, camera placement hints and in-preview tracking status. Confidence is a pose-detection signal, not a score of exercise technique.
   - Feedback distinguishes low light, obscured joints, missing pose and body/limbs near the frame edge.
3. **Partial rep rejection** (`Services/CoachRepCounter.swift`)
   - Each exercise uses its established starting/far angle range. Small movement jitters do not trigger a partial-rep warning, but meaningful departures returning to start without sustained full depth do.
   - Two stable far frames and two stable return frames, tempo sanity checks and a cooldown are retained. Partial reps are tracked separately and never added to valid reps.
   - Short missing-pose sequences pause rather than reset an active rep; longer losses force a safe re-arm. A minimum reliability check prevents stale, carried landmarks from counting a new rep.
4. **Preview-aligned skeleton overlay**
   - The camera skeleton draws in the same Core Animation view as the `AVCaptureVideoPreviewLayer`; coordinates are converted with the actual layer rather than assuming a full-screen portrait preview. This handles aspect-fit letterboxing.
   - Active-side bones/joints are highlighted in the existing Ares sand/crimson palette, with quieter non-active-side markers.
5. **Movement-stage coaching**
   - Contextual cues for starting, moving toward full range, reaching full range and returning to start for all eight supported exercise types.
   - Short on-screen acknowledgements for valid and incomplete reps; distinguish AI-verified counts from movements that the classifier did not verify.

## Validation performed here

- All app Swift source files passed `swiftc -frontend -parse` on Linux (syntax only; UIKit/SwiftUI/AVFoundation cannot be type-checked there).
- The deterministic rep-counter code was compiled and executed on Linux with smoke tests covering: full reps, no double-count during rest, partials, small jitter, short occlusion recovery, long tracking loss, AI-unverified reps, and sustained invalid form.
- No Xcode build or physical iPhone camera test was possible in this environment.

## Thursday on-device checklist

1. Open the included `.xcodeproj` on a Mac, resolve existing MediaPipe package dependencies and build for a real iPhone.
2. Set **Auto**. Perform squats with your right side nearest the camera, then with your left side nearest; inspect the side label and rep count.
3. While moving, obscure the current side briefly so the alternative side is clearer; check whether counting continues smoothly. If angles differ substantially, the counter should pause rather than produce a count.
4. Do 5 full and 5 half squats. Expected result: approximately 5 valid, 5 incomplete; actual accuracy requires live validation.
5. Repeat under both fitted and baggy clothing. Compare joint visibility, quality bar, coaching cues and rejected/valid counts.
6. Check that skeleton lines sit on the body at different camera distances and in the letterboxed preview. Verify front-camera orientation/mirroring on the target iPhone; camera hardware/rotation might require a final alignment adjustment.
7. Try curls, shoulder presses and push-ups to validate exercise-specific angle thresholds and feedback. Experimental lateral raises and calf raises require extra care.

### Important limitations

- This is heuristic 2D pose tracking plus existing offline exercise classification, not a professionally validated biomechanics model. Exercise guidance is not medical or injury-prevention advice.
- Thick/loose clothes can genuinely occlude joints. Limited smoothing and short pauses help, but the system does not hallucinate hidden joints or claim guaranteed counts.
- Classifier-dependent exercises still require an AI match to count, as in the source project. The AI model was not retrained.
- Automatic side-switching and the preview overlay need real iPhone verification, especially with asymmetric exercises and front-camera mirroring.

## Standalone Swift rep-counter smoke checks (on Mac/Linux)

From the `IndvidualProject-main_RepFix` folder:

```sh
cp Tests/CoachRepCounterSmokeTests.swift /tmp/main.swift
swiftc IndvidualProject-main/Services/CoachRepCounter.swift /tmp/main.swift -o /tmp/ares-counter-check
/tmp/ares-counter-check
```

The smoke-check source is outside the Xcode app's synchronized source folder so it cannot accidentally add a second executable entrypoint.
