# Ares Camera Coach — UI and tracking polish

## What changed (November 10, 2026)

- **Camera Coach UI**: consistent Ares navy/ivory/sand/crimson palette; dark navy used for readable content text, muted slate replaced as body text; improved spacing, live rep/angle metrics, left/right joint tiles, tracking state, AI status, feedback, and accessibility labels. Camera Coach uses a light canvas regardless of the device's appearance setting to avoid low-contrast combinations.
- **Left/right selection**: `Auto / Left / Right` tracking picker. Manual selection prevents choosing the other side, and Auto now requires sustained quality evidence before switching to the other visible side. Auto switches reset only the incomplete rep cycle, not the accumulated rep count, to prevent merging angles from two sides.
- **Baggy clothing tolerance**: less brittle Vision joint confidence gate (0.42 for currently visible joints), 70/30 coordinate smoothing, and at most two processed-frame cached joint positions. At least two of three active angle joints must still be observed in the current frame (four of six for push-up). Missing and guessed joints are **not** treated as accurate indefinitely.
- **AI exercise recognition**: MediaPipe thresholds reduced from 0.65 to 0.55, with a more moderate 12-joint visibility test and a three-frame dropout grace period for the sequence buffer, so momentary occlusion does not force all 30 valid frames to be recollected. These are experimental heuristics; classifier scores are not calibrated probabilities.
- **AI workout plan text**: removed hard-coded dark-navy foreground from one system Form row, so it stays legible on dark system backgrounds.

## File changes

- `IndvidualProject-main/Views/Main/CameraCoachView.swift`
- `IndvidualProject-main/Services/AresMediaPipePipeline.swift`
- `IndvidualProject-main/Views/Main/AICoachView.swift`

No ML model weights or exercise thresholds were modified. The prior `CoachRepCounter.swift` remains intact.

## Thursday iPhone test checklist

1. Test **Auto**, **Left**, and **Right** from the same camera position. Confirm the selected tracked-side label and joint angles update as expected; verify the correct physical side because front-camera mirroring may make the screen image appear reversed.
2. For squats, perform **5 full reps** and **5 half reps**, first in normal clothes, then in baggy clothes. Note total counts and side selection, including misses and extra counts.
3. Cover one joint briefly, then uncover it; verify short dropouts recover without resetting each rep. Stay out of view longer: the counter must stop rather than invent reps.
4. Repeat at different angles and lighting. Keep hips, knees, and ankles visible for squats; shoulders, elbows, and wrists for curls/presses.
5. Check text legibility in light/dark system appearance, compact iPhone screen sizes, and larger accessibility text sizes.
6. Confirm trained exercises still show a recent matching AI classification before a rep is accepted. Inspect recognition messages if counters don't advance.

## Limits / verification

- Swift source syntax parsing passed for all project Swift files.
- Five standalone tests of the existing state machine passed (complete rep, AI rejection, partial rep, brief tracking outage, repeated form error).
- **Not** built with Xcode or run with a real iPhone camera in this environment. Vision and MediaPipe tracking accuracy, color rendering on device, and model inference need hands-on testing on Thursday. Clothing can obscure anatomical joints beyond what 2D camera software can recover. No rep-count accuracy guarantee is made.
