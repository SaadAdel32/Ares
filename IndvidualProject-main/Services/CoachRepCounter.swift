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

/// How a one-limb exercise is performed.
nonisolated enum CoachHandMode: String, CaseIterable, Identifiable {
    /// One arm at a time or alternating: every arm's rep counts on its own.
    case single
    /// Both arms together: one rep only when both arms complete it together.
    case both
    var id: String { rawValue }
}

/// Counts the two sides (arms or legs) of a one-limb exercise.
///
/// Each side has its own `CoachRepCounter` (its own start/far/return cycle,
/// timing checks and cooldown), so one side's tracking never corrupts the
/// other's. Then, by mode:
/// - `.single`: every completed side rep is a rep (alternating sets give
///   separate left/right counts).
/// - `.both`: a rep counts once, when both sides complete a rep within
///   `pairWindow` of each other. A side that completes alone is reported as
///   unpaired (incomplete) instead of being counted.
nonisolated struct CoachSideBySideCounter {
    /// One frame of measurements for one side. `nil` input = side not tracked.
    struct Input {
        let formProblem: String?
        let atStart: Bool
        let atFar: Bool
        let progress: Double
    }

    struct Outcome {
        /// The side's own state-machine result.
        let result: CoachRepCounter.Result
        /// True when this update added a rep to `total`.
        let countedRep: Bool
    }

    var mode: CoachHandMode = .single
    /// How close together (seconds) both arms must finish in `.both` mode.
    static let pairWindow: TimeInterval = 1.0

    /// Index 0 and 1 are the two body sides (the caller decides which is which).
    private(set) var counters = [CoachRepCounter(), CoachRepCounter()]
    /// Completed reps per side (in `.both` mode, includes unpaired ones).
    private(set) var reps = [0, 0]
    private(set) var partialReps = [0, 0]
    /// Reps where both sides finished together (`.both` mode).
    private(set) var pairedReps = 0
    /// One side finished but the other didn't follow within the window.
    private(set) var unpairedReps = 0
    private var waitingSince: [TimeInterval?] = [nil, nil]

    var total: Int { mode == .both ? pairedReps : reps[0] + reps[1] }
    var incomplete: Int { partialReps[0] + partialReps[1] + unpairedReps }

    mutating func resetCycle() {
        for index in counters.indices { counters[index].reset() }
        waitingSince = [nil, nil]
    }

    mutating func resetCounts() {
        resetCycle()
        reps = [0, 0]
        partialReps = [0, 0]
        pairedReps = 0
        unpairedReps = 0
    }

    func phase(_ side: Int) -> CoachRepCounter.Phase { counters[side].phase }

    /// The side that finished and is waiting for the other one (`.both` mode).
    var sideWaitingForPartner: Int? { waitingSince.firstIndex { $0 != nil } }

    mutating func update(side: Int, input: Input?, now: TimeInterval) -> Outcome {
        guard counters.indices.contains(side) else { return Outcome(result: .init(feedback: ""), countedRep: false) }
        let result: CoachRepCounter.Result
        if let input {
            result = counters[side].update(tracked: true,
                                           formProblem: input.formProblem,
                                           atStart: input.atStart,
                                           atFar: input.atFar,
                                           progress: input.progress,
                                           recognized: true,
                                           requiresRecognition: false,
                                           now: now)
        } else {
            result = counters[side].update(tracked: false, formProblem: nil,
                                           atStart: false, atFar: false,
                                           recognized: false, requiresRecognition: false,
                                           now: now)
        }
        if result.rejectedIncomplete { partialReps[side] += 1 }
        guard result.counted else { return Outcome(result: result, countedRep: false) }
        reps[side] += 1

        switch mode {
        case .single:
            return Outcome(result: result, countedRep: true)
        case .both:
            let other = 1 - side
            if let otherDone = waitingSince[other], now - otherDone <= Self.pairWindow {
                waitingSince = [nil, nil]
                pairedReps += 1
                return Outcome(result: result, countedRep: true)
            }
            waitingSince[side] = now
            return Outcome(result: result, countedRep: false)
        }
    }

    /// In `.both` mode, call once per frame after updating both sides.
    /// Returns the side whose rep went unpaired (the other arm didn't finish
    /// in time); that rep is recorded as incomplete, not counted.
    mutating func expireUnpaired(now: TimeInterval) -> Int? {
        guard mode == .both else { return nil }
        for side in 0...1 {
            if let done = waitingSince[side], now - done > Self.pairWindow {
                waitingSince[side] = nil
                unpairedReps += 1
                return side
            }
        }
        return nil
    }
}
