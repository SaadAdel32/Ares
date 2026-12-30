import Foundation

/// How a timed exercise is measured. A timed set is saved with its time in
/// `CoachSetLog.reps`, no weight, and this unit in `CoachSetLog.durationUnit`.
nonisolated enum CoachTimeUnit: String, Codable, Hashable, Sendable {
    case seconds, minutes
}

/// Tells timed exercises (plank, walk, stretch) apart from rep exercises, so
/// the workout asks for a time instead of weight and reps.
nonisolated enum CoachExerciseKind {
    /// Always measured in time, whatever the plan's target says.
    private static let alwaysSeconds = ["plank", "hold", "wall sit", "dead hang", "bar hang", "hollow", "isometric", "l-sit"]
    private static let alwaysMinutes = ["walk", "jog", "cycling", "cardio", "treadmill", "elliptical"]
    /// Timed when the target has no plain rep count (like "10 min" or empty).
    private static let usuallyMinutes = ["mobility", "stretching", "yoga", "foam roll"]
    private static let usuallySeconds = ["stretch", "carry"]

    /// The time unit for an exercise, or nil when it is counted in reps.
    /// `target` is the plan's text, like "30-45 sec", "20–30 min" or "8-12".
    static func timeUnit(name: String, target: String = "") -> CoachTimeUnit? {
        let text = target.lowercased()
        if text.contains("min") { return .minutes }
        if text.contains("sec")
            || text.range(of: #"^\s*\d+\s*([-–]\s*\d+\s*)?s\s*$"#, options: .regularExpression) != nil { return .seconds }

        if let unit = alwaysTimed(name: name) { return unit }
        // A plain count like "8-12" means reps for exercises that are only
        // sometimes timed (cat-cow 8-12 times, for example).
        let hasPlainCount = text.range(of: #"\d"#, options: .regularExpression) != nil
        if hasPlainCount { return nil }
        let lower = name.lowercased()
        if usuallyMinutes.contains(where: lower.contains) { return .minutes }
        if usuallySeconds.contains(where: lower.contains) { return .seconds }
        return nil
    }

    /// Exercises that are measured in time on every plan.
    static func alwaysTimed(name: String) -> CoachTimeUnit? {
        let lower = name.lowercased()
        if alwaysMinutes.contains(where: lower.contains) { return .minutes }
        if alwaysSeconds.contains(where: lower.contains) { return .seconds }
        return nil
    }

    /// "45 s" or "20 min", translated.
    static func text(_ value: Int, _ unit: CoachTimeUnit) -> String {
        unit == .minutes ? CoachText.t("%@ min", String(value)) : CoachText.t("%@ s", String(value))
    }

    /// Short field placeholder: "sec" or "min".
    static func fieldLabel(_ unit: CoachTimeUnit) -> String {
        CoachText.t(unit == .minutes ? "min" : "sec")
    }
}

extension CoachSetLog {
    /// The unit this set was timed in, or nil for a rep set. Sets saved before
    /// timed logging existed count as timed only for always-timed exercises.
    var timeUnit: CoachTimeUnit? {
        if let durationUnit { return durationUnit }
        return weight == 0 ? CoachExerciseKind.alwaysTimed(name: exerciseName) : nil
    }

    /// How the set reads in history: "45 s", "60 kg × 8" or "12 reps".
    var displayText: String {
        if let unit = timeUnit { return CoachExerciseKind.text(reps, unit) }
        return weight > 0
            ? CoachText.t("%@ × %@", CoachText.kg(weight), CoachText.number(reps))
            : CoachText.t("%@ reps", CoachText.number(reps))
    }
}
