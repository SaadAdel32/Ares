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
// No comparable demonstration → no video rather than a wrong one.
expect("Lateral Raises", nil)
expect("Leg Curl", nil)
expect("Easy walk or cycle", nil)

print(failures == 0 ? "All exercise video matching checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
