import Foundation

// Sprint 4 (Abdulaziz): the facts and wording used when a member shares a
// personal best from a progress chart, as achievement proof or as a Community
// post. Pure functions, tested in Tests/CoachSprint4SmokeTests.swift.

nonisolated struct CoachPersonalBestProof: Equatable, Identifiable {
    let exercise: String
    let sessionID: UUID
    let isBodyweight: Bool
    /// Estimated one-rep max (kg) or best-set reps for bodyweight work.
    let value: Double
    let previousBest: Double?
    /// e.g. "60 kg × 10, 9"
    let summary: String
    let date: Date
    /// Sets of this exercise in that session whose reps the Camera Coach counted.
    let cameraCheckedSets: Int
    let totalSets: Int

    var id: UUID { sessionID }
    var unit: String { isBodyweight ? "reps" : "kg" }
    var metricName: String { isBodyweight ? CoachText.t("best set") : CoachText.t("estimated one-rep max") }

    var improvementPercent: Double? {
        guard let previousBest else { return nil }
        return CoachMath.percentChange(from: previousBest, to: value)
    }
}

nonisolated enum CoachPersonalBestShare {
    /// Achievement descriptions allow 400 characters; posts allow 500.
    static let achievementLimit = 400
    static let postLimit = 500

    /// The proof for one session of an exercise, or nil when that session is
    /// not a personal best (the first session, or not above every earlier one).
    static func proof(for progress: CoachExerciseProgress, sessionID: UUID,
                      cameraCheckedSets: Int, totalSets: Int) -> CoachPersonalBestProof? {
        guard let index = progress.points.firstIndex(where: { $0.sessionID == sessionID }) else { return nil }
        let point = progress.points[index]
        guard point.isPersonalBest, index > 0 else { return nil }
        let previous = progress.points[..<index].map(\.value).max()
        return CoachPersonalBestProof(exercise: progress.name, sessionID: point.sessionID,
                                      isBodyweight: progress.isBodyweight,
                                      value: point.value, previousBest: previous, summary: point.summary,
                                      date: point.date,
                                      cameraCheckedSets: max(0, min(cameraCheckedSets, totalSets)),
                                      totalSets: max(0, totalSets))
    }

    /// The session to offer by default: the highest personal best, or nil
    /// when the member has not beaten their first session yet.
    static func bestSessionID(in progress: CoachExerciseProgress) -> UUID? {
        progress.points.filter(\.isPersonalBest).max { $0.value < $1.value }?.sessionID
    }

    static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }

    static func valueText(_ proof: CoachPersonalBestProof) -> String {
        proof.isBodyweight ? CoachText.t("%@ reps", number(proof.value)) : CoachText.t("%@ kg", number(proof.value))
    }

    /// "2 of 3 sets counted by the Ares Camera Coach", or the honest
    /// alternative when the reps were typed.
    static func cameraLine(_ proof: CoachPersonalBestProof) -> String {
        guard proof.cameraCheckedSets > 0 else { return CoachText.t("Reps logged in the Ares workout log.") }
        return proof.totalSets == 1
            ? CoachText.t("%@ of 1 set counted by the Ares Camera Coach.", String(proof.cameraCheckedSets))
            : CoachText.t("%@ of %@ sets counted by the Ares Camera Coach.", String(proof.cameraCheckedSets), String(proof.totalSets))
    }

    private static func improvementText(_ proof: CoachPersonalBestProof) -> String {
        guard let previous = proof.previousBest else { return "" }
        // The percent sign is added here, not in the translated text, so the
        // string catalog key has no percentage in it.
        let change = (proof.improvementPercent.map { String(format: "%.1f", $0) } ?? "0") + "%"
        let before = proof.isBodyweight ? CoachText.t("%@ reps", number(previous)) : CoachText.t("%@ kg", number(previous))
        return CoachText.t(", up %@ on my previous best of %@", change, before)
    }

    /// Description for a "Set a personal record" achievement submission.
    static func achievementDescription(_ proof: CoachPersonalBestProof, dateText: String) -> String {
        let value = valueText(proof)
        let improvement = improvementText(proof)
        let camera = cameraLine(proof)
        let text = CoachText.t("Personal best on %@ (%@): %@ %@ from %@%@. %@",
                               CoachText.t(proof.exercise), dateText, proof.metricName, value,
                               CoachText.summary(proof.summary), improvement, camera)
        return clipped(text, to: achievementLimit)
    }

    /// Text for a Community post. The member can edit it before publishing.
    static func postText(_ proof: CoachPersonalBestProof, dateText: String) -> String {
        let metric = proof.isBodyweight ? CoachText.t("Best set") : CoachText.t("Estimated one-rep max")
        let value = valueText(proof)
        let improvement = improvementText(proof)
        let camera = cameraLine(proof)
        let text = CoachText.t("New personal best on %@! %@ %@ from %@%@. %@ (%@)",
                               CoachText.t(proof.exercise), metric, value, CoachText.summary(proof.summary),
                               improvement, camera, dateText)
        return clipped(text, to: postLimit)
    }

    /// Cuts at a word boundary and adds "…" when the text is too long.
    static func clipped(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = String(text.prefix(limit - 1))
        let cut = head.lastIndex(of: " ").map { String(head[..<$0]) } ?? head
        return cut + "…"
    }
}
