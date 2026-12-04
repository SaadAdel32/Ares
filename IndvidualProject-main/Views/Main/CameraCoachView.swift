import SwiftUI
import AVFoundation
import Vision
import Combine

// MARK: - Styling
// Camera Coach uses the shared AresPalette (Apple semantic system colors).

// Explicit selection makes either side usable without relying on the model's
// initial (often asymmetric) joint-confidence scores.
nonisolated enum CoachTrackingSide: String, CaseIterable, Identifiable {
    case automatic = "Auto"
    case left = "Left"
    case right = "Right"
    var id: String { rawValue }
}

nonisolated enum CameraCoachExercise: String, CaseIterable, Identifiable {
    case pushUp, squat, lunge, curl, hammerCurl, shoulderPress, tricepsExtension, lateralRaise, frontRaise, calfRaise, legExtension, gluteBridge

    var id: String { rawValue }
    var title: String {
        switch self {
        case .pushUp: return "Push-up"
        case .squat: return "Squat"
        case .lunge: return "Lunge"
        case .curl: return "Biceps curl"
        case .hammerCurl: return "Hammer curl"
        case .shoulderPress: return "Shoulder press"
        case .tricepsExtension: return "Triceps extension"
        case .lateralRaise: return "Lateral raise (experimental)"
        case .frontRaise: return "Front raise"
        case .calfRaise: return "Calf raise (experimental)"
        case .legExtension: return "Seated leg extension"
        case .gluteBridge: return "Glute bridge"
        }
    }
    var instructions: String {
        switch self {
        case .pushUp: return "Place your phone sideways. Show your wrist, elbow, shoulder, hip, knee and ankle. Start in a straight-arm plank."
        case .squat: return "Stand upright for a moment to calibrate, then squat sideways to the camera with hip, knee and ankle visible."
        case .lunge: return "Place your phone sideways and keep your hip, knee and ankle visible throughout the rep."
        case .curl, .hammerCurl, .shoulderPress, .tricepsExtension: return "Place your phone sideways. Keep your shoulder, elbow and wrist visible for the entire movement."
        case .lateralRaise: return "Keep your shoulder, elbow and hip in view. Side-view tracking is experimental for this movement."
        case .frontRaise: return "From your side, keep your shoulder, elbow and hip visible. Raise your arm in front of you."
        case .calfRaise: return "Keep your hip, knee and ankle in view. Small ankle movements are difficult to judge using 2D pose tracking."
        case .legExtension: return "From the side, sit on a chair with your hip, knee and ankle visible. Straighten and lower your leg."
        case .gluteBridge: return "Place the camera sideways at floor level. Keep your shoulder, hip and knee visible as you raise and lower your hips."
        }
    }
    static func match(_ name: String) -> CameraCoachExercise? {
        let n = name.lowercased().replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        if n.contains("push up") || n.contains("pushup") { return .pushUp }
        if n.contains("squat") { return .squat }
        if n.contains("lunge") { return .lunge }
        if n.contains("glute bridge") || n.contains("hip bridge") { return .gluteBridge }
        if n.contains("leg extension") || n.contains("knee extension") { return .legExtension }
        if n.contains("hammer") && n.contains("curl") { return .hammerCurl }
        if n.contains("front") && n.contains("raise") { return .frontRaise }
        if n.contains("lateral") && n.contains("raise") { return .lateralRaise }
        if n.contains("calf") && n.contains("raise") { return .calfRaise }
        if n.contains("tricep") && n.contains("extension") { return .tricepsExtension }
        if n.contains("shoulder press") || n.contains("overhead press") || n.contains("military press") { return .shoulderPress }
        if n.contains("curl") { return .curl }
        return nil
    }

    // A complete rep must start at the start threshold, reach the far
    // threshold, and return. These are initial heuristic values, not a
    // clinically validated form assessment.
    var startAngle: Double {
        switch self {
        case .pushUp, .squat, .lunge, .tricepsExtension: return 155
        case .legExtension: return 100
        case .gluteBridge: return 138
        case .shoulderPress: return 95
        case .curl, .hammerCurl: return 150
        case .lateralRaise, .frontRaise: return 35
        case .calfRaise: return 160
        }
    }
    var farAngle: Double {
        switch self {
        case .pushUp: return 95
        case .squat: return 124
        case .lunge: return 112
        case .curl, .hammerCurl: return 75
        case .shoulderPress: return 155
        case .tricepsExtension: return 85
        case .lateralRaise: return 78
        case .frontRaise: return 85
        case .legExtension: return 160
        case .gluteBridge: return 164
        case .calfRaise: return 174
        }
    }
    // Normalized 0...1 distance along the exercise-specific range.
    func rangeProgress(_ angle: Double) -> Double {
        let distance = abs(farAngle - startAngle)
        guard distance > 0 else { return 0 }
        let travelled = startIsHigh ? startAngle - angle : angle - startAngle
        return min(1.0, max(0.0, travelled / distance))
    }

    var movementCue: String {
        switch self {
        case .pushUp: return "Lower your body by bending both elbows; maintain a straight plank"
        case .squat: return "Bend your knees and hips; lower into the squat"
        case .lunge: return "Lower into the lunge while keeping the measured leg visible"
        case .curl, .hammerCurl: return "Bend your elbow and bring your wrist upward"
        case .shoulderPress: return "Press upward until your arm is nearly straight"
        case .tricepsExtension: return "Bend your elbow through the full motion"
        case .lateralRaise: return "Raise your arm toward shoulder height"
        case .frontRaise: return "Lift your arm forward to about shoulder height"
        case .legExtension: return "Extend your knee steadily while seated"
        case .gluteBridge: return "Lift your hips, keeping shoulders grounded"
        case .calfRaise: return "Rise onto your toes in a controlled motion"
        }
    }
    var nearRangeCue: String {
        switch self {
        case .pushUp: return "A little lower — complete the elbow bend"
        case .squat: return "Go a little deeper to complete the squat"
        case .lunge: return "Lower a little farther to complete the lunge"
        case .curl, .hammerCurl: return "Curl a little farther before lowering"
        case .shoulderPress: return "Extend your arm fully overhead"
        case .tricepsExtension: return "Reach the target elbow bend before extending"
        case .lateralRaise: return "Lift a little higher to reach the target"
        case .frontRaise: return "Raise your arm closer to shoulder height"
        case .legExtension: return "Straighten your knee a little more"
        case .gluteBridge: return "Raise your hips farther without arching your back"
        case .calfRaise: return "Rise a little higher onto your toes"
        }
    }
    var returnCue: String {
        switch self {
        case .pushUp: return "Push back up until your elbows straighten"
        case .squat, .lunge: return "Stand back up fully to complete the rep"
        case .curl, .hammerCurl: return "Lower your arm until your elbow straightens"
        case .shoulderPress: return "Lower the weight to shoulder height"
        case .tricepsExtension: return "Extend your elbow back to the start"
        case .lateralRaise: return "Lower your arm slowly to your side"
        case .frontRaise: return "Lower your arm to your side with control"
        case .legExtension: return "Lower your leg back to the bent-knee position"
        case .gluteBridge: return "Lower your hips to the mat to finish"
        case .calfRaise: return "Lower your heels fully to the floor"
        }
    }
    var startIsHigh: Bool { ![.lateralRaise, .frontRaise, .calfRaise, .shoulderPress, .legExtension, .gluteBridge].contains(self) }
    var usesUpperBodySide: Bool { [.pushUp, .curl, .hammerCurl, .shoulderPress, .tricepsExtension, .lateralRaise, .frontRaise].contains(self) }
    func atStart(_ angle: Double) -> Bool { startIsHigh ? angle >= startAngle : angle <= startAngle }
    func atFar(_ angle: Double) -> Bool { startIsHigh ? angle <= farAngle : angle >= farAngle }
}

typealias Joint = VNHumanBodyPoseObservation.JointName

nonisolated private func coachAngle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Double {
    let ux = Double(a.x - b.x), uy = Double(a.y - b.y)
    let vx = Double(c.x - b.x), vy = Double(c.y - b.y)
    let magnitude = hypot(ux, uy) * hypot(vx, vy)
    guard magnitude > 0.000001 else { return 180 }
    let cosine: Double = max(-1.0, min(1.0, (ux * vx + uy * vy) / magnitude))
    return Foundation.acos(cosine) * 180.0 / Double.pi
}

private nonisolated struct CoachReading {
    let angle: Double?
    let skeleton: [Joint: CGPoint]
    let formProblem: String?
    let overheadReached: Bool?
    let pressStartPosition: Bool?
    let leftAngle: Double?
    let rightAngle: Double?
    let trackedSide: String?
    let trackingConfidence: Float
    let changedSide: Bool
    let visibleRequiredJoints: Int
    let requiredJointCount: Int
    let cameraGuidance: String
    var squatHipRatio: Double? = nil
}

// Vision runs on the camera's serial output queue, never on the UI thread.
// nonisolated: AVFoundation calls the delegate on that queue, not the main actor.
// The engine only hands it values and receives results via DispatchQueue.main.
private nonisolated final class CoachPoseProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    var exercise: CameraCoachExercise = .pushUp
    var onReading: ((CoachReading) -> Void)?
    private var frameNumber = 0
    private var preferredSide: Int?
    private var missingPreferredFrames = 0
    private var betterSideFrames = 0
    private var chosenSide: CoachTrackingSide = .automatic
    private var lastGoodAngle: Double?
    private var lastGoodFrame = 0
    private var noPoseFrames = 0
    private var sideActivity = CoachSideActivity()

    private struct CachedJoint {
        var position: CGPoint
        var confidence: Float
        var age: Int
    }
    private var recentJoints: [Joint: CachedJoint] = [:]
    var onClassification: ((AresExercisePrediction?) -> Void)?
    private(set) var aiAvailable = false
#if canImport(MediaPipeTasksVision)
    private var aiPipeline: AresMediaPipePipeline?
#endif

    func prepareAI() -> String {
#if canImport(MediaPipeTasksVision)
        do {
            aiPipeline = try AresMediaPipePipeline()
            aiAvailable = true
            return "Offline Core ML + MediaPipe ready (experimental)"
        } catch {
            aiPipeline = nil
            aiAvailable = false
            return "AI inactive: \(error.localizedDescription)"
        }
#else
        aiAvailable = false
        return "AI inactive: add MediaPipeTasksVision in Xcode"
#endif
    }

    // Called only on the capture queue.
    func chooseSide(_ side: CoachTrackingSide) {
        chosenSide = side
        preferredSide = nil
        missingPreferredFrames = 0
        betterSideFrames = 0
        lastGoodAngle = nil
        sideActivity.reset()
        recentJoints.removeAll()
    }

    func resetAI() {
        preferredSide = nil
        missingPreferredFrames = 0
        betterSideFrames = 0
        recentJoints.removeAll()
        lastGoodAngle = nil
        lastGoodFrame = 0
        noPoseFrames = 0
        sideActivity.reset()
        frameNumber = 0
#if canImport(MediaPipeTasksVision)
        aiPipeline?.reset()
#endif
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frameNumber += 1
#if canImport(MediaPipeTasksVision)
        if let aiPipeline {
            onClassification?(aiPipeline.process(sampleBuffer))
        }
#endif
        guard frameNumber % 2 == 0, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNDetectHumanBodyPoseRequest()
        do {
            // Front-facing camera held upright in portrait orientation.
            try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .leftMirrored).perform([request])
            guard let pose = request.results?.first else {
                noPoseFrames += 1
                if noPoseFrames >= 2 { recentJoints.removeAll() }
                onReading?(CoachReading(angle: nil, skeleton: [:], formProblem: "Move back until your body is visible", overheadReached: nil, pressStartPosition: nil,
                                        leftAngle: nil, rightAngle: nil, trackedSide: nil, trackingConfidence: 0, changedSide: false,
                                        visibleRequiredJoints: 0, requiredJointCount: 3, cameraGuidance: "Step back until the full body is visible"))
                return
            }
            noPoseFrames = 0
            let all = try pose.recognizedPoints(.all)
            // A loose sleeve or trouser leg can hide a joint for a frame or two.
            // Smooth visible joints and bridge at most TWO processed frames; do
            // not infer a whole pose or keep using a joint when it stays hidden.
            for joint in Array(recentJoints.keys) {
                guard var cached = recentJoints[joint] else { continue }
                cached.age += 1
                if cached.age > 2 { recentJoints.removeValue(forKey: joint) }
                else { recentJoints[joint] = cached }
            }
            struct JointSample {
                let point: CGPoint
                let confidence: Float
                let fresh: Bool
            }
            func confident(_ name: Joint) -> JointSample? {
                if let p = all[name], p.confidence >= 0.42 {
                    let position: CGPoint
                    if let last = recentJoints[name], last.age <= 2 {
                        position = CGPoint(x: last.position.x * 0.30 + p.location.x * 0.70,
                                           y: last.position.y * 0.30 + p.location.y * 0.70)
                    } else { position = p.location }
                    recentJoints[name] = CachedJoint(position: position,
                                                      confidence: p.confidence, age: 0)
                    return JointSample(point: position, confidence: p.confidence, fresh: true)
                }
                if let last = recentJoints[name], last.age <= 2, last.confidence >= 0.53 {
                    // Lower reliability for carried points so real data wins.
                    return JointSample(point: last.position,
                                       confidence: last.confidence * (last.age == 1 ? 0.64 : 0.48),
                                       fresh: false)
                }
                return nil
            }
            func enoughFresh(_ samples: [JointSample]) -> Bool {
                samples.filter(\.fresh).count >= max(2, samples.count - 2)
            }
            // Use the better-visible side rather than switching on every frame.
            let sides: [(Joint, Joint, Joint, Joint, Joint, Joint)] = [
                (.leftShoulder, .leftElbow, .leftWrist, .leftHip, .leftKnee, .leftAnkle),
                (.rightShoulder, .rightElbow, .rightWrist, .rightHip, .rightKnee, .rightAnkle)
            ]
            var candidates: [(Int, Float, Double, String?)] = []
            var squatHipRatios: [Int: Double] = [:]
            for (sideIndex, side) in sides.enumerated() {
                let (shoulderJ, elbowJ, wristJ, hipJ, kneeJ, ankleJ) = side
                let shoulder = confident(shoulderJ), elbow = confident(elbowJ), wrist = confident(wristJ)
                let hip = confident(hipJ), knee = confident(kneeJ), ankle = confident(ankleJ)
                switch exercise {
                case .pushUp:
                    guard let s = shoulder, let e = elbow, let w = wrist,
                          let h = hip, let k = knee, let a = ankle,
                          enoughFresh([s, e, w, h, k, a]) else { continue }
                    let bodyAngle = coachAngle(s.point, h.point, a.point)
                    let legAngle = coachAngle(h.point, k.point, a.point)
                    // A horizontal plank and a wrist below the shoulder help
                    // reject standing elbow bends falsely detected as push-ups.
                    let torsoHorizontal = abs(s.point.y - h.point.y) < abs(s.point.x - h.point.x) * 0.85
                    let wristBelowShoulder = w.point.y < s.point.y + 0.09
                    let valid = bodyAngle >= 155 && legAngle >= 155 && torsoHorizontal && wristBelowShoulder
                    let issue = valid ? nil : "Side-on plank required: straighten your body and keep hands under shoulders"
                    let quality = min(s.confidence, e.confidence, w.confidence, h.confidence, k.confidence, a.confidence)
                    candidates.append((sideIndex, quality, coachAngle(s.point, e.point, w.point), issue))
                case .squat, .lunge, .calfRaise, .legExtension:
                    guard let h = hip, let k = knee, let a = ankle, enoughFresh([h, k, a]) else { continue }
                    let quality = min(h.confidence, k.confidence, a.confidence)
                    candidates.append((sideIndex, quality, coachAngle(h.point, k.point, a.point), nil))
                    if exercise == .squat {
                        let upperLeg = hypot(h.point.x - k.point.x, h.point.y - k.point.y)
                        let lowerLeg = hypot(k.point.x - a.point.x, k.point.y - a.point.y)
                        let legLength = upperLeg + lowerLeg
                        if legLength > 0.05 {
                            squatHipRatios[sideIndex] = Double((h.point.y - a.point.y) / legLength)
                        }
                    }
                case .curl, .hammerCurl, .shoulderPress, .tricepsExtension:
                    guard let s = shoulder, let e = elbow, let w = wrist, enoughFresh([s, e, w]) else { continue }
                    candidates.append((sideIndex, min(s.confidence, e.confidence, w.confidence), coachAngle(s.point, e.point, w.point), nil))
                case .lateralRaise, .frontRaise:
                    guard let s = shoulder, let e = elbow, let h = hip, enoughFresh([s, e, h]) else { continue }
                    candidates.append((sideIndex, min(s.confidence, e.confidence, h.confidence), coachAngle(e.point, s.point, h.point), nil))
                case .gluteBridge:
                    guard let s = shoulder, let h = hip, let k = knee, enoughFresh([s, h, k]) else { continue }
                    candidates.append((sideIndex, min(s.confidence, h.confidence, k.confidence), coachAngle(s.point, h.point, k.point), nil))
                }
            }
            let skeleton: [Joint: CGPoint] = recentJoints.reduce(into: [:]) { output, item in
                if item.value.age <= 2 { output[item.key] = item.value.position }
            }
            let leftAngle = candidates.first(where: { $0.0 == 0 })?.2
            let rightAngle = candidates.first(where: { $0.0 == 1 })?.2
            if exercise.usesUpperBodySide {
                for candidate in candidates where candidate.3 == nil && candidate.1 >= 0.47 {
                    sideActivity.observe(side: candidate.0, angle: candidate.2,
                                         startAngle: exercise.startAngle,
                                         startsHigh: exercise.startIsHigh)
                }
            }
            // Auto prioritizes the moving arm (when the old arm is at rest),
            // otherwise requires sustained quality and angle continuity.
            // Asymmetric leg poses pause rather than merge incompatible limbs.
            let previousSide = preferredSide
            let best: (Int, Float, Double, String?)?
            let continuityLimit: Double = exercise == .lunge ? 12 : 22
            func compatible(_ candidate: (Int, Float, Double, String?)) -> Bool {
                guard candidate.3 == nil else { return false }
                guard let lastGoodAngle, frameNumber - lastGoodFrame <= 14 else { return true }
                return abs(candidate.2 - lastGoodAngle) <= continuityLimit
            }
            switch chosenSide {
            case .left, .right:
                let requested = chosenSide == .left ? 0 : 1
                best = candidates.first(where: { $0.0 == requested })
                preferredSide = requested
                missingPreferredFrames = 0
                betterSideFrames = 0
            case .automatic:
                if let preferredSide, let current = candidates.first(where: { $0.0 == preferredSide }) {
                    missingPreferredFrames = 0
                    if let other = candidates.first(where: { $0.0 != preferredSide }) {
                        let selectedNearStart = exercise.startIsHigh
                            ? current.2 >= exercise.startAngle - 19
                            : current.2 <= exercise.startAngle + 19
                        let activeArmSwitch = exercise.usesUpperBodySide &&
                            current.3 == nil && other.3 == nil && selectedNearStart &&
                            sideActivity.movingSideIsBetter(other.0, than: preferredSide)
                        let qualitySwitch = other.1 > current.1 + 0.16 && compatible(other)
                        if activeArmSwitch || qualitySwitch {
                            betterSideFrames += 1
                        } else { betterSideFrames = 0 }
                        if betterSideFrames >= (activeArmSwitch ? 2 : 7) {
                            best = other
                            self.preferredSide = other.0
                            betterSideFrames = 0
                        } else { best = current }
                    } else {
                        betterSideFrames = 0
                        best = current
                    }
                } else if let previous = preferredSide {
                    missingPreferredFrames += 1
                    let lastSideNearStart = lastGoodAngle.map {
                        exercise.startIsHigh ? $0 >= exercise.startAngle - 19
                                             : $0 <= exercise.startAngle + 19
                    } ?? false
                    if missingPreferredFrames >= 2,
                       let other = candidates.filter({ candidate in
                           guard candidate.0 != previous && candidate.3 == nil else { return false }
                           return compatible(candidate) ||
                               (exercise.usesUpperBodySide && lastSideNearStart &&
                                sideActivity.movingSideIsBetter(candidate.0, than: previous))
                       }).max(by: { $0.1 < $1.1 }) {
                        best = other
                        self.preferredSide = other.0
                        missingPreferredFrames = 0
                        betterSideFrames = 0
                    } else {
                        // No trustworthy transfer yet: freeze rep state until
                        // the original side reappears or the timeout resets it.
                        best = nil
                    }
                } else {
                    let valid = candidates.filter { $0.3 == nil }
                    let eligible = valid.isEmpty ? candidates : valid
                    if let chosen = sideActivity.initialChoice(
                        leftConfidence: eligible.first(where: { $0.0 == 0 }).map { Double($0.1) },
                        rightConfidence: eligible.first(where: { $0.0 == 1 }).map { Double($0.1) }) {
                        best = eligible.first(where: { $0.0 == chosen })
                    } else { best = nil }
                    preferredSide = best?.0
                }
            }
            // Only the fresh joints required by this exercise influence the
            // on-screen framing/quality guidance. Cached points are useful for
            // brief recovery but must not be presented as fresh detections.
            func jointsForSide(_ index: Int) -> [Joint] {
                let side = sides[index]
                switch exercise {
                case .pushUp: return [side.0, side.1, side.2, side.3, side.4, side.5]
                case .squat, .lunge, .calfRaise, .legExtension: return [side.3, side.4, side.5]
                case .curl, .hammerCurl, .shoulderPress, .tricepsExtension: return [side.0, side.1, side.2]
                case .lateralRaise, .frontRaise: return [side.0, side.1, side.3]
                case .gluteBridge: return [side.0, side.3, side.4]
                }
            }
            let sideToAssess: Int = best?.0 ?? preferredSide ??
                ((jointsForSide(1).filter { (all[$0]?.confidence ?? 0) >= 0.48 }.count >
                  jointsForSide(0).filter { (all[$0]?.confidence ?? 0) >= 0.48 }.count) ? 1 : 0)
            let required = jointsForSide(sideToAssess)
            let visible = required.filter { (all[$0]?.confidence ?? 0) >= 0.48 }.count
            let nearEdge = required.contains { name in
                guard let p = all[name], p.confidence >= 0.42 else { return false }
                return p.location.x < 0.055 || p.location.x > 0.945 ||
                       p.location.y < 0.055 || p.location.y > 0.945
            }
            let guidance: String
            if nearEdge {
                guidance = "Step farther back and keep all working joints inside the frame"
            } else if visible < required.count {
                guidance = "Reposition the camera so your \(exercise == .squat || exercise == .lunge ? "hip, knee and ankle" : "working joints") are visible"
            } else if best == nil {
                guidance = "Stand side-on with even lighting and your whole body in view"
            } else if best!.1 < 0.58 {
                guidance = "Improve lighting or expose your joints for clearer tracking"
            } else {
                guidance = "Good framing — keep the measured side in view"
            }
            let sideChanged = previousSide != nil && best != nil && best?.0 != previousSide
            if let best {
                let shoulderJoint: Joint = best.0 == 0 ? .leftShoulder : .rightShoulder
                let wristJoint: Joint = best.0 == 0 ? .leftWrist : .rightWrist
                let shoulder = skeleton[shoulderJoint]
                let wrist = skeleton[wristJoint]
                // Apple Vision's normalized y increases upward.
                let overhead = shoulder.flatMap { sh in wrist.map { $0.y > sh.y + 0.10 } }
                let atBottom = shoulder.flatMap { sh in wrist.map { $0.y < sh.y + 0.10 } }
                var fusedAngle = best.2
                var hipRatio = squatHipRatios[best.0]
                if exercise == .squat,
                   let opposite = candidates.first(where: { $0.0 != best.0 && $0.3 == nil }),
                   abs(opposite.2 - best.2) <= 22, opposite.1 >= 0.48 {
                    let a = Double(best.1), b = Double(opposite.1)
                    fusedAngle = (best.2 * a + opposite.2 * b) / (a + b)
                    if let currentHip = hipRatio, let otherHip = squatHipRatios[opposite.0],
                       abs(currentHip - otherHip) <= 0.18 {
                        hipRatio = (currentHip * a + otherHip * b) / (a + b)
                    }
                }
                lastGoodAngle = best.2
                lastGoodFrame = frameNumber
                onReading?(CoachReading(angle: fusedAngle, skeleton: skeleton, formProblem: best.3,
                                        overheadReached: overhead, pressStartPosition: atBottom,
                                        leftAngle: leftAngle, rightAngle: rightAngle,
                                        trackedSide: best.0 == 0 ? "Left" : "Right",
                                        trackingConfidence: best.1, changedSide: sideChanged,
                                        visibleRequiredJoints: visible, requiredJointCount: required.count,
                                        cameraGuidance: guidance, squatHipRatio: hipRatio))
            } else {
                onReading?(CoachReading(angle: nil, skeleton: skeleton,
                                        formProblem: "Keep the required joints visible",
                                        overheadReached: nil, pressStartPosition: nil,
                                        leftAngle: leftAngle, rightAngle: rightAngle,
                                        trackedSide: preferredSide == 0 ? "Left" : (preferredSide == 1 ? "Right" : nil),
                                        trackingConfidence: 0, changedSide: false,
                                        visibleRequiredJoints: visible, requiredJointCount: required.count,
                                        cameraGuidance: guidance))
            }
        } catch {
            onReading?(CoachReading(angle: nil, skeleton: [:], formProblem: "Pose tracking temporarily unavailable", overheadReached: nil, pressStartPosition: nil,
                                    leftAngle: nil, rightAngle: nil, trackedSide: nil, trackingConfidence: 0, changedSide: false,
                                        visibleRequiredJoints: 0, requiredJointCount: 3, cameraGuidance: "Step back until the full body is visible"))
        }
    }
}

// MARK: - Session and repetition state machine
final class CameraCoachEngine: ObservableObject {
    @Published private(set) var repetitions = 0
    @Published private(set) var feedback = "Camera is off"
    @Published private(set) var measuredAngle: Double?
    @Published private(set) var leftAngle: Double?
    @Published private(set) var rightAngle: Double?
    @Published private(set) var trackedSide = "—"
    @Published private(set) var trackingConfidence: Float = 0
    @Published private(set) var cameraGuidance = "Place your phone sideways with your working joints visible"
    @Published private(set) var visibleRequiredJoints = 0
    @Published private(set) var requiredJointCount = 3
    @Published private(set) var partialReps = 0
    @Published private(set) var recentSideSwitch = ""
    @Published private(set) var movementPhase = "Find start"
    @Published private(set) var skeleton: [Joint: CGPoint] = [:]
    @Published private(set) var cameraReady = false
    @Published private(set) var permissionDenied = false
    @Published private(set) var aiStatus = "AI not initialized"
    @Published private(set) var aiAvailable = false
    @Published private(set) var recognizedExercise = "—"
    @Published private(set) var recognitionConfidence: Float = 0
    private var latestPrediction: AresExercisePrediction?
    @Published private(set) var starting = false
    let session = AVCaptureSession()

    private let captureQueue = DispatchQueue(label: "ares.camera.capture", qos: .userInitiated)
    private let processor = CoachPoseProcessor()
    private var configured = false
    private var wantsCamera = false
    private var exercise: CameraCoachExercise = .pushUp
    private var repCounter = CoachRepCounter()
    private var squatDepth = CoachSquatDepthTracker()
    private var sidePreference: CoachTrackingSide = .automatic
    private var smoothAngle: Double?
    private var feedbackHoldUntil: TimeInterval = 0
    private var sideSwitchNoticeUntil: TimeInterval = 0
    // Classifier probabilities vary over a moving 30-frame window. A recent
    // positive classification is evidence for a completed rep, not a reason
    // to erase the pose state on every intervening frame.
    private var lastMatchingAIAt: Date?

    func start(_ selected: CameraCoachExercise) {
        guard !wantsCamera else { return }
        wantsCamera = true
        exercise = selected
        processor.exercise = selected
        permissionDenied = false
        starting = true
        feedback = "Checking camera permission…"
        resetCycle()
        latestPrediction = nil
        recognizedExercise = "—"
        recognitionConfidence = 0
        lastMatchingAIAt = nil
        aiStatus = "Preparing on-device classifier…"
        let authorization = AVCaptureDevice.authorizationStatus(for: .video)
        if authorization == .authorized { configureAndStart(); return }
        if authorization == .denied || authorization == .restricted {
            wantsCamera = false; starting = false; permissionDenied = true
            feedback = "Camera permission is disabled"
            return
        }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self, self.wantsCamera else { return }
                if granted { self.configureAndStart() }
                else {
                    self.wantsCamera = false; self.starting = false
                    self.permissionDenied = true; self.feedback = "Camera permission denied"
                }
            }
        }
    }

    private func configureAndStart() {
        captureQueue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .medium
                guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
                      let input = try? AVCaptureDeviceInput(device: camera), self.session.canAddInput(input) else {
                    self.session.commitConfiguration()
                    DispatchQueue.main.async { self.starting = false; self.wantsCamera = false; self.feedback = "Front camera unavailable — use a physical iPhone" }
                    return
                }
                self.session.addInput(input)
                let output = AVCaptureVideoDataOutput()
                // MediaPipe's MPImage(sampleBuffer:) requires BGRA camera frames.
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
                output.alwaysDiscardsLateVideoFrames = true
                guard self.session.canAddOutput(output) else {
                    self.session.commitConfiguration()
                    DispatchQueue.main.async { self.starting = false; self.wantsCamera = false; self.feedback = "Camera output unavailable" }
                    return
                }
                self.session.addOutput(output)
                output.setSampleBufferDelegate(self.processor, queue: self.captureQueue)
                self.session.commitConfiguration()
                self.configured = true
            }
            self.processor.resetAI()
            self.processor.chooseSide(self.sidePreference)
            let status = self.processor.prepareAI()
            let enabled = self.processor.aiAvailable
            self.processor.onClassification = { [weak self] prediction in
                DispatchQueue.main.async {
                    guard let self, self.wantsCamera else { return }
                    // A nil result means the model is warming up or landmarks
                    // briefly disappeared. Don't destroy the current rep.
                    guard let prediction else { return }
                    self.latestPrediction = prediction
                    self.recognizedExercise = prediction.label
                    self.recognitionConfidence = prediction.confidence
                    if CameraCoachExercise.match(prediction.label) == self.exercise,
                       prediction.confidence >= 0.60 {
                        self.lastMatchingAIAt = prediction.timestamp
                    }
                }
            }
            self.processor.onReading = { [weak self] reading in
                DispatchQueue.main.async { self?.receive(reading) }
            }
            DispatchQueue.main.async {
                guard self.wantsCamera else { return }
                self.aiStatus = status
                self.aiAvailable = enabled
            }
            // A pending stop is always queued after this start operation.
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async {
                guard self.wantsCamera else { return }
                self.starting = false; self.cameraReady = true
                self.feedback = "Hold the starting position to arm the counter"
            }
        }
    }

    func stop() {
        wantsCamera = false
        cameraReady = false
        starting = false
        skeleton = [:]
        measuredAngle = nil
        leftAngle = nil
        rightAngle = nil
        trackedSide = "—"
        trackingConfidence = 0
        visibleRequiredJoints = 0
        requiredJointCount = 3
        cameraGuidance = "Place your phone sideways with your working joints visible"
        recentSideSwitch = ""
        movementPhase = "Find start"
        feedback = "Camera is off"
        aiStatus = "AI not running"
        aiAvailable = false
        latestPrediction = nil
        recognizedExercise = "—"
        recognitionConfidence = 0
        lastMatchingAIAt = nil
        resetCycle()
        captureQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            self.processor.resetAI()
        }
    }

    func resetReps() {
        repetitions = 0
        partialReps = 0
        resetCycle()
        feedback = "Hold the starting position"
    }

    func selectSide(_ side: CoachTrackingSide) {
        guard sidePreference != side else { return }
        sidePreference = side
        resetCycle() // Never blend left and right angles within one rep.
        measuredAngle = nil
        trackingConfidence = 0
        trackedSide = "—"
        feedback = "Tracking side changed — return to your starting position"
        captureQueue.async { [weak self] in self?.processor.chooseSide(side) }
    }

    private func resetCycle() {
        repCounter.reset()
        squatDepth.reset()
        movementPhase = repCounter.phase.rawValue
        smoothAngle = nil
        feedbackHoldUntil = 0
        recentSideSwitch = ""
    }

    private func receive(_ reading: CoachReading) {
        guard wantsCamera, cameraReady else { return }
        let now = ProcessInfo.processInfo.systemUptime
        skeleton = reading.skeleton
        leftAngle = reading.leftAngle
        rightAngle = reading.rightAngle
        trackedSide = reading.trackedSide ?? "—"
        trackingConfidence = reading.trackingConfidence
        cameraGuidance = reading.cameraGuidance
        visibleRequiredJoints = reading.visibleRequiredJoints
        requiredJointCount = reading.requiredJointCount

        // Auto switches after sustained confidence evidence or when the
        // previous side was resting and the other arm starts moving.
        // Keep the ongoing phase rather than erasing a safely transferred rep.
        if reading.changedSide {
            recentSideSwitch = "Auto switched to \(trackedSide) — rep preserved"
            sideSwitchNoticeUntil = now + 2.5
            if let raw = reading.angle { smoothAngle = raw }
        } else if now >= sideSwitchNoticeUntil {
            recentSideSwitch = ""
        }
        guard let raw = reading.angle, reading.trackingConfidence >= 0.40 else {
            let update = repCounter.update(tracked: false,
                                           formProblem: reading.formProblem,
                                           atStart: false, atFar: false,
                                           recognized: false, requiresRecognition: false,
                                           now: now)
            movementPhase = repCounter.phase.rawValue
            measuredAngle = nil
            // Preserve the filter briefly across a missing frame. It will be
            // cleared if the state machine gives up tracking entirely.
            if repCounter.phase == .waitingForStart { smoothAngle = nil }
            feedback = update.feedback + " · " + cameraGuidance
            return
        }
        let filtered = smoothAngle.map { 0.50 * $0 + 0.50 * raw } ?? raw
        smoothAngle = filtered
        measuredAngle = filtered

        let squatState = exercise == .squat
            ? squatDepth.evaluate(kneeAngle: filtered, hipRatio: reading.squatHipRatio) : nil
        let atStart = squatState?.atStart ?? (exercise.atStart(filtered) &&
            (exercise != .shoulderPress || reading.pressStartPosition == true))
        let atFar = squatState?.atBottom ?? (exercise.atFar(filtered) &&
            (exercise != .shoulderPress || reading.overheadReached == true))
        let progress = squatState?.progress ?? exercise.rangeProgress(filtered)
        // The user explicitly chose the exercise. Pose + depth/tempo checks
        // decide the count; intermittent classification must not block squats.
        // The separate AI panel still reports exercise recognition, if present.
        let update = repCounter.update(tracked: true,
                                       formProblem: reading.formProblem,
                                       atStart: atStart, atFar: atFar,
                                       progress: progress,
                                       recognized: true,
                                       requiresRecognition: false,
                                       now: now)
        movementPhase = repCounter.phase.rawValue
        if update.counted {
            repetitions += 1
            feedback = "Rep \(repetitions) counted — full range detected"
            feedbackHoldUntil = now + 1.25
            return
        }
        if update.rejectedIncomplete {
            partialReps += 1
            feedback = "Incomplete rep — \(exercise.nearRangeCue.lowercased())"
            feedbackHoldUntil = now + 1.75
            return
        }
        if let problem = reading.formProblem {
            feedbackHoldUntil = 0
            feedback = problem
            return
        }
        if update.feedback.contains("did not verify") ||
           update.feedback.contains("rejected") || update.feedback.contains("timed out") {
            feedback = update.feedback
            feedbackHoldUntil = now + 1.6
            return
        }
        if now < feedbackHoldUntil { return }
        if reading.trackingConfidence < 0.52 {
            feedback = cameraGuidance
        } else if repCounter.phase == .atFar {
            feedback = exercise.returnCue
        } else if exercise == .squat && repCounter.phase == .ready &&
                  (squatState?.kneeTravel ?? 0) >= 23 &&
                  (squatState?.hipDrop ?? 0) < 0.15 {
            feedback = "Lower your hips a little farther, keeping your feet visible"
        } else if repCounter.phase == .ready && progress >= 0.72 {
            feedback = exercise.nearRangeCue
        } else if repCounter.phase == .ready && progress >= 0.15 {
            feedback = exercise.movementCue
        } else if repCounter.phase == .ready {
            feedback = AresL10n.tr("Ready — ") + AresL10n.tr(exercise.movementCue)
        } else {
            feedback = "Return to the starting position and hold still"
        }
    }
}

// MARK: - Preview-attached skeleton (uses the preview layer coordinate conversion)
// A separate SwiftUI GeometryReader drew joints against the full view and
// ignored AVLayerVideoGravity.resizeAspect letterboxing. These CoreAnimation
// paths are converted by the actual AVCaptureVideoPreviewLayer instead.
private final class CoachPreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    private let boneLayer = CAShapeLayer()
    private let activeBoneLayer = CAShapeLayer()
    private let jointLayer = CAShapeLayer()
    private let activeJointLayer = CAShapeLayer()
    private var currentJoints: [Joint: CGPoint] = [:]
    private var activeSide = "—"
    private let bones: [(Joint, Joint)] = [
        (.neck, .leftShoulder), (.neck, .rightShoulder),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.leftShoulder, .leftHip), (.rightShoulder, .rightHip),
        (.leftHip, .rightHip), (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle)
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        previewLayer.videoGravity = .resizeAspect
        clipsToBounds = true
        boneLayer.strokeColor = UIColor.white.withAlphaComponent(0.55).cgColor
        boneLayer.lineWidth = 2
        boneLayer.lineCap = .round
        boneLayer.fillColor = UIColor.clear.cgColor
        activeBoneLayer.strokeColor = UIColor.white.cgColor
        activeBoneLayer.lineWidth = 3.5
        activeBoneLayer.lineCap = .round
        activeBoneLayer.fillColor = UIColor.clear.cgColor
        jointLayer.fillColor = UIColor.white.withAlphaComponent(0.85).cgColor
        activeJointLayer.fillColor = UIColor.systemBlue.cgColor
        for shape in [boneLayer, activeBoneLayer, jointLayer, activeJointLayer] {
            previewLayer.addSublayer(shape)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        drawSkeleton()
    }

    func updateSkeleton(_ joints: [Joint: CGPoint], activeSide: String) {
        currentJoints = joints
        self.activeSide = activeSide
        drawSkeleton()
    }

    private func drawSkeleton() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        func videoPoint(_ p: CGPoint) -> CGPoint {
            let capturePoint = CGPoint(x: min(1, max(0, p.x)),
                                       y: min(1, max(0, 1 - p.y)))
            return previewLayer.layerPointConverted(fromCaptureDevicePoint: capturePoint)
        }
        func isActive(_ joint: Joint) -> Bool {
            let key = joint.rawValue.rawValue.lowercased()
            return (activeSide == "Left" && key.contains("left")) ||
                   (activeSide == "Right" && key.contains("right"))
        }
        let allBones = UIBezierPath()
        let activeBones = UIBezierPath()
        for (a, b) in bones {
            guard let first = currentJoints[a], let second = currentJoints[b] else { continue }
            let path = isActive(a) && isActive(b) ? activeBones : allBones
            path.move(to: videoPoint(first))
            path.addLine(to: videoPoint(second))
        }
        let joints = UIBezierPath()
        let activeJoints = UIBezierPath()
        for (name, p) in currentJoints {
            let active = isActive(name)
            let diameter: CGFloat = active ? 10 : 6
            let point = videoPoint(p)
            (active ? activeJoints : joints).append(UIBezierPath(ovalIn: CGRect(
                x: point.x - diameter/2, y: point.y - diameter/2,
                width: diameter, height: diameter)))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        boneLayer.path = allBones.cgPath
        activeBoneLayer.path = activeBones.cgPath
        jointLayer.path = joints.cgPath
        activeJointLayer.path = activeJoints.cgPath
        CATransaction.commit()
    }
}

private struct CoachCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let joints: [Joint: CGPoint]
    let trackedSide: String
    func makeUIView(context: Context) -> CoachPreviewUIView {
        let view = CoachPreviewUIView()
        view.previewLayer.session = session
        return view
    }
    func updateUIView(_ view: CoachPreviewUIView, context: Context) {
        view.updateSkeleton(joints, activeSide: trackedSide)
    }
}

struct CameraCoachView: View {
    let exerciseName: String
    init(exerciseName: String = "Squat") {
        self.exerciseName = exerciseName
        self._selectedExercise = State(initialValue: CameraCoachExercise.match(exerciseName) ?? .squat)
    }

    @State private var selectedExercise: CameraCoachExercise
    @StateObject private var engine = CameraCoachEngine()
    @State private var sidePreference: CoachTrackingSide = .automatic
    @State private var showTrackingOptions = false
    @State private var showMovementDetails = false
    @State private var showAIInfo = false
    @State private var showingResetConfirmation = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var exercise: CameraCoachExercise { selectedExercise }

    // This reports landmark visibility, not the quality of a user's technique.
    private var trackingMessage: String {
        guard engine.cameraReady else { return "Camera off" }
        if engine.trackingConfidence == 0 { return "No pose" }
        if engine.trackingConfidence < 0.54 { return "Adjust camera" }
        if engine.trackingConfidence < 0.70 { return "Fair tracking" }
        return "Good tracking"
    }
    private var trackingColor: Color {
        guard engine.cameraReady else { return AresPalette.secondaryLabel }
        if engine.trackingConfidence >= 0.70 { return AresPalette.success }
        if engine.trackingConfidence >= 0.54 { return AresPalette.warning }
        return AresPalette.destructive
    }
    private var trackingIcon: String {
        guard engine.cameraReady else { return "camera.fill" }
        if engine.trackingConfidence >= 0.70 { return "checkmark.circle.fill" }
        return "exclamationmark.circle.fill"
    }
    private var needsFramingHelp: Bool {
        engine.cameraReady && engine.trackingConfidence < 0.54
    }
    private var coachIcon: String {
        if !engine.cameraReady { return "figure.strengthtraining.traditional" }
        let message = engine.feedback.lowercased()
        if message.contains("rep ") && message.contains("counted") { return "checkmark.circle.fill" }
        if message.contains("incomplete") || message.contains("rejected") { return "exclamationmark.circle.fill" }
        if message.contains("tracking") || message.contains("camera") { return "viewfinder" }
        return "waveform.path.ecg"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                heading
                primaryCameraButton
                cameraPanel
                repetitionPanel
                liveCoachPanel
                trackingPanel
                movementDetailsPanel
                aiPanel
                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        showingResetConfirmation = true
                    } label: {
                        Label("Reset counts", systemImage: "arrow.counterclockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .disabled(engine.repetitions == 0 && engine.partialReps == 0)
                    Spacer()
                }
                if engine.permissionDenied {
                    Label("Allow camera access in Settings → Privacy & Security → Camera.", systemImage: "lock.slash")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AresPalette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("For loose clothing, keep the working joints in view and use even lighting. Briefly hidden joints are tolerated, but fully obscured joints cannot be measured reliably. Camera processing stays on this device.")
                    .font(.footnote)
                    .foregroundStyle(AresPalette.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(AresPalette.background.ignoresSafeArea())
        .tint(AresPalette.accent)
        .navigationTitle("Camera Coach")
        .navigationBarTitleDisplayMode(.inline)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: engine.cameraReady)
        .sensoryFeedback(.success, trigger: engine.repetitions)
        .confirmationDialog("Reset repetition counts?", isPresented: $showingResetConfirmation, titleVisibility: .visible) {
            Button("Reset valid and incomplete reps", role: .destructive) { engine.resetReps() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Both totals will return to zero. This cannot be undone.")
        }
        .onDisappear { engine.stop() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { engine.stop() } }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center) {
                Text("ARES  /  CAMERA COACH")
                    .font(.caption.weight(.bold))
                    .tracking(1.4)
                    .foregroundStyle(AresPalette.accent)
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    Circle().fill(engine.cameraReady ? AresPalette.success : AresPalette.secondaryLabel)
                        .frame(width: 7, height: 7)
                    Text(engine.cameraReady ? "LIVE" : "OFFLINE")
                        .font(.caption2.weight(.bold))
                        .tracking(0.6)
                }
                .foregroundStyle(AresPalette.label)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(AresPalette.card, in: Capsule())
            }
            Text(AresL10n.tr(exercise.title))
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(AresPalette.label)
                .minimumScaleFactor(0.75)
                .lineLimit(2)
            HStack(spacing: 8) {
                Label("Exercise", systemImage: "figure.strengthtraining.traditional")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AresPalette.label)
                Spacer(minLength: 2)
                Picker("Exercise", selection: $selectedExercise) {
                    ForEach(CameraCoachExercise.allCases) { item in
                        Text(AresL10n.tr(item.title)).tag(item)
                    }
                }
                .pickerStyle(.menu)
                .font(.subheadline.weight(.semibold))
                .tint(AresPalette.accent)
                .disabled(engine.cameraReady || engine.starting)
                .onChange(of: selectedExercise) { _, _ in engine.resetReps() }
                .accessibilityHint("Stop the camera before choosing another exercise")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 12))
            Text(AresL10n.tr(exercise.instructions))
                .font(.subheadline)
                .foregroundStyle(AresPalette.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cameraPanel: some View {
        ZStack {
            AresPalette.cameraBackground
            if engine.cameraReady {
                CoachCameraPreview(session: engine.session,
                                   joints: engine.skeleton,
                                   trackedSide: engine.trackedSide)
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Label(AresL10n.tr(trackingMessage), systemImage: trackingIcon)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AresPalette.onCamera)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(AresPalette.cameraOverlay, in: Capsule())
                        Spacer(minLength: 0)
                        Text(engine.trackedSide == "—" ? "Finding side" : "\(AresL10n.tr(engine.trackedSide)) side")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AresPalette.onCamera)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(AresPalette.cameraOverlay, in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if needsFramingHelp {
                        Label(AresL10n.tr(engine.cameraGuidance), systemImage: "viewfinder")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AresPalette.onCamera)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AresPalette.cameraOverlay, in: RoundedRectangle(cornerRadius: 12))
                            .transition(.opacity)
                    }
                }
                .padding(12)
                .allowsHitTesting(false)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: needsFramingHelp)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: engine.starting ? "hourglass" : "camera.viewfinder")
                        .font(.system(size: 42, weight: .light))
                        .accessibilityHidden(true)
                    Text(engine.starting ? "Starting camera…" : "Ready when you are")
                        .font(.title3.weight(.bold))
                    Text(engine.starting
                         ? "Preparing pose tracking on your device."
                         : "Start your camera to see joint tracking, live reps and coaching cues.")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(AresPalette.onCamera.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(AresPalette.onCamera)
                .padding(22)
            }
        }
        // A shorter preview makes the camera controls and coaching visible sooner.
        // The camera layer uses aspect-fit, so the skeleton remains aligned.
        .aspectRatio(4.0 / 5.0, contentMode: .fit)
        .frame(maxWidth: 440)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(AresPalette.separator, lineWidth: 1))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(engine.cameraReady
            ? "Camera active. \(trackingMessage). Tracking \(AresL10n.tr(engine.trackedSide)) side."
            : "Camera inactive")
    }

    private var primaryCameraButton: some View {
        Button {
            if engine.cameraReady || engine.starting { engine.stop() }
            else { engine.start(exercise) }
        } label: {
            Label(engine.cameraReady || engine.starting ? "Stop camera" : "Start camera",
                  systemImage: engine.cameraReady || engine.starting ? "stop.fill" : "camera.fill")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 54)
        }
        .buttonStyle(.borderedProminent)
        .tint(engine.cameraReady || engine.starting ? AresPalette.destructive : AresPalette.accent)
        .accessibilityHint("Starts or stops the on-device camera session")
    }

    private var repetitionPanel: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("VALID REPS")
                    .font(.caption.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(AresPalette.onProminentSecondary)
                Text("\(engine.repetitions)")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(AresPalette.onAccent)
                    .accessibilityLabel("\(engine.repetitions) valid repetitions")
                Text("\(engine.partialReps) incomplete · not counted")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AresPalette.onProminentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 3)
            Rectangle()
                .fill(AresPalette.onProminentSecondary.opacity(0.4))
                .frame(width: 1, height: 67)
                .accessibilityHidden(true)
            VStack(alignment: .trailing, spacing: 5) {
                Text("JOINT ANGLE")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AresPalette.onProminentSecondary)
                Text(engine.measuredAngle.map { "\(Int($0))°" } ?? "—")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AresPalette.onAccent)
                    .minimumScaleFactor(0.75)
                Text(AresL10n.tr(engine.movementPhase))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AresPalette.onProminentSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(17)
        .frame(maxWidth: .infinity)
        .background(AresPalette.prominent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: engine.repetitions)
    }

    private var liveCoachPanel: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: coachIcon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AresPalette.accent)
                .frame(width: 25)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("LIVE COACH")
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(AresPalette.label)
                Text(AresL10n.tr(engine.feedback))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AresPalette.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var trackingPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: trackingIcon)
                    .foregroundStyle(trackingColor)
                    .accessibilityHidden(true)
                Text("TRACKING QUALITY")
                    .font(.caption.weight(.bold))
                    .tracking(0.6)
                    .foregroundStyle(AresPalette.label)
                Spacer(minLength: 3)
                Text(AresL10n.tr(trackingMessage))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(trackingColor)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(AresPalette.cardInset, in: Capsule())
            }
            HStack(alignment: .firstTextBaseline) {
                Text(engine.cameraReady
                     ? "\(engine.visibleRequiredJoints) of \(engine.requiredJointCount) key joints visible"
                     : "Start the camera to check visibility")
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.secondaryLabel)
                Spacer(minLength: 2)
                if engine.cameraReady {
                    Text("\(Int(engine.trackingConfidence * 100))%")
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(AresPalette.label)
                }
            }
            ProgressView(value: Double(max(0, min(1, engine.trackingConfidence))))
                .tint(trackingColor)
                .accessibilityLabel("Pose detection confidence")
                .accessibilityValue("\(Int(engine.trackingConfidence * 100)) percent")
            if engine.cameraReady && engine.trackingConfidence < 0.70 {
                Label(AresL10n.tr(engine.cameraGuidance), systemImage: "lightbulb")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AresPalette.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            DisclosureGroup(isExpanded: $showTrackingOptions) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("CHOOSE BODY SIDE")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AresPalette.secondaryLabel)
                    Picker("Tracking side", selection: $sidePreference) {
                        ForEach(CoachTrackingSide.allCases) { side in
                            Text(AresL10n.tr(side.rawValue)).tag(side)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Side used for repetition counting")
                    .onChange(of: sidePreference) { _, selected in engine.selectSide(selected) }
                    Text("Auto can follow the moving arm instead of a resting one. For active reps it only changes sides when the transfer appears safe. Manual Left/Right restarts the current rep, not your totals.")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 9)
            } label: {
                Label("Tracking options", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AresPalette.label)
                    .frame(minHeight: 32, alignment: .leading)
            }
            .tint(AresPalette.accent)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: showTrackingOptions)
        }
        .padding(16)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var movementDetailsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup(isExpanded: $showMovementDetails) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        angleTile("LEFT JOINT", engine.leftAngle, selected: engine.trackedSide == "Left")
                        angleTile("RIGHT JOINT", engine.rightAngle, selected: engine.trackedSide == "Right")
                    }
                    if !engine.recentSideSwitch.isEmpty {
                        Label(AresL10n.tr(engine.recentSideSwitch), systemImage: "arrow.left.arrow.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AresPalette.success)
                    }
                    Text("Currently following: \(AresL10n.tr(engine.trackedSide)) · Movement stage: \(AresL10n.tr(engine.movementPhase))")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                .padding(.top, 8)
            } label: {
                HStack {
                    Label("Joint details", systemImage: "figure.stand")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AresPalette.label)
                    Spacer(minLength: 4)
                    Text(AresL10n.tr(engine.movementPhase))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AresPalette.label)
                }
                .frame(minHeight: 30)
            }
            .tint(AresPalette.accent)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: showMovementDetails)
        }
        .padding(16)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var aiPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup(isExpanded: $showAIInfo) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(AresL10n.tr(engine.aiStatus))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AresPalette.label)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(engine.aiAvailable
                         ? "Recognized: \(engine.recognizedExercise) · \(Int(engine.recognitionConfidence * 100))% model confidence"
                         : "Recognition inactive. Pose-based counting remains available for the selected exercise.")
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.label)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("The AI classifier is supplemental. Counts use the selected exercise's pose, motion and timing checks; tracking confidence is not a form score.")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 10)
            } label: {
                HStack(spacing: 8) {
                    Label("AI exercise check", systemImage: "cpu")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AresPalette.label)
                    Spacer(minLength: 4)
                    Text(engine.cameraReady ? (engine.aiAvailable ? "Active" : "Unavailable") : "Standby")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                .frame(minHeight: 32)
            }
            .tint(AresPalette.accent)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: showAIInfo)
        }
        .padding(16)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func angleTile(_ name: String, _ value: Double?, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(AresL10n.tr(name))
                .font(.caption2.weight(.bold))
                .tracking(0.6)
                .foregroundStyle(selected ? AresPalette.accent : AresPalette.secondaryLabel)
            Text(value.map { "\(Int($0))°" } ?? "—")
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(AresPalette.label)
            if selected {
                Label("IN USE", systemImage: "checkmark.circle.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AresPalette.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(selected ? AresPalette.accent : AresPalette.separator, lineWidth: selected ? 1.5 : 1))
    }
}
