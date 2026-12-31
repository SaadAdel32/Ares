import Foundation
import Security

/// Sends the app's AI requests to Google Gemini with the key in GeminiKey.swift.
///
/// Every AI feature already goes through `AresAI.send`, which checks Ares
/// Pro first and then calls this. The question and the answer are converted
/// between the two formats here, so the features themselves don't change.
enum AresGemini {
    /// Fast models that read text and photos. The next one is tried when one is
    /// busy, over its limit or no longer offered.
    static let models = ["gemini-3.5-flash-lite", "gemini-3.1-flash-lite"]

    /// Takes the body used for the chat requests and returns a reply in the same
    /// format: {"choices":[{"message":{"content":"…"}}]}
    static func reply(to body: [String: Any], timeout: TimeInterval) async throws -> Data {
        let request = try JSONSerialization.data(withJSONObject: payload(from: body))
        var lastError: Error = CoachError.message(CoachText.t("The AI sent an empty answer. Try again."))

        for model in models {
            do {
                let text = try await generate(request, model: model, timeout: timeout)
                let answer: [String: Any] = ["choices": [["message": ["role": "assistant", "content": text]]]]
                return try JSONSerialization.data(withJSONObject: answer)
            } catch let error as Busy {
                lastError = CoachError.message(error.message)
            }
        }
        throw lastError
    }

    /// Another model may still answer.
    private struct Busy: Error {
        let message: String
    }

    private static func generate(_ body: Data, model: String, timeout: TimeInterval) async throws -> String {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            throw CoachError.message(CoachText.t("AI is not available right now. Try again later."))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(GeminiKey.value, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw CoachError.message(CoachText.t("The AI took too long. Try again."))
        }
        let (data, response) = result
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

        guard (200...299).contains(status) else {
            let detail = String(((root["error"] as? [String: Any])?["message"] as? String ?? "").prefix(140))
            // For the Xcode console. The key is never printed.
            print("Gemini \(model) error \(status): \(detail)")
            switch status {
            case 401, 403:
                throw CoachError.message(CoachText.t("Google refused the AI key. It may need to be replaced."))
            case 400 where detail.localizedCaseInsensitiveContains("key"):
                throw CoachError.message(CoachText.t("Google refused the AI key. It may need to be replaced."))
            case 429:
                throw Busy(message: CoachText.t("Too many requests. Try again in a minute."))
            case 404, 500...599:
                throw Busy(message: CoachText.t("AI is not available right now. Try again later."))
            default:
                throw CoachError.message("Gemini \(status): \(detail)")
            }
        }

        let candidate = (root["candidates"] as? [[String: Any]])?.first
        let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        // Parts marked "thought" are the model's notes, not the answer.
        let text = parts
            .filter { $0["thought"] as? Bool != true }
            .compactMap { $0["text"] as? String }
            .joined()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Busy(message: CoachText.t("The AI sent an empty answer. Try again."))
        }
        return text
    }

    // MARK: - Format

    private static func payload(from body: [String: Any]) -> [String: Any] {
        var system: [[String: Any]] = []
        var contents: [[String: Any]] = []
        for message in body["messages"] as? [[String: Any]] ?? [] {
            let messageParts = parts(from: message["content"])
            guard !messageParts.isEmpty else { continue }
            if message["role"] as? String == "system" {
                system += messageParts
            } else {
                contents.append(["role": "user", "parts": messageParts])
            }
        }
        // Thinking counts toward the limit, so leave room for it.
        let limit = (body["max_tokens"] as? Int ?? 1000) + 1000
        var payload: [String: Any] = [
            "contents": contents,
            "generationConfig": [
                "maxOutputTokens": limit,
                "temperature": body["temperature"] as? Double ?? 0.4
            ] as [String: Any]
        ]
        if !system.isEmpty { payload["systemInstruction"] = ["parts": system] }
        return payload
    }

    private static func parts(from content: Any?) -> [[String: Any]] {
        if let text = content as? String { return text.isEmpty ? [] : [["text": text]] }
        return (content as? [[String: Any]] ?? []).compactMap { part in
            if let text = part["text"] as? String { return ["text": text] }
            // A photo, sent as "data:image/jpeg;base64,…"
            guard let link = (part["image_url"] as? [String: Any])?["url"] as? String,
                  link.hasPrefix("data:"), let comma = link.firstIndex(of: ",") else { return nil }
            let type = link[link.index(link.startIndex, offsetBy: 5)..<comma].replacingOccurrences(of: ";base64", with: "")
            return ["inlineData": ["mimeType": type, "data": String(link[link.index(after: comma)...])]]
        }
    }
}

extension AresAI {
    /// Every AI request in the app goes through here. The account must have Ares
    /// Pro: a subscription, a promo code or a free account.
    static func send(body: [String: Any], timeout: TimeInterval) async throws -> Data {
        guard await AresSubscriptionStore.shared.canUseAI() else {
            throw CoachError.message("This is an Ares Pro feature. Open Profile → Ares Pro to subscribe.")
        }
        return try await AresGemini.reply(to: body, timeout: timeout)
    }

    /// Earlier versions saved an OpenRouter key on the iPhone. It isn't used any more.
    static func deleteOldKeys() {
        for service in ["Ares.OpenRouter", "NutriPlan.OpenRouter"] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service
            ]
            SecItemDelete(query as CFDictionary)
        }
    }
}
