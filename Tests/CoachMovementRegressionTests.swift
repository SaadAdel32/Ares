// Run outside the Xcode target on Mac or Linux, with this file copied to /tmp/main.swift.
// swiftc IndvidualProject-main/Services/CoachMotionLogic.swift \
//        IndvidualProject-main/Services/CoachRepCounter.swift /tmp/main.swift \
//        -o /tmp/ares-movement-tests && /tmp/ares-movement-tests
import Foundation

func verify(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError("FAIL: \(message)") }
    print("PASS: \(message)")
}

var arms = CoachSideActivity()
verify(arms.initialChoice(leftConfidence: 0.8, rightConfidence: 0.8) == 0,
       "exact confidence tie does not favor right")
verify(arms.initialChoice(leftConfidence: 0.55, rightConfidence: 0.78) == 1,
       "quality can initially choose clearer right arm")
for _ in 0..<3 {
    arms.observe(side: 0, angle: 125, startAngle: 150, startsHigh: true)
    arms.observe(side: 1, angle: 152, startAngle: 150, startsHigh: true)
}
verify(arms.movingSideIsBetter(0, than: 1),
       "active left arm overrides idle right arm")
verify(arms.initialChoice(leftConfidence: 0.65, rightConfidence: 0.76) == 0,
       "activity informs initial arm selection")
arms.reset()
for _ in 0..<3 {
    arms.observe(side: 0, angle: 152, startAngle: 150, startsHigh: true)
    arms.observe(side: 1, angle: 120, startAngle: 150, startsHigh: true)
}
verify(arms.movingSideIsBetter(1, than: 0),
       "active right arm can override idle left arm")

var squat = CoachSquatDepthTracker()
let ready = squat.evaluate(kneeAngle: 164, hipRatio: 0.96)
verify(ready.atStart && !ready.atBottom, "standing squat calibrates ready")
let shallow = squat.evaluate(kneeAngle: 141, hipRatio: 0.87)
verify(!shallow.atBottom, "partial squat does not reach valid depth")
let deep = squat.evaluate(kneeAngle: 125, hipRatio: 0.72)
verify(deep.atBottom && deep.progress >= 0.95, "deep squat needs both knee bend and hip drop")
let backUp = squat.evaluate(kneeAngle: 160, hipRatio: 0.95)
verify(backUp.atStart, "standing again satisfies return threshold")
squat.reset()
let resetState = squat.evaluate(kneeAngle: 120, hipRatio: 0.7)
verify(!resetState.atStart && !resetState.atBottom, "starting in a deep squat does not invent calibration")

// End-to-end: the user selected Squat, so an intermittent classifier result
// cannot reject a valid squat. Depth checks still reject shallow squats.
struct SquatSimulation {
    var depth = CoachSquatDepthTracker()
    var counter = CoachRepCounter()
    var valid = 0
    var partial = 0
    var time = 0.0
    mutating func sample(knee: Double, hip: Double, times: Int) {
        for _ in 0..<times {
            time += 1.0 / 15.0
            let state = depth.evaluate(kneeAngle: knee, hipRatio: hip)
            let result = counter.update(tracked: true, formProblem: nil,
                atStart: state.atStart, atFar: state.atBottom,
                progress: state.progress, recognized: false,
                requiresRecognition: false, now: time)
            if result.counted { valid += 1 }
            if result.rejectedIncomplete { partial += 1 }
        }
    }
    mutating func goodRep() {
        sample(knee: 163, hip: 0.95, times: 4)
        sample(knee: 144, hip: 0.86, times: 5)
        sample(knee: 126, hip: 0.71, times: 5)
        sample(knee: 143, hip: 0.83, times: 5)
        sample(knee: 163, hip: 0.95, times: 4)
    }
}
var session = SquatSimulation()
session.goodRep()
verify(session.valid == 1 && session.partial == 0,
       "full squat counted without AI verification")
session.sample(knee: 163, hip: 0.95, times: 5)
session.sample(knee: 140, hip: 0.85, times: 6)
session.sample(knee: 163, hip: 0.95, times: 4)
verify(session.valid == 1 && session.partial == 1,
       "shallow squat rejected without increasing valid count")
session.goodRep()
verify(session.valid == 2, "another full squat counts after a partial")

print("All 13 new Camera Coach movement checks passed.")
