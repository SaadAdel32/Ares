import Foundation

// Water and step tracking records stored in Firestore.
//
// This file only uses Foundation (no Firebase), so its logic can be tested
// outside Xcode. See Tests/AresTrackingModelsTests.swift.
//
// Firestore layout (rules already exist in Firebase/firestore.rules):
//   waterLogs/{autoID}       { userId, amountMl, dayKey, loggedAt }
//   steps/{userId_dayKey}    { userId, dayKey, steps, goal, updatedAt }

/// A calendar day written as "yyyy-MM-dd", used to group records by day.
/// Keys of this shape also sort correctly as plain strings.
nonisolated enum AresDayKey {

    static func make(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04ld-%02ld-%02ld", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func isValid(_ key: String) -> Bool {
        key.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }

    /// The day keys for the last `count` days, oldest first, ending today.
    static func lastDays(_ count: Int, endingAt date: Date = Date(), calendar: Calendar = .current) -> [String] {
        guard count > 0 else { return [] }
        return (0..<count).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: date).map { make(for: $0, calendar: calendar) }
        }
    }
}

nonisolated enum AresTrackingError: LocalizedError, Equatable {
    case notSignedIn
    case invalidWaterAmount
    case invalidStepCount
    case invalidDay
    case notFound

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Cloud account not connected. Log out and log in again."
        case .invalidWaterAmount: return "Water amount must be between 1 and \(AresTrackingLimits.maxWaterPerLogMl) ml."
        case .invalidStepCount: return "Steps must be between 0 and \(AresTrackingLimits.maxStepsPerDay)."
        case .invalidDay: return "Invalid day."
        case .notFound: return "Record not found."
        }
    }
}

nonisolated enum AresTrackingLimits {
    static let maxWaterPerLogMl = 5_000
    static let maxStepsPerDay = 200_000
    static let defaultWaterGoalMl = 2_500
    static let defaultStepGoal = 10_000
}

// MARK: - Water

nonisolated struct AresWaterLog: Identifiable, Equatable {
    var id: String
    var userId: String
    var amountMl: Int
    var dayKey: String
    var loggedAt: Date

    static func validate(amountMl: Int) throws {
        guard (1...AresTrackingLimits.maxWaterPerLogMl).contains(amountMl) else {
            throw AresTrackingError.invalidWaterAmount
        }
    }

    var firestoreData: [String: Any] {
        ["userId": userId, "amountMl": amountMl, "dayKey": dayKey, "loggedAt": loggedAt]
    }

    /// Builds a log from Firestore data. Dates must already be converted to `Date`.
    init?(id: String, data: [String: Any]) {
        guard let userId = data["userId"] as? String,
              let amount = AresTrackingNumbers.int(data["amountMl"]),
              let dayKey = data["dayKey"] as? String else { return nil }
        self.init(id: id, userId: userId, amountMl: amount, dayKey: dayKey,
                  loggedAt: (data["loggedAt"] as? Date) ?? Date(timeIntervalSince1970: 0))
    }

    init(id: String, userId: String, amountMl: Int, dayKey: String, loggedAt: Date) {
        self.id = id
        self.userId = userId
        self.amountMl = amountMl
        self.dayKey = dayKey
        self.loggedAt = loggedAt
    }
}

nonisolated struct AresWaterSummary: Equatable {
    let dayKey: String
    let totalMl: Int
    let goalMl: Int
    let entries: Int

    init(dayKey: String, logs: [AresWaterLog], goalMl: Int = AresTrackingLimits.defaultWaterGoalMl) {
        let today = logs.filter { $0.dayKey == dayKey }
        self.dayKey = dayKey
        self.totalMl = today.reduce(0) { $0 + $1.amountMl }
        self.goalMl = goalMl
        self.entries = today.count
    }

    var remainingMl: Int { max(goalMl - totalMl, 0) }
    var progress: Double { AresTrackingNumbers.progress(Double(totalMl), goal: Double(goalMl)) }
    var reachedGoal: Bool { goalMl > 0 && totalMl >= goalMl }
}

// MARK: - Steps

nonisolated struct AresStepEntry: Identifiable, Equatable {
    var userId: String
    var dayKey: String
    var steps: Int
    var goal: Int
    var updatedAt: Date

    /// One document per member per day.
    var id: String { Self.documentID(userId: userId, dayKey: dayKey) }

    static func documentID(userId: String, dayKey: String) -> String {
        "\(userId)_\(dayKey)"
    }

    static func validate(steps: Int, dayKey: String) throws {
        guard AresDayKey.isValid(dayKey) else { throw AresTrackingError.invalidDay }
        guard (0...AresTrackingLimits.maxStepsPerDay).contains(steps) else {
            throw AresTrackingError.invalidStepCount
        }
    }

    var firestoreData: [String: Any] {
        ["userId": userId, "dayKey": dayKey, "steps": steps, "goal": goal, "updatedAt": updatedAt]
    }

    init?(data: [String: Any]) {
        guard let userId = data["userId"] as? String,
              let dayKey = data["dayKey"] as? String,
              let steps = AresTrackingNumbers.int(data["steps"]) else { return nil }
        self.init(userId: userId, dayKey: dayKey, steps: steps,
                  goal: AresTrackingNumbers.int(data["goal"]) ?? AresTrackingLimits.defaultStepGoal,
                  updatedAt: (data["updatedAt"] as? Date) ?? Date(timeIntervalSince1970: 0))
    }

    init(userId: String, dayKey: String, steps: Int, goal: Int, updatedAt: Date) {
        self.userId = userId
        self.dayKey = dayKey
        self.steps = steps
        self.goal = goal
        self.updatedAt = updatedAt
    }

    var progress: Double { AresTrackingNumbers.progress(Double(steps), goal: Double(goal)) }
    var reachedGoal: Bool { goal > 0 && steps >= goal }
}

nonisolated struct AresStepHistory: Equatable {
    /// One value per day, oldest first. Days with no record count as 0 steps.
    let days: [(dayKey: String, steps: Int)]

    init(dayKeys: [String], entries: [AresStepEntry]) {
        var byDay: [String: Int] = [:]
        for entry in entries { byDay[entry.dayKey] = entry.steps }
        days = dayKeys.map { ($0, byDay[$0] ?? 0) }
    }

    var total: Int { days.reduce(0) { $0 + $1.steps } }
    var average: Int { days.isEmpty ? 0 : total / days.count }
    var best: Int { days.map { $0.steps }.max() ?? 0 }

    static func == (lhs: AresStepHistory, rhs: AresStepHistory) -> Bool {
        lhs.days.map { $0.dayKey } == rhs.days.map { $0.dayKey } && lhs.days.map { $0.steps } == rhs.days.map { $0.steps }
    }
}

// MARK: - Helpers

nonisolated enum AresTrackingNumbers {
    /// Firestore returns numbers as Int, Int64 or Double depending on how they were written.
    static func int(_ value: Any?) -> Int? {
        switch value {
        case let v as Int: return v
        case let v as Int64: return Int(v)
        case let v as Double: return Int(v)
        case let v as NSNumber: return v.intValue
        default: return nil
        }
    }

    static func progress(_ value: Double, goal: Double) -> Double {
        guard goal > 0 else { return 0 }
        return min(max(value / goal, 0), 1)
    }
}
