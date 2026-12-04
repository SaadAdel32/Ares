# Ares Camera Coach — UI / Readability Refinement

This version builds on `Ares_Camera_Coach_Auto_Tracking_UI_Updated.zip`.
The rep-counting rules, AI classifier, skeleton math and all other app screens are unchanged. UI work is isolated to `IndvidualProject-main/Views/Main/CameraCoachView.swift`.

## What changed

1. **Clearer first-use flow:** Start / Stop Camera is immediately below the exercise header, before the camera preview. The portrait preview is shorter (4:5) to reduce scrolling while keeping the camera's aspect-fit and attached pose overlay.
2. **Information hierarchy:** Live preview, valid/incomplete rep count, measured angle and Live Coach feedback come before tracking diagnostics. Technical joint and AI diagnostics are collapsed by default and can be expanded anytime.
3. **Consistent Ares palette and legibility:** All light cards use dark navy/muted text; dark navy cards use ivory/sand text; the Ares crimson is reserved for actions and labels on light backgrounds. The light appearance is explicitly selected for this screen so native controls do not switch to an incompatible system appearance.
4. **Smoother interactions:** Optional 0.18–0.22 second transitions on the camera state, framing notice and expandable sections; numeric rep changes animate. Motion is disabled when the system Reduce Motion preference is on. A successful count has a subtle success haptic where supported.
5. **More approachable feedback:** Shorter state labels; high-contrast dark chips over video; camera framing advice is shown in-preview only when necessary. A live pose confidence percentage is explicitly described as *tracking quality*, not a form score. Manual side selection is placed under 'Tracking options'.
6. **Accessibility / safety:** Larger Start/Stop button, more descriptive accessible camera status and rep labels, and a confirmation dialog before resetting both valid and incomplete counts.

## Color contrast review

WCAG contrast ratios calculated from the existing palette (normal text target >= 4.5:1):
- Navy `#0E131F` on ivory `#FFFAE5`: **17.72:1**.
- Navy on surface `#F7F0E0`: **16.34:1**.
- Muted dark text `#4A525C` on ivory: **7.56:1**; on surface: **6.97:1**.
- Crimson `#C10027` on ivory: **6.08:1**; on surface: **5.61:1**.
- Ivory on navy: **17.72:1**; sand `#E7CDA5` on navy: **12.08:1**.

Avoid ivory text on sand, and crimson text on navy; those combinations have insufficient contrast for small text.

## Validation in this environment

- `swiftc -frontend -parse` completed for the project's Swift sources (syntax parsing only).
- Existing standalone rep-counter smoke checks passed, including full/partial reps, loss of pose, form failures and AI validation.
- UI layout, accessibility and camera-preview positioning cannot be device-tested here: no macOS/Xcode/iOS simulator or iPhone was available.

## On-iPhone QA checklist

1. Start from the camera-off screen; ensure **Start Camera** is easy to find on both small and large iPhones.
2. Check contrast on all cards in both device Light/Dark settings and with Increase Contrast / Larger Text accessibility settings; the Camera Coach intentionally uses a fixed light Ares theme.
3. During live capture, check that the skeleton remains aligned with the shorter 4:5 preview, with no distortion or unexpected clipping.
4. Verify valid counts animate once, incomplete counts remain separate, and form feedback stays readable above the technical details.
5. Expand/collapse Tracking options, Joint details and AI exercise check; confirm changing the tracking side only restarts the active rep, not totals.
6. Confirm the reset-count dialog prevents accidental deletion; try VoiceOver and Reduce Motion.
7. Repeat real-world rep-count accuracy tests (both sides / loose clothing) from the previous update. This visual-only revision does not itself improve pose detection accuracy.
