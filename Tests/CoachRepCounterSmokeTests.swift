// Compile outside Xcode on any Swift installation:
// cp Tests/CoachRepCounterSmokeTests.swift /tmp/main.swift
// swiftc IndvidualProject-main/Services/CoachRepCounter.swift /tmp/main.swift -o /tmp/ares-counter-check && /tmp/ares-counter-check
import Foundation

struct TestRun {
    var counter = CoachRepCounter()
    var time: Double = 0
    var counted = 0
    var partials = 0
    var lastFeedback = ""

    mutating func step(_ progress: Double, start: Bool = false, far: Bool = false,
                       tracked: Bool = true, formProblem: String? = nil, recognized: Bool = true) {
        time += 1.0/15.0
        let result = counter.update(tracked: tracked, formProblem: formProblem, atStart: start,
                                    atFar: far, progress: progress, recognized: recognized,
                                    requiresRecognition: true, now: time)
        if result.counted { counted += 1 }
        if result.rejectedIncomplete { partials += 1 }
        lastFeedback = result.feedback
    }
    mutating func repeatStep(_ times: Int, _ progress: Double, start: Bool = false, far: Bool = false,
                             tracked: Bool = true, formProblem: String? = nil, recognized: Bool = true) {
        for _ in 0..<times {
            step(progress, start: start, far: far, tracked: tracked,
                 formProblem: formProblem, recognized: recognized)
        }
    }
    mutating func fullRep() {
        repeatStep(3, 0, start: true)
        repeatStep(5, 0.5)
        repeatStep(4, 1.0, far: true)
        repeatStep(5, 0.5)
        repeatStep(3, 0, start: true)
    }
}

func expect(_ value: Bool, _ name: String) {
    guard value else { fatalError("FAILED: \(name)") }
    print("PASS: \(name)")
}

var full = TestRun()
full.fullRep()
expect(full.counted == 1 && full.partials == 0, "one full rep counted")
full.repeatStep(30, 0, start: true)
expect(full.counted == 1, "resting at start cannot double count")

var partial = TestRun()
partial.repeatStep(3, 0, start: true)
partial.repeatStep(6, 0.70)
partial.repeatStep(3, 0, start: true)
expect(partial.counted == 0 && partial.partials == 1, "incomplete rep rejected once")
partial.fullRep()
expect(partial.counted == 1 && partial.partials == 1, "full rep counted after partial")

var jitter = TestRun()
jitter.repeatStep(3, 0, start: true)
jitter.repeatStep(2, 0.1)
jitter.repeatStep(3, 0, start: true)
expect(jitter.partials == 0 && jitter.counted == 0, "minor joint jitter ignored")

var occlusion = TestRun()
occlusion.repeatStep(3, 0, start: true)
occlusion.repeatStep(5, 0.5)
occlusion.repeatStep(4, 0.5, tracked: false) // temporary baggy-sleeve occlusion
occlusion.repeatStep(4, 1, far: true)
occlusion.repeatStep(4, 0.5)
occlusion.repeatStep(3, 0, start: true)
expect(occlusion.counted == 1, "short occlusion preserves active rep")

var lost = TestRun()
lost.repeatStep(3, 0, start: true)
lost.repeatStep(5, 0.5)
lost.repeatStep(8, 0.5, tracked: false)
lost.repeatStep(4, 1, far: true)
lost.repeatStep(3, 0, start: true)
expect(lost.counted == 0, "long tracking loss forces rearm")

var unverified = TestRun()
unverified.repeatStep(3, 0, start: true, recognized: false)
unverified.repeatStep(5, 0.5, recognized: false)
unverified.repeatStep(4, 1, far: true, recognized: false)
unverified.repeatStep(5, 0.5, recognized: false)
unverified.repeatStep(3, 0, start: true, recognized: false)
expect(unverified.counted == 0 && unverified.lastFeedback.contains("Ready"), "AI-unverified rep never counted")

var invalid = TestRun()
invalid.repeatStep(3, 0, start: true)
invalid.repeatStep(5, 0.5)
invalid.repeatStep(3, 0.5, formProblem: "Bad plank")
invalid.repeatStep(3, 0, start: true)
expect(invalid.counted == 0, "sustained invalid form resets cycle")

print("All 7 CoachRepCounter smoke checks passed.")
