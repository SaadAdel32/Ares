// Compile outside Xcode (macOS or Linux):
// cp Tests/ExerciseVideoLibrarySmokeTests.swift /tmp/main.swift
// swiftc IndvidualProject-main/Services/ExerciseVideoLibrary.swift /tmp/main.swift -o /tmp/video-check && /tmp/video-check
import Foundation

var failures = 0
func expect(_ name: String, _ slug: String?, closest: Bool? = nil) {
    let match = ExerciseVideoLibrary.match(for: name)
    if match?.slug != slug { failures += 1; print("FAIL \(name): got \(match?.slug ?? "nil"), expected \(slug ?? "nil")") }
    if let closest, match?.isClosestMatch != closest { failures += 1; print("FAIL \(name): closest flag") }
}

// Every library exercise has its own video (exact match).
for slug in ExerciseVideoLibrary.titles.keys { expect(ExerciseVideoLibrary.titles[slug]!, slug, closest: false) }
expect("Push-up", "push-ups", closest: false)
expect("Hammer Curls", "hammer-curl", closest: false)
// Free-form AI names map to the closest demonstration.
expect("Barbell Back Squat", "barbell-squats", closest: true)
expect("Seated DB Shoulder Press", "dumbbell-shoulder-press", closest: true)
expect("Lat Pull-down", "lat-pulldown", closest: true)
expect("Diamond Push-ups", "close-grip-push-ups", closest: true)
expect("Hip Thrust", "glute-bridges", closest: true)
expect("Skull Crushers", "dumbbell-triceps-extension", closest: true)
expect("Chin-ups", "pull-ups", closest: true)
// v10: new demonstrations, and the closest one for other names. Still no video when nothing is comparable.
expect("Lateral Raises", "lateral-raise", closest: false)
expect("Leg Curl", "lying-leg-curl", closest: true)
expect("Easy walk or cycle", "brisk-walk", closest: true)
expect("Gentle mobility flow", "cat-cow-mobility", closest: true)
expect("Light stretching", "standing-hamstring-stretch", closest: true)
expect("Bicycle Crunch", "crunch", closest: true)
expect("Hanging Knee Raise", "lying-leg-raise", closest: true)
expect("Incline Dumbbell Press", "dumbbell-bench-press", closest: true)
expect("Rear Delt Fly", "face-pull", closest: true)
expect("Cable Fly", "dumbbell-fly", closest: true)
expect("Tricep Dips", "bench-dips", closest: true)
expect("Box Step-ups", "step-ups", closest: true)
expect("Farmer's Carry", nil)

print(failures == 0 ? "All exercise video matching checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
