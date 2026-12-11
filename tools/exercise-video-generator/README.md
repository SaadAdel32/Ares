# Exercise demonstration video generator

Produces the bundled animated demonstrations in
`IndvidualProject-main/Resources/ExerciseVideos/` (960×540, 30 fps, H.264, about 50 KB each,
no audio). Each clip shows two reps of the exercise and loops in the app.

- `rig.py`: 2D side-view figure, inverse kinematics, equipment props (dumbbell, barbell,
  bench, band, cable tower, pull-up bar, machines). Working muscles are highlighted in
  Ares red.
- `exercises.py`: one pose function per exercise, plus `EXERCISES` (name → scene, seconds per rep).
- `preview.py`: contact sheet of poses, for checking.
- `render.py`: renders every exercise to `out/<slug>.mp4` (needs Python 3, Pillow and ffmpeg).

To add an exercise:
1. Write a scene function in `exercises.py` and add it to `EXERCISES`.
2. Run `python3 render.py`.
3. Copy the MP4 into `Resources/ExerciseVideos/`.
4. Add its title to `ExerciseVideoLibrary.titles` (and a keyword rule if needed).

To use a filmed video instead, replace the MP4 with one of the same file name.
