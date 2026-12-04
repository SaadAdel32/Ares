# Ares — Camera Coach focused upgrade

This project is based on the uploaded `Fit_Camera_Coach_Compiler_Fix(3).zip`.

## Scope
Only these existing Swift files were changed:
- `IndvidualProject-main/Views/Main/CameraCoachView.swift`
- `IndvidualProject-main/Views/Main/AICoachView.swift`

The project and `.xcodeproj` are preserved. No other team member's features or account data were intentionally modified.

## What's new
- Ares palette in Camera Coach and accent styling in the workout/guide screens.
- Live 2D Apple Vision skeleton with connected joints and high-confidence pose gating.
- Camera does not open until **Start camera** is pressed; camera stops when leaving the screen or backgrounding the app.
- Exercise guide and form analysis are separate navigation destinations.
- Eight supported exercise labels: push-up, squat, lunge, biceps curl, shoulder press, triceps extension, lateral raise (experimental), calf raise (experimental).
- A stricter **start → depth → return** rep state machine, three-frame confirmation, smoothing, movement timing, missing-joint reset, and side-selection hysteresis.
- Push-up-specific checks for visible wrist/elbow/shoulder/hip/knee/ankle, reasonably straight body and side-view horizontal torso.

## What is NOT included
- No trained PoseFit/Core ML weights or machine-learning classifier are included.
- Form analysis is **heuristic**, not validated biomechanics or a professional assessment.
- No Xcode/iPhone build or empirical accuracy test was possible in this environment.
- Camera/skeleton alignment still requires checking on an actual portrait-orientation iPhone.

## Build and test on iPhone
1. Open `IndvidualProject-main.xcodeproj` in Xcode.
2. Use a physical iPhone (the simulator usually has no useful front-camera video).
3. In AI Coach, open a saved workout, choose **Watch exercise guide**; go back and verify the camera remains off.
4. Choose **Analyze form with camera** for a supported exercise; verify that the camera remains off until you tap Start.
5. Test from the side with the full body in frame, including all six push-up joints.
6. Do 5 full push-ups, 5 half push-ups, 5 standing arm bends, and 5 movements where a required joint is hidden. Record how many the app counts.
7. Repeat on squat, lunge, curl and shoulder press; note missed reps and false counts.
8. Navigate back and background the app: the green camera indicator should disappear when the session stops.

**Important:** A lower false-positive count may come with more missed valid repetitions. Thresholds should be calibrated using labeled videos, not assumed accurate.
