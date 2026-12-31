import Foundation
import SwiftData
import FirebaseAuth
@preconcurrency import FirebaseFirestore

/// Sprint 2 – Saad: keeps the member's food log in Firestore so meals are kept
/// across devices and after reinstalling the app.
///
/// SwiftData stays the copy the screens read from, so the app works offline.
/// Every saved meal is uploaded to `foodLogs/{meal id}`, every deleted meal is
/// removed there, and after sign-in (or returning to the app) the cloud log is
/// merged into the device.
///
/// Each document carries `userId` (the Firebase UID). The existing
/// `foodLogs` rules in `firestore.rules` only let a member read and write
/// documents with their own `userId`.
@MainActor
enum AresMealSync {

    private static var collection: CollectionReference {
        Firestore.firestore().collection("foodLogs")
    }

    private static var currentUID: String? {
        Auth.auth().currentUser?.uid
    }

    // MARK: - Upload

    /// Uploads one meal in the background. If it fails (offline), Firestore
    /// keeps the write queued, and the next `syncAll` uploads it again anyway.
    static func upload(_ meal: MealEntry) {
        guard let uid = currentUID else { return }
        let id = meal.id.uuidString
        let data = fields(for: meal, uid: uid)

        Task {
            do {
                try await collection.document(id).setData(data)
                rememberInCloud([id], uid: uid)
            } catch {
                print("Meal upload failed:", error.localizedDescription)
            }
        }
    }

    static func upload(_ meals: [MealEntry]) {
        meals.forEach { upload($0) }
    }

    // MARK: - Delete

    /// Call this BEFORE deleting the meal from SwiftData (a deleted model
    /// can't be read any more).
    static func delete(_ meal: MealEntry) {
        delete(id: meal.id)
    }

    static func delete(id: UUID) {
        guard let uid = currentUID else { return }
        let documentID = id.uuidString
        forgetInCloud([documentID], uid: uid)

        Task {
            do {
                try await collection.document(documentID).delete()
            } catch {
                print("Meal delete failed:", error.localizedDescription)
            }
        }
    }

    /// Removes every cloud meal of an account (used when the account is deleted).
    static func deleteAllCloudMeals(uid: String) async throws {
        let snapshot = try await collection.whereField("userId", isEqualTo: uid).getDocuments()
        guard !snapshot.documents.isEmpty else { return }

        // A Firestore batch holds at most 500 writes.
        var batch = Firestore.firestore().batch()
        var count = 0
        for document in snapshot.documents {
            batch.deleteDocument(document.reference)
            count += 1
            if count == 450 {
                try await batch.commit()
                batch = Firestore.firestore().batch()
                count = 0
            }
        }
        if count > 0 {
            try await batch.commit()
        }
        UserDefaults.standard.removeObject(forKey: knownKey(uid))
    }

    // MARK: - Two-way sync

    /// Merges the cloud food log with this device:
    /// - a cloud meal missing here is added here;
    /// - a meal that was in the cloud before but is gone now was deleted on
    ///   another device, so it is deleted here too;
    /// - a meal that never reached the cloud (logged offline or before this
    ///   feature existed) is uploaded.
    static func syncAll(for user: User, in context: ModelContext) async throws {
        guard let uid = currentUID, uid == user.firebaseUID else { return }

        let snapshot = try await collection.whereField("userId", isEqualTo: uid).getDocuments()
        // Results from the offline cache may be incomplete, so they are never
        // used to delete anything.
        let isComplete = !snapshot.metadata.isFromCache

        let localUserID = user.id
        let descriptor = FetchDescriptor<MealEntry>(
            predicate: #Predicate { $0.userID == localUserID }
        )
        let localMeals = (try? context.fetch(descriptor)) ?? []
        var localIDs = Set(localMeals.map { $0.id.uuidString })

        var cloudIDs = Set<String>()
        for document in snapshot.documents {
            cloudIDs.insert(document.documentID)
            guard !localIDs.contains(document.documentID),
                  let meal = meal(from: document.data(), documentID: document.documentID, localUserID: localUserID)
            else { continue }
            context.insert(meal)
            localIDs.insert(document.documentID)
        }

        let known = knownInCloud(uid: uid)
        for meal in localMeals where !cloudIDs.contains(meal.id.uuidString) {
            if isComplete && known.contains(meal.id.uuidString) {
                // Was in the cloud, now gone: deleted on another device.
                context.delete(meal)
            } else {
                upload(meal)
            }
        }

        try? context.save()

        if isComplete {
            UserDefaults.standard.set(Array(cloudIDs), forKey: knownKey(uid))
        } else {
            rememberInCloud(Array(cloudIDs), uid: uid)
        }
    }

    // MARK: - Mapping

    private static func fields(for meal: MealEntry, uid: String) -> [String: Any] {
        [
            "userId": uid,
            "date": Timestamp(date: meal.date),
            "mealType": meal.mealType,
            "foodName": meal.foodName,
            "quantity": meal.quantity,
            "calories": meal.calories,
            "protein": meal.protein,
            "carbs": meal.carbs,
            "fat": meal.fat,
            "updatedAt": FieldValue.serverTimestamp()
        ]
    }

    private static func meal(from data: [String: Any], documentID: String, localUserID: UUID) -> MealEntry? {
        guard let id = UUID(uuidString: documentID),
              let foodName = data["foodName"] as? String,
              let timestamp = data["date"] as? Timestamp
        else { return nil }

        let meal = MealEntry(
            userID: localUserID,
            date: timestamp.dateValue(),
            mealType: data["mealType"] as? String ?? "Snack",
            foodName: foodName,
            quantity: number(data["quantity"]),
            calories: number(data["calories"]),
            protein: number(data["protein"]),
            carbs: number(data["carbs"]),
            fat: number(data["fat"])
        )
        // Keep the same id on every device so the meal is never duplicated.
        meal.id = id
        return meal
    }

    private static func number(_ value: Any?) -> Double {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let number = value as? NSNumber { return number.doubleValue }
        return 0
    }

    // MARK: - Meals known to be in the cloud (per account, on this device)

    private static func knownKey(_ uid: String) -> String {
        "ares.mealSync.inCloud.\(uid)"
    }

    private static func knownInCloud(uid: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: knownKey(uid)) ?? [])
    }

    private static func rememberInCloud(_ ids: [String], uid: String) {
        var known = knownInCloud(uid: uid)
        known.formUnion(ids)
        UserDefaults.standard.set(Array(known), forKey: knownKey(uid))
    }

    private static func forgetInCloud(_ ids: [String], uid: String) {
        var known = knownInCloud(uid: uid)
        known.subtract(ids)
        UserDefaults.standard.set(Array(known), forKey: knownKey(uid))
    }
}
