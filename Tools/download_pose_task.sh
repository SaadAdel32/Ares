#!/bin/sh
set -eu
cd "$(dirname "$0")/../Ares/Resources/Models"
curl -fL --retry 3 'https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_lite/float16/1/pose_landmarker_lite.task' -o pose_landmarker_lite.task
ls -lh pose_landmarker_lite.task
printf 'Add MediaPipeTasksVision to the app target in Xcode, then export/copy preprocessing.json.\n'
