import Foundation
import SwiftData
import FirebaseAuth
@preconcurrency import FirebaseFirestore

/// Keeps the member's profile in Firestore (`users/{uid}`) and the on-device
/// `User` cache in step.
///
/// Firestore is the durable copy, so a profile survives reinstalling the app or
/// signing in on another device. The local `User` exists because on-device
/// records (meals) reference its `id`, and so the app keeps working offline.
@MainActor
enum AresProfileSync {

    /// Largest avatar we store (as JPEG bytes, before Base64).
    static let maxAvatarBytes = 120_000

    private static var db: Firestore { Firestore.firestore() }

    static func document(for uid: String) -> DocumentReference {
        db.collection("users").document(uid)
    }

    // MARK: - Local lookup

    /// Finds (or creates) the local profile for a Firebase account.
    ///
    /// Order: an existing profile linked to this UID; then a legacy local
    /// account with the same email that has never been linked (it is adopted,
    /// so its meal history is kept, and its stored password is wiped); then a
    /// new profile.
    static func localUser(for firebaseUser: FirebaseAuth.User, in context: ModelContext) -> User {
        let uid = firebaseUser.uid
        let email = AresEmailPolicy.normalize(firebaseUser.email ?? "")

        let byUID = FetchDescriptor<User>(predicate: #Predicate { $0.firebaseUID == uid })
        if let existing = try? context.fetch(byUID).first {
            if !email.isEmpty, existing.email != email { existing.email = email }
            try? context.save()
            return existing
        }

        let unlinked = FetchDescriptor<User>(predicate: #Predicate { $0.firebaseUID == "" })
        if !email.isEmpty,
           let legacy = (try? context.fetch(unlinked))?.first(where: { AresEmailPolicy.normalize($0.email) == email }) {
            legacy.firebaseUID = uid
            legacy.password = ""
            legacy.email = email
            try? context.save()
            return legacy
        }

        let fresh = User(
            firebaseUID: uid,
            name: firebaseUser.displayName ?? email.split(separator: "@").first.map(String.init) ?? "",
            email: email
        )
        context.insert(fresh)
        try? context.save()
        return fresh
    }

    /// Finds a never-migrated local account whose stored (legacy, plaintext)
    /// password matches. Used once to move such an account onto Firebase.
    static func legacyAccount(email: String, password: String, in context: ModelContext) -> User? {
        let unlinked = FetchDescriptor<User>(predicate: #Predicate { $0.firebaseUID == "" })
        return (try? context.fetch(unlinked))?.first {
            AresEmailPolicy.normalize($0.email) == email && !$0.password.isEmpty && $0.password == password
        }
    }

    /// Wipes every legacy plaintext password left on the device.
    static func scrubLegacyPasswords(in context: ModelContext) {
        let all = FetchDescriptor<User>(predicate: #Predicate { $0.firebaseUID != "" && $0.password != "" })
        guard let users = try? context.fetch(all), !users.isEmpty else { return }
        users.forEach { $0.password = "" }
        try? context.save()
    }

    // MARK: - Cloud sync

    /// Pulls the cloud profile into the local cache, or uploads the local one
    /// if the cloud has none yet. Network errors are thrown so callers can
    /// decide whether to keep working offline.
    static func sync(_ user: User, firebaseUser: FirebaseAuth.User, in context: ModelContext) async throws {
        let reference = document(for: firebaseUser.uid)
        let snapshot = try await reference.getDocument()

        if let data = snapshot.data(), snapshot.exists {
            apply(data, to: user)
            // Older documents (written by the previous cloud bridge) have no
            // measurements; if this device has them, upload them.
            if !(data["isProfileComplete"] as? Bool ?? false) || data["age"] == nil, user.hasCompletedProfile {
                try await save(user)
            }
        } else {
            try await reference.setData(fields(for: user, creating: true))
        }
        try? context.save()
    }

    /// Writes the full profile to Firestore.
    static func save(_ user: User) async throws {
        guard !user.firebaseUID.isEmpty else { throw AresAuthError.notSignedIn }
        try await document(for: user.firebaseUID).setData(fields(for: user, creating: false), merge: true)
    }

    static func fields(for user: User, creating: Bool) -> [String: Any] {
        var fields: [String: Any] = [
            "name": user.name,
            "email": AresEmailPolicy.normalize(Auth.auth().currentUser?.email ?? user.email),
            "age": user.age,
            "height": user.height,
            "weight": user.weight,
            "targetWeight": user.targetWeight,
            "goal": user.goal,
            "currentGoal": user.goal,
            "bmi": user.bmi,
            "dailyCalories": user.dailyCalories,
            "proteinTarget": user.proteinTarget,
            "carbsTarget": user.carbsTarget,
            "fatTarget": user.fatTarget,
            "isProfileComplete": user.hasCompletedProfile,
            // Sprint 3: with a Cloudinary link, Firestore keeps only the link.
            "photoURL": user.profilePhotoURL ?? "",
            "photoBase64": user.profilePhotoURL == nil
                ? (user.profileImageData.map { $0.base64EncodedString() } ?? "")
                : "",
            "updatedAt": FieldValue.serverTimestamp()
        ]
        // `username` is never written here: it changes only through
        // `claimUsername`, which reserves it in the same transaction.
        if creating {
            fields["fitnessLevel"] = "Beginner"
            fields["language"] = AppLanguage.stored.rawValue
            fields["createdAt"] = FieldValue.serverTimestamp()
        }
        return fields
    }

    static func apply(_ data: [String: Any], to user: User) {
        func double(_ key: String) -> Double? { (data[key] as? NSNumber)?.doubleValue }

        if let name = data["name"] as? String, !name.isEmpty { user.name = name }
        if let email = data["email"] as? String, !email.isEmpty { user.email = email }
        if let username = data["username"] as? String { user.username = username }

        // Only take measurements from a completed cloud profile, so an empty
        // document never wipes a profile entered on this device.
        guard data["isProfileComplete"] as? Bool == true, let age = (data["age"] as? NSNumber)?.intValue, age > 0 else {
            if applyCloudinaryPhoto(data, to: user) { return }
            if let photo = data["photoBase64"] as? String, !photo.isEmpty { user.profileImageData = Data(base64Encoded: photo) }
            return
        }
        user.age = age
        user.height = double("height") ?? user.height
        user.weight = double("weight") ?? user.weight
        user.targetWeight = double("targetWeight") ?? user.targetWeight
        user.goal = data["goal"] as? String ?? user.goal
        user.bmi = double("bmi") ?? user.bmi
        user.dailyCalories = double("dailyCalories") ?? user.dailyCalories
        user.proteinTarget = double("proteinTarget") ?? user.proteinTarget
        user.carbsTarget = double("carbsTarget") ?? user.carbsTarget
        user.fatTarget = double("fatTarget") ?? user.fatTarget
        user.isProfileComplete = true
        if applyCloudinaryPhoto(data, to: user) { return }
        if let photo = data["photoBase64"] as? String {
            user.profilePhotoURL = nil
            user.profileImageData = photo.isEmpty ? nil : Data(base64Encoded: photo)
        }
    }

    /// Sprint 3: uses the Cloudinary photo link when the cloud profile has one. A new link
    /// (for example set on another device) is downloaded once and kept on this device.
    /// Returns true when a link was found.
    private static func applyCloudinaryPhoto(_ data: [String: Any], to user: User) -> Bool {
        guard let link = data["photoURL"] as? String, AresCloudinary.isCloudinaryLink(link) else { return false }
        guard link != user.profilePhotoURL || user.profileImageData == nil else { return true }
        user.profilePhotoURL = link
        Task {
            guard let url = AresCloudinary.displayURL(for: link, width: 140),
                  let download = try? await URLSession.shared.data(from: url),
                  (download.1 as? HTTPURLResponse)?.statusCode == 200,
                  user.profilePhotoURL == link else { return }
            user.profileImageData = download.0
        }
        return true
    }

    // MARK: - Usernames

    enum UsernameError: LocalizedError {
        case invalid, taken
        var errorDescription: String? {
            switch self {
            case .invalid: return AresL10n.tr("Usernames need 3–20 characters: lowercase letters, numbers, dots or underscores, starting with a letter or number.")
            case .taken: return AresL10n.tr("That username is already taken.")
            }
        }
    }

    static func normalizedUsername(_ raw: String) -> String {
        raw.aresWithoutHiddenMarks.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "@", with: "")
    }

    static func isValidUsername(_ name: String) -> Bool {
        guard (3...20).contains(name.count), let first = name.first,
              first.isLetter || first.isNumber else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789._")
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// Reserves `usernames/{new}` for this account, sets it on the profile and
    /// releases the previous one in a single batch. The Firestore rules only
    /// allow creating a reservation that doesn't exist yet and only accept a
    /// profile username reserved by the same account, so two members can
    /// never end up with the same username, even if they pick it at once.
    static func claimUsername(_ raw: String, for user: User) async throws {
        let new = normalizedUsername(raw)
        guard isValidUsername(new) else { throw UsernameError.invalid }
        let uid = user.firebaseUID
        guard !uid.isEmpty else { throw AresAuthError.notSignedIn }
        let old = user.username
        guard new != old else { return }

        let newRef = db.collection("usernames").document(new)
        let existing = try await newRef.getDocument()
        let alreadyMine = existing.data()?["uid"] as? String == uid
        if existing.exists, !alreadyMine { throw UsernameError.taken }

        var releaseOld: DocumentReference?
        if !old.isEmpty {
            let oldRef = db.collection("usernames").document(old)
            if (try? await oldRef.getDocument())?.data()?["uid"] as? String == uid { releaseOld = oldRef }
        }

        let batch = db.batch()
        if !alreadyMine {
            batch.setData(["uid": uid, "createdAt": FieldValue.serverTimestamp()], forDocument: newRef)
        }
        batch.setData(["username": new, "updatedAt": FieldValue.serverTimestamp()],
                      forDocument: document(for: uid), merge: true)
        if let releaseOld { batch.deleteDocument(releaseOld) }
        do {
            try await batch.commit()
        } catch {
            // Someone reserved it between the check and the write.
            if (try? await newRef.getDocument())?.data()?["uid"] as? String != uid,
               (try? await newRef.getDocument())?.exists == true {
                throw UsernameError.taken
            }
            throw error
        }
        user.username = new
    }

    // MARK: - Username chosen on Create Account

    private static let pendingUsernameKey = "ares.pendingUsername"

    /// True when nobody holds `name` yet. Works before the account exists
    /// (Create Account), because the rules allow reading a single
    /// `usernames/{name}` document without signing in.
    static func isUsernameAvailable(_ raw: String) async throws -> Bool {
        let name = normalizedUsername(raw)
        guard isValidUsername(name) else { throw UsernameError.invalid }
        return !(try await db.collection("usernames").document(name).getDocument().exists)
    }

    /// Remembers the username picked on Create Account. A new account can't
    /// write to Firestore until its email is verified, so the name is claimed
    /// right after verification by `claimPendingUsernameIfNeeded`.
    static func setPendingUsername(_ raw: String, uid: String) {
        UserDefaults.standard.set([uid: normalizedUsername(raw)], forKey: pendingUsernameKey)
    }

    /// Claims the username picked on Create Account, once the email is verified.
    /// Kept for a later retry if the network fails; dropped if someone took the
    /// name in the meantime (the member can pick another in Account Settings).
    static func claimPendingUsernameIfNeeded(for user: User) async {
        guard let pending = UserDefaults.standard.dictionary(forKey: pendingUsernameKey) as? [String: String],
              let name = pending[user.firebaseUID] else { return }
        guard user.username.isEmpty else {
            UserDefaults.standard.removeObject(forKey: pendingUsernameKey)
            return
        }
        do {
            try await claimUsername(name, for: user)
            UserDefaults.standard.removeObject(forKey: pendingUsernameKey)
        } catch UsernameError.taken {
            UserDefaults.standard.removeObject(forKey: pendingUsernameKey)
        } catch UsernameError.invalid {
            UserDefaults.standard.removeObject(forKey: pendingUsernameKey)
        } catch {
            print("Ares: username will be claimed on the next launch: \(error.localizedDescription)")
        }
    }

    /// Accounts made before usernames were reserved have one on their profile
    /// that mentions and invites can't find. This reserves it if it is free.
    static func reserveUsernameIfNeeded(for user: User) async {
        let name = normalizedUsername(user.username)
        guard isValidUsername(name), !user.firebaseUID.isEmpty else { return }
        guard name == user.username else {
            try? await claimUsername(name, for: user)
            return
        }
        let reference = db.collection("usernames").document(name)
        guard let snapshot = try? await reference.getDocument(), !snapshot.exists else { return }
        try? await reference.setData(["uid": user.firebaseUID, "createdAt": FieldValue.serverTimestamp()])
    }

    /// Removes the member's Firestore profile and saved posts (used when the
    /// member deletes their account).
    static func deleteCloudProfile(uid: String) async throws {
        let reference = document(for: uid)
        let saved = try await reference.collection("savedPosts").getDocuments()
        let username = (try? await reference.getDocument())?.data()?["username"] as? String ?? ""
        let batch = db.batch()
        if !username.isEmpty {
            let reservation = db.collection("usernames").document(username)
            // Only release it if this account actually holds it (older
            // profiles have usernames that were never reserved).
            if (try? await reservation.getDocument())?.data()?["uid"] as? String == uid {
                batch.deleteDocument(reservation)
            }
        }
        saved.documents.prefix(450).forEach { batch.deleteDocument($0.reference) }
        try? await db.collection("weeklySteps").document(uid).delete()
        try? await reference.collection("private").document("seen").delete()
        // Steps added to group recaps on this iPhone.
        for groupID in UserDefaults.standard.stringArray(forKey: "ares.community.recap." + uid) ?? [] {
            try? await db.collection("groups").document(groupID).collection("recapSteps").document(uid).delete()
        }
        // AI Coach plans, workouts, targets and reviews (see CoachCloudSync).
        for name in ["workoutPlans", "workoutSessions", "aiRecommendations"] {
            guard let documents = try? await db.collection(name).whereField("userId", isEqualTo: uid).getDocuments().documents else { continue }
            for document in documents { try? await document.reference.delete() }
        }
        // Sprint 4: the member's Community activity list and blocked members.
        for name in ["activity", "blockedUsers"] {
            guard let documents = try? await reference.collection(name).getDocuments().documents else { continue }
            for document in documents { try? await document.reference.delete() }
        }
        batch.deleteDocument(reference)
        try await batch.commit()
    }
}
