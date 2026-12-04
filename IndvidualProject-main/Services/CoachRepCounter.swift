import Foundation

// Deterministic, offline movement state machine. Vision/Core ML remain outside
// this type so missing frames and classification delays do not invent reps.
nonisolated struct CoachRepCounter {
    enum Phase: String {
        case waitingForStart = "Find start"
        case ready = "Ready"
        case atFar = "Return"
    }

    struct Result {
        let counted: Bool
        let feedback: String
        let rejectedIncomplete: Bool

        init(counted: Bool = false, feedback: String, rejectedIncomplete: Bool = false) {
            self.counted = counted
            self.feedback = feedback
            self.rejectedIncomplete = rejectedIncomplete
        }
    }

    private(set) var phase: Phase = .waitingForStart
    private var startFrames = 0
    private var farFrames = 0
    private var missingFrames = 0
    private var invalidFormFrames = 0
    private var departedAt: TimeInterval?
    private var farReachedAt: TimeInterval?
    private var lastCountedAt = -Double.infinity
    private var peakProgress = 0.0
    private let requiredStableFrames = 2
    private let maxMissingFrames = 7 // ~0.45s at ~15 processed fps

    mutating func reset(keepCooldown: Bool = false) {
        phase = .waitingForStart
        startFrames = 0
        farFrames = 0
        missingFrames = 0
        invalidFormFrames = 0
        departedAt = nil
        farReachedAt = nil
        peakProgress = 0
        if !keepCooldown { lastCountedAt = -Double.infinity }
    }

    private mutating func finishAndRearm() {
        phase = .ready
        startFrames = 0
        farFrames = 0
        departedAt = nil
        farReachedAt = nil
        peakProgress = 0
    }

    mutating func update(
        tracked: Bool,
        formProblem: String?,
        atStart: Bool,
        atFar: Bool,
        progress: Double = 0,
        recognized: Bool,
        requiresRecognition: Bool,
        now: TimeInterval
    ) -> Result {
        guard tracked else {
            missingFrames += 1
            if missingFrames >= maxMissingFrames {
                reset(keepCooldown: true)
                return Result(feedback: formProblem ?? "Tracking lost — return fully into view")
            }
            return Result(feedback: "Tracking briefly obscured — hold your position")
        }
        missingFrames = 0

        if let formProblem {
            invalidFormFrames += 1
            if invalidFormFrames >= 3 { reset(keepCooldown: true) }
            return Result(feedback: formProblem)
        }
        invalidFormFrames = 0
        let p = progress.isFinite ? min(1, max(0, progress)) : 0

        switch phase {
        case .waitingForStart:
            startFrames = atStart ? startFrames + 1 : 0
            if startFrames >= requiredStableFrames {
                finishAndRearm()
                return Result(feedback: "Ready — start a controlled repetition")
            }
            return Result(feedback: "Hold the starting position to begin")

        case .ready:
            // An incomplete outbound movement returning to start must never
            // count. Require enough travel to rule out harmless joint jitter.
            if atStart {
                if let departure = departedAt,
                   peakProgress >= 0.30,
                   now - departure >= 0.22 {
                    finishAndRearm()
                    return Result(feedback: "Partial rep — reach the full range before returning",
                                  rejectedIncomplete: true)
                }
                departedAt = nil
                peakProgress = 0
                farFrames = 0
                return Result(feedback: "Ready — begin a controlled repetition")
            }
            if departedAt == nil { departedAt = now }
            peakProgress = max(peakProgress, p)
            if let departure = departedAt, now - departure > 7.0 {
                reset(keepCooldown: true)
                return Result(feedback: "Rep timed out — reset to the starting position")
            }
            if atFar {
                farFrames += 1
                if farFrames >= requiredStableFrames,
                   now - (departedAt ?? now) >= 0.12 {
                    phase = .atFar
                    farReachedAt = now
                    startFrames = 0
                    return Result(feedback: "Full range reached — return to start")
                }
            } else { farFrames = 0 }
            return Result(feedback: "Continue to the full range of motion")

        case .atFar:
            if let farReachedAt, now - farReachedAt > 8.0 {
                reset(keepCooldown: true)
                return Result(feedback: "Return timed out — reset your position")
            }
            startFrames = atStart ? startFrames + 1 : 0
            guard startFrames >= requiredStableFrames else {
                return Result(feedback: "Return all the way to your start position")
            }

            let totalTime = now - (departedAt ?? now)
            let returnTime = now - (farReachedAt ?? now)
            let acceptableTempo = totalTime >= 0.40 && totalTime <= 12.0 && returnTime >= 0.08
            let cooledDown = now - lastCountedAt >= 0.55
            finishAndRearm()
            guard acceptableTempo && cooledDown else {
                return Result(feedback: "Rep rejected — move smoothly without jumping angles")
            }
            guard !requiresRecognition || recognized else {
                // No deferred counting: the recognition was not confirmed.
                return Result(feedback: "Movement completed, but AI did not verify the exercise")
            }
            lastCountedAt = now
            return Result(counted: true, feedback: "Full repetition counted ✓")
        }
    }
}
