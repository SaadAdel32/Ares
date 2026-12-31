import SwiftUI
import Combine
import FirebaseAuth
import FirebaseFirestore
import PhotosUI
import UIKit

enum MonthlyChallengeOption: String, CaseIterable, Identifiable {
    case walk30 = "Walk 30 km"
    case run10 = "Run 10 km"
    case steps100k = "Reach 100,000 steps"
    case workouts12 = "Complete 12 workouts"
    case personalRecord = "Set a personal record"

    var id: String { rawValue }

    var suggestedAmount: String {
        switch self {
        case .walk30: return "30"
        case .run10: return "10"
        case .steps100k: return "100000"
        case .workouts12: return "12"
        case .personalRecord: return "1"
        }
    }

    var unit: String {
        switch self {
        case .walk30, .run10: return "km"
        case .steps100k: return "steps"
        case .workouts12: return "workouts"
        case .personalRecord: return "record"
        }
    }

    /// The goal a member works towards this month.
    var target: Double {
        switch self {
        case .walk30: return 30
        case .run10: return 10
        case .steps100k: return 100_000
        case .workouts12: return 12
        case .personalRecord: return 1
        }
    }

    var icon: String {
        switch self {
        case .walk30: return "figure.walk"
        case .run10: return "figure.run"
        case .steps100k: return "shoeprints.fill"
        case .workouts12: return "dumbbell.fill"
        case .personalRecord: return "trophy.fill"
        }
    }

    var summary: String {
        switch self {
        case .walk30: return "Walk a total of 30 km during the month. Every walk counts."
        case .run10: return "Run a total of 10 km during the month, in one run or many."
        case .steps100k: return "Reach 100,000 steps in total during the month."
        case .workouts12: return "Complete 12 workouts this month — about three a week."
        case .personalRecord: return "Beat your best lift, time or distance and prove it."
        }
    }

    /// Cumulative challenges add up progress; a personal record is one achievement.
    var isCumulative: Bool { self != .personalRecord }

    init?(title: String) {
        guard let match = Self.allCases.first(where: { $0.rawValue == title }) else { return nil }
        self = match
    }
}

struct MonthlyAchievementEntry: Identifiable {
    let id: String
    let userID: String
    let username: String
    let challengeTitle: String
    let metricValue: Double
    let metricUnit: String
    let description: String
    let proofImageBase64: String
    let monthKey: String
    var status: String
    var reviewNote: String
    let createdAt: Date
    var reviewedAt: Date?
    // Sprint 2: AI proof check and on-device screenshot reading.
    var aiVerdict: String? = nil
    var aiReason: String = ""
    var aiScore: Int? = nil
    var aiScoreReason: String = ""
    var screenshotValue: Double? = nil
    // Sprint 5: AI truth confidence, an optional proof video, and the comment count.
    var aiConfidence: Int? = nil
    var aiConfidenceReason: String = ""
    var proofVideoBase64: String = ""
    var commentCount: Int = 0

    var challenge: MonthlyChallengeOption? { MonthlyChallengeOption(title: challengeTitle) }
    var target: Double { challenge?.target ?? 0 }
    /// AI score, or a simple score from the result vs. the target when the AI check didn't run.
    var effectiveAIScore: Int { aiScore ?? AresAchievementAI.localScore(value: metricValue, target: target) }
}

/// Loads and updates monthly achievement entries, votes and reviews.
///
/// Uses Firestore snapshot listeners, so a member sees their entry move from
/// "Pending review" to "Approved" or "Not approved" as soon as staff review
/// it, and the staff queue updates as entries arrive or are reviewed by
/// another moderator.
///
/// Root causes fixed here (previously the queue often looked empty to staff
/// and approving appeared to do nothing):
/// - Entries were loaded once from `onAppear`, which fired while the cloud
///   sign-in was still connecting, so nothing was loaded afterwards.
/// - Staff status came from a one-off read, separate from `AresStaffSession`,
///   so a role granted while the app was open never showed the queue.
/// - The queue only included the current month, so entries submitted late in
///   a month vanished from it on the 1st without ever being reviewed.
/// - Rejected entries disappeared for their author, who never saw the outcome.
@MainActor
final class MonthlyAchievementStore: ObservableObject {
    @Published private(set) var rankingEntries: [MonthlyAchievementEntry] = []
    @Published private(set) var myEntries: [MonthlyAchievementEntry] = []
    @Published private(set) var reviewQueue: [MonthlyAchievementEntry] = []
    @Published private(set) var voteCounts: [String: Int] = [:]
    @Published private(set) var votedEntryID: String?
    @Published private(set) var isModerator = false
    @Published private(set) var isLoading = false
    @Published private(set) var reviewingIDs: Set<String> = []
    /// Rejection reasons for the member's own entries, by entry ID.
    @Published private(set) var reviewNotes: [String: String] = [:]
    @Published var message: String?
    /// Sprint 2: the AI's pick for Achievement of the Month.
    @Published private(set) var aiWinnerID: String?
    @Published private(set) var aiWinnerExplanation = ""
    @Published private(set) var isPickingWinner = false

    private let db = Firestore.firestore()
    private var listeners: [ListenerRegistration] = []
    private var startedFor: String?

    var currentUserID: String? { Auth.auth().currentUser?.uid }
    var displayName: String {
        let name = Auth.auth().currentUser?.displayName ?? ""
        return name.isEmpty ? AresL10n.tr("Ares Member") : name
    }
    var hasVotedThisMonth: Bool { votedEntryID != nil }

    static var currentMonthKey: String {
        let parts = Calendar.current.dateComponents([.year, .month], from: Date())
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    private var collection: CollectionReference { db.collection("monthlyAchievementEntries") }

    /// Starts (or restarts) the live queries for the signed-in member and role.
    /// `includeCommunity` is false for the staff-only review screen.
    func start(isModerator: Bool, includeCommunity: Bool = true, force: Bool = false) {
        guard let userID = currentUserID else {
            stop()
            rankingEntries = []; myEntries = []; reviewQueue = []
            voteCounts = [:]; votedEntryID = nil; self.isModerator = false
            return
        }
        let key = "\(userID)|\(isModerator)|\(includeCommunity)|\(Self.currentMonthKey)"
        guard force || key != startedFor else { return }
        stop()
        startedFor = key
        self.isModerator = isModerator
        isLoading = true
        let monthKey = Self.currentMonthKey

        if includeCommunity {
            // Ranking: approved entries for this month.
            listeners.append(collection
                .whereField("monthKey", isEqualTo: monthKey)
                .whereField("status", isEqualTo: "approved")
                .addSnapshotListener { [weak self] snapshot, error in
                    Task { @MainActor in
                        guard let self else { return }
                        self.isLoading = false
                        if let error { self.message = "Could not load achievements: \(error.localizedDescription)"; return }
                        self.rankingEntries = self.decodeEntries(snapshot?.documents ?? [])
                    }
                })

            // The member's own entries, every month, with their review status.
            listeners.append(collection
                .whereField("userId", isEqualTo: userID)
                .addSnapshotListener { [weak self] snapshot, error in
                    Task { @MainActor in
                        guard let self else { return }
                        if let error { self.message = "Could not load your submissions: \(error.localizedDescription)"; return }
                        self.myEntries = self.decodeEntries(snapshot?.documents ?? [])
                            .sorted { $0.createdAt > $1.createdAt }
                    }
                })

            // Reasons staff gave when rejecting the member's entries.
            listeners.append(db.collection("achievementReviewNotes")
                .whereField("userId", isEqualTo: userID)
                .addSnapshotListener { [weak self] snapshot, _ in
                    Task { @MainActor in
                        guard let self else { return }
                        var notes: [String: String] = [:]
                        for document in snapshot?.documents ?? [] {
                            if let note = document.data()["note"] as? String { notes[document.documentID] = note }
                        }
                        self.reviewNotes = notes
                    }
                })

            listeners.append(db.collection("monthlyAchievementVotes")
                .whereField("monthKey", isEqualTo: monthKey)
                .addSnapshotListener { [weak self] snapshot, error in
                    Task { @MainActor in
                        guard let self else { return }
                        if let error { self.message = "Could not load votes: \(error.localizedDescription)"; return }
                        var counts: [String: Int] = [:]
                        var mine: String?
                        for document in snapshot?.documents ?? [] {
                            let data = document.data()
                            guard let entryID = data["entryId"] as? String else { continue }
                            counts[entryID, default: 0] += 1
                            if data["voterId"] as? String == userID { mine = entryID }
                        }
                        self.voteCounts = counts
                        self.votedEntryID = mine
                    }
                })
        }

        if isModerator {
            // Staff queue: every pending entry, whatever month it was submitted in.
            listeners.append(collection
                .whereField("status", isEqualTo: "pending")
                .addSnapshotListener { [weak self] snapshot, error in
                    Task { @MainActor in
                        guard let self else { return }
                        self.isLoading = false
                        if let error {
                            self.message = "Could not load the proof review queue: \(error.localizedDescription)"
                            return
                        }
                        self.reviewQueue = self.decodeEntries(snapshot?.documents ?? [])
                            .sorted { $0.createdAt < $1.createdAt }
                    }
                })
        } else {
            reviewQueue = []
        }
    }

    func stop() {
        listeners.forEach { $0.remove() }
        listeners = []
        startedFor = nil
    }

    private func decodeEntries(_ documents: [QueryDocumentSnapshot]) -> [MonthlyAchievementEntry] {
        documents.compactMap { document in
            let data = document.data()
            guard
                let userID = data["userId"] as? String,
                let challengeTitle = data["challengeTitle"] as? String,
                let proof = data["proofImageBase64"] as? String
            else { return nil }

            let amount = (data["metricValue"] as? NSNumber)?.doubleValue ?? 0
            return MonthlyAchievementEntry(
                id: document.documentID,
                userID: userID,
                username: data["username"] as? String ?? AresL10n.tr("Ares Member"),
                challengeTitle: challengeTitle,
                metricValue: amount,
                metricUnit: data["metricUnit"] as? String ?? "",
                description: data["description"] as? String ?? "",
                proofImageBase64: proof,
                monthKey: data["monthKey"] as? String ?? Self.currentMonthKey,
                status: data["status"] as? String ?? "pending",
                reviewNote: data["reviewNote"] as? String ?? "",
                // Pending server timestamps read as nil locally; treat as "now".
                createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date(),
                reviewedAt: (data["reviewedAt"] as? Timestamp)?.dateValue(),
                aiVerdict: data["aiVerdict"] as? String,
                aiReason: data["aiReason"] as? String ?? "",
                aiScore: (data["aiScore"] as? NSNumber)?.intValue,
                aiScoreReason: data["aiScoreReason"] as? String ?? "",
                screenshotValue: (data["screenshotValue"] as? NSNumber)?.doubleValue,
                aiConfidence: (data["aiConfidence"] as? NSNumber)?.intValue,
                aiConfidenceReason: data["aiConfidenceReason"] as? String ?? "",
                proofVideoBase64: data["proofVideoBase64"] as? String ?? "",
                commentCount: (data["commentCount"] as? NSNumber)?.intValue ?? 0
            )
        }
    }

    /// The entry with its rejection reason attached (reasons live in
    /// `achievementReviewNotes`; older entries may carry one inline).
    func withReviewNote(_ entry: MonthlyAchievementEntry) -> MonthlyAchievementEntry {
        var copy = entry
        if copy.reviewNote.isEmpty { copy.reviewNote = reviewNotes[entry.id] ?? "" }
        return copy
    }

    func votes(for entry: MonthlyAchievementEntry) -> Int {
        voteCounts[entry.id, default: 0]
    }

    // MARK: Sprint 2 — combined ranking and AI Achievement of the Month

    /// Ares score (0–100): 60% community votes (relative to the most-voted entry)
    /// and 40% the AI score for difficulty and effort.
    func aresScore(for entry: MonthlyAchievementEntry) -> Int {
        let maxVotes = rankingEntries.map { votes(for: $0) }.max() ?? 0
        let voteShare = maxVotes > 0 ? Double(votes(for: entry)) / Double(maxVotes) * 100 : 0
        return Int((0.6 * voteShare + 0.4 * Double(entry.effectiveAIScore)).rounded())
    }

    /// Sends this month's approved entries to the AI and stores its pick.
    func pickAchievementOfMonth() async {
        guard !isPickingWinner else { return }
        let summaries = rankingEntries.map { entry in
            AresAchievementSummary(
                id: entry.id,
                username: entry.username,
                challenge: entry.challengeTitle,
                value: entry.metricValue,
                unit: entry.metricUnit,
                target: entry.target,
                votes: votes(for: entry),
                aiScore: entry.effectiveAIScore,
                description: entry.description
            )
        }
        isPickingWinner = true
        defer { isPickingWinner = false }
        do {
            let result = try await AresAchievementAI.pickAchievementOfMonth(from: summaries)
            aiWinnerID = result.winnerID
            aiWinnerExplanation = result.explanation
        } catch {
            message = error.localizedDescription
        }
    }

    func submit(
        challenge: MonthlyChallengeOption,
        value: Double,
        description: String,
        proofData: Data,
        proofLink: String? = nil,
        aiCheck: AresProofCheckResult? = nil,
        screenshotValue: Double? = nil,
        proofVideoBase64: String = "",
        completion: @escaping (Bool) -> Void
    ) {
        guard let userID = currentUserID else {
            message = "Sign in before submitting an achievement."
            completion(false)
            return
        }
        guard value > 0, value.isFinite else {
            message = "Enter a valid achievement result."
            completion(false)
            return
        }
        guard proofData.count <= 300_000 else {
            message = "The proof image is too large. Choose a smaller screenshot or photo."
            completion(false)
            return
        }

        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanDescription.isEmpty, cleanDescription.count <= 400 else {
            message = "Add a short description (1–400 characters)."
            completion(false)
            return
        }

        var data: [String: Any] = [
            "userId": userID,
            "username": displayName,
            "challengeTitle": challenge.rawValue,
            "metricValue": value,
            "metricUnit": challenge.unit,
            "description": cleanDescription,
            // A Cloudinary link when the photo was uploaded, otherwise the photo itself.
            "proofImageBase64": proofLink ?? "data:image/jpeg;base64," + proofData.base64EncodedString(),
            "monthKey": Self.currentMonthKey,
            "status": "pending",
            "createdAt": FieldValue.serverTimestamp()
        ]
        // Sprint 2: AI proof check result and the number read from the screenshot.
        if let aiCheck {
            data["aiVerdict"] = aiCheck.verdict
            data["aiReason"] = String(aiCheck.reason.prefix(300))
            data["aiScore"] = aiCheck.score
            data["aiScoreReason"] = String(aiCheck.scoreReason.prefix(300))
            data["aiConfidence"] = aiCheck.confidence
            data["aiConfidenceReason"] = String(aiCheck.confidenceReason.prefix(300))
        }
        if let screenshotValue {
            data["screenshotValue"] = screenshotValue
        }
        if !proofVideoBase64.isEmpty {
            data["proofVideoBase64"] = proofVideoBase64
        }

        collection.addDocument(data: data) { [weak self] error in
            Task { @MainActor in
                if let error {
                    self?.message = "Could not submit achievement: \(error.localizedDescription)"
                    completion(false)
                } else {
                    // No success alert: the entry appears under "Your submissions" as Pending.
                    completion(true)
                }
            }
        }
    }

    func vote(for entry: MonthlyAchievementEntry) {
        guard let userID = currentUserID else {
            message = "Sign in to vote."
            return
        }
        guard votedEntryID == nil else {
            message = "You have already voted for this month's achievement."
            return
        }
        guard entry.status == "approved", entry.userID != userID else {
            message = "You can vote for another member's verified achievement."
            return
        }

        let monthKey = Self.currentMonthKey
        let voteID = "\(monthKey)_\(userID)"
        db.collection("monthlyAchievementVotes").document(voteID).setData([
            "monthKey": monthKey,
            "entryId": entry.id,
            "voterId": userID,
            "createdAt": FieldValue.serverTimestamp()
        ]) { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // No success alert: the card shows "Your vote" straight away.
                if let error {
                    self.message = "Vote could not be saved: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Approves or rejects an entry. The write is checked by the Firestore
    /// rules (staff only, status/review fields only), and the live queries
    /// update the queue, the ranking and the author's view.
    func review(_ entry: MonthlyAchievementEntry, approved: Bool, note: String = "") async -> Bool {
        guard let userID = currentUserID else {
            message = "Sign in to review achievements."
            return false
        }
        guard isModerator else {
            message = "Your account doesn't have permission for this action."
            return false
        }
        guard !reviewingIDs.contains(entry.id) else { return false }
        let cleanNote = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))

        reviewingIDs.insert(entry.id)
        defer { reviewingIDs.remove(entry.id) }

        let reference = collection.document(entry.id)
        // Only these three fields change on the entry. Firestore rules (old and
        // current versions) reject any other field in a review, which is what
        // caused "Missing or insufficient permissions" when a reason was
        // written onto the entry. The reason is stored separately below.
        let decision: [String: Any] = [
            "status": approved ? "approved" : "rejected",
            "reviewedBy": userID,
            "reviewedAt": FieldValue.serverTimestamp()
        ]
        do {
            // Re-read first so two moderators can't overwrite each other's decision.
            let current = try await reference.getDocument()
            guard current.exists else {
                message = "This submission was deleted by its author."
                return false
            }
            guard current.data()?["status"] as? String == "pending" else {
                message = "Another staff member has already reviewed this submission."
                return false
            }
            do {
                try await reference.updateData(decision)
            } catch let error where AresModeration.isPermissionDenied(error) {
                // A cached ID token can lag behind (e.g. the email was verified
                // or the role granted after this session started). Refresh once.
                _ = try? await Auth.auth().currentUser?.getIDTokenResult(forcingRefresh: true)
                try await reference.updateData(decision)
            }
            reviewQueue.removeAll { $0.id == entry.id }

            var noteSaved = true
            if !approved, !cleanNote.isEmpty {
                do {
                    try await db.collection("achievementReviewNotes").document(entry.id).setData([
                        "entryId": entry.id,
                        "userId": entry.userID,
                        "note": cleanNote,
                        "reviewedBy": userID,
                        "createdAt": FieldValue.serverTimestamp()
                    ])
                } catch {
                    noteSaved = false
                }
            }
            // No success alert: the entry leaves the queue. Only report a problem.
            if !approved, !noteSaved {
                message = "Submission rejected, but the reason couldn't be saved. Publish the latest Firebase/firestore.rules to store reasons."
            }
            return true
        } catch {
            if AresModeration.isPermissionDenied(error) {
                message = await AresModeration.explainPermissionDenied()
            } else {
                message = "Review failed: \(error.localizedDescription)"
            }
            return false
        }
    }

    /// Whether the signed-in member may remove this entry: their own entry at
    /// any stage (pending, approved or rejected), or any entry for staff.
    func canRemove(_ entry: MonthlyAchievementEntry) -> Bool {
        guard let userID = currentUserID else { return false }
        return entry.userID == userID || AresStaffSession.shared.isStaff
    }

    /// Removes a submission at any stage, including after approval. Its votes
    /// and any rejection reason go with it in one batch, so voters can vote
    /// again this month and nothing is left pointing at a missing entry.
    func remove(_ entry: MonthlyAchievementEntry) async {
        guard canRemove(entry) else {
            message = "You can only remove your own submissions."
            return
        }
        guard !reviewingIDs.contains(entry.id) else { return }
        reviewingIDs.insert(entry.id)
        defer { reviewingIDs.remove(entry.id) }

        do {
            let votes = try await db.collection("monthlyAchievementVotes")
                .whereField("entryId", isEqualTo: entry.id)
                .getDocuments()
            let batch = db.batch()
            votes.documents.prefix(400).forEach { batch.deleteDocument($0.reference) }
            batch.deleteDocument(db.collection("achievementReviewNotes").document(entry.id))
            batch.deleteDocument(collection.document(entry.id))
            try await batch.commit()

            rankingEntries.removeAll { $0.id == entry.id }
            reviewQueue.removeAll { $0.id == entry.id }
            myEntries.removeAll { $0.id == entry.id }
            // No success alert: the entry disappears from the list.
        } catch {
            if AresModeration.isPermissionDenied(error) {
                message = entry.userID == currentUserID && !AresStaffSession.shared.isStaff
                    ? "The server refused this. Publish the latest Firebase/firestore.rules so members can remove approved submissions."
                    : await AresModeration.explainPermissionDenied()
            } else {
                message = "Could not remove the submission: \(error.localizedDescription)"
            }
        }
    }
}

/// The Achievements tab, organised in three sections:
/// - This Month: month hero with countdown, podium, AI Achievement of the Month,
///   the full ranking and the member's own submissions.
/// - Challenges: join challenges and track progress.
/// - Members: leaderboard of every member, each with an Instagram-style profile.
enum AchievementsSection: String, CaseIterable, Identifiable {
    case month = "Month"
    case challenges = "Challenges"
    case members = "Members"
    case fame = "Hall of Fame"
    var id: String { rawValue }
}

private struct ReelStart: Identifiable { let id: String }

struct AchievementsView: View {
    @EnvironmentObject private var bridge: FirebaseAccountBridge
    @ObservedObject private var staff = AresStaffSession.shared
    @StateObject private var store = MonthlyAchievementStore()
    @ObservedObject private var community = AchievementCommunityStore.shared
    @State private var section: AchievementsSection = .month
    @State private var showingSubmission = false
    @State private var authUID = Auth.auth().currentUser?.uid
    @State private var removeTarget: MonthlyAchievementEntry?
    /// Sprint 3: yesterday's ranks (for ▲/▼) and newly unlocked badges.
    @State private var previousRanks: [String: Int] = [:]
    @State private var reelStart: ReelStart? = nil   // Sprint 5: full-screen feed
    @State private var unlockedBadges: [AchievementBadgeKind] = []

    /// Ranked by the Ares score (60% votes + 40% AI score), not votes alone.
    private var rankedEntries: [MonthlyAchievementEntry] {
        store.rankingEntries
            .sorted {
                let left = store.aresScore(for: $0)
                let right = store.aresScore(for: $1)
                if left == right { return $0.createdAt < $1.createdAt }
                return left > right
            }
    }

    private var totalVotes: Int { store.voteCounts.values.reduce(0, +) }

    private var myRank: Int? {
        guard let me = store.currentUserID,
              let index = rankedEntries.firstIndex(where: { $0.userID == me }) else { return nil }
        return index + 1
    }

    var body: some View {
        NavigationStack {
            Group {
                if authUID == nil {
                    CloudAccountStatusView(bridge: bridge)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Picker("Section", selection: $section) {
                                ForEach(AchievementsSection.allCases) { item in
                                    Text(LocalizedStringKey(item.rawValue)).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)

                            switch section {
                            case .month:
                                monthContent
                            case .challenges:
                                ChallengesContent(store: store)
                            case .members:
                                AchievementMembersContent(
                                    community: community,
                                    myUserID: store.currentUserID,
                                    myName: store.displayName
                                )
                            case .fame:
                                HallOfFameContent(community: community)
                            }
                        }
                        .padding()
                        .animation(.easeInOut(duration: 0.2), value: section)
                    }
                    .refreshable {
                        store.start(isModerator: staff.isStaff, force: true)
                        await community.load()
                    }
                    .fullScreenCover(item: $reelStart) { start in
                        AchievementReelView(store: store, startID: start.id)
                    }
                    .overlay {
                        if section == .month, store.isLoading, store.rankingEntries.isEmpty, store.myEntries.isEmpty {
                            ProgressView()
                        }
                    }
                }
            }
            .aresPeopleSearch()
            .navigationTitle("Achievements")
            .toolbar {
                if authUID != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showingSubmission = true
                        } label: {
                            AresToolbarIcon(systemName: "plus")
                        }
                        .accessibilityLabel("Submit an achievement")
                    }
                }
            }
            .aresGlobalNavigationControls()
            // Restart the live queries whenever the signed-in account or its
            // staff role changes (roles are granted/removed live by admins).
            .task(id: "\(authUID ?? "-")|\(staff.isStaff)") {
                store.start(isModerator: staff.isStaff)
            }
            .task(id: authUID) {
                await community.load()
                await checkForNewBadges()
            }
            .onChange(of: rankedEntries.map(\.id)) { _, ids in
                updateRankHistory(ids)
            }
            .onAppear { updateRankHistory(rankedEntries.map(\.id)) }
            .overlay {
                if !unlockedBadges.isEmpty {
                    BadgeUnlockOverlay(badges: unlockedBadges) {
                        withAnimation { unlockedBadges = [] }
                    }
                    .transition(.opacity)
                }
            }
            .onChange(of: bridge.status) { _, _ in
                authUID = Auth.auth().currentUser?.uid
            }
            .sheet(isPresented: $showingSubmission) {
                AchievementSubmissionView(store: store)
            }
            .removeSubmissionDialog(target: $removeTarget) { entry in
                Task { await store.remove(entry) }
            }
            .alert("Achievements", isPresented: Binding(
                get: { store.message != nil },
                set: { if !$0 { store.message = nil } }
            )) {
                Button("OK", role: .cancel) { store.message = nil }
            } message: {
                Text(AresL10n.tr(store.message ?? ""))
            }
        }
    }

    // MARK: This Month

    @ViewBuilder
    private var monthContent: some View {
        AchievementMonthHero(entries: rankedEntries.count, votes: totalVotes, myRank: myRank)

        if store.isModerator {
            NavigationLink {
                AchievementReviewQueueView()
            } label: {
                HStack {
                    Label("Proof review queue", systemImage: "checkmark.seal")
                        .font(.headline)
                    Spacer()
                    Text("\(store.reviewQueue.count)")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(store.reviewQueue.isEmpty ? AresPalette.fill : AresPalette.warning.opacity(0.25), in: Capsule())
                    Image(systemName: "chevron.right")
                        .foregroundStyle(AresPalette.tertiaryLabel)
                }
                .padding(15)
                .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }

        // Sprint 3 (Tariq, with Humood): personal step badges from Apple Health.
        AresStepBadgesSection()

        if rankedEntries.isEmpty {
            ContentUnavailableView(
                "No verified achievements yet",
                systemImage: "trophy",
                description: Text("Approved results appear here for the monthly vote.")
            )
            .padding(.top, 12)
        } else {
            AchievementPodiumView(entries: Array(rankedEntries.prefix(3))) { store.aresScore(for: $0) }

            aiWinnerSection

            LazyVStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Ranking")
                        .font(.title3.bold())
                    Spacer()
                    Text("Ares score: \(0.6, format: .percent) votes · \(0.4, format: .percent) AI")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                ForEach(Array(rankedEntries.enumerated()), id: \.element.id) { index, entry in
                    MonthlyAchievementCard(
                        entry: entry,
                        rank: index + 1,
                        voteCount: store.votes(for: entry),
                        aresScore: store.aresScore(for: entry),
                        rankChange: previousRanks[entry.id].map { $0 - (index + 1) },
                        currentUserID: store.currentUserID,
                        votedEntryID: store.votedEntryID,
                        showsStatusDetail: false,
                        onVote: { store.vote(for: entry) },
                        onWithdraw: store.canRemove(entry) ? { removeTarget = entry } : nil,
                        onOpenReel: { reelStart = ReelStart(id: entry.id) }
                    )
                }
            }
        }

        if !store.myEntries.isEmpty {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Your submissions")
                    .font(.title3.bold())
                ForEach(store.myEntries) { entry in
                    MonthlyAchievementCard(
                        entry: store.withReviewNote(entry),
                        rank: nil,
                        voteCount: store.votes(for: entry),
                        currentUserID: store.currentUserID,
                        votedEntryID: store.votedEntryID,
                        showsStatusDetail: true,
                        onVote: {},
                        onWithdraw: { removeTarget = entry }
                    )
                }
            }
        }
    }

    // MARK: Sprint 3 helpers

    private func updateRankHistory(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let ranks = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset + 1) })
        previousRanks = RankHistory.update(ranks: ranks)
    }

    /// Shows the celebration for badges earned since the member last looked.
    private func checkForNewBadges() async {
        guard let uid = store.currentUserID else { return }
        let fresh = await BadgeUnlockTracker.newBadges(community.progress(for: uid).badges)
        if !fresh.isEmpty {
            withAnimation { unlockedBadges = fresh }
        }
    }

    /// The AI picks the Achievement of the Month and explains why.
    private var aiWinnerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("AI Achievement of the Month", systemImage: "sparkles")
                .font(.headline)
            if let winnerID = store.aiWinnerID,
               let winner = store.rankingEntries.first(where: { $0.id == winnerID }) {
                NavigationLink {
                    AchievementProfileView(userID: winner.userID, name: winner.username)
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        AresMemberAvatar(name: winner.username, size: 40, ring: true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: "\(winner.username) — \(winner.metricValue.formatted(.number.precision(.fractionLength(0...2)))) \(AresL10n.tr(winner.metricUnit))")
                                .font(.subheadline.weight(.semibold))
                            if !store.aiWinnerExplanation.isEmpty {
                                Text(verbatim: store.aiWinnerExplanation)
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text("Based on votes and effort.")
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            Button {
                Task { await store.pickAchievementOfMonth() }
            } label: {
                HStack {
                    if store.isPickingWinner { ProgressView() }
                    Text(store.isPickingWinner ? "AI is judging…" : (store.aiWinnerID == nil ? "Ask AI to choose" : "Ask AI again"))
                }
            }
            .buttonStyle(.bordered)
            .disabled(store.isPickingWinner)
            .aresProLocked("AI Achievement of the Month")
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Staff screen for approving or rejecting achievement proofs. Reachable from
/// the Achievements tab and from More → Moderation Center.
struct AchievementReviewQueueView: View {
    @ObservedObject private var staff = AresStaffSession.shared
    @StateObject private var store = MonthlyAchievementStore()
    @State private var rejecting: MonthlyAchievementEntry?
    @State private var rejectionNote = ""
    @State private var removeTarget: MonthlyAchievementEntry?

    var body: some View {
        Group {
            if !staff.isStaff {
                ContentUnavailableView(
                    "Staff only",
                    systemImage: "lock",
                    description: Text("Only moderators and admins can review achievement proofs.")
                )
            } else if store.reviewQueue.isEmpty {
                ContentUnavailableView(
                    LocalizedStringKey(store.isLoading ? "Loading…" : "All caught up"),
                    systemImage: "checkmark.seal",
                    description: Text("New submissions appear here as soon as members send them.")
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        Text("Oldest first.")
                            .font(.footnote)
                            .foregroundStyle(AresPalette.secondaryLabel)
                        ForEach(store.reviewQueue) { entry in
                            MonthlyAchievementCard(
                                entry: entry,
                                rank: nil,
                                voteCount: 0,
                                currentUserID: store.currentUserID,
                                votedEntryID: nil,
                                showsStatusDetail: false,
                                onVote: {},
                                onWithdraw: { removeTarget = entry },
                                review: ReviewControls(
                                    isBusy: store.reviewingIDs.contains(entry.id),
                                    approve: { Task { _ = await store.review(entry, approved: true) } },
                                    reject: {
                                        rejectionNote = ""
                                        rejecting = entry
                                    }
                                )
                            )
                        }
                    }
                    .padding()
                }
            }
        }
        .background(AresPalette.background)
        .navigationTitle("Proof Review")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: staff.isStaff) {
            store.start(isModerator: staff.isStaff, includeCommunity: false)
        }
        .onDisappear { store.stop() }
        .removeSubmissionDialog(target: $removeTarget) { entry in
            Task { await store.remove(entry) }
        }
        .alert("Reject this submission?", isPresented: Binding(
            get: { rejecting != nil },
            set: { if !$0 { rejecting = nil } }
        )) {
            TextField("Reason shown to the member (optional)", text: $rejectionNote)
            Button("Cancel", role: .cancel) { rejecting = nil }
            Button("Reject", role: .destructive) {
                if let entry = rejecting {
                    let note = rejectionNote
                    Task { _ = await store.review(entry, approved: false, note: note) }
                }
                rejecting = nil
            }
        } message: {
            Text("The member will see that it wasn't approved, with your reason.")
        }
        .alert("Proof review", isPresented: Binding(
            get: { store.message != nil },
            set: { if !$0 { store.message = nil } }
        )) {
            Button("OK", role: .cancel) { store.message = nil }
        } message: {
            Text(AresL10n.tr(store.message ?? ""))
        }
    }
}

private extension View {
    /// Confirmation before removing a submission (at any stage).
    func removeSubmissionDialog(
        target: Binding<MonthlyAchievementEntry?>,
        onConfirm: @escaping (MonthlyAchievementEntry) -> Void
    ) -> some View {
        confirmationDialog(
            "Remove this submission?",
            isPresented: Binding(get: { target.wrappedValue != nil },
                                 set: { if !$0 { target.wrappedValue = nil } }),
            titleVisibility: .visible,
            presenting: target.wrappedValue
        ) { entry in
            Button("Remove Submission", role: .destructive) { onConfirm(entry) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(entry.status == "approved"
                 ? AresL10n.tr("It will be taken out of the monthly ranking and its votes cleared, so those members can vote again. This can't be undone.")
                 : AresL10n.tr("It will be deleted permanently. This can't be undone."))
        }
    }
}

private struct ReviewControls {
    let isBusy: Bool
    let approve: () -> Void
    let reject: () -> Void
}

private struct MonthlyAchievementCard: View {
    let entry: MonthlyAchievementEntry
    let rank: Int?
    let voteCount: Int
    /// Sprint 2: combined score shown in the ranking.
    var aresScore: Int? = nil
    /// Sprint 3: places moved since yesterday (positive = up).
    var rankChange: Int? = nil
    let currentUserID: String?
    let votedEntryID: String?
    /// Shows the review status in full (used for the member's own entries).
    let showsStatusDetail: Bool
    let onVote: () -> Void
    var onWithdraw: (() -> Void)? = nil
    var review: ReviewControls? = nil
    /// Sprint 5: tap the proof to open the full-screen feed.
    var onOpenReel: (() -> Void)? = nil

    private var hasVoted: Bool { votedEntryID != nil }
    private var canVote: Bool {
        entry.status == "approved" && !hasVoted && entry.userID != currentUserID
            && entry.monthKey == MonthlyAchievementStore.currentMonthKey
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top) {
                if let rank {
                    VStack(spacing: 2) {
                        Text("#\(rank)")
                            .font(.headline.monospacedDigit())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(rank == 1 ? Color.yellow.opacity(0.22) : Color(uiColor: .tertiarySystemFill), in: Capsule())
                        RankChangeIndicator(change: rankChange)
                    }
                }
                // Tap the member to open their achievements profile.
                NavigationLink {
                    AchievementProfileView(userID: entry.userID, name: entry.username)
                } label: {
                    AresMemberAvatar(name: entry.username, size: 38)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: entry.username))
                VStack(alignment: .leading, spacing: 3) {
                    NavigationLink {
                        AchievementProfileView(userID: entry.userID, name: entry.username)
                    } label: {
                        Text(verbatim: entry.username)
                            .font(.headline)
                            .foregroundStyle(AresPalette.label)
                    }
                    .buttonStyle(.plain)
                    Text(AresL10n.tr(entry.challengeTitle))
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.secondaryLabel)
                    if showsStatusDetail || review != nil {
                        Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(AresPalette.tertiaryLabel)
                    }
                }
                Spacer(minLength: 6)
                statusBadge
            }

            Text("\(entry.metricValue.formatted(.number.precision(.fractionLength(0...2)))) \(AresL10n.tr(entry.metricUnit))")
                .font(.title2.bold())

            if !entry.description.isEmpty {
                Text(entry.description)
                    .font(.subheadline)
            }

            ZStack(alignment: .topTrailing) {
                AchievementProofMedia(entry: entry, autoplay: false)
                    .frame(maxWidth: .infinity)
                    .frame(height: review == nil ? 170 : 260)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                HStack(spacing: 6) {
                    if !entry.proofVideoBase64.isEmpty {
                        Image(systemName: "play.circle.fill")
                    }
                    if let confidence = entry.aiConfidence {
                        Label("\(confidence)%", systemImage: "checkmark.seal.fill")
                            .font(.caption2.weight(.bold))
                    }
                }
                .foregroundStyle(.white)
                .padding(8)
                .background(.black.opacity(0.35), in: Capsule())
                .padding(8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .onTapGesture { onOpenReel?() }

            if showsStatusDetail {
                statusDetail
            }

            // Sprint 2: AI proof check, shown to staff and to the entry's author.
            if review != nil || showsStatusDetail {
                AIProofCheckBadge(entry: entry)
            }

            if let aresScore {
                HStack(spacing: 8) {
                    Label("Ares score \(aresScore)", systemImage: "chart.bar.fill")
                    Text("•")
                    Label("AI \(entry.effectiveAIScore)/100", systemImage: "sparkles")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AresPalette.secondaryLabel)
            }

            NavigationLink {
                AchievementDetailsView(entry: entry, voteCount: voteCount, aresScore: aresScore)
            } label: {
                Label("View details", systemImage: "info.circle")
                    .font(.subheadline)
            }

            if entry.status == "approved", review == nil {
                HStack {
                    Label("\(voteCount) votes", systemImage: "hand.thumbsup")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                    Spacer()
                    if canVote {
                        Button(action: onVote) {
                            Label("Vote for this", systemImage: "hand.thumbsup.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                    } else if votedEntryID == entry.id {
                        Label("Your vote", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AresPalette.label)
                    } else if hasVoted, !showsStatusDetail {
                        Text("You voted this month")
                            .font(.caption)
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                }
            }

            if let onWithdraw {
                Button(entry.status == "pending" && entry.userID == currentUserID ? "Withdraw submission" : "Remove submission",
                       role: .destructive, action: onWithdraw)
                    .font(.subheadline)
            }

            if let review, entry.status == "pending" {
                HStack {
                    Button("Reject", role: .destructive, action: review.reject)
                        .buttonStyle(.bordered)
                    Spacer()
                    if review.isBusy { ProgressView() }
                    Button("Approve proof", action: review.approve)
                        .buttonStyle(.borderedProminent)
                }
                .disabled(review.isBusy)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(AresPalette.label)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch entry.status {
        case "pending":
            Label("Pending review", systemImage: "hourglass")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AresPalette.warning)
        case "rejected":
            Label("Not approved", systemImage: "xmark.circle.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AresPalette.destructive)
        case "approved" where showsStatusDetail:
            Label("Approved", systemImage: "checkmark.seal.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AresPalette.success)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var statusDetail: some View {
        switch entry.status {
        case "pending":
            Text("Waiting for review.")
                .font(.caption)
                .foregroundStyle(AresPalette.secondaryLabel)
        case "approved":
            Text(entry.monthKey == MonthlyAchievementStore.currentMonthKey
                 ? "Approved — it's in this month's ranking."
                 : "Approved.")
                .font(.caption)
                .foregroundStyle(AresPalette.secondaryLabel)
        case "rejected":
            VStack(alignment: .leading, spacing: 4) {
                Text("The Ares team couldn't verify this result.")
                if !entry.reviewNote.isEmpty {
                    Text(verbatim: "“\(entry.reviewNote)”")
                        .italic()
                }
            }
            .font(.caption)
            .foregroundStyle(AresPalette.secondaryLabel)
        default:
            EmptyView()
        }
    }
}

struct AchievementProofImage: View {
    let value: String
    // Sprint 5: decode once, off the main thread, then cache — keeps scrolling smooth.
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if failed {
                ContentUnavailableView("Proof unavailable", systemImage: "photo")
            } else {
                ZStack { AresPalette.fill; ProgressView() }
            }
        }
        .task(id: value) {
            if let cached = AresImageDecoder.cached(value) { image = cached; return }
            image = await AresImageDecoder.decode(value)
            failed = image == nil
        }
    }
}

struct AchievementSubmissionView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: MonthlyAchievementStore

    @State private var challenge: MonthlyChallengeOption = .walk30
    @State private var resultValue = MonthlyChallengeOption.walk30.suggestedAmount
    @State private var description = ""
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var proofImage: UIImage?
    // Sprint 5: optional short proof video.
    @State private var selectedVideo: PhotosPickerItem?
    @State private var proofVideoBase64 = ""
    @State private var isPreparingVideo = false
    @State private var isSubmitting = false
    @State private var localError: String?
    // Sprint 2: on-device screenshot reading and AI proof check.
    @State private var screenshotText = ""
    @State private var screenshotValue: Double?
    @State private var isReadingScreenshot = false
    @State private var submitStep = ""
    // Sprint 3 (Tariq): fill the result in from Apple Health.
    @ObservedObject private var health = AresHealthManager.shared
    @State private var isFillingFromHealth = false
    @State private var healthNote: String?

    /// Challenges Apple Health can measure: steps, distance and workouts.
    private var canFillFromHealth: Bool {
        health.state == .connected && [.walk30, .steps100k, .workouts12].contains(challenge)
    }

    /// Sprint 2: Challenge Progress opens this form with its challenge and progress filled in.
    /// Sprint 4 (AI Coach): a personal best shared from a progress chart also fills in
    /// the description and attaches the personal-best card as the proof image.
    init(store: MonthlyAchievementStore, initialChallenge: MonthlyChallengeOption = .walk30, initialResult: Double? = nil,
         initialDescription: String = "", initialProofImage: UIImage? = nil) {
        _store = ObservedObject(wrappedValue: store)
        _challenge = State(initialValue: initialChallenge)
        _resultValue = State(initialValue: initialResult.map { plainNumber($0) } ?? initialChallenge.suggestedAmount)
        _description = State(initialValue: initialDescription)
        _proofImage = State(initialValue: initialProofImage)
    }

    /// True when the typed result is more than 10% away from the number read from the screenshot.
    private var resultMismatch: Bool {
        guard let screenshotValue, screenshotValue > 0, let typed = Double(resultValue) else { return false }
        return abs(typed - screenshotValue) / screenshotValue > 0.10
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Monthly challenge") {
                    Picker("Challenge", selection: $challenge) {
                        ForEach(MonthlyChallengeOption.allCases) { option in
                            Text(AresL10n.tr(option.rawValue)).tag(option)
                        }
                    }
                    .onChange(of: challenge) { _, newValue in
                        resultValue = newValue.suggestedAmount
                        detectValueFromScreenshot()
                    }

                    HStack {
                        TextField("Your result", text: $resultValue)
                            .keyboardType(.decimalPad)
                        Text(AresL10n.tr(challenge.unit))
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }

                    TextField("Describe what you achieved", text: $description, axis: .vertical)
                        .lineLimit(3...6)
                }

                if canFillFromHealth {
                    Section {
                        Button {
                            Task { await fillFromHealth() }
                        } label: {
                            HStack {
                                Label("Fill in from Apple Health", systemImage: "heart.fill")
                                Spacer()
                                if isFillingFromHealth { ProgressView() }
                            }
                        }
                        .disabled(isFillingFromHealth)
                        if let healthNote {
                            Text(healthNote)
                                .font(.footnote)
                        }
                    } footer: {
                        Text("This month's total. A proof photo is still required.")
                    }
                }

                Section("Proof required") {
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        Label(proofImage == nil ? "Choose proof photo" : "Change proof photo", systemImage: "photo.badge.plus")
                    }

                    if let proofImage {
                        Image(uiImage: proofImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Sprint 2: number read from the screenshot on the device.
                        screenshotReadingRow
                    } else {
                        Text("Add a screenshot or photo of your result.")
                            .font(.footnote)
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                }

                Section("Video (optional)") {
                    PhotosPicker(selection: $selectedVideo, matching: .videos) {
                        Label(proofVideoBase64.isEmpty ? "Add a short video" : "Change video",
                              systemImage: "video.badge.plus")
                    }
                    if isPreparingVideo {
                        HStack { ProgressView(); Text("Preparing video…").foregroundStyle(AresPalette.secondaryLabel) }
                            .font(.footnote)
                    } else if !proofVideoBase64.isEmpty {
                        HStack {
                            Label("Video added", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(AresPalette.success)
                            Spacer()
                            Button("Remove", role: .destructive) { proofVideoBase64 = ""; selectedVideo = nil }
                                .font(.footnote)
                        }
                        .font(.footnote)
                    } else {
                        Text("A few seconds of your workout makes the achievement feed more fun. Kept short and small.")
                            .font(.footnote)
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                }

                if let localError {
                    Section {
                        Text(AresL10n.tr(localError)).foregroundStyle(AresPalette.destructive)
                    }
                }

                Section {
                    Button {
                        submit()
                    } label: {
                        HStack {
                            Spacer()
                            if isSubmitting { ProgressView() }
                            Text(isSubmitting ? LocalizedStringKey(submitStep.isEmpty ? "Submitting…" : submitStep) : "Submit for review")
                            Spacer()
                        }
                    }
                    .disabled(isSubmitting || proofImage == nil || (Double(resultValue) ?? 0) <= 0 || description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Submit Achievement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task(id: selectedVideo) {
                guard let selectedVideo else { return }
                isPreparingVideo = true
                defer { isPreparingVideo = false }
                do {
                    if let movie = try await selectedVideo.loadTransferable(type: PickedMovie.self) {
                        proofVideoBase64 = try await AresProofVideoMaker.makeBase64(from: movie.url)
                        localError = nil
                    }
                } catch {
                    proofVideoBase64 = ""
                    localError = error.localizedDescription
                }
            }
            .task(id: selectedPhoto) {
                guard let selectedPhoto else { return }
                do {
                    if let data = try await selectedPhoto.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        proofImage = image
                        localError = nil
                        await readScreenshot(image)
                    }
                } catch {
                    localError = "Could not load the selected proof image."
                }
            }
        }
    }

    /// Sprint 3: puts this month's Apple Health total into the result field.
    private func fillFromHealth() async {
        isFillingFromHealth = true
        defer { isFillingFromHealth = false }
        guard let totals = await health.monthToDateTotals() else {
            healthNote = AresL10n.tr("Apple Health isn't connected, so there's nothing to fill in.")
            return
        }
        switch challenge {
        case .steps100k:
            resultValue = String(totals.steps)
        case .walk30:
            resultValue = String(format: "%.1f", totals.distanceKm)
        case .workouts12:
            resultValue = String(totals.workouts)
        default:
            return
        }
        healthNote = AresL10n.tr("Filled in. Check it before submitting.")
    }

    private func submit() {
        guard let proofImage else {
            localError = "Attach a proof photo before submitting."
            return
        }
        guard let value = Double(resultValue), value > 0 else {
            localError = "Enter a valid positive result."
            return
        }
        guard let proofData = compressedProof(from: proofImage) else {
            localError = "The proof image could not be prepared. Choose another photo."
            return
        }

        isSubmitting = true
        Task {
            // Sprint 2: the AI checks the proof before it reaches the moderators.
            submitStep = "AI is checking your proof…"
            let check = await runAIProofCheck(value: value)
            submitStep = "Submitting…"
            // Sprint 3: the photo goes to Cloudinary, which leaves room for a proof
            // video in the entry. If the upload fails, the entry keeps the photo itself.
            let proofLink = try? await AresCloudinary.upload(
                data: proofData,
                fileName: "proof.jpg",
                mimeType: "image/jpeg",
                type: .image,
                folder: "ares/achievements"
            ).absoluteString
            store.submit(
                challenge: challenge,
                value: value,
                description: description,
                proofData: proofData,
                proofLink: proofLink,
                aiCheck: check,
                screenshotValue: screenshotValue,
                proofVideoBase64: proofVideoBase64
            ) { success in
                isSubmitting = false
                submitStep = ""
                if success { dismiss() }
                else { localError = store.message ?? "Submission failed." }
            }
        }
    }

    // MARK: Sprint 2 — screenshot reading and AI proof check

    @ViewBuilder
    private var screenshotReadingRow: some View {
        if isReadingScreenshot {
            HStack(spacing: 8) {
                ProgressView()
                Text("Reading the screenshot on your iPhone…")
                    .font(.footnote)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        } else if let screenshotValue {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text(verbatim: AresL10n.tr("Read from screenshot:") + " \(screenshotValue.formatted(.number.precision(.fractionLength(0...2)))) \(AresL10n.tr(challenge.unit))")
                } icon: {
                    Image(systemName: "text.viewfinder")
                }
                .font(.footnote.weight(.semibold))
                if resultMismatch {
                    Text("Doesn't match the screenshot.")
                        .font(.caption)
                        .foregroundStyle(AresPalette.warning)
                    Button("Use the screenshot value") {
                        resultValue = plainNumber(screenshotValue)
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        } else if !screenshotText.isEmpty {
            Label("No value found. Enter it manually.", systemImage: "text.viewfinder")
                .font(.caption)
                .foregroundStyle(AresPalette.secondaryLabel)
        }
    }

    /// Reads the text in the proof on the device with Apple Vision, then fills in the result.
    private func readScreenshot(_ image: UIImage) async {
        isReadingScreenshot = true
        screenshotText = await AresProofReader.recognizeText(in: image)
        isReadingScreenshot = false
        detectValueFromScreenshot(autofill: true)
    }

    private func detectValueFromScreenshot(autofill: Bool = false) {
        screenshotValue = AresProofReader.detectValue(in: screenshotText, unit: challenge.unit)
        if autofill, let screenshotValue,
           resultValue.isEmpty || resultValue == challenge.suggestedAmount {
            resultValue = plainNumber(screenshotValue)
        }
    }

    /// Asks the AI to check the proof. If there is no AI key or the AI is unavailable,
    /// the entry is still submitted and marked "not checked" for the moderators.
    private func runAIProofCheck(value: Double) async -> AresProofCheckResult {
        do {
            return try await AresAchievementAI.checkProof(
                challenge: challenge.rawValue,
                target: challenge.target,
                claimedValue: value,
                unit: challenge.unit,
                description: description,
                screenshotText: screenshotText,
                detectedValue: screenshotValue
            )
        } catch {
            return AresProofCheckResult(
                verdict: "unchecked",
                reason: error.localizedDescription,
                score: AresAchievementAI.localScore(value: value, target: challenge.target),
                scoreReason: "Estimated from the result and the challenge target.",
                confidence: 0,
                confidenceReason: "The AI check did not run."
            )
        }
    }

    /// JPEG under 300 KB. Renders at 1x (the default renderer scale is the
    /// screen's 2–3x, which produced 3000–4500 px images that could never get
    /// under the limit, so valid proofs failed with "could not be prepared").
    private func compressedProof(from image: UIImage) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        for maxDimension in [1500.0, 1200.0, 900.0] as [CGFloat] {
            let longestSide = max(image.size.width, image.size.height)
            let scale = min(1, maxDimension / max(longestSide, 1))
            let targetSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let resized = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
            var quality: CGFloat = 0.78
            while quality > 0.28 {
                if let data = resized.jpegData(compressionQuality: quality), data.count <= 300_000 {
                    return data
                }
                quality -= 0.1
            }
        }
        return nil
    }
}

/// A number typed the way the result field expects it ("10.2", "12345"), whatever the phone's region.
private func plainNumber(_ value: Double) -> String {
    if value.rounded() == value { return String(Int(value)) }
    var text = String(format: "%.2f", value)
    while text.hasSuffix("0") { text.removeLast() }
    if text.hasSuffix(".") { text.removeLast() }
    return text
}
