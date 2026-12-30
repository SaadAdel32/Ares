import Foundation
import SwiftData
import FirebaseAuth
@preconcurrency import FirebaseFirestore

/// Sprint 3 – Saad: keeps the member's weigh-ins in Firestore
/// (`weightLogs/{entry id}`) so weight progress is kept across devices.
///
/// Works exactly like `AresMealSync`: SwiftData is the copy the screens read,
/// each logged weight is uploaded, each deleted one is removed, and after
/// sign-in the cloud list is merged into the device.
@MainActor
enum AresWeightSync {

    private static var collection: CollectionReference {
        Firestore.firestore().collection("weightLogs")
    }

    private static var currentUID: String? {
        Auth.auth().currentUser?.uid
    }

    // MARK: - Upload / delete

    static func upload(_ entry: WeightEntry) {
        guard let uid = currentUID else { return }
        let id = entry.id.uuidString
        let data: [String: Any] = [
            "userId": uid,
            "date": Timestamp(date: entry.date),
            "weight": entry.weight,
            "updatedAt": FieldValue.serverTimestamp()
        ]

        Task {
            do {
                try await collection.document(id).setData(data)
                rememberInCloud([id], uid: uid)
            } catch {
                print("Weight upload failed:", error.localizedDescription)
            }
        }
    }

    /// Call this BEFORE deleting the entry from SwiftData.
    static func delete(_ entry: WeightEntry) {
        guard let uid = currentUID else { return }
        let id = entry.id.uuidString
        forgetInCloud([id], uid: uid)

        Task {
            do {
                try await collection.document(id).delete()
            } catch {
                print("Weight delete failed:", error.localizedDescription)
            }
        }
    }

    /// Removes every cloud weigh-in of an account (used when the account is deleted).
    static func deleteAllCloudEntries(uid: String) async throws {
        let snapshot = try await collection.whereField("userId", isEqualTo: uid).getDocuments()
        guard !snapshot.documents.isEmpty else { return }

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

    /// Adds cloud weigh-ins missing here, removes ones deleted on another
    /// device, and uploads ones that never reached the cloud.
    static func syncAll(for user: User, in context: ModelContext) async throws {
        guard let uid = currentUID, uid == user.firebaseUID else { return }

        let snapshot = try await collection.whereField("userId", isEqualTo: uid).getDocuments()
        let isComplete = !snapshot.metadata.isFromCache

        let localUserID = user.id
        let descriptor = FetchDescriptor<WeightEntry>(
            predicate: #Predicate { $0.userID == localUserID }
        )
        let localEntries = (try? context.fetch(descriptor)) ?? []
        var localIDs = Set(localEntries.map { $0.id.uuidString })

        var cloudIDs = Set<String>()
        for document in snapshot.documents {
            cloudIDs.insert(document.documentID)
            let data = document.data()
            guard !localIDs.contains(document.documentID),
                  let id = UUID(uuidString: document.documentID),
                  let timestamp = data["date"] as? Timestamp,
                  let weight = (data["weight"] as? NSNumber)?.doubleValue
            else { continue }

            let entry = WeightEntry(userID: localUserID, date: timestamp.dateValue(), weight: weight)
            entry.id = id
            context.insert(entry)
            localIDs.insert(document.documentID)
        }

        let known = knownInCloud(uid: uid)
        for entry in localEntries where !cloudIDs.contains(entry.id.uuidString) {
            if isComplete && known.contains(entry.id.uuidString) {
                context.delete(entry)       // deleted on another device
            } else {
                upload(entry)               // logged offline / before sync
            }
        }

        try? context.save()

        if isComplete {
            UserDefaults.standard.set(Array(cloudIDs), forKey: knownKey(uid))
        } else {
            rememberInCloud(Array(cloudIDs), uid: uid)
        }
    }

    // MARK: - Entries known to be in the cloud

    private static func knownKey(_ uid: String) -> String {
        "ares.weightSync.inCloud.\(uid)"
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
