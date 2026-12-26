import Foundation
import UIKit
import Vision

// MARK: - On-device screenshot reading (Apple Vision)

/// Reads the text in a proof screenshot on the device (no internet) and
/// finds the number that matches the challenge unit, e.g. "10.2 km" or "12,345 steps".
nonisolated enum AresProofReader {

    /// Runs Apple Vision text recognition on a background thread.
    static func recognizeText(in image: UIImage) async -> String {
        guard let cgImage = image.cgImage else { return "" }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)

        return await Task.detached(priority: .userInitiated) { () -> String in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US"]

            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation)
            do {
                try handler.perform([request])
            } catch {
                return ""
            }
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return lines.joined(separator: "\n")
        }.value
    }

    /// Finds the value for the challenge unit in the recognised text.
    /// Returns the largest matching number, or nil if none is found.
    static func detectValue(in text: String, unit: String) -> Double? {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        let patterns: [String]
        switch unit {
        case "km":
            patterns = [#"([0-9]+(?:[.,][0-9]+)?)\s*(?:km|kilometers|kilometres|كم)"#]
        case "steps":
            patterns = [#"([0-9]{1,3}(?:[,. ][0-9]{3})+|[0-9]+)\s*(?:steps|step|خطوة|خطوات)"#,
                        #"(?:steps|خطوات)\s*:?\s*([0-9]{1,3}(?:[,. ][0-9]{3})+|[0-9]+)"#]
        case "workouts":
            patterns = [#"([0-9]+)\s*(?:workouts?|sessions?|تمارين|تمرين)"#]
        case "record":
            patterns = [#"([0-9]+(?:[.,][0-9]+)?)\s*(?:kg|kgs|lb|lbs|كجم|كغ)"#]
        default:
            patterns = []
        }

        var found: [Double] = []
        for pattern in patterns {
            found += matches(of: pattern, in: flat, unit: unit)
        }

        // Steps screenshots often show the number on its own line next to the word "steps".
        if found.isEmpty, unit == "steps", flat.lowercased().contains("step") {
            found = matches(of: #"([0-9]{1,3}(?:[,. ][0-9]{3})+|[0-9]{3,})"#, in: flat, unit: unit)
                .filter { $0 >= 100 }
        }
        return found.max()
    }

    private static func matches(of pattern: String, in text: String, unit: String) -> [Double] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let numberRange = Range(match.range(at: 1), in: text) else { return nil }
            return parseNumber(String(text[numberRange]), unit: unit)
        }
    }

    private static func parseNumber(_ raw: String, unit: String) -> Double? {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if unit == "steps" || unit == "workouts" {
            // Thousands separators: "12,345" / "12.345" / "12 345" → 12345
            value = value.replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: ".", with: "")
                .replacingOccurrences(of: " ", with: "")
        } else {
            // Decimal comma: "10,2" → 10.2
            value = value.replacingOccurrences(of: ",", with: ".")
        }
        return Double(value)
    }
}

private extension CGImagePropertyOrientation {
    nonisolated init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: - AI proof check and Achievement of the Month

/// The AI's verdict on one submission.
struct AresProofCheckResult {
    /// "valid", "mismatch", "unclear" or "unchecked"
    let verdict: String
    let reason: String
    /// How impressive the achievement is, 0–100.
    let score: Int
    let scoreReason: String
    /// How likely the achievement is genuine, 0–100 (Sprint 5).
    let confidence: Int
    let confidenceReason: String
}

/// A short summary of an approved entry, sent to the AI when choosing the winner.
struct AresAchievementSummary {
    let id: String
    let username: String
    let challenge: String
    let value: Double
    let unit: String
    let target: Double
    let votes: Int
    let aiScore: Int
    let description: String
}

enum AresAchievementAI {

    /// Asks the AI to check that the proof supports the claimed result,
    /// and to score how impressive the achievement is.
    static func checkProof(
        challenge: String,
        target: Double,
        claimedValue: Double,
        unit: String,
        description: String,
        screenshotText: String,
        detectedValue: Double?
    ) async throws -> AresProofCheckResult {
        let detected = detectedValue.map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) \(unit)" } ?? "none found"
        let prompt = """
        A member of a fitness app submitted a monthly challenge entry. Check the evidence and score it.

        Challenge: \(challenge) (target: \(target.formatted(.number.precision(.fractionLength(0...2)))) \(unit))
        Claimed result: \(claimedValue.formatted(.number.precision(.fractionLength(0...2)))) \(unit)
        Member's description: \(description)
        Number read from the proof screenshot on the device: \(detected)
        Text read from the proof screenshot:
        \"\"\"
        \(String(screenshotText.prefix(1200)))
        \"\"\"

        1. verdict: "valid" if the screenshot text supports the claimed result,
           "mismatch" if it shows a clearly different result,
           "unclear" if there is not enough text to tell (for example a plain photo).
        2. score: an integer 0–100 for how impressive the achievement is, based on how far it
           beats the target, how hard the challenge is and how strong the evidence is.
        3. confidence: an integer 0–100 for how likely the achievement is genuine and true,
           based on how well the proof (screenshot text, numbers, photo) matches the claim.
           A clear matching screenshot is high; a plain photo with no numbers is low-to-medium;
           a mismatch is low.

        Output ONLY one JSON object:
        {"verdict":"valid|mismatch|unclear","reason":"one short sentence","score":0,"scoreReason":"one short sentence","confidence":0,"confidenceReason":"one short sentence"}
        """

        let content = try await AresOpenRouter.chatCompletion(
            systemPrompt: "You fairly verify fitness challenge evidence. Reply in strict JSON only.",
            userPrompt: prompt,
            maxTokens: 500,
            temperature: 0.2,
            timeout: 45,
            apiKey: AresSecrets.achievementsAIKey
        )

        guard let json = jsonObject(from: content) else {
            throw CoachError.message("The AI proof check returned an unreadable answer.")
        }
        let rawVerdict = (json["verdict"] as? String ?? "unclear").lowercased()
        let verdict = ["valid", "mismatch", "unclear"].contains(rawVerdict) ? rawVerdict : "unclear"
        let score = (json["score"] as? NSNumber)?.intValue ?? localScore(value: claimedValue, target: target)
        // Confidence: AI value, or derived from the verdict and whether numbers were read.
        let defaultConfidence: Int = {
            switch verdict {
            case "valid": return detectedValue != nil ? 90 : 60
            case "mismatch": return 15
            default: return detectedValue != nil ? 55 : 35
            }
        }()
        let confidence = (json["confidence"] as? NSNumber)?.intValue ?? defaultConfidence

        return AresProofCheckResult(
            verdict: verdict,
            reason: json["reason"] as? String ?? "",
            score: min(100, max(0, score)),
            scoreReason: json["scoreReason"] as? String ?? "",
            confidence: min(100, max(0, confidence)),
            confidenceReason: json["confidenceReason"] as? String ?? ""
        )
    }

    /// Asks the AI to choose the Achievement of the Month from the approved entries.
    static func pickAchievementOfMonth(from entries: [AresAchievementSummary]) async throws -> (winnerID: String, explanation: String) {
        guard !entries.isEmpty else {
            throw CoachError.message("There are no approved achievements to choose from yet.")
        }

        let list = entries.map { entry in
            "- id: \(entry.id) | member: \(entry.username) | challenge: \(entry.challenge) | result: \(entry.value.formatted(.number.precision(.fractionLength(0...2)))) \(entry.unit) (target \(entry.target.formatted(.number.precision(.fractionLength(0...2))))) | community votes: \(entry.votes) | AI score: \(entry.aiScore) | description: \(entry.description.prefix(160))"
        }.joined(separator: "\n")

        let prompt = """
        Choose the most impressive fitness achievement of the month from these verified entries.
        Weigh the community votes and the effort shown (how far the result beats the target and how hard the challenge is).

        \(list)

        Output ONLY one JSON object: {"winnerId":"<id from the list>","explanation":"two short sentences on why it won"}
        """

        let content = try await AresOpenRouter.chatCompletion(
            systemPrompt: "You are a fair judge for a fitness community award. Reply in strict JSON only.",
            userPrompt: prompt,
            maxTokens: 300,
            temperature: 0.3,
            timeout: 45,
            apiKey: AresSecrets.achievementsAIKey
        )

        guard let json = jsonObject(from: content),
              let winnerID = json["winnerId"] as? String,
              entries.contains(where: { $0.id == winnerID }) else {
            throw CoachError.message("The AI could not choose a winner. Try again.")
        }
        return (winnerID, json["explanation"] as? String ?? "")
    }

    /// Fallback score used when no AI score exists: how far the result is past the target.
    static func localScore(value: Double, target: Double) -> Int {
        guard target > 0 else { return 50 }
        return min(100, max(0, Int((value / target) * 60)))
    }

    /// Extracts the JSON object from an AI reply (removes ``` fences or extra text).
    private static func jsonObject(from content: String) -> [String: Any]? {
        guard let start = content.firstIndex(of: "{"),
              let end = content.lastIndex(of: "}"),
              start < end else { return nil }
        let data = Data(content[start...end].utf8)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
