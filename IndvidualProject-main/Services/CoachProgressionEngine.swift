import Foundation

// Pure calculation layer for the AI Coach's Smart Progressive Overload and
// Weekly Performance Review. No UI, storage or networking here, so every
// number the app shows (and every number sent to the AI) comes from these
// functions and can be tested on its own (Tests/CoachProgressionEngineSmokeTests.swift).
//
// Input is the AI Coach's existing workout history (CoachStore.sessions →
// CoachSetLog), converted to `CoachTrainingSet`.

// MARK: - Input

/// One logged working set.
nonisolated struct CoachTrainingSet: Codable, Equatable {
    let exercise: String
    let date: Date
    let sessionID: UUID
    /// kg; 0 = bodyweight / unloaded.
    let weight: Double
    let reps: Int
}

/// What the plan prescribes for an exercise.
nonisolated struct CoachPrescription: Codable, Equatable {
    let exercise: String
    let sets: Int
    /// The plan's reps text, e.g. "8-12", "10", "30-45 sec".
    let repsText: String
}

/// An inclusive rep range parsed from plan text.
nonisolated struct CoachRepRange: Codable, Equatable {
    let min: Int
    let max: Int

    static let defaultWeighted = CoachRepRange(min: 8, max: 12)
    static let defaultBodyweight = CoachRepRange(min: 8, max: 15)

    /// "8-12" → 8...12, "10" → 10...10, "12–15 each side" → 12...15.
    /// Returns nil for timed work ("30 sec", "20–30 min", "hold") or no numbers.
    static func parse(_ text: String) -> CoachRepRange? {
        let lower = text.lowercased()
        let timed = ["sec", "min", "second", "minute", "hold", "hour"]
        if timed.contains(where: { lower.contains($0) }) { return nil }
        if lower.range(of: #"\d+\s*s\b"#, options: .regularExpression) != nil { return nil }
        let numbers = lower
            .components(separatedBy: CharacterSet.decimalDigits.inverted)
            .compactMap { Int($0) }
            .filter { $0 > 0 && $0 <= 100 }
        guard let first = numbers.first else { return nil }
        let second = numbers.count > 1 ? numbers[1] : first
        return CoachRepRange(min: Swift.min(first, second), max: Swift.max(first, second))
    }

    var label: String { min == max ? "\(min)" : "\(min)–\(max)" }
}

// MARK: - Shared helpers

nonisolated enum CoachMath {
    /// Epley estimate, matching the existing Records screen (`CoachStore.bestEstimatedOneRepMax`).
    static func estimatedOneRepMax(weight: Double, reps: Int) -> Double {
        guard weight > 0, reps > 0 else { return 0 }
        return weight * (1 + Double(reps) / 30)
    }

    static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Rounds to the nearest loadable increment (e.g. 2.5 kg plates).
    static func round(_ value: Double, step: Double) -> Double {
        guard step > 0 else { return value }
        return (value / step).rounded() * step
    }

    static func percentChange(from old: Double, to new: Double) -> Double? {
        guard old > 0 else { return nil }
        return (new - old) / old * 100
    }

    /// Loading increments by equipment and body region.
    static func loadStep(for exercise: String) -> Double {
        let name = key(exercise)
        if ["dumbbell", " db ", "db ", "kettlebell"].contains(where: { (" " + name + " ").contains($0) }) { return 2.0 }
        return 2.5
    }

    static func isLowerBody(_ exercise: String) -> Bool {
        let name = key(exercise)
        return ["squat", "deadlift", "lunge", "leg press", "rdl", "romanian", "bridge", "hip thrust",
                "calf", "good morning", "step-up", "step up", "split squat"].contains { name.contains($0) }
    }
}

// MARK: - Per-session performance

/// One session's work on one exercise.
nonisolated struct CoachSessionPerformance: Codable, Equatable {
    let date: Date
    let sessionID: UUID
    /// Valid sets (reps > 0), in logged order.
    let sets: [CoachTrainingSet]

    var isBodyweight: Bool { topWeight == 0 }
    /// Heaviest weight used (the working weight).
    var topWeight: Double { sets.map(\.weight).max() ?? 0 }
    /// Reps of every set done at the working weight.
    var repsAtTopWeight: [Int] { sets.filter { $0.weight == topWeight }.map(\.reps) }
    var bestEstimatedOneRepMax: Double {
        sets.map { CoachMath.estimatedOneRepMax(weight: $0.weight, reps: $0.reps) }.max() ?? 0
    }
    /// kg × reps over all sets (0 for bodyweight).
    var volume: Double { sets.reduce(0) { $0 + $1.weight * Double($1.reps) } }
    var totalReps: Int { sets.reduce(0) { $0 + $1.reps } }
    var bestSetReps: Int { sets.map(\.reps).max() ?? 0 }

    /// The number trends are judged on: estimated 1RM for loaded work, best
    /// set reps for bodyweight work.
    var performanceMetric: Double { isBodyweight ? Double(bestSetReps) : bestEstimatedOneRepMax }

    /// "40 kg × 12, 12, 11" or "BW × 15, 14".
    var summary: String {
        let reps = (isBodyweight ? sets.map(\.reps) : repsAtTopWeight).map(String.init).joined(separator: ", ")
        if isBodyweight { return "Bodyweight × \(reps)" }
        return "\(CoachFormat.kg(topWeight)) × \(reps)"
    }
}

nonisolated enum CoachFormat {
    static func kg(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        return "\(text) kg"
    }

    static func percent(_ value: Double) -> String {
        (value >= 0 ? "+" : "") + String(format: "%.1f", value) + "%"
    }
}

nonisolated enum CoachHistory {
    /// Groups valid sets into per-session performances for each exercise,
    /// oldest first. Sets with 0 reps (unlogged) and negative weights are ignored.
    static func performances(from sets: [CoachTrainingSet]) -> [String: [CoachSessionPerformance]] {
        var byExercise: [String: [UUID: [CoachTrainingSet]]] = [:]
        for set in sets where set.reps > 0 && set.weight >= 0 {
            byExercise[CoachMath.key(set.exercise), default: [:]][set.sessionID, default: []].append(set)
        }
        return byExercise.mapValues { sessions in
            sessions.map { id, sets in
                CoachSessionPerformance(date: sets.map(\.date).min() ?? Date(), sessionID: id, sets: sets)
            }
            .sorted { $0.date < $1.date }
        }
    }

    /// Most recently used spelling of each exercise name.
    static func displayNames(from sets: [CoachTrainingSet]) -> [String: String] {
        var names: [String: (Date, String)] = [:]
        for set in sets {
            let key = CoachMath.key(set.exercise)
            if let current = names[key], current.0 > set.date { continue }
            names[key] = (set.date, set.exercise.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return names.mapValues { $0.1 }
    }
}

// MARK: - Trend analysis

nonisolated enum CoachTrend: String, Codable, CaseIterable {
    case noData, newExercise, improving, steady, plateau, declining

    var title: String {
        switch self {
        case .noData: return "No history yet"
        case .newExercise: return "Baseline set"
        case .improving: return "Improving"
        case .steady: return "Steady"
        case .plateau: return "Plateau"
        case .declining: return "Declining"
        }
    }
}

nonisolated struct CoachTrendAnalysis: Codable, Equatable {
    let trend: CoachTrend
    /// Sessions considered (most recent `window`).
    let sessionCount: Int
    /// Latest metric vs best before it, in % (nil without two sessions).
    let changeFromPreviousBest: Double?
    /// First → last metric across the window, in %.
    let changeOverWindow: Double?
    let latestMetric: Double?
    let bestMetricBefore: Double?
}

nonisolated enum CoachTrendAnalyzer {
    static let window = 6
    /// A new best must beat the previous best by this fraction.
    static let improvementThreshold = 0.005
    /// Two sessions this far below the best before them = declining.
    static let declineThreshold = 0.05
    /// Last three sessions within this spread of their mean = flat.
    static let plateauSpread = 0.025

    static func analyze(_ all: [CoachSessionPerformance]) -> CoachTrendAnalysis {
        let history = Array(all.suffix(window))
        let metrics = history.map(\.performanceMetric)
        let n = metrics.count
        guard n > 0 else {
            return CoachTrendAnalysis(trend: .noData, sessionCount: 0, changeFromPreviousBest: nil,
                                      changeOverWindow: nil, latestMetric: nil, bestMetricBefore: nil)
        }
        let latest = metrics[n - 1]
        guard n > 1 else {
            return CoachTrendAnalysis(trend: .newExercise, sessionCount: 1, changeFromPreviousBest: nil,
                                      changeOverWindow: nil, latestMetric: latest, bestMetricBefore: nil)
        }
        let bestBefore = metrics[0..<(n - 1)].max() ?? 0
        let change = CoachMath.percentChange(from: bestBefore, to: latest)
        let overWindow = CoachMath.percentChange(from: metrics[0], to: latest)

        let trend: CoachTrend
        if latest > bestBefore * (1 + improvementThreshold) {
            trend = .improving
        } else if n == 2 {
            trend = latest < metrics[0] * (1 - declineThreshold) ? .declining : .steady
        } else {
            let reference = metrics[0..<(n - 2)].max() ?? 0
            let lastTwo = metrics[(n - 2)...]
            if reference > 0, lastTwo.allSatisfy({ $0 < reference * (1 - declineThreshold) }) {
                trend = .declining
            } else {
                let lastThree = Array(metrics[(n - 3)...])
                let mean = lastThree.reduce(0, +) / 3
                let flat = mean > 0 && lastThree.allSatisfy { abs($0 - mean) <= mean * plateauSpread }
                let before = n > 3 ? (metrics[0..<(n - 3)].max() ?? 0) : metrics[n - 3]
                let noNewBest = (lastThree.max() ?? 0) <= before * (1 + improvementThreshold)
                trend = flat && noNewBest ? .plateau : .steady
            }
        }
        return CoachTrendAnalysis(trend: trend, sessionCount: n, changeFromPreviousBest: change,
                                  changeOverWindow: overWindow, latestMetric: latest, bestMetricBefore: bestBefore)
    }
}

// MARK: - Recommendations

nonisolated enum CoachOverloadAction: String, Codable {
    /// Add load and restart at the bottom of the rep range.
    case increaseWeight
    /// Same load, one more rep.
    case addReps
    /// Same load and reps: consolidate before progressing.
    case repeatTarget
    /// Reduce load ~10% and rebuild.
    case deload
    /// Bodyweight: beyond the range; make it harder.
    case progressVariation
    /// No history: establish a baseline.
    case establishBaseline

    var title: String {
        switch self {
        case .increaseWeight: return "Increase weight"
        case .addReps: return "Add reps"
        case .repeatTarget: return "Repeat and consolidate"
        case .deload: return "Deload and rebuild"
        case .progressVariation: return "Progress the variation"
        case .establishBaseline: return "Set a baseline"
        }
    }
}

nonisolated enum CoachConfidence: String, Codable {
    case low, medium, high
}

/// The engine's suggestion for the next session of one exercise.
nonisolated struct CoachOverloadSuggestion: Codable, Equatable {
    let exercise: String
    let analysis: CoachTrendAnalysis
    let action: CoachOverloadAction
    let sets: Int
    let repRange: CoachRepRange
    /// nil for bodyweight work and for exercises without history.
    let targetWeight: Double?
    /// nil only when there's no history.
    let targetReps: Int?
    let lastSessionSummary: String?
    let lastSessionDate: Date?
    let rationale: String
    let confidence: CoachConfidence
}

nonisolated enum CoachProgressiveOverload {

    static let deloadFactor = 0.9

    /// Suggestions for every plan exercise and every exercise logged in the
    /// last `recentDays` days. Timed exercises (e.g. "20–30 min walk") are skipped.
    static func suggestions(history sets: [CoachTrainingSet],
                            prescriptions: [CoachPrescription],
                            now: Date = Date(),
                            recentDays: Int = 60) -> [CoachOverloadSuggestion] {
        let performances = CoachHistory.performances(from: sets)
        let names = CoachHistory.displayNames(from: sets)
        var prescriptionByKey: [String: CoachPrescription] = [:]
        for p in prescriptions where prescriptionByKey[CoachMath.key(p.exercise)] == nil {
            prescriptionByKey[CoachMath.key(p.exercise)] = p
        }
        let cutoff = now.addingTimeInterval(-Double(recentDays) * 86_400)

        var keys: [String] = []
        for p in prescriptions where !keys.contains(CoachMath.key(p.exercise)) {
            keys.append(CoachMath.key(p.exercise))
        }
        let recentLogged = performances
            .filter { ($0.value.last?.date ?? .distantPast) >= cutoff }
            .sorted { ($0.value.last?.date ?? .distantPast) > ($1.value.last?.date ?? .distantPast) }
            .map { $0.key }
        for key in recentLogged where !keys.contains(key) { keys.append(key) }

        return keys.compactMap { key in
            let prescription = prescriptionByKey[key]
            let name = names[key] ?? prescription?.exercise ?? key
            // Timed or unparseable prescriptions aren't rep-based: skip them.
            if let prescription, CoachRepRange.parse(prescription.repsText) == nil { return nil }
            return suggestion(exercise: name, history: performances[key] ?? [], prescription: prescription)
        }
    }

    static func suggestion(exercise: String,
                           history: [CoachSessionPerformance],
                           prescription: CoachPrescription?) -> CoachOverloadSuggestion {
        let analysis = CoachTrendAnalyzer.analyze(history)
        guard let last = history.last else {
            let range = prescription.flatMap { CoachRepRange.parse($0.repsText) } ?? .defaultWeighted
            return CoachOverloadSuggestion(
                exercise: exercise, analysis: analysis, action: .establishBaseline,
                sets: prescription?.sets ?? 3, repRange: range, targetWeight: nil, targetReps: nil,
                lastSessionSummary: nil, lastSessionDate: nil,
                rationale: "No logged sets yet. Pick a weight you can lift for \(range.label) reps with 2–3 reps left in the tank, log every set, and recommendations will start after this session.",
                confidence: .low)
        }

        let bodyweight = last.isBodyweight
        let range = prescription.flatMap { CoachRepRange.parse($0.repsText) }
            ?? (bodyweight ? .defaultBodyweight : .defaultWeighted)
        let confidence: CoachConfidence = history.count >= 4 ? .high : history.count >= 2 ? .medium : .low

        // Working sets: every set for bodyweight work, sets at the top weight otherwise
        // (lighter warm-up sets don't count toward progression).
        let reps = bodyweight ? last.sets.map(\.reps) : last.repsAtTopWeight
        let sets = max(1, prescription?.sets ?? reps.count)
        let lowest = reps.min() ?? 0
        let setsAtTop = reps.filter { $0 >= range.max }.count
        // Progress only when every prescribed set was completed at the top of the range.
        let allAtTop = !reps.isEmpty && reps.count >= sets && setsAtTop == reps.count
        let missedBottom = reps.contains { $0 < range.min }
        let lastText = "Last session: \(last.summary)."
        let trendText = trendSentence(analysis)

        func make(_ action: CoachOverloadAction, weight: Double?, reps: Int, _ why: String) -> CoachOverloadSuggestion {
            CoachOverloadSuggestion(exercise: exercise, analysis: analysis, action: action, sets: sets,
                                    repRange: range, targetWeight: weight, targetReps: reps,
                                    lastSessionSummary: last.summary, lastSessionDate: last.date,
                                    rationale: [lastText, trendText, why].filter { !$0.isEmpty }.joined(separator: " "),
                                    confidence: confidence)
        }

        // Bodyweight work progresses by reps, then by a harder variation.
        if bodyweight {
            switch analysis.trend {
            case .declining:
                return make(.repeatTarget, weight: nil, reps: range.min,
                            "Reps have dropped for two sessions. Aim for a solid \(range.min) per set with good form and prioritise recovery (sleep, food, rest days).")
            default:
                if allAtTop {
                    return make(.progressVariation, weight: nil, reps: min(range.max + 2, 50),
                                "Every set reached the top of your \(range.label) range. Add 2 reps per set, or move to a harder variation or add load and restart at \(range.min) reps.")
                }
                let target = min(range.max, max(range.min, lowest + 1))
                return make(.addReps, weight: nil, reps: target,
                            "Aim for \(target) reps on every set before progressing further.")
            }
        }

        let weight = last.topWeight
        let step = CoachMath.loadStep(for: exercise)
        let pct = CoachMath.isLowerBody(exercise) ? 0.05 : 0.025
        let increased = weight + max(step, CoachMath.round(weight * pct, step: step))
        let deloaded = max(step, min(weight - step, CoachMath.round(weight * deloadFactor, step: step)))

        switch analysis.trend {
        case .declining:
            return make(.deload, weight: deloaded, reps: range.max,
                        "Performance has dropped two sessions running. Drop to \(CoachFormat.kg(deloaded)) (about 10% lighter), aim for \(range.max) clean reps, then build back up. Check sleep, nutrition and recovery.")
        case .plateau where !allAtTop:
            return make(.deload, weight: deloaded, reps: range.max,
                        "No new best in your last 3 sessions. Reset to \(CoachFormat.kg(deloaded)) and aim for \(range.max) reps per set, then progress again from there; small resets usually break a plateau.")
        default:
            if allAtTop {
                return make(.increaseWeight, weight: increased, reps: range.min,
                            "You hit \(range.max)+ reps on every set at \(CoachFormat.kg(weight)), the top of your \(range.label) range. Increase to \(CoachFormat.kg(increased)) and start at \(range.min) reps.")
            }
            if missedBottom {
                return make(.repeatTarget, weight: weight, reps: range.min,
                            "At least one set fell below \(range.min) reps. Stay at \(CoachFormat.kg(weight)) and get \(range.min)+ reps on every set before adding reps or load.")
            }
            let target = min(range.max, lowest + 1)
            return make(.addReps, weight: weight, reps: target,
                        "Stay at \(CoachFormat.kg(weight)) and aim for \(target) reps on every set. Add weight once all sets reach \(range.max).")
        }
    }

    static func trendSentence(_ analysis: CoachTrendAnalysis) -> String {
        guard let change = analysis.changeFromPreviousBest else { return "" }
        switch analysis.trend {
        case .improving: return "That's a new best (\(CoachFormat.percent(change)) on your previous best)."
        case .plateau: return "Results have been flat for 3 sessions."
        case .declining: return "That's \(CoachFormat.percent(change)) versus your previous best."
        default: return ""
        }
    }
}

// MARK: - Weekly report facts

nonisolated struct CoachWeeklyExercise: Codable, Equatable {
    let exercise: String
    let sets: Int
    let reps: Int
    let volumeKg: Double
    let topWeightKg: Double
    let bestEstimatedOneRepMaxKg: Double
    /// Best e1RM (or best set reps for bodyweight) before this week.
    let previousBest: Double?
    /// This week's best vs `previousBest`, in %.
    let changePercent: Double?
    let isBodyweight: Bool
}

nonisolated struct CoachPersonalRecord: Codable, Equatable {
    enum Kind: String, Codable { case heaviestWeight, estimatedOneRepMax, mostReps }
    let exercise: String
    let kind: Kind
    let value: Double
    let previous: Double

    var description: String {
        switch kind {
        case .heaviestWeight: return "\(exercise): heaviest weight \(CoachFormat.kg(value)) (was \(CoachFormat.kg(previous)))"
        case .estimatedOneRepMax: return "\(exercise): estimated 1RM \(CoachFormat.kg(value)) (was \(CoachFormat.kg(previous)))"
        case .mostReps: return "\(exercise): \(Int(value)) reps in a set (was \(Int(previous)))"
        }
    }
}

nonisolated struct CoachStalledExercise: Codable, Equatable {
    let exercise: String
    let trend: CoachTrend
    let detail: String
}

nonisolated struct CoachWeeklyFacts: Codable, Equatable {
    let weekStart: Date
    let weekEnd: Date
    let workoutsCompleted: Int
    /// Strength days in the active plan (nil without a plan).
    let plannedWorkouts: Int?
    let totalSets: Int
    let totalReps: Int
    let totalVolumeKg: Double
    let totalMinutes: Int
    let previousWeekWorkouts: Int
    let previousWeekVolumeKg: Double
    let volumeChangePercent: Double?
    let exercises: [CoachWeeklyExercise]
    let personalRecords: [CoachPersonalRecord]
    let firstTimeExercises: [String]
    let stalled: [CoachStalledExercise]
    let improving: [String]
    /// Sessions in the week that have no weight/reps logged.
    let sessionsWithoutSetData: Int

    var hasTrainingData: Bool { workoutsCompleted > 0 }
}

/// A finished session as the report needs it.
nonisolated struct CoachSessionSummary: Codable, Equatable {
    let id: UUID
    let date: Date
    let durationSeconds: Int
    let completedSets: Int
}

nonisolated enum CoachWeeklyReportBuilder {

    static func week(containing date: Date, calendar: Calendar) -> DateInterval {
        calendar.dateInterval(of: .weekOfYear, for: date)
            ?? DateInterval(start: calendar.startOfDay(for: date), duration: 7 * 86_400)
    }

    static func build(weekContaining date: Date,
                      sessions: [CoachSessionSummary],
                      sets: [CoachTrainingSet],
                      plannedWorkouts: Int?,
                      calendar: Calendar = .current) -> CoachWeeklyFacts {
        let week = week(containing: date, calendar: calendar)
        let previous = DateInterval(start: week.start.addingTimeInterval(-7 * 86_400), end: week.start)
        func inWeek(_ d: Date, _ interval: DateInterval) -> Bool { d >= interval.start && d < interval.end }

        let weekSessions = sessions.filter { inWeek($0.date, week) }
        let previousSessions = sessions.filter { inWeek($0.date, previous) }
        let valid = sets.filter { $0.reps > 0 && $0.weight >= 0 }
        let weekSets = valid.filter { inWeek($0.date, week) }
        let previousSets = valid.filter { inWeek($0.date, previous) }
        let before = valid.filter { $0.date < week.start }
        let throughWeek = valid.filter { $0.date < week.end }

        let volume = weekSets.reduce(0) { $0 + $1.weight * Double($1.reps) }
        let previousVolume = previousSets.reduce(0) { $0 + $1.weight * Double($1.reps) }
        let names = CoachHistory.displayNames(from: throughWeek)

        // Per-exercise week summary, PRs and first-time exercises.
        var exercises: [CoachWeeklyExercise] = []
        var records: [CoachPersonalRecord] = []
        var firstTime: [String] = []
        let weekByExercise = Dictionary(grouping: weekSets) { CoachMath.key($0.exercise) }
        let beforeByExercise = Dictionary(grouping: before) { CoachMath.key($0.exercise) }

        for (key, list) in weekByExercise {
            let name = names[key] ?? list[0].exercise
            let top = list.map(\.weight).max() ?? 0
            let bodyweight = top == 0
            let e1rm = list.map { CoachMath.estimatedOneRepMax(weight: $0.weight, reps: $0.reps) }.max() ?? 0
            let bestReps = list.map(\.reps).max() ?? 0
            let prior = beforeByExercise[key] ?? []

            var previousBest: Double?
            var change: Double?
            if prior.isEmpty {
                firstTime.append(name)
            } else if bodyweight {
                let priorReps = Double(prior.filter { $0.weight == 0 }.map(\.reps).max() ?? 0)
                if priorReps > 0 {
                    previousBest = priorReps
                    change = CoachMath.percentChange(from: priorReps, to: Double(bestReps))
                    if Double(bestReps) > priorReps {
                        records.append(CoachPersonalRecord(exercise: name, kind: .mostReps,
                                                           value: Double(bestReps), previous: priorReps))
                    }
                }
            } else {
                let priorTop = prior.map(\.weight).max() ?? 0
                let priorE1RM = prior.map { CoachMath.estimatedOneRepMax(weight: $0.weight, reps: $0.reps) }.max() ?? 0
                if priorE1RM > 0 {
                    previousBest = priorE1RM
                    change = CoachMath.percentChange(from: priorE1RM, to: e1rm)
                }
                if priorTop > 0, top > priorTop {
                    records.append(CoachPersonalRecord(exercise: name, kind: .heaviestWeight, value: top, previous: priorTop))
                } else if priorE1RM > 0, e1rm > priorE1RM * 1.005 {
                    records.append(CoachPersonalRecord(exercise: name, kind: .estimatedOneRepMax,
                                                       value: (e1rm * 10).rounded() / 10,
                                                       previous: (priorE1RM * 10).rounded() / 10))
                }
            }
            exercises.append(CoachWeeklyExercise(
                exercise: name, sets: list.count, reps: list.reduce(0) { $0 + $1.reps },
                volumeKg: list.reduce(0) { $0 + $1.weight * Double($1.reps) },
                topWeightKg: top, bestEstimatedOneRepMaxKg: (e1rm * 10).rounded() / 10,
                previousBest: previousBest.map { ($0 * 10).rounded() / 10 },
                changePercent: change.map { ($0 * 10).rounded() / 10 }, isBodyweight: bodyweight))
        }
        exercises.sort { $0.volumeKg != $1.volumeKg ? $0.volumeKg > $1.volumeKg : $0.exercise < $1.exercise }

        // Trends as of the end of the week, for exercises trained this week.
        let performances = CoachHistory.performances(from: throughWeek)
        var stalled: [CoachStalledExercise] = []
        var improving: [String] = []
        for key in weekByExercise.keys.sorted() {
            let analysis = CoachTrendAnalyzer.analyze(performances[key] ?? [])
            let name = names[key] ?? key
            switch analysis.trend {
            case .plateau:
                stalled.append(CoachStalledExercise(exercise: name, trend: .plateau,
                                                    detail: "No new best in the last 3 sessions"))
            case .declining:
                let change = analysis.changeFromPreviousBest.map { " (\(CoachFormat.percent($0)) vs previous best)" } ?? ""
                stalled.append(CoachStalledExercise(exercise: name, trend: .declining,
                                                    detail: "Down for two sessions in a row\(change)"))
            case .improving:
                improving.append(name)
            default:
                break
            }
        }

        let loggedSessionIDs = Set(weekSets.map(\.sessionID))
        return CoachWeeklyFacts(
            weekStart: week.start, weekEnd: week.end,
            workoutsCompleted: weekSessions.count,
            plannedWorkouts: plannedWorkouts,
            totalSets: weekSets.count,
            totalReps: weekSets.reduce(0) { $0 + $1.reps },
            totalVolumeKg: (volume * 10).rounded() / 10,
            totalMinutes: weekSessions.reduce(0) { $0 + $1.durationSeconds } / 60,
            previousWeekWorkouts: previousSessions.count,
            previousWeekVolumeKg: (previousVolume * 10).rounded() / 10,
            volumeChangePercent: CoachMath.percentChange(from: previousVolume, to: volume).map { ($0 * 10).rounded() / 10 },
            exercises: exercises,
            personalRecords: records.sorted { $0.exercise < $1.exercise },
            firstTimeExercises: firstTime.sorted(),
            stalled: stalled,
            improving: improving,
            sessionsWithoutSetData: weekSessions.filter { !loggedSessionIDs.contains($0.id) }.count)
    }
}
