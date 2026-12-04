# Ares — Offline Camera Coach integration (October 2026)

## What is included

- Your uploaded `AresExerciseClassifier.mlpackage`, placed under the app's synchronized source folder. It is the same Core ML package you validated against TensorFlow on macOS.
- `Services/AresExerciseClassifier.swift`: on-device Core ML inference, **exact 22-feature extraction**, and the original **660-column sklearn scaler** contract.
- `Services/AresMediaPipePipeline.swift`: guarded `MediaPipeTasksVision` adapter for 33 pose image landmarks and a 30-frame sliding window. It is compiled only when the SDK is added.
- `Views/Main/CameraCoachView.swift`: classifier status, exercise recognition display, and strict ML gating for push-up, squat, curl, and shoulder press. Shoulder press requires an overhead wrist position and a full return. All other app files are preserved.

**Important: `preprocessing.json` is now included and contains the uploaded scaler and four labels. The ZIP still does not include `pose_landmarker_lite.task`, which you must add. Until the pose task and SDK are installed, the AI shows as unavailable and repetition counting for the four trained exercises is intentionally paused rather than silently reverting to the false-positive-prone angle-only counter. Other experimental exercises retain the previous heuristic counter.**

## Finish setup on your university iMac

1. Extract this ZIP, then open `IndvidualProject-main.xcodeproj` in Xcode.
2. In Xcode, choose **File > Add Package Dependencies...** and paste `https://github.com/google-ai-edge/mediapipe`. Add the **MediaPipeTasksVision** product to the **IndvidualProject-main** app target. This step needs internet once during development; the resulting app does not need internet for camera inference. [Google's official iOS guide](https://developers.google.com/edge/mediapipe/solutions/vision/pose_landmarker/ios).
3. Download the official Lite pose task on your Mac (no Homebrew or sudo required):

   ```bash
   cd ~/Desktop/Ares_Offline_CoreML_Starter
   curl -fL --retry 3 \
     'https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_lite/float16/1/pose_landmarker_lite.task' \
     -o pose_landmarker_lite.task
   ls -lh pose_landmarker_lite.task
   ```

4. **Completed:** The model's original sklearn scaler and label order are included as `preprocessing.json`. You do not need to re-export the pickle files. For reference, the original export procedure was: You already downloaded `thesis_bidirectionallstm_scaler.pkl` and `thesis_bidirectionallstm_label_encoder.pkl` on the Mac. **Only if you trust the original source of those pickles**, run:

   ```bash
   cd ~/Desktop/Ares_Offline_CoreML_Starter
   source ~/.venv/bin/activate
   python -m pip install 'scikit-learn>=1.3,<1.6' joblib
   python scripts/export_preprocessing.py --trust-pickle
   ```

   This should generate `assets/preprocessing.json`. Pickle deserialization can execute code; alternatively ask the model author for safe JSON scaler statistics and labels. Do not use invented means/scales or guessed class order.

5. Copy **only** `pose_landmarker_lite.task` into the **inner** `IndvidualProject-main/IndvidualProject-main/` directory beside `AresExerciseClassifier.mlpackage` and the already-included `preprocessing.json`. Verify that Xcode includes both in the **app target's Copy Bundle Resources**. With the project's file-system-synchronized root group, Xcode normally includes added files automatically.
6. In Xcode, ensure `AresExerciseClassifier.mlpackage` belongs to the app target and is compiled into `AresExerciseClassifier.mlmodelc`. If the app reports the model missing, inspect **Build Phases > Copy Bundle Resources** and **Compile Sources** for duplicates or wrong membership. **Do not** drag the ZIP itself into Xcode.
7. Select your physical iPhone, choose your signing team, build and run. Open AI Coach > Camera Coach. Tap **Start camera**. Status should say `Offline Core ML + MediaPipe ready (experimental)` after assets and SDK load.

## Why the original Vision skeleton remains

Apple Vision powers the existing visible overlay and heuristic joint-angle state machine. MediaPipe separately supplies the **33 image landmarks** needed for the trained classifier. We do not substitute Apple's 2D landmarks for MediaPipe's 3D-normalized image landmark features. This intentionally runs two pose pipelines and may be slow on older iPhones; performance optimization and unified overlay should follow measured tests.

## Important limitations / tests

- Core ML conversion and synthetic numerical parity **passed on the user's Mac**; no real-video accuracy, on-device speed, or Xcode build has been verified here.
- The pretrained model only distinguishes four classes. It has **no idle/unknown class** and can confidently misclassify random movements. We require a matching label with a preliminary 0.85 threshold **plus** the existing range-of-motion gates, but this threshold is not calibrated. **Never call the resulting rep count clinically accurate.**
- The overhead press now starts with a bent elbow and ends with an extended elbow and the wrist above the shoulder. The previous thresholds were reversed for this movement. Camera orientation and joint position checks still require physical testing.
- MediaPipe landmarks and Apple Vision skeleton may be oriented differently. Validate front-camera portrait orientation, frame sampling, performance, and overlay alignment before relying on either.
- The model's GitHub repository did not show an explicit redistribution license. Confirm permission before distributing this pretrained classifier through the App Store.
- Test recorded videos: 5 real overhead presses, 5 standing elbow bends, 5 incomplete presses, 5 push-ups, 5 partial push-ups, and no-exercise footage. Log both false positives and missed reps.
- Other group features and network-dependent workout planning were not changed. **Only Camera Coach inference is designed to run offline.**

## If you encounter a build issue

Copy the first red Xcode compiler error, not just the last error. If the camera status says AI inactive, check (1) MediaPipeTasksVision package, (2) `pose_landmarker_lite.task` target membership, (3) `preprocessing.json` target membership, and (4) compiled Core ML model.
