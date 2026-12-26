import Foundation
import FirebaseAuth

/// Sends AI requests to the Ares backend (the `aresAI` Cloud Function in
/// `functions/index.js`) instead of straight to OpenRouter.
///
/// The backend checks the member's Firebase sign-in, applies a daily limit and
/// adds the OpenRouter key on the server, so the key is never inside the app.
enum AresAIBackend {
    /// Turn this off to make every AI call go straight to OpenRouter again.
    static let isEnabled = true

    static let endpoint = URL(string: "https://us-central1-ai-fitness-platform-bh.cloudfunctions.net/aresAI")!

    enum Failure: Error {
        /// The function isn't deployed yet (or can't be reached).
        case notDeployed
        /// No member is signed in, so there is no token to send.
        case notSignedIn
        /// The backend answered with an error message for the member.
        case server(String)
    }

    /// Posts an OpenRouter-style body and returns OpenRouter's JSON reply.
    static func post(body: [String: Any], timeout: TimeInterval) async throws -> Data {
        guard let user = Auth.auth().currentUser else { throw Failure.notSignedIn }
        let token = try await user.getIDToken()

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout + 10
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Sprint 4: the server checks Ares Pro too, using Apple's signed transaction.
        var payload = body
        if let signed = AresSubscriptionStore.shared.signedTransaction {
            payload["subscription"] = signed
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code == .cannotFindHost || error.code == .cannotConnectToHost {
            throw Failure.notDeployed
        }

        guard let http = response as? HTTPURLResponse else {
            throw Failure.server("The AI service did not answer. Try again.")
        }
        if (200...299).contains(http.statusCode) { return data }
        if http.statusCode == 404 { throw Failure.notDeployed }

        let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
        throw Failure.server(message ?? "The AI service returned an error (\(http.statusCode)).")
    }
}

extension AresOpenRouter {
    /// True when at least one way of reaching the AI is set up.
    static var isAvailable: Bool {
        AresAIBackend.isEnabled || !OPENROUTER_API_KEY.isEmpty
    }

    /// Every AI request in the app goes through here.
    ///
    /// 1. The Ares backend is tried first.
    /// 2. If the backend isn't deployed yet, or no one is signed in, and a key
    ///    is saved in AI Settings, the request goes straight to OpenRouter.
    static func send(body: [String: Any], timeout: TimeInterval, apiKey overrideKey: String? = nil) async throws -> Data {
        guard AresSubscriptionStore.shared.isPro else {
            throw CoachError.message("This is an Ares Pro feature. Open Profile → Ares Pro to subscribe.")
        }
        let localKey = overrideKey ?? OPENROUTER_API_KEY

        if AresAIBackend.isEnabled {
            do {
                return try await AresAIBackend.post(body: body, timeout: timeout)
            } catch AresAIBackend.Failure.server(let message) {
                throw CoachError.message(message)
            } catch AresAIBackend.Failure.notDeployed where !localKey.isEmpty {
                // Fall back to the saved key below.
            } catch AresAIBackend.Failure.notSignedIn where !localKey.isEmpty {
                // Fall back to the saved key below.
            } catch AresAIBackend.Failure.notDeployed {
                throw CoachError.message("The AI server isn't set up yet. Deploy the Ares backend, or add an OpenRouter key in AI Settings.")
            } catch AresAIBackend.Failure.notSignedIn {
                throw CoachError.message("Sign in to use the AI features.")
            }
        }

        guard !localKey.isEmpty else {
            throw CoachError.message("Add your OpenRouter API key once in More → AI Settings.")
        }
        return try await direct(body: body, timeout: timeout, apiKey: localKey)
    }

    /// The original direct call to OpenRouter, kept as a fallback.
    private static func direct(body: [String: Any], timeout: TimeInterval, apiKey: String) async throws -> Data {
        var payload = body
        payload["model"] = model

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Ares Fitness", forHTTPHeaderField: "X-OpenRouter-Title")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CoachError.message("OpenRouter did not return an HTTP response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let details = String(decoding: data.prefix(260), as: UTF8.self)
            switch http.statusCode {
            case 401: throw CoachError.message("OpenRouter rejected the API key. Check the single key in AI Settings.")
            case 402: throw CoachError.message("The OpenRouter account needs available credits or a different model.")
            case 429: throw CoachError.message("OpenRouter is rate-limiting requests. Wait briefly and try again.")
            default: throw CoachError.message("OpenRouter HTTP \(http.statusCode): \(details)")
            }
        }
        return data
    }
}
