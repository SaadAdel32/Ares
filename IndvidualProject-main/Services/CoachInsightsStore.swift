import Foundation
import Combine

// Persistence and app logic for Smart Progressive Overload and the Weekly AI
// Performance Review. Reads the AI Coach's existing history and plans from
// `CoachStore` (never writes to it); all numbers come from
// `CoachProgressionEngine`. Saved in UserDefaults as JSON, like CoachStore.

// MARK: - Saved models

nonisolated struct CoachOverloadRecommendation: Codable, Identifiable, Equatable {
    enum Status: String, Codable { case pending, approved, dismissed, completed }

    /// How the next logged session compared with an approved target.
    struct Outcome: Codable, Equatable {
        let achieved: Bool
        let summary: String
        let sessionDate: Date
    }

    var id = UUID()
    let suggestion: CoachOverloadSuggestion
    var status: Status = .pending
    /// What the member approved (may differ from the suggestion after editing).
    var approvedWeight: Double?
    var approvedReps: Int?
    let createdAt: Date
    var decidedAt: Date?
    var outcome: Outcome?

    var exercise: String { suggestion.exercise }
    /// True when there's something concrete to approve.
    var isActionable: Bool { suggestion.targetReps != nil }
    var targetWeight: Double? { approvedWeight ?? suggestion.targetWeight }
    var targetReps: Int? { approvedReps ?? suggestion.targetReps }

    var targetText: String {
        guard let reps = targetReps else { return "Log a first session" }
        let load = targetWeight.map { CoachFormat.kg($0) } ?? "Bodyweight"
        return "\(suggestion.sets) × \(reps) @ \(load)"
    }
}

nonisolated struct CoachWeeklyReview: Codable, Equatable {
    struct Recommendation: Codable, Equatable, Identifiable {
        var title: String
        var detail: String
        var exercise: String?
        var id: String { title + detail }
    }
    var summary: String
    var wins: [String]
    var focus: [String]
    var recommendations: [Recommendation]
}

nonisolated struct CoachWeeklyReport: Codable, Identifiable, Equatable {
    enum Source: String, Codable { case openRouter, local }
    var id = UUID()
    let weekStart: Date
    let generatedAt: Date
    let facts: CoachWeeklyFacts
    let review: CoachWeeklyReview
    let source: Source
    /// Why the AI wasn't used, or what was removed from its answer.
    let note: String?
}

// MARK: - Store

@MainActor
final class CoachInsightsStore: ObservableObject {
    static let shared = CoachInsightsStore()

    @Published private(set) var recommendations: [CoachOverloadRecommendation] = []
    @Published private(set) var reports: [CoachWeeklyReport] = []
    @Published private(set) var lastAnalyzedAt: Date?
    @Published private(set) var generatingWeek: Date?

    private let coach: CoachStore
    private let defaults: UserDefaults
    private var cancellables: Set<AnyCancellable> = []

    private enum Keys {
        static let recommendations = "coach.overload.recommendations"
        static let analyzedAt = "coach.overload.analyzedAt"
        static let reports = "coach.weeklyReports"
    }

    init(coach: CoachStore = .shared, defaults: UserDefaults = .standard) {
        self.coach = coach
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.recommendations),
           let saved = try? JSONDecoder().decode([CoachOverloadRecommendation].self, from: data) {
            recommendations = saved
        }
        if let data = defaults.data(forKey: Keys.reports),
           let saved = try? JSONDecoder().decode([CoachWeeklyReport].self, from: data) {
            reports = saved
        }
        lastAnalyzedAt = defaults.object(forKey: Keys.analyzedAt) as? Date
        // When a workout is logged, check approved targets against it.
        coach.$sessions
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconcileApprovedTargets() }
            .store(in: &cancellables)
    }

    // MARK: Inputs from the existing AI Coach

    var trainingSets: [CoachTrainingSet] {
        coach.sessions.flatMap { session in
            session.sets.map {
                CoachTrainingSet(exercise: $0.exerciseName, date: session.date, sessionID: session.id,
                                 weight: $0.weight, reps: $0.reps)
            }
        }
    }

    var sessionSummaries: [CoachSessionSummary] {
        coach.sessions.map {
            CoachSessionSummary(id: $0.id, date: $0.date, durationSeconds: $0.durationSeconds,
                                completedSets: $0.completedSets)
        }
    }

    /// Strength days of the active plan (active-recovery days excluded).
    private var strengthDays: [CoachDay] {
        (coach.active?.days ?? []).filter {
            !($0.name + " " + $0.focus).lowercased().contains("recovery")
        }
    }

    var prescriptions: [CoachPrescription] {
        strengthDays.flatMap { day in
            day.exercises.map { CoachPrescription(exercise: $0.name, sets: $0.sets, repsText: $0.reps) }
        }
    }

    var hasHistory: Bool { trainingSets.contains { $0.reps > 0 } }

    // MARK: Progressive overload

    var pending: [CoachOverloadRecommendation] { recommendations.filter { $0.status == .pending } }
    var approved: [CoachOverloadRecommendation] { recommendations.filter { $0.status == .approved } }
    var completed: [CoachOverloadRecommendation] {
        recommendations.filter { $0.status == .completed }.sorted { ($0.outcome?.sessionDate ?? .distantPast) > ($1.outcome?.sessionDate ?? .distantPast) }
    }

    /// Re-analyses history. Replaces pending/dismissed suggestions; approved
    /// targets stay until a workout is logged for that exercise.
    func analyze(now: Date = Date()) {
        reconcileApprovedTargets()
        let approvedKeys = Set(approved.map { CoachMath.key($0.exercise) })
        let fresh = CoachProgressiveOverload
            .suggestions(history: trainingSets, prescriptions: prescriptions, now: now)
            .filter { !approvedKeys.contains(CoachMath.key($0.exercise)) }
            .map { CoachOverloadRecommendation(suggestion: $0, createdAt: now) }
        recommendations = approved + fresh + Array(completed.prefix(40))
        lastAnalyzedAt = now
        persist()
    }

    /// Approves a recommendation, optionally with the member's edits.
    func approve(_ id: UUID, weight: Double? = nil, reps: Int? = nil) {
        guard let index = recommendations.firstIndex(where: { $0.id == id }),
              recommendations[index].isActionable else { return }
        var item = recommendations[index]
        if let reps { item.approvedReps = max(1, min(100, reps)) }
        if let weight, item.suggestion.targetWeight != nil {
            item.approvedWeight = max(0, min(1000, (weight * 4).rounded() / 4))
        }
        item.status = .approved
        item.decidedAt = Date()
        recommendations[index] = item
        persist()
    }

    func approveAllPending() {
        for item in pending where item.isActionable { approve(item.id) }
    }

    func dismiss(_ id: UUID) {
        guard let index = recommendations.firstIndex(where: { $0.id == id }) else { return }
        recommendations[index].status = .dismissed
        recommendations[index].decidedAt = Date()
        persist()
    }

    /// Returns an approved target to pending (e.g. "undo").
    func revoke(_ id: UUID) {
        guard let index = recommendations.firstIndex(where: { $0.id == id }),
              recommendations[index].status == .approved else { return }
        recommendations[index].status = .pending
        recommendations[index].approvedWeight = nil
        recommendations[index].approvedReps = nil
        recommendations[index].decidedAt = nil
        persist()
    }

    /// The approved target for the next session of an exercise (used to
    /// pre-fill the workout logger).
    func approvedTarget(for exercise: String) -> CoachOverloadRecommendation? {
        approved.first { CoachMath.key($0.exercise) == CoachMath.key(exercise) }
    }

    /// Marks approved targets completed once a later session logs that exercise.
    func reconcileApprovedTargets() {
        var changed = false
        for index in recommendations.indices where recommendations[index].status == .approved {
            let item = recommendations[index]
            guard let decided = item.decidedAt, let reps = item.targetReps else { continue }
            let key = CoachMath.key(item.exercise)
            let candidates = coach.sessions
                .filter { $0.date > decided }
                .sorted { $0.date < $1.date }
            guard let session = candidates.first(where: { s in
                s.sets.contains { CoachMath.key($0.exerciseName) == key && $0.reps > 0 }
            }) else { continue }
            let logged = session.sets.filter { CoachMath.key($0.exerciseName) == key && $0.reps > 0 }
            let weight = item.targetWeight ?? 0
            let onTarget = logged.filter { $0.weight >= weight - 0.01 && $0.reps >= reps }
            let achieved = onTarget.count >= item.suggestion.sets
            let done = logged.map { s in s.weight > 0 ? "\(CoachFormat.kg(s.weight)) × \(s.reps)" : "BW × \(s.reps)" }
                .joined(separator: ", ")
            recommendations[index].status = .completed
            recommendations[index].outcome = .init(
                achieved: achieved,
                summary: achieved
                    ? "Target met: \(done)."
                    : "Logged \(done); \(onTarget.count) of \(item.suggestion.sets) sets hit the target.",
                sessionDate: session.date)
            changed = true
        }
        if changed { persist() }
    }

    // MARK: Weekly review

    func report(forWeekContaining date: Date, calendar: Calendar = .current) -> CoachWeeklyReport? {
        let start = CoachWeeklyReportBuilder.week(containing: date, calendar: calendar).start
        return reports.first { $0.weekStart == start }
    }

    func facts(forWeekContaining date: Date, calendar: Calendar = .current) -> CoachWeeklyFacts {
        CoachWeeklyReportBuilder.build(weekContaining: date, sessions: sessionSummaries, sets: trainingSets,
                                       plannedWorkouts: coach.active == nil ? nil : strengthDays.count,
                                       calendar: calendar)
    }

    /// Weeks with logged workouts (most recent first), plus the current week.
    func reviewableWeeks(calendar: Calendar = .current, now: Date = Date()) -> [Date] {
        var starts = Set(coach.sessions.map { CoachWeeklyReportBuilder.week(containing: $0.date, calendar: calendar).start })
        starts.insert(CoachWeeklyReportBuilder.week(containing: now, calendar: calendar).start)
        return starts.sorted(by: >).prefix(12).map { $0 }
    }

    /// Builds the week's facts, asks OpenRouter for the written review (only
    /// when there's data), validates it, and saves the report. Falls back to a
    /// locally written review if the AI is unavailable.
    @discardableResult
    func generateReport(forWeekContaining date: Date, calendar: Calendar = .current) async -> CoachWeeklyReport {
        let weekFacts = self.facts(forWeekContaining: date, calendar: calendar)
        generatingWeek = weekFacts.weekStart
        defer { generatingWeek = nil }

        let throughWeek = trainingSets.filter { $0.date < weekFacts.weekEnd }
        let suggestions = CoachProgressiveOverload
            .suggestions(history: throughWeek, prescriptions: prescriptions, now: weekFacts.weekEnd)
            .filter { $0.action != .establishBaseline }
        let local = CoachWeeklyReviewWriter.localReview(facts: weekFacts, suggestions: suggestions)

        var review = local
        var source = CoachWeeklyReport.Source.local
        var note: String?
        if !weekFacts.hasTrainingData {
            note = "No workouts were logged this week, so the AI wasn't asked to write a review."
        } else if !AresSubscriptionStore.shared.isPro {
            note = "Ares Pro writes an AI review of your week. This review was written from your data on the device."
        } else if !AresOpenRouter.isAvailable {
            note = "Add your OpenRouter API key in AI Coach → OpenRouter API Settings for an AI-written review. This review was written from your data on the device."
        } else {
            do {
                let result = try await CoachWeeklyReviewAI.review(facts: weekFacts, suggestions: suggestions)
                review = result.review
                source = .openRouter
                note = result.removed > 0
                    ? "\(result.removed) AI statement(s) were removed because they didn't match your logged data."
                    : nil
            } catch {
                note = "The AI review couldn't be generated (\(error.localizedDescription)). This review was written from your data on the device."
            }
        }

        let report = CoachWeeklyReport(weekStart: weekFacts.weekStart, generatedAt: Date(), facts: weekFacts,
                                       review: review, source: source, note: note)
        reports.removeAll { $0.weekStart == weekFacts.weekStart }
        reports.insert(report, at: 0)
        reports.sort { $0.weekStart > $1.weekStart }
        reports = Array(reports.prefix(26))
        persist()
        return report
    }

    func deleteReport(_ id: UUID) {
        reports.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(recommendations), forKey: Keys.recommendations)
        defaults.set(try? JSONEncoder().encode(reports), forKey: Keys.reports)
        defaults.set(lastAnalyzedAt, forKey: Keys.analyzedAt)
    }
}

// MARK: - Locally written review (no AI)

nonisolated enum CoachWeeklyReviewWriter {
    static func localReview(facts: CoachWeeklyFacts, suggestions: [CoachOverloadSuggestion]) -> CoachWeeklyReview {
        guard facts.hasTrainingData else {
            let start = facts.plannedWorkouts.map { "Your plan has \($0) strength day(s) a week. " } ?? ""
            return CoachWeeklyReview(
                summary: "No workouts were logged this week.",
                wins: [],
                focus: ["\(start)Start with one session and log the weight and reps for every set; recommendations and progress tracking build from your logs."],
                recommendations: [])
        }
        var summary = "You completed \(facts.workoutsCompleted) workout\(facts.workoutsCompleted == 1 ? "" : "s")"
        if let planned = facts.plannedWorkouts, planned > 0 { summary += " of \(planned) planned" }
        summary += ": \(facts.totalSets) sets, \(facts.totalReps) reps"
        if facts.totalVolumeKg > 0 { summary += " and \(CoachFormat.kg(facts.totalVolumeKg)) of total volume" }
        summary += "."
        if let change = facts.volumeChangePercent {
            summary += " Volume was \(CoachFormat.percent(change)) versus last week."
        }

        var wins = facts.personalRecords.map { "New record: \($0.description)." }
        wins += facts.improving.filter { name in !facts.personalRecords.contains { $0.exercise == name } }
            .map { "\($0) is trending up." }
        if let planned = facts.plannedWorkouts, planned > 0, facts.workoutsCompleted >= planned {
            wins.append("You completed every planned workout.")
        }

        var focus = facts.stalled.map { "\($0.exercise): \($0.detail.lowercased())." }
        if let planned = facts.plannedWorkouts, facts.workoutsCompleted < planned {
            focus.append("\(planned - facts.workoutsCompleted) planned workout(s) were missed; consistency drives progress.")
        }
        if facts.sessionsWithoutSetData > 0 {
            focus.append("\(facts.sessionsWithoutSetData) session(s) had no weight/reps logged, so they can't count toward progress tracking.")
        }

        let recommendations = suggestions.prefix(5).map {
            CoachWeeklyReview.Recommendation(
                title: "\($0.exercise): \($0.action.title.lowercased())",
                detail: $0.rationale, exercise: $0.exercise)
        }
        return CoachWeeklyReview(summary: summary, wins: wins, focus: focus, recommendations: Array(recommendations))
    }
}

// MARK: - OpenRouter review

/// Main-actor isolated like the rest of the AI Coach's OpenRouter calls.
enum CoachWeeklyReviewAI {

    struct Result {
        let review: CoachWeeklyReview
        /// Statements dropped because they referenced data that doesn't exist.
        let removed: Int
    }

    struct Payload: Codable {
        let summary: String?
        let wins: [String]?
        let focus: [String]?
        let recommendations: [CoachWeeklyReview.Recommendation]?
    }

    static func review(facts: CoachWeeklyFacts, suggestions: [CoachOverloadSuggestion]) async throws -> Result {
        let prompt = """
        Write a weekly training review for one member of a fitness app.
        Use ONLY the data in DATA below. Do not invent workouts, exercises, weights, reps, percentages or records.
        If you mention a weight, it must be a kg value that appears in DATA, written without thousands separators
        (e.g. 3540 kg). Only mention exercises listed in DATA.
        "personalRecords" are the only PRs; do not call anything else a PR. "nextTargets" are the app's calculated
        progressive-overload targets; recommend them as given and do not change their numbers.
        Tone: encouraging, specific, honest about missed workouts or stalled lifts. No medical claims.

        Output ONLY JSON:
        {"summary":"2-3 sentences","wins":["..."],"focus":["..."],
         "recommendations":[{"title":"short","detail":"1-2 sentences","exercise":"exact exercise name or empty"}]}
        Max 4 wins, 4 focus items, 5 recommendations.

        DATA:
        \(dataJSON(facts: facts, suggestions: suggestions))
        """
        let content = try await AresOpenRouter.chatCompletion(
            systemPrompt: "You are an evidence-based strength coach. You only state facts present in the provided data. Reply with strict JSON.",
            userPrompt: prompt, maxTokens: 1400, temperature: 0.3, timeout: 70)
        guard let start = content.firstIndex(of: "{"), let end = content.lastIndex(of: "}"),
              let data = String(content[start...end]).data(using: .utf8),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            throw CoachError.message("The AI response couldn't be read")
        }
        return validate(payload: payload, facts: facts, suggestions: suggestions)
    }

    /// Facts for the prompt, with readable dates and only the fields the review needs.
    static func dataJSON(facts: CoachWeeklyFacts, suggestions: [CoachOverloadSuggestion]) -> String {
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let object: [String: Any] = [
            "week": "\(day.string(from: facts.weekStart)) to \(day.string(from: facts.weekEnd.addingTimeInterval(-1)))",
            "workoutsCompleted": facts.workoutsCompleted,
            "plannedWorkouts": facts.plannedWorkouts.map { $0 as Any } ?? NSNull(),
            "totalSets": facts.totalSets,
            "totalReps": facts.totalReps,
            "totalVolumeKg": facts.totalVolumeKg,
            "totalMinutes": facts.totalMinutes,
            "previousWeek": ["workouts": facts.previousWeekWorkouts, "volumeKg": facts.previousWeekVolumeKg],
            "volumeChangePercent": facts.volumeChangePercent.map { $0 as Any } ?? NSNull(),
            "exercises": facts.exercises.map { e -> [String: Any] in
                var item: [String: Any] = ["name": e.exercise, "sets": e.sets, "reps": e.reps]
                if e.isBodyweight {
                    item["bodyweight"] = true
                    if let best = e.previousBest { item["previousBestReps"] = best }
                } else {
                    item["volumeKg"] = e.volumeKg
                    item["topWeightKg"] = e.topWeightKg
                    item["estimated1RMKg"] = e.bestEstimatedOneRepMaxKg
                    if let best = e.previousBest { item["previousBestEstimated1RMKg"] = best }
                }
                if let change = e.changePercent { item["changePercent"] = change }
                return item
            },
            "personalRecords": facts.personalRecords.map(\.description),
            "firstTimeExercises": facts.firstTimeExercises,
            "stalledExercises": facts.stalled.map { ["name": $0.exercise, "status": $0.trend.rawValue, "detail": $0.detail] },
            "improvingExercises": facts.improving,
            "sessionsWithoutSetData": facts.sessionsWithoutSetData,
            "nextTargets": suggestions.prefix(8).map { s -> [String: Any] in
                var item: [String: Any] = ["exercise": s.exercise, "action": s.action.title,
                                           "sets": s.sets, "trend": s.analysis.trend.rawValue]
                if let reps = s.targetReps { item["reps"] = reps }
                if let weight = s.targetWeight { item["weightKg"] = weight }
                return item
            }
        ]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// Every kg value the AI may cite.
    static func allowedKilograms(facts: CoachWeeklyFacts, suggestions: [CoachOverloadSuggestion]) -> [Double] {
        var values = [facts.totalVolumeKg, facts.previousWeekVolumeKg]
        for e in facts.exercises {
            values += [e.volumeKg, e.topWeightKg, e.bestEstimatedOneRepMaxKg]
            if let best = e.previousBest { values.append(best) }
        }
        for record in facts.personalRecords { values += [record.value, record.previous] }
        for s in suggestions {
            if let weight = s.targetWeight { values.append(weight) }
            if let last = s.lastSessionSummary, let w = kilograms(in: last).first { values.append(w) }
        }
        return values
    }

    /// Numbers written as "<n> kg" / "<n>kg" in a text.
    static func kilograms(in text: String) -> [Double] {
        // "3,540 kg" (thousands separator) or "62.5 kg" / "62,5 kg" (decimal).
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:[.,]\d+)?)\s?kg"#,
                                                   options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap {
            guard let r = Range($0.range(at: 1), in: text) else { return nil }
            let raw = String(text[r])
            let grouped = raw.range(of: #"^\d{1,3}(,\d{3})+(\.\d+)?$"#, options: .regularExpression) != nil
            return Double(grouped ? raw.replacingOccurrences(of: ",", with: "")
                                  : raw.replacingOccurrences(of: ",", with: "."))
        }
    }

    /// Drops statements that cite weights or exercises not in the member's data.
    static func validate(payload: Payload, facts: CoachWeeklyFacts,
                         suggestions: [CoachOverloadSuggestion]) -> Result {
        let allowed = allowedKilograms(facts: facts, suggestions: suggestions)
        let knownExercises = Set((facts.exercises.map(\.exercise) + suggestions.map(\.exercise)
                                  + facts.stalled.map(\.exercise)).map(CoachMath.key))
        var removed = 0
        func grounded(_ text: String) -> Bool {
            kilograms(in: text).allSatisfy { kg in allowed.contains { abs($0 - kg) <= 0.15 } }
        }
        func clean(_ items: [String]?, limit: Int) -> [String] {
            (items ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .filter { if grounded($0) { return true }; removed += 1; return false }
                .prefix(limit).map { String($0.prefix(280)) }
        }
        let recommendations = (payload.recommendations ?? []).compactMap { item -> CoachWeeklyReview.Recommendation? in
            let exercise = item.exercise?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !exercise.isEmpty, !knownExercises.contains(CoachMath.key(exercise)) { removed += 1; return nil }
            guard !item.title.isEmpty, grounded(item.title + " " + item.detail) else { removed += 1; return nil }
            return .init(title: String(item.title.prefix(80)), detail: String(item.detail.prefix(320)),
                         exercise: exercise.isEmpty ? nil : exercise)
        }
        var summary = (payload.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if summary.isEmpty || !grounded(summary) {
            if !summary.isEmpty { removed += 1 }
            summary = CoachWeeklyReviewWriter.localReview(facts: facts, suggestions: suggestions).summary
        }
        let review = CoachWeeklyReview(summary: String(summary.prefix(700)),
                                       wins: clean(payload.wins, limit: 4),
                                       focus: clean(payload.focus, limit: 4),
                                       recommendations: Array(recommendations.prefix(5)))
        return Result(review: review, removed: removed)
    }
}
