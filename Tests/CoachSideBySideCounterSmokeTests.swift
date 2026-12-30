// Compile outside Xcode (macOS or Linux):
// cp Tests/CoachSideBySideCounterSmokeTests.swift /tmp/main.swift
// swiftc IndvidualProject-main/Services/CoachRepCounter.swift /tmp/main.swift -o /tmp/side-check && /tmp/side-check
import Foundation

let start = 150.0, far = 75.0, rest = 165.0, fps = 15.0
func curl(_ t: Double, period: Double = 2.0) -> Double {
    107.5 + 57.5 * cos(2 * Double.pi * t.truncatingRemainder(dividingBy: period) / period)
}

/// Runs `seconds` of frames; `angle(side, t)` returns nil when that side is hidden.
func run(_ seconds: Double, mode: CoachHandMode = .single, _ angle: (Int, Double) -> Double?) -> CoachSideBySideCounter {
    var counter = CoachSideBySideCounter()
    counter.mode = mode
    var smooth: [Double?] = [nil, nil]
    for frame in 0..<Int(seconds * fps) {
        let t = Double(frame) / fps
        for side in 0...1 {
            guard let raw = angle(side, t) else {
                _ = counter.update(side: side, input: nil, now: t)
                if counter.phase(side) == .waitingForStart { smooth[side] = nil }
                continue
            }
            let a = smooth[side].map { 0.5 * $0 + 0.5 * raw } ?? raw
            smooth[side] = a
            _ = counter.update(side: side, input: .init(formProblem: nil, atStart: a >= start, atFar: a <= far,
                                                         progress: min(1, max(0, (start - a) / (start - far)))), now: t)
        }
        _ = counter.expireUnpaired(now: t)
    }
    return counter
}

var failures = 0
func expect(_ c: CoachSideBySideCounter, _ left: Int, _ right: Int, _ label: String) {
    if c.reps != [left, right] { failures += 1; print("FAIL \(label): got \(c.reps), expected [\(left), \(right)]") }
}
func expectTotal(_ c: CoachSideBySideCounter, _ total: Int, _ label: String) {
    if c.total != total { failures += 1; print("FAIL \(label): total \(c.total), expected \(total)") }
}

expect(run(21) { side, t in t < 1 ? rest : (Int((t - 1) / 2) % 2 == side ? curl(t - 1) : rest) }, 5, 5, "alternating")
expect(run(21) { _, t in t < 1 ? rest : curl(t - 1) }, 10, 10, "both together")
expect(run(21) { side, t in t < 1 || side == 1 ? rest : curl(t - 1) }, 10, 0, "one arm only")
expect(run(31) { side, t in t < 1 ? rest : curl(t - 1, period: side == 0 ? 2 : 3) }, 15, 10, "different paces")
expect(run(21) { side, t in side == 1 && (5.0..<5.3).contains(t.truncatingRemainder(dividingBy: 10)) ? nil : (t < 1 ? rest : curl(t - 1)) }, 10, 10, "brief occlusion")
let half = run(21) { _, t in t < 1 ? rest : 137.5 + 27.5 * cos(2 * Double.pi * (t - 1).truncatingRemainder(dividingBy: 2) / 2) }
expect(half, 0, 0, "half reps never count")
if half.partialReps != [10, 10] { failures += 1; print("FAIL partial reps: \(half.partialReps)") }

// Single arm: two-arm reps count once per arm.
expectTotal(run(21) { _, t in t < 1 ? rest : curl(t - 1) }, 20, "single: both together = 2 per rep")
expectTotal(run(21) { side, t in t < 1 ? rest : (Int((t - 1) / 2) % 2 == side ? curl(t - 1) : rest) }, 10, "single: alternating")
// Both arms: one rep per pair; lone arms never count.
expectTotal(run(21, mode: .both) { _, t in t < 1 ? rest : curl(t - 1) }, 10, "both: together")
expectTotal(run(22.2, mode: .both) { side, t in t < 1.8 ? rest : curl(t - 1 - (side == 1 ? 0.8 : 0)) }, 10, "both: 0.8 s lag")
let lone = run(22, mode: .both) { side, t in t < 1 || side == 1 ? rest : curl(t - 1) }
expectTotal(lone, 0, "both: one arm only")
if lone.unpairedReps < 9 { failures += 1; print("FAIL both: one arm only should be incomplete, got \(lone.unpairedReps)") }
expectTotal(run(21, mode: .both) { side, t in t < 1 ? rest : (Int((t - 1) / 2) % 2 == side ? curl(t - 1) : rest) }, 0, "both: alternating doesn't count")

print(failures == 0 ? "All side-by-side counter checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
