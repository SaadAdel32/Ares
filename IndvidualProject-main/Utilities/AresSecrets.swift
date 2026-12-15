import Foundation

/// The OpenRouter key now lives on the server (Firebase Secret Manager), used by
/// the `aresAI` Cloud Function. Nothing secret is built into the app any more.
///
/// A key saved in More → AI Settings is only used as a fallback when the backend
/// isn't deployed yet.
enum AresSecrets {
    static var achievementsAIKey: String { OpenRouterKeyStore.read() }
}
