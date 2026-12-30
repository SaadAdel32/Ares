import Foundation

// Small, deterministic helpers shared by the live camera and offline tests.
// Neither helper relies on Core ML or any camera framework.

nonisolated struct CoachSideActivity {
    private var restAngles: [Double?] = [nil, nil]
    private(set) var motionScores: [Double] = [0, 0]

    mutating func reset() {
        restAngles = [nil, nil]
        motionScores = [0, 0]
    }

    // Activity is measured independently for each arm. A stationary arm must
    // not win Auto merely because its pose confidence is a few points higher.
    mutating func observe(side: Int, angle: Double, startAngle: Double, startsHigh: Bool) {
        guard (0...1).contains(side), angle.isFinite else { return }
        if restAngles[side] == nil { restAngles[side] = angle }
        let directionalTravel = startsHigh ? max(0, startAngle - angle) : max(0, angle - startAngle)
        let personalTravel = abs(angle - (restAngles[side] ?? angle))
        let travel = min(1.0, max(directionalTravel, personalTravel) / 36.0)
        motionScores[side] = max(travel, motionScores[side] * 0.74)
        // Gradually update the rest reference only when genuinely near rest.
        if directionalTravel < 7 && personalTravel < 10 {
            restAngles[side] = (restAngles[side] ?? angle) * 0.88 + angle * 0.12
        }
    }

    func movingSideIsBetter(_ proposed: Int, than current: Int) -> Bool {
        guard (0...1).contains(proposed), (0...1).contains(current) else { return false }
        return motionScores[proposed] >= 0.24 &&
               motionScores[proposed] > motionScores[current] + 0.18
    }

    func initialChoice(leftConfidence: Double?, rightConfidence: Double?) -> Int? {
        switch (leftConfidence, rightConfidence) {
        case (nil, nil): return nil
        case (.some, nil): return 0
        case (nil, .some): return 1
        case let (.some(left), .some(right)):
            // Choose the moving arm when there's a clear difference. Otherwise
            // select by landmark quality; an exact tie is neutral/stable (left).
            let leftScore = left + min(0.28, motionScores[0] * 0.30)
            let rightScore = right + min(0.28, motionScores[1] * 0.30)
            return leftScore >= rightScore ? 0 : 1
        }
    }
}

nonisolated struct CoachSquatDepthTracker {
    struct State {
        let atStart: Bool
        let atBottom: Bool
        let progress: Double
        let kneeTravel: Double
        let hipDrop: Double
    }

    private(set) var standingAngle: Double?
    private(set) var standingHipRatio: Double?

    mutating func reset() {
        standingAngle = nil
        standingHipRatio = nil
    }

    // Body-scaled vertical hip position helps when trouser fabric makes the
    // estimated knee angle noisy. Require knee flexion AND actual hip descent.
    mutating func evaluate(kneeAngle: Double, hipRatio: Double?) -> State {
        guard kneeAngle.isFinite else {
            return State(atStart: false, atBottom: false, progress: 0, kneeTravel: 0, hipDrop: 0)
        }
        let ratio = hipRatio.flatMap { $0.isFinite ? max(0, min(1.5, $0)) : nil }
        if kneeAngle >= 140 {
            if let old = standingAngle {
                standingAngle = max(old * 0.97 + kneeAngle * 0.03, kneeAngle * 0.94)
            } else { standingAngle = kneeAngle }
            if let ratio {
                standingHipRatio = max(standingHipRatio ?? ratio, ratio)
            }
        }
        let reference = max(140, min(177, standingAngle ?? 155))
        let kneeTravel = max(0, reference - kneeAngle)
        let hipDrop = max(0, (standingHipRatio ?? ratio ?? 0) - (ratio ?? standingHipRatio ?? 0))
        let atStart = kneeAngle >= max(137, reference - 14) &&
            (ratio == nil || standingHipRatio == nil || hipDrop <= 0.11)
        // The extra-depth path supports some baggy-clothing / off-axis knee
        // readings while still requiring meaningful hip drop and knee flexion.
        let atBottom = ratio != nil && standingHipRatio != nil &&
            ((kneeTravel >= 26 && kneeAngle <= 132 && hipDrop >= 0.15) ||
             (kneeTravel >= 21 && kneeAngle <= 141 && hipDrop >= 0.25))
        let kneePart = min(1.0, kneeTravel / 32.0)
        let hipPart = min(1.0, hipDrop / 0.20)
        let progress = min(1.0, kneePart * 0.52 + hipPart * 0.48)
        return State(atStart: atStart, atBottom: atBottom, progress: progress,
                     kneeTravel: kneeTravel, hipDrop: hipDrop)
    }
}
