import Foundation
import FirebaseAuth
@preconcurrency import FirebaseFirestore

/// Firestore functions for water and step tracking.
///
/// Every record carries the signed-in member's Firebase `userId`, which is what the
/// waterLogs and steps rules in Firebase/firestore.rules check. Queries filter on
/// `userId` only (sorting happens on the device), so no extra Firestore index is needed.
final class AresTrackingService {

    static let shared = AresTrackingService()

    private let db: Firestore

    private var water: CollectionReference { db.collection("waterLogs") }
    private var steps: CollectionReference { db.collection("steps") }

    private init() {
        AresFirebase.configureIfNeeded()
        db = FirebaseService.shared.db
    }

    private func requireUserID() throws -> String {
        guard let uid = Auth.auth().currentUser?.uid else { throw AresTrackingError.notSignedIn }
        return uid
    }

    // MARK: - Water (create, read, update, delete)

    /// Adds a drink. Returns the saved log with its new document ID.
    @discardableResult
    func addWater(amountMl: Int, at date: Date = Date()) async throws -> AresWaterLog {
        try AresWaterLog.validate(amountMl: amountMl)
        let uid = try requireUserID()
        let ref = water.document()
        let log = AresWaterLog(id: ref.documentID, userId: uid, amountMl: amountMl,
                               dayKey: AresDayKey.make(for: date), loggedAt: date)
        try await ref.setData(log.firestoreData)
        return log
    }

    /// All of the member's water logs for one day, oldest first.
    func waterLogs(for dayKey: String = AresDayKey.make(for: Date())) async throws -> [AresWaterLog] {
        guard AresDayKey.isValid(dayKey) else { throw AresTrackingError.invalidDay }
        let uid = try requireUserID()
        let snapshot = try await water
            .whereField("userId", isEqualTo: uid)
            .whereField("dayKey", isEqualTo: dayKey)
            .getDocuments()
        return snapshot.documents
            .compactMap { AresWaterLog(id: $0.documentID, data: Self.convertDates($0.data())) }
            .sorted { $0.loggedAt < $1.loggedAt }
    }

    /// Total, goal and progress for one day.
    func waterSummary(for dayKey: String = AresDayKey.make(for: Date()),
                      goalMl: Int = AresTrackingLimits.defaultWaterGoalMl) async throws -> AresWaterSummary {
        let logs = try await waterLogs(for: dayKey)
        return AresWaterSummary(dayKey: dayKey, logs: logs, goalMl: goalMl)
    }

    /// Changes the amount of an existing drink.
    func updateWater(id: String, amountMl: Int) async throws {
        try AresWaterLog.validate(amountMl: amountMl)
        _ = try requireUserID()
        try await water.document(id).updateData(["amountMl": amountMl])
    }

    func deleteWater(id: String) async throws {
        _ = try requireUserID()
        try await water.document(id).delete()
    }

    // MARK: - Steps (create, read, update, delete)

    /// Saves the step count for a day. Creates the day's record or replaces its count.
    @discardableResult
    func saveSteps(_ count: Int,
                   for dayKey: String = AresDayKey.make(for: Date()),
                   goal: Int = AresTrackingLimits.defaultStepGoal) async throws -> AresStepEntry {
        try AresStepEntry.validate(steps: count, dayKey: dayKey)
        let uid = try requireUserID()
        let entry = AresStepEntry(userId: uid, dayKey: dayKey, steps: count, goal: goal, updatedAt: Date())
        try await steps.document(entry.id).setData(entry.firestoreData, merge: true)
        return entry
    }

    /// The step record for one day, or nil when nothing was saved that day.
    func stepEntry(for dayKey: String = AresDayKey.make(for: Date())) async throws -> AresStepEntry? {
        guard AresDayKey.isValid(dayKey) else { throw AresTrackingError.invalidDay }
        let uid = try requireUserID()
        // A query (not a direct read) so a day with no record returns empty
        // instead of being refused by the rules.
        let snapshot = try await steps
            .whereField("userId", isEqualTo: uid)
            .whereField("dayKey", isEqualTo: dayKey)
            .getDocuments()
        return snapshot.documents.compactMap { AresStepEntry(data: Self.convertDates($0.data())) }.first
    }

    /// The last `days` days of steps (today included), oldest first.
    func stepHistory(days: Int = 7) async throws -> AresStepHistory {
        let uid = try requireUserID()
        let keys = AresDayKey.lastDays(days)
        guard let first = keys.first else { return AresStepHistory(dayKeys: [], entries: []) }
        let snapshot = try await steps.whereField("userId", isEqualTo: uid).getDocuments()
        let entries = snapshot.documents
            .compactMap { AresStepEntry(data: Self.convertDates($0.data())) }
            .filter { $0.dayKey >= first }
        return AresStepHistory(dayKeys: keys, entries: entries)
    }

    /// Adds steps to the day's existing count (for example from a walk).
    @discardableResult
    func addSteps(_ extra: Int, for dayKey: String = AresDayKey.make(for: Date())) async throws -> AresStepEntry {
        let current = try await stepEntry(for: dayKey)
        return try await saveSteps((current?.steps ?? 0) + extra, for: dayKey,
                                   goal: current?.goal ?? AresTrackingLimits.defaultStepGoal)
    }

    /// Deletes the day's step record. Does nothing when there is none.
    func deleteSteps(for dayKey: String) async throws {
        guard AresDayKey.isValid(dayKey) else { throw AresTrackingError.invalidDay }
        let uid = try requireUserID()
        let existing = try await stepEntry(for: dayKey)
        guard existing != nil else { return }
        try await steps.document(AresStepEntry.documentID(userId: uid, dayKey: dayKey)).delete()
    }

    // MARK: - Helpers

    /// Firestore returns dates as Timestamp; the models expect Date.
    static func convertDates(_ data: [String: Any]) -> [String: Any] {
        data.mapValues { value in
            if let timestamp = value as? Timestamp { return timestamp.dateValue() }
            return value
        }
    }
}
