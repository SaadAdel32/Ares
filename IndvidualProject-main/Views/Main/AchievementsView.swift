import SwiftUI
import Combine
import FirebaseAuth
import FirebaseFirestore
import PhotosUI
import UIKit

private enum MonthlyChallengeOption: String, CaseIterable, Identifiable {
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
}

private struct MonthlyAchievementEntry: Identifiable {
    let id: String
    let userID: String
    let username: String
    let challengeTitle: String
    let metricValue: Double
    let metricUnit: String
    let description: String
    let proofImageBase64: String
    let monthKey: String
    let status: String
    let createdAt: Date
}

@MainActor
private final class MonthlyAchievementStore: ObservableObject {
    @Published private(set) var entries: [MonthlyAchievementEntry] = []
    @Published private(set) var voteCounts: [String: Int] = [:]
    @Published private(set) var votedEntryID: String?
    @Published private(set) var isModerator = false
    @Published private(set) var isLoading = false
    @Published var message: String?

    private let db = Firestore.firestore()

    var currentUserID: String? { Auth.auth().currentUser?.uid }
    var displayName: String { Auth.auth().currentUser?.displayName ?? "Ares Member" }
    var hasVotedThisMonth: Bool { votedEntryID != nil }

    static var currentMonthKey: String {
        let parts = Calendar.current.dateComponents([.year, .month], from: Date())
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    func load() {
        guard let userID = currentUserID else {
            entries = []
            voteCounts = [:]
            votedEntryID = nil
            isModerator = false
            message = "Sign in to view monthly achievements."
            return
        }

        isLoading = true
        let monthKey = Self.currentMonthKey

        db.collection("appAdmins").document(userID).getDocument { [weak self] adminSnapshot, _ in
            guard let self else { return }
            Task { @MainActor in
                let moderator = adminSnapshot?.exists == true
                self.isModerator = moderator
                self.loadEntries(monthKey: monthKey, userID: userID, moderator: moderator)
            }
        }

        db.collection("monthlyAchievementVotes")
            .whereField("monthKey", isEqualTo: monthKey)
            .getDocuments { [weak self] snapshot, error in
                guard let self else { return }
                Task { @MainActor in
                    if let error {
                        self.message = "Could not load votes: \(error.localizedDescription)"
                        return
                    }
                    var counts: [String: Int] = [:]
                    for document in snapshot?.documents ?? [] {
                        if let entryID = document.data()["entryId"] as? String {
                            counts[entryID, default: 0] += 1
                        }
                    }
                    self.voteCounts = counts
                }
            }

        db.collection("monthlyAchievementVotes")
            .document("\(monthKey)_\(userID)")
            .getDocument { [weak self] snapshot, _ in
                guard let self else { return }
                Task { @MainActor in
                    self.votedEntryID = snapshot?.data()?["entryId"] as? String
                }
            }

    }

    private func loadEntries(monthKey: String, userID: String, moderator: Bool) {
        // Use Firestore's async API instead of nesting completion handlers.
        // The store remains on MainActor, and UI state is only changed here.
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let collection = self.db.collection("monthlyAchievementEntries")
                let documents: [QueryDocumentSnapshot]

                if moderator {
                    let snapshot = try await collection
                        .whereField("monthKey", isEqualTo: monthKey)
                        .getDocuments()
                    documents = snapshot.documents
                } else {
                    let approvedSnapshot = try await collection
                        .whereField("monthKey", isEqualTo: monthKey)
                        .whereField("status", isEqualTo: "approved")
                        .getDocuments()

                    let ownSnapshot = try await collection
                        .whereField("userId", isEqualTo: userID)
                        .getDocuments()

                    var merged: [String: QueryDocumentSnapshot] = [:]
                    for document in approvedSnapshot.documents {
                        merged[document.documentID] = document
                    }
                    for document in ownSnapshot.documents where
                        document.data()["monthKey"] as? String == monthKey {
                        merged[document.documentID] = document
                    }
                    documents = Array(merged.values)
                }

                self.entries = self.decodeEntries(documents)
                self.message = nil
            } catch {
                self.message = moderator
                    ? "Could not load proof review queue: \(error.localizedDescription)"
                    : "Could not load achievements: \(error.localizedDescription)"
            }
            self.isLoading = false
        }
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
                username: data["username"] as? String ?? "Ares Member",
                challengeTitle: challengeTitle,
                metricValue: amount,
                metricUnit: data["metricUnit"] as? String ?? "",
                description: data["description"] as? String ?? "",
                proofImageBase64: proof,
                monthKey: data["monthKey"] as? String ?? Self.currentMonthKey,
                status: data["status"] as? String ?? "pending",
                createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date()
            )
        }
    }

    func votes(for entry: MonthlyAchievementEntry) -> Int {
        voteCounts[entry.id, default: 0]
    }

    func submit(
        challenge: MonthlyChallengeOption,
        value: Double,
        description: String,
        proofData: Data,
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

        let data: [String: Any] = [
            "userId": userID,
            "username": displayName,
            "challengeTitle": challenge.rawValue,
            "metricValue": value,
            "metricUnit": challenge.unit,
            "description": cleanDescription,
            "proofImageBase64": "data:image/jpeg;base64," + proofData.base64EncodedString(),
            "monthKey": Self.currentMonthKey,
            "status": "pending",
            "createdAt": FieldValue.serverTimestamp()
        ]

        db.collection("monthlyAchievementEntries").addDocument(data: data) { [weak self] error in
            DispatchQueue.main.async {
                if let error {
                    self?.message = "Could not submit achievement: \(error.localizedDescription)"
                    completion(false)
                } else {
                    self?.message = "Achievement submitted. It will appear in the ranking after proof review."
                    self?.load()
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
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.message = "Vote could not be saved: \(error.localizedDescription)"
                } else {
                    self.votedEntryID = entry.id
                    self.voteCounts[entry.id, default: 0] += 1
                    self.message = "Your monthly vote has been recorded."
                }
            }
        }
    }

    func review(_ entry: MonthlyAchievementEntry, approved: Bool) {
        guard let userID = currentUserID, isModerator else { return }
        db.collection("monthlyAchievementEntries").document(entry.id).updateData([
            "status": approved ? "approved" : "rejected",
            "reviewedBy": userID,
            "reviewedAt": FieldValue.serverTimestamp()
        ]) { [weak self] error in
            DispatchQueue.main.async {
                if let error {
                    self?.message = "Review failed: \(error.localizedDescription)"
                } else {
                    self?.message = approved ? "Proof approved. This entry is now eligible for voting." : "Submission rejected."
                    self?.load()
                }
            }
        }
    }
}

struct AchievementsView: View {
    @EnvironmentObject private var bridge: FirebaseAccountBridge
    @StateObject private var store = MonthlyAchievementStore()
    @State private var showingSubmission = false

    private var rankedEntries: [MonthlyAchievementEntry] {
        store.entries
            .filter { $0.status == "approved" }
            .sorted {
                let left = store.votes(for: $0)
                let right = store.votes(for: $1)
                if left == right { return $0.createdAt < $1.createdAt }
                return left > right
            }
    }

    private var reviewEntries: [MonthlyAchievementEntry] {
        store.entries.filter { $0.status == "pending" && (store.isModerator || $0.userID == store.currentUserID) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private var prizeHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Image(systemName: "trophy.fill")
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(AresPalette.onProminent)
                    .padding(12)
                    .background(AresPalette.onProminent.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))

                Spacer()

                Text("MONTHLY CHALLENGE")
                    .font(.caption2.weight(.bold))
                    .tracking(1.1)
                    .foregroundStyle(AresPalette.onAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(AresPalette.onProminent.opacity(0.2), in: Capsule())
            }

            Text("Earn the Ares monthly prize")
                .font(.title2.bold())
                .foregroundStyle(AresPalette.onAccent)

            Text("Share your result with proof. Once verified, the community can vote for the achievement of the month.")
                .font(.subheadline)
                .foregroundStyle(AresPalette.onProminentSecondary)

            HStack(spacing: 8) {
                Label("Proof required", systemImage: "checkmark.seal")
                Text("•")
                Label("One vote per member", systemImage: "hand.thumbsup")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(AresPalette.onAccent)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AresPalette.prominent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    var body: some View {
        NavigationStack {
            Group {
                if Auth.auth().currentUser == nil {
                    CloudAccountStatusView(bridge: bridge)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            prizeHeader

                            if rankedEntries.isEmpty {
                                ContentUnavailableView(
                                    "No verified achievements yet",
                                    systemImage: "trophy",
                                    description: Text("Submit your result with proof. Approved achievements will appear here for the monthly vote.")
                                )
                                .padding(.top, 12)
                            } else {
                                VStack(alignment: .leading, spacing: 12) {
                                    Text("Monthly ranking")
                                        .font(.title3.bold())
                                    ForEach(Array(rankedEntries.enumerated()), id: \.element.id) { index, entry in
                                        MonthlyAchievementCard(
                                            entry: entry,
                                            rank: index + 1,
                                            voteCount: store.votes(for: entry),
                                            currentUserID: store.currentUserID,
                                            votedEntryID: store.votedEntryID,
                                            canModerate: false,
                                            onVote: { store.vote(for: entry) },
                                            onReview: nil
                                        )
                                    }
                                }
                            }

                            if !reviewEntries.isEmpty {
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(store.isModerator ? "Proof review queue" : "Your pending submissions")
                                        .font(.title3.bold())
                                    ForEach(reviewEntries) { entry in
                                        MonthlyAchievementCard(
                                            entry: entry,
                                            rank: nil,
                                            voteCount: store.votes(for: entry),
                                            currentUserID: store.currentUserID,
                                            votedEntryID: store.votedEntryID,
                                            canModerate: store.isModerator,
                                            onVote: {},
                                            onReview: { approved in store.review(entry, approved: approved) }
                                        )
                                    }
                                }
                            }

                            Text("Evidence is reviewed before an entry can be voted on. One vote per account each month. The monthly prize is awarded by the Ares team after reviewing the final ranking.")
                                .font(.footnote)
                                .foregroundStyle(AresPalette.secondaryLabel)
                                .padding(.top, 4)
                        }
                        .padding()
                    }
                    .background(AresPalette.background)
                    .refreshable { store.load() }
                    .overlay {
                        if store.isLoading && store.entries.isEmpty {
                            ProgressView("Loading monthly ranking…")
                        }
                    }
                }
            }
            .navigationTitle("Achievements")
            .tint(AresPalette.accent)
            .foregroundStyle(AresPalette.label)
            .toolbar {
                if Auth.auth().currentUser != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showingSubmission = true
                        } label: {
                            Label("Submit", systemImage: "plus")
                        }
                        .accessibilityLabel("Submit an achievement")
                    }
                }
            }
            .aresGlobalNavigationControls()
            .onAppear {
                if Auth.auth().currentUser != nil { store.load() }
            }
            .sheet(isPresented: $showingSubmission) {
                AchievementSubmissionView(store: store)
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

}

private struct MonthlyAchievementCard: View {
    let entry: MonthlyAchievementEntry
    let rank: Int?
    let voteCount: Int
    let currentUserID: String?
    let votedEntryID: String?
    let canModerate: Bool
    let onVote: () -> Void
    let onReview: ((Bool) -> Void)?

    private var hasVoted: Bool { votedEntryID != nil }
    private var canVote: Bool {
        entry.status == "approved" && !hasVoted && entry.userID != currentUserID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top) {
                if let rank {
                    Text("#\(rank)")
                        .font(.headline.monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(rank == 1 ? Color.yellow.opacity(0.22) : Color(uiColor: .tertiarySystemFill), in: Capsule())
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.username)
                        .font(.headline)
                    Text(entry.challengeTitle)
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                Spacer(minLength: 6)
                if entry.status == "pending" {
                    Text("Pending review")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AresPalette.label)
                } else if entry.status == "rejected" {
                    Text("Not approved")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AresPalette.accent)
                }
            }

            Text("\(entry.metricValue.formatted(.number.precision(.fractionLength(0...2)))) \(AresL10n.tr(entry.metricUnit))")
                .font(.title2.bold())

            if !entry.description.isEmpty {
                Text(entry.description)
                    .font(.subheadline)
            }

            AchievementProofImage(value: entry.proofImageBase64)
                .frame(maxWidth: .infinity)
                .frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 12))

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
                } else if hasVoted && entry.status == "approved" {
                    Text("You voted this month")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
            }

            if canModerate, entry.status == "pending", let onReview {
                HStack {
                    Button("Reject", role: .destructive) { onReview(false) }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Approve proof") { onReview(true) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(AresPalette.label)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 17))
    }
}

private struct AchievementProofImage: View {
    let value: String

    var body: some View {
        Group {
            if let image = decodedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AresPalette.fill)
            } else {
                ContentUnavailableView("Proof unavailable", systemImage: "photo")
            }
        }
    }

    private var decodedImage: UIImage? {
        let prefix = "data:image/jpeg;base64,"
        guard value.hasPrefix(prefix),
              let data = Data(base64Encoded: String(value.dropFirst(prefix.count))) else { return nil }
        return UIImage(data: data)
    }
}

private struct AchievementSubmissionView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: MonthlyAchievementStore

    @State private var challenge: MonthlyChallengeOption = .walk30
    @State private var resultValue = MonthlyChallengeOption.walk30.suggestedAmount
    @State private var description = ""
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var proofImage: UIImage?
    @State private var isSubmitting = false
    @State private var localError: String?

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
                    } else {
                        Text("Attach a screenshot from your fitness app, watch, or a photo that supports your result. The entry stays pending until a moderator reviews it.")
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
                            Text(isSubmitting ? "Submitting…" : "Submit for review")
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
            .task(id: selectedPhoto) {
                guard let selectedPhoto else { return }
                do {
                    if let data = try await selectedPhoto.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        proofImage = image
                        localError = nil
                    }
                } catch {
                    localError = "Could not load the selected proof image."
                }
            }
        }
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
        store.submit(
            challenge: challenge,
            value: value,
            description: description,
            proofData: proofData
        ) { success in
            isSubmitting = false
            if success { dismiss() }
            else { localError = store.message ?? "Submission failed." }
        }
    }

    private func compressedProof(from image: UIImage) -> Data? {
        let maxDimension: CGFloat = 1500
        let longestSide = max(image.size.width, image.size.height)
        let scale = min(1, maxDimension / max(longestSide, 1))
        let targetSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)

        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        var quality: CGFloat = 0.78
        var data = resized.jpegData(compressionQuality: quality)
        while let current = data, current.count > 300_000, quality > 0.28 {
            quality -= 0.1
            data = resized.jpegData(compressionQuality: quality)
        }
        return data.flatMap { $0.count <= 300_000 ? $0 : nil }
    }
}
