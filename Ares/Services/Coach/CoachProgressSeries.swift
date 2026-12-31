import Foundation

// Sprint 3 (Abdulaziz): the data behind the progress charts and Camera Coach
// auto-logging. Pure functions over the logged sets, so they can be tested
// without the UI (see Tests/CoachProgressSeriesSmokeTests.swift).

// MARK: - Strength progress per exercise

/// One session on an exercise's strength chart.
nonisolated struct CoachProgressPoint: Equatable, Identifiable {
    let date: Date
    let sessionID: UUID
    /// Estimated one-rep max in kg, or best-set reps for a bodyweight exercise.
    let value: Double
    let topWeight: Double
    /// e.g. "60 kg × 10, 10, 8"
    let summary: String
    /// Higher than every earlier session on this exercise.
    let isPersonalBest: Bool
    var id: UUID { sessionID }
}

nonisolated struct CoachExerciseProgress: Equatable, Identifiable {
    let key: String
    let name: String
    /// Charted as best-set reps instead of estimated one-rep max.
    let isBodyweight: Bool
    /// Oldest first.
    let points: [CoachProgressPoint]
    /// Same analysis Progressive Overload uses, so the chart and the
    /// recommendation never disagree.
    let analysis: CoachTrendAnalysis

    var id: String { key }
    var unit: String { isBodyweight ? "reps" : "kg" }
    var metricName: String { isBodyweight ? "Best set (reps)" : "Estimated 1RM (kg)" }
    var latest: Double? { points.last?.value }
    var best: Double? { points.map(\.value).max() }
    var lastDate: Date? { points.last?.date }

    /// First session to latest, in %.
    var changeSinceStart: Double? {
        guard points.count >= 2, let first = points.first?.value, let last = points.last?.value else { return nil }
        return CoachMath.percentChange(from: first, to: last)
    }

    /// Start of the flat stretch the analyzer flagged, so the chart can shade it.
    var plateauStart: Date? {
        guard analysis.trend == .plateau, points.count >= 3 else { return nil }
        return points[points.count - 3].date
    }
}

/// One week on the training volume chart.
nonisolated struct CoachWeeklyVolume: Equatable, Identifiable {
    let weekStart: Date
    /// Sum of weight × reps, in kg.
    let volume: Double
    let sets: Int
    let sessions: Int
    var id: Date { weekStart }
}

nonisolated enum CoachProgressSeries {

    /// Strength series for every logged exercise, most recently trained first.
    /// An exercise logged with weight is charted by estimated one-rep max, using
    /// only its weighted sessions; one never logged with weight is charted by
    /// best-set reps. Units are never mixed on one chart.
    static func exercises(from sets: [CoachTrainingSet]) -> [CoachExerciseProgress] {
        let performances = CoachHistory.performances(from: sets)
        let names = CoachHistory.displayNames(from: sets)

        var result: [CoachExerciseProgress] = []
        for (key, all) in performances {
            let weighted = all.filter { !$0.isBodyweight }
            let bodyweight = weighted.isEmpty
            let used = (bodyweight ? all : weighted).filter { $0.performanceMetric > 0 }
            guard !used.isEmpty else { continue }

            var bestSoFar = 0.0
            var points: [CoachProgressPoint] = []
            for (index, performance) in used.enumerated() {
                let value = performance.performanceMetric
                let isBest = index > 0 && value > bestSoFar + 1e-9
                bestSoFar = max(bestSoFar, value)
                points.append(CoachProgressPoint(date: performance.date, sessionID: performance.sessionID,
                                                 value: value, topWeight: performance.topWeight,
                                                 summary: performance.summary, isPersonalBest: isBest))
            }
            result.append(CoachExerciseProgress(key: key, name: names[key] ?? key, isBodyweight: bodyweight,
                                                points: points, analysis: CoachTrendAnalyzer.analyze(used)))
        }
        return result.sorted {
            ($0.lastDate ?? .distantPast, $1.name) > ($1.lastDate ?? .distantPast, $0.name)
        }
    }

    /// Total volume for each of the last `weeks` weeks, oldest first, including
    /// weeks with no training (volume 0) so gaps show on the chart.
    static func weeklyVolume(from sets: [CoachTrainingSet], weeks: Int = 12,
                             now: Date = Date(), calendar: Calendar = .current) -> [CoachWeeklyVolume] {
        guard weeks > 0, let currentWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        let starts: [Date] = (0..<weeks).reversed().compactMap {
            calendar.date(byAdding: .weekOfYear, value: -$0, to: currentWeek)
        }
        guard let earliest = starts.first else { return [] }

        var volume: [Date: Double] = [:]
        var setCount: [Date: Int] = [:]
        var sessions: [Date: Set<UUID>] = [:]
        for set in sets where set.reps > 0 && set.weight >= 0 && set.date >= earliest {
            guard let week = calendar.dateInterval(of: .weekOfYear, for: set.date)?.start else { continue }
            volume[week, default: 0] += set.weight * Double(set.reps)
            setCount[week, default: 0] += 1
            sessions[week, default: []].insert(set.sessionID)
        }
        return starts.map {
            CoachWeeklyVolume(weekStart: $0, volume: volume[$0] ?? 0,
                              sets: setCount[$0] ?? 0, sessions: sessions[$0]?.count ?? 0)
        }
    }
}

// MARK: - Camera Coach auto-logging

/// What the Camera Coach hands to the workout log when a set is finished.
nonisolated struct CoachCameraSetResult: Equatable {
    /// Reps to write into the set.
    let reps: Int
    /// Reps the camera rejected as incomplete in this set.
    let incompleteReps: Int
    /// True when the number is per arm (one-arm exercise tracked arm by arm).
    let perArm: Bool
}

nonisolated enum CoachCameraAutoLog {

    /// The rep count to suggest for the set.
    /// - Both-arms mode: a rep already needs both arms, so the total is the count.
    /// - Single-arm mode with both arms working: a set is written per arm, so the
    ///   suggestion is the higher of the two arms (the member can lower it).
    /// - Otherwise (one side only, or a two-sided exercise): the total.
    static func suggestedReps(total: Int, left: Int, right: Int,
                              countsSidesIndependently: Bool,
                              handMode: CoachHandMode) -> (reps: Int, perArm: Bool) {
        if countsSidesIndependently, handMode == .single, left > 0, right > 0 {
            return (max(left, right), true)
        }
        return (max(0, total), false)
    }

    /// The first set of an exercise that hasn't been ticked off yet (0-based).
    static func nextOpenSet(totalSets: Int, completed: Set<Int>) -> Int? {
        (0..<max(0, totalSets)).first { !completed.contains($0) }
    }

    /// Weight to use for a camera-logged set: what was typed for that set, else
    /// the weight of the nearest earlier set of the same exercise.
    static func carriedWeight(forSet set: Int, typed: [Int: String]) -> String? {
        if let own = typed[set], !own.trimmingCharacters(in: .whitespaces).isEmpty { return own }
        for earlier in stride(from: set - 1, through: 0, by: -1) {
            if let value = typed[earlier], !value.trimmingCharacters(in: .whitespaces).isEmpty { return value }
        }
        return nil
    }
}
