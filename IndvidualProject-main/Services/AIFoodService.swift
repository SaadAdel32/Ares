import Foundation
import UIKit

/// One food the AI found in a meal. All nutrients are for the whole portion
/// (`grams`), not per 100 g.
struct AIFoodItem: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var grams: Double
    var calories: Double
    var protein: Double
    var carbs: Double
    var fat: Double

    /// Changes the portion and scales the nutrients with it, so fixing
    /// "150 g" to "200 g" also raises the calories and macros.
    mutating func setGrams(_ newValue: Double) {
        let newGrams = max(newValue, 0)
        guard grams > 0 else {
            grams = newGrams
            return
        }
        let ratio = newGrams / grams
        calories *= ratio
        protein *= ratio
        carbs *= ratio
        fat *= ratio
        grams = newGrams
    }

    static func empty() -> AIFoodItem {
        AIFoodItem(name: "", grams: 100, calories: 0, protein: 0, carbs: 0, fat: 0)
    }
}

enum AIFoodError: LocalizedError {
    case noImage
    case unreadableReply
    case noAnswer

    var errorDescription: String? {
        switch self {
        case .noAnswer:
            return AresL10n.tr("The free AI models didn't answer this time. Wait a moment and tap Estimate again.")
        case .noImage:
            return AresL10n.tr("The photo couldn't be prepared. Try another one.")
        case .unreadableReply:
            return AresL10n.tr("The AI reply couldn't be read. Please try again.")
        }
    }
}

/// Sprint 2 – Saad: estimates calories and macros from a meal description
/// (AI text food entry) or a meal photo (AI photo food recognition).
///
/// Uses the app's shared OpenRouter connection and the single API key the
/// member adds in More → AI Settings.
enum AIFoodService {

    private static let systemPrompt = """
    You are the nutrition assistant of the Ares fitness app.
    Identify every separate food or drink in the user's meal and estimate its nutrition.

    Reply with JSON only. No markdown, no code fences, no explanations.
    Use exactly this shape:
    {"items":[{"name":"Boiled egg","grams":100,"calories":155,"protein":13,"carbs":1.1,"fat":10.6}]}

    Rules:
    - One entry per separate food or drink.
    - "grams" is the estimated weight of that food in this meal (use grams for drinks too, 1 ml = 1 g).
    - "calories" (kcal), "protein", "carbs" and "fat" (grams) are for that whole weight, NOT per 100 g.
    - Use typical nutrition values (like the USDA database).
    - If an amount is not given, assume one normal single serving.
    - Write short food names in English.
    - If there is no food, reply {"items":[]}.
    """

    // MARK: - Text

    static func estimate(description: String) async throws -> [AIFoodItem] {
        try await askForItems(userContent: "My meal: \(description)")
    }

    // MARK: - Photo

    static func estimate(photo: UIImage, note: String) async throws -> [AIFoodItem] {
        guard let jpeg = jpegData(for: photo) else { throw AIFoodError.noImage }

        var prompt = "Identify the foods in this photo of my meal and estimate the portion of each from what you can see."
        let extra = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            prompt += " Extra details from me: \(extra)"
        }

        let imageURL = "data:image/jpeg;base64," + jpeg.base64EncodedString()
        let content: [[String: Any]] = [
            ["type": "text", "text": prompt],
            ["type": "image_url", "image_url": ["url": imageURL]]
        ]
        return try await askForItems(userContent: content)
    }

    // MARK: - Request with retries

    /// `openrouter/free` sends each request to a random free model. Some of
    /// them "think" first and can run out of room before answering, or reply
    /// with something that isn't JSON. So a failed answer is retried (each
    /// retry usually lands on a different model) before showing an error.
    private static func askForItems(userContent: Any, attempts: Int = 3) async throws -> [AIFoodItem] {
        var lastError: Error = AIFoodError.unreadableReply

        for attempt in 1...attempts {
            do {
                let reply = try await AresOpenRouter.foodCompletion(
                    systemPrompt: systemPrompt,
                    userContent: userContent
                )
                return try parseItems(from: reply)
            } catch let error as CoachError {
                lastError = error
                // A wrong key, no credits or rate limiting won't fix itself
                // by asking again straight away.
                if case .message(let text) = error, !text.contains("empty response") {
                    throw error
                }
            } catch {
                lastError = error
                if !(error is AIFoodError) { throw error }   // network error
            }
            if attempt < attempts {
                try? await Task.sleep(for: .milliseconds(600))
            }
        }
        if lastError is CoachError { throw AIFoodError.noAnswer }
        throw lastError
    }

    /// Shrinks the photo (longest side 1024 px) so the upload stays small.
    static func jpegData(for image: UIImage, maxSide: CGFloat = 1024) -> Data? {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, maxSide / longest)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.7)
    }

    // MARK: - Reading the reply

    /// Reads the AI's JSON. Free models sometimes wrap it in ``` fences or add
    /// a sentence, so only the part between the first { and the last } is used.
    static func parseItems(from reply: String) throws -> [AIFoodItem] {
        guard let start = reply.firstIndex(of: "{"),
              let end = reply.lastIndex(of: "}"),
              start < end
        else { throw AIFoodError.unreadableReply }

        let json = String(reply[start...end])
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawItems = root["items"] as? [[String: Any]]
        else { throw AIFoodError.unreadableReply }

        return rawItems.compactMap { raw in
            let name = (raw["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return AIFoodItem(
                name: name.prefix(1).uppercased() + name.dropFirst(),
                grams: max(number(raw["grams"]), 0),
                calories: max(number(raw["calories"]), 0),
                protein: max(number(raw["protein"]), 0),
                carbs: max(number(raw["carbs"]), 0),
                fat: max(number(raw["fat"]), 0)
            )
        }
    }

    private static func number(_ value: Any?) -> Double {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String {
            // Handles answers like "120 g" or "155kcal".
            let digits = text.filter { "0123456789.".contains($0) }
            return Double(digits) ?? 0
        }
        return 0
    }
}

// MARK: - OpenRouter request for the food AI

extension AresOpenRouter {

    /// Sends one food question (text, or text + photo) and returns the
    /// model's answer.
    ///
    /// Differences from `chatCompletion` (used by the AI Coach):
    /// - much more room for the answer (4000 tokens), because free "thinking"
    ///   models spend part of it on reasoning before they answer;
    /// - asks for low reasoning effort, so the answer comes faster;
    /// - accepts an answer sent as text parts instead of one string.
    static func foodCompletion(
        systemPrompt: String,
        userContent: Any,
        timeout: TimeInterval = 90
    ) async throws -> String {
        let apiKey = OPENROUTER_API_KEY
        guard !apiKey.isEmpty else {
            throw CoachError.message("Add your OpenRouter API key once in More → AI Settings.")
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Ares Fitness", forHTTPHeaderField: "X-OpenRouter-Title")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userContent]
            ],
            "max_tokens": 4000,
            "temperature": 0.2,
            "reasoning": ["effort": "low"]
        ])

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

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any]
        else {
            throw CoachError.message("OpenRouter returned an empty response. Try again.")
        }

        // The answer is usually one string, but some models send text parts.
        var text = message["content"] as? String ?? ""
        if text.isEmpty, let parts = message["content"] as? [[String: Any]] {
            text = parts.compactMap { $0["text"] as? String }.joined()
        }

        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CoachError.message("OpenRouter returned an empty response. Try again.")
        }
        return text
    }
}
