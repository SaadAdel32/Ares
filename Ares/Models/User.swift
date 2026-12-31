import Foundation
import SwiftData

/// Local (on-device) copy of a member's profile.
///
/// Firebase Authentication is the only source of truth for sign-in. This model
/// is a cache of the member's Firestore profile (`users/{firebaseUID}`) so the
/// app works offline and so on-device records such as `MealEntry.userID` keep
/// pointing at a stable local `id`.
///
/// Credentials are never stored here. `password` only exists so SwiftData can
/// open stores written by older builds (which kept plaintext passwords); it is
/// read once to migrate a legacy account to Firebase and then wiped.
@Model
final class User {

    var id: UUID

    /// Firebase Authentication UID that owns this profile. Empty only for
    /// legacy local accounts that have not been migrated yet.
    var firebaseUID: String = ""

    var name: String
    var email: String

    /// Unique public handle (lowercase), reserved in Firestore `usernames/`.
    var username: String = ""

    /// Legacy field, always "" for migrated or new accounts. Do not use.
    var password: String

    var age: Int
    var height: Double
    var weight: Double
    var targetWeight: Double

    var goal: String

    var bmi: Double
    var dailyCalories: Double

    var proteinTarget: Double
    var carbsTarget: Double
    var fatTarget: Double

    /// True once the member finished (or restored) the profile questionnaire.
    var isProfileComplete: Bool = false

    /// Small JPEG avatar. Kept on the device for offline display. Without Cloudinary it is
    /// mirrored to Firestore as `photoBase64`.
    @Attribute(.externalStorage)
    var profileImageData: Data?

    /// Sprint 3: Cloudinary link of the avatar, mirrored to Firestore as `photoURL`.
    /// Optional, so stores from older builds open without a migration step.
    var profilePhotoURL: String?

    init(
        firebaseUID: String,
        name: String,
        email: String,
        age: Int = 0,
        height: Double = 0,
        weight: Double = 0,
        targetWeight: Double = 0,
        goal: String = "",
        bmi: Double = 0,
        dailyCalories: Double = 0,
        proteinTarget: Double = 0,
        carbsTarget: Double = 0,
        fatTarget: Double = 0
    ) {

        self.id = UUID()
        self.firebaseUID = firebaseUID

        self.name = name
        self.email = email
        self.password = ""

        self.age = age
        self.height = height
        self.weight = weight
        self.targetWeight = targetWeight

        self.goal = goal

        self.bmi = bmi
        self.dailyCalories = dailyCalories

        self.proteinTarget = proteinTarget
        self.carbsTarget = carbsTarget
        self.fatTarget = fatTarget
    }

    /// Profiles saved by older builds have no `isProfileComplete` flag; a
    /// calculated calorie target means the questionnaire was finished.
    var hasCompletedProfile: Bool {
        isProfileComplete || (age > 0 && height > 0 && weight > 0 && dailyCalories > 0)
    }
}
