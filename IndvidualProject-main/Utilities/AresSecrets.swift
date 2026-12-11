import Foundation

/// Keys built into the app.
///
/// Keep this repository private: anyone who can read this file can use the key.
/// For a public release, the AI calls should go through a server instead.
enum AresSecrets {
    /// The key used by the Achievements AI features (proof check and Achievement
    /// of the Month). A key saved in More → AI Settings takes priority.
    private static let builtInAchievementsKey = "key_PITIS1Re7UoaKWeH"

    static var achievementsAIKey: String {
        let saved = OpenRouterKeyStore.read()
        return saved.isEmpty ? builtInAchievementsKey : saved
    }
}
