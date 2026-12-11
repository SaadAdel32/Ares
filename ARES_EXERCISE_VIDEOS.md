# Exercise videos

Every exercise in the AI Coach library now has a demonstration video in **Watch exercise
guide**. There are 48 clips: the 44 library exercises plus hammer curl, front raise, calf
raise and seated leg extension.

- **What they are:** original animated demonstrations. A figure does two reps with the
  right equipment, and the working muscles are highlighted. They're bundled in the app
  (about 2.3 MB in total), so they play offline and never use the member's data. They play
  muted on a loop, and are paused when Reduce Motion is on.
- **AI-generated plans:** names that aren't an exact library name ("Barbell Back Squat",
  "Seated DB Shoulder Press") show the closest demonstration, labelled "Showing the
  closest demonstration: …". Names with no comparable movement (lateral raises, face
  pulls, mountain climbers) show "No demonstration for this exercise yet" instead of a
  wrong video.
- **Technique tips:** the generic text has been replaced with three exercise-specific cues
  per movement.
- **Using your own filmed videos:**
  - **Bundled:** replace a file in `Resources/ExerciseVideos/` with one of the same name,
    e.g. `goblet-squats.mp4`.
  - **Hosted:** set an HTTPS MP4/HLS URL under the UserDefaults key `coach.video.<slug>`.
    It overrides the bundled clip.
- **Generator:** `tools/exercise-video-generator/` (see its README).

Files: `Services/ExerciseVideoLibrary.swift` (matching and tips),
`Views/Main/AICoachView.swift` (`CoachExerciseGuideView`, `LoopingVideoModel`),
`Tests/ExerciseVideoLibrarySmokeTests.swift`.
