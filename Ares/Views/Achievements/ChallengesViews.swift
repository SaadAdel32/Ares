import Foundation
import SwiftUI
import Combine
import Charts
import FirebaseAuth
import FirebaseFirestore

// Sprint 2 (Humood): Challenges list, Challenge Details, Join, Challenge Progress
// and Achievement Details.

// MARK: - Joined challenges and progress (saved on the device per member and month)

struct ChallengeProgressLog: Codable, Identifiable {
    var id = UUID()
    let amount: Double
    let date: Date
}

@MainActor
final class ChallengeProgressStore: ObservableObject {
    static let shared = ChallengeProgressStore()

    private struct Saved: Codable {
        var joined: [String] = []
        var logs: [String: [ChallengeProgressLog]] = [:]
    }

    @Published private var saved = Saved()
    private var loadedKey = ""

    private var storageKey: String {
        let uid = Auth.auth().currentUser?.uid ?? "signed-out"
        return "ares.challenges.\(uid).\(MonthlyAchievementStore.currentMonthKey)"
    }

    private init() { reloadIfNeeded() }

    /// Reloads when the member or the month changes. The device copy loads
    /// first (works offline), then the Firestore copy replaces it (Sprint 3 sync).
    func reloadIfNeeded() {
        let key = storageKey
        guard key != loadedKey else { return }
        loadedKey = key
        if let data = UserDefaults.standard.data(forKey: key),
           let value = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = value
        } else {
            saved = Saved()
        }
        Task { await fetchRemote(expectedKey: key) }
    }

    // MARK: Firestore sync (Sprint 3)

    private var remoteDocument: DocumentReference? {
        guard let uid = Auth.auth().currentUser?.uid else { return nil }
        return Firestore.firestore().collection("challengeProgress")
            .document("\(uid)_\(MonthlyAchievementStore.currentMonthKey)")
    }

    private func fetchRemote(expectedKey: String) async {
        guard let document = remoteDocument,
              let snapshot = try? await document.getDocument(),
              let data = snapshot.data(),
              loadedKey == expectedKey else { return }

        var remote = Saved()
        remote.joined = data["joined"] as? [String] ?? []
        let logs = data["logs"] as? [String: Any] ?? [:]
        for (challenge, value) in logs {
            let items = (value as? [[String: Any]] ?? []).compactMap { item -> ChallengeProgressLog? in
                guard let amount = (item["amount"] as? NSNumber)?.doubleValue else { return nil }
                let date = (item["date"] as? Timestamp)?.dateValue() ?? Date()
                let id = (item["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
                return ChallengeProgressLog(id: id, amount: amount, date: date)
            }
            remote.logs[challenge] = items
        }
        saved = remote
        saveLocally()
    }

    private func upload() {
        guard let document = remoteDocument, let uid = Auth.auth().currentUser?.uid else { return }
        var logs: [String: Any] = [:]
        for (challenge, items) in saved.logs {
            logs[challenge] = items.suffix(200).map {
                ["id": $0.id.uuidString, "amount": $0.amount, "date": Timestamp(date: $0.date)] as [String: Any]
            }
        }
        document.setData([
            "userId": uid,
            "monthKey": MonthlyAchievementStore.currentMonthKey,
            "joined": saved.joined,
            "logs": logs,
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    func isJoined(_ challenge: MonthlyChallengeOption) -> Bool {
        saved.joined.contains(challenge.rawValue)
    }

    func join(_ challenge: MonthlyChallengeOption) {
        reloadIfNeeded()
        guard !isJoined(challenge) else { return }
        saved.joined.append(challenge.rawValue)
        persist()
    }

    func leave(_ challenge: MonthlyChallengeOption) {
        reloadIfNeeded()
        saved.joined.removeAll { $0 == challenge.rawValue }
        persist()
    }

    func logs(for challenge: MonthlyChallengeOption) -> [ChallengeProgressLog] {
        (saved.logs[challenge.rawValue] ?? []).sorted { $0.date < $1.date }
    }

    func addProgress(_ amount: Double, to challenge: MonthlyChallengeOption) {
        reloadIfNeeded()
        guard amount > 0, amount.isFinite else { return }
        saved.logs[challenge.rawValue, default: []].append(ChallengeProgressLog(amount: amount, date: Date()))
        persist()
    }

    func removeLog(_ log: ChallengeProgressLog, from challenge: MonthlyChallengeOption) {
        saved.logs[challenge.rawValue]?.removeAll { $0.id == log.id }
        persist()
    }

    /// Logged progress: the total for cumulative challenges, the best value for a personal record.
    func loggedProgress(for challenge: MonthlyChallengeOption) -> Double {
        let amounts = logs(for: challenge).map(\.amount)
        return challenge.isCumulative ? amounts.reduce(0, +) : (amounts.max() ?? 0)
    }

    private func persist() {
        saveLocally()
        upload()
    }

    private func saveLocally() {
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}

/// Progress towards the target: the larger of the logged progress and the
/// member's best submitted result this month.
@MainActor
private func challengeProgress(
    _ challenge: MonthlyChallengeOption,
    store: MonthlyAchievementStore,
    progress: ChallengeProgressStore
) -> Double {
    let submitted = store.myEntries
        .filter { $0.challengeTitle == challenge.rawValue && $0.monthKey == MonthlyAchievementStore.currentMonthKey && $0.status != "rejected" }
        .map(\.metricValue)
        .max() ?? 0
    return max(progress.loggedProgress(for: challenge), submitted)
}

private func format(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)))
}

// MARK: - Challenges list

/// The challenge rows, shown inside the Achievements tab's Challenges section.
struct ChallengesContent: View {
    @ObservedObject var store: MonthlyAchievementStore
    @ObservedObject private var progress = ChallengeProgressStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(MonthlyChallengeOption.allCases) { challenge in
                NavigationLink {
                    ChallengeDetailView(challenge: challenge, store: store)
                } label: {
                    ChallengeRow(
                        challenge: challenge,
                        joined: progress.isJoined(challenge),
                        current: challengeProgress(challenge, store: store, progress: progress)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .onAppear { progress.reloadIfNeeded() }
    }
}

/// Challenges as a screen of its own.
struct ChallengesListView: View {
    @ObservedObject var store: MonthlyAchievementStore

    var body: some View {
        ScrollView {
            ChallengesContent(store: store)
                .padding()
        }
        .background(AresPalette.background)
        .navigationTitle("Challenges")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ChallengeRow: View {
    let challenge: MonthlyChallengeOption
    let joined: Bool
    let current: Double

    private var fraction: Double { min(1, current / max(challenge.target, 1)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: challenge.icon)
                    .font(.title3)
                    .foregroundStyle(AresPalette.accent)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AresL10n.tr(challenge.rawValue))
                        .font(.headline)
                    Text(AresL10n.tr(challenge.summary))
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                        .lineLimit(2)
                }
                Spacer()
                if joined {
                    Text("Joined")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(AresPalette.success.opacity(0.2), in: Capsule())
                        .foregroundStyle(AresPalette.success)
                }
                Image(systemName: "chevron.right")
                    .foregroundStyle(AresPalette.tertiaryLabel)
            }
            if joined {
                ProgressView(value: fraction)
                    .tint(fraction >= 1 ? AresPalette.success : AresPalette.accent)
                Text(verbatim: "\(format(current)) / \(format(challenge.target)) \(AresL10n.tr(challenge.unit))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        }
        .padding(15)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Challenge details and join

struct ChallengeDetailView: View {
    let challenge: MonthlyChallengeOption
    @ObservedObject var store: MonthlyAchievementStore
    @ObservedObject private var progress = ChallengeProgressStore.shared

    private var joined: Bool { progress.isJoined(challenge) }

    private var participants: Int {
        Set(store.rankingEntries.filter { $0.challengeTitle == challenge.rawValue }.map(\.userID)).count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: challenge.icon)
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(AresPalette.onProminent)
                    Text(AresL10n.tr(challenge.rawValue))
                        .font(.title.bold())
                        .foregroundStyle(AresPalette.onAccent)
                    Text(AresL10n.tr(challenge.summary))
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.onProminentSecondary)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AresPalette.prominent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                VStack(spacing: 0) {
                    detailRow("Goal", value: "\(format(challenge.target)) \(AresL10n.tr(challenge.unit))", icon: "target")
                    Divider()
                    detailRow("Ends", value: endOfMonth.formatted(date: .abbreviated, time: .omitted), icon: "calendar")
                    Divider()
                    detailRow("Verified finishers", value: "\(participants)", icon: "person.2.fill")
                    Divider()
                    detailRow("Reward", value: AresL10n.tr("Badges + a chance at the monthly prize"), icon: "gift.fill")
                }
                .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if joined {
                    NavigationLink {
                        ChallengeProgressView(challenge: challenge, store: store)
                    } label: {
                        Label("View my progress", systemImage: "chart.line.uptrend.xyaxis")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Button("Leave challenge", role: .destructive) {
                        progress.leave(challenge)
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    Button {
                        progress.join(challenge)
                    } label: {
                        Label("Join challenge", systemImage: "flag.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
            .padding()
        }
        .background(AresPalette.background)
        .navigationTitle("Challenge")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var endOfMonth: Date {
        let calendar = Calendar.current
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: Date())) ?? Date()
        return calendar.date(byAdding: DateComponents(month: 1, day: -1), to: start) ?? Date()
    }

    private func detailRow(_ title: LocalizedStringKey, value: String, icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text(verbatim: value)
                .foregroundStyle(AresPalette.secondaryLabel)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .padding(14)
    }
}

// MARK: - Challenge progress

struct ChallengeProgressView: View {
    let challenge: MonthlyChallengeOption
    @ObservedObject var store: MonthlyAchievementStore
    @ObservedObject private var progress = ChallengeProgressStore.shared
    @State private var amountText = ""
    @State private var showingSubmission = false
    @State private var celebrate = false

    private var current: Double { challengeProgress(challenge, store: store, progress: progress) }
    private var fraction: Double { min(1, current / max(challenge.target, 1)) }
    private let milestones: [Double] = [0.25, 0.5, 0.75, 1.0]

    /// Running total by date, for the chart.
    private var chartPoints: [(date: Date, total: Double)] {
        var total = 0.0
        return progress.logs(for: challenge).map { log in
            total = challenge.isCumulative ? total + log.amount : max(total, log.amount)
            return (date: log.date, total: total)
        }
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .stroke(AresPalette.fill, lineWidth: 14)
                        Circle()
                            .trim(from: 0, to: fraction)
                            .stroke(fraction >= 1 ? AresPalette.success : AresPalette.accent,
                                    style: StrokeStyle(lineWidth: 14, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.spring(duration: 0.8), value: fraction)
                        VStack(spacing: 2) {
                            Text(verbatim: "\(Int((fraction * 100).rounded()))%")
                                .font(.largeTitle.bold().monospacedDigit())
                            Text(verbatim: "\(format(current)) / \(format(challenge.target)) \(AresL10n.tr(challenge.unit))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                    }
                    .frame(width: 170, height: 170)
                    .scaleEffect(celebrate ? 1.06 : 1)
                    .animation(.spring(response: 0.35, dampingFraction: 0.5), value: celebrate)

                    HStack(spacing: 10) {
                        ForEach(milestones, id: \.self) { milestone in
                            let unlocked = fraction >= milestone
                            VStack(spacing: 4) {
                                Image(systemName: milestone >= 1 ? "trophy.fill" : "medal.fill")
                                    .font(.title3)
                                    .foregroundStyle(unlocked ? Color.yellow : AresPalette.tertiaryLabel)
                                Text(verbatim: "\(Int(milestone * 100))%")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(unlocked ? AresPalette.label : AresPalette.tertiaryLabel)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            if chartPoints.count >= 2 {
                Section("Progress this month") {
                    Chart {
                        ForEach(Array(chartPoints.enumerated()), id: \.offset) { _, point in
                            LineMark(x: .value("Date", point.date), y: .value("Progress", point.total))
                            PointMark(x: .value("Date", point.date), y: .value("Progress", point.total))
                        }
                        RuleMark(y: .value("Goal", challenge.target))
                            .foregroundStyle(AresPalette.success)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    .frame(height: 180)
                }
            }

            Section(LocalizedStringKey(challenge.isCumulative ? "Log progress" : "Log your best result")) {
                HStack {
                    TextField("Amount", text: $amountText)
                        .keyboardType(.decimalPad)
                    Text(AresL10n.tr(challenge.unit))
                        .foregroundStyle(AresPalette.secondaryLabel)
                    Button("Add") { addProgress() }
                        .buttonStyle(.borderedProminent)
                        .disabled((Double(amountText.replacingOccurrences(of: ",", with: ".")) ?? 0) <= 0)
                }
            }

            if !progress.logs(for: challenge).isEmpty {
                Section("History") {
                    ForEach(progress.logs(for: challenge).reversed()) { log in
                        HStack {
                            Text(verbatim: "+\(format(log.amount)) \(AresL10n.tr(challenge.unit))")
                            Spacer()
                            Text(log.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                        .swipeActions {
                            Button("Delete", role: .destructive) {
                                progress.removeLog(log, from: challenge)
                            }
                        }
                    }
                }
            }

            if fraction >= 1 {
                Section {
                    Button {
                        showingSubmission = true
                    } label: {
                        Label("Goal reached — submit with proof", systemImage: "checkmark.seal.fill")
                    }
                }
            }
        }
        .navigationTitle(AresL10n.tr(challenge.rawValue))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingSubmission) {
            AchievementSubmissionView(store: store, initialChallenge: challenge, initialResult: current)
        }
    }

    private func addProgress() {
        guard let amount = Double(amountText.replacingOccurrences(of: ",", with: ".")), amount > 0 else { return }
        let before = fraction
        progress.addProgress(amount, to: challenge)
        amountText = ""
        // Animate when a new badge is unlocked.
        if milestones.contains(where: { before < $0 && fraction >= $0 }) {
            celebrate = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { celebrate = false }
        }
    }
}

// MARK: - Achievement details

struct AchievementDetailsView: View {
    let entry: MonthlyAchievementEntry
    let voteCount: Int
    let aresScore: Int?

    private var fraction: Double {
        guard entry.target > 0 else { return 1 }
        return entry.metricValue / entry.target
    }

    /// Badge tier from how far the result beats the target.
    private var badge: (name: String, color: Color)? {
        switch fraction {
        case 1.5...: return ("Gold", Color.yellow)
        case 1.25..<1.5: return ("Silver", Color.gray)
        case 1.0..<1.25: return ("Bronze", Color.orange)
        default: return nil
        }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.username)
                        .font(.headline)
                    Text(AresL10n.tr(entry.challengeTitle))
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.secondaryLabel)
                    Text(verbatim: "\(format(entry.metricValue)) \(AresL10n.tr(entry.metricUnit))")
                        .font(.largeTitle.bold())
                    if !entry.description.isEmpty {
                        Text(verbatim: entry.description)
                            .font(.subheadline)
                    }
                }
                AchievementProofImage(value: entry.proofImageBase64)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Section("Requirement") {
                LabeledContent("Goal", value: "\(format(entry.target)) \(AresL10n.tr(entry.metricUnit))")
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: min(1, fraction))
                        .tint(fraction >= 1 ? AresPalette.success : AresPalette.accent)
                    Text(verbatim: "\(Int((fraction * 100).rounded()))% " + AresL10n.tr("of the goal"))
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
            }

            Section("Reward") {
                if let badge {
                    Label {
                        Text(verbatim: AresL10n.tr(badge.name) + " " + AresL10n.tr("badge"))
                    } icon: {
                        Image(systemName: "medal.fill").foregroundStyle(badge.color)
                    }
                } else {
                    Text("Reach \(1.0, format: .percent) of the goal to earn a badge.")
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                Text("Bronze \(1.0, format: .percent) · Silver \(1.25, format: .percent) · Gold \(1.5, format: .percent)")
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }

            Section("AI check") {
                AIProofCheckBadge(entry: entry)
                LabeledContent("AI score", value: "\(entry.effectiveAIScore)/100")
                if !entry.aiScoreReason.isEmpty {
                    Text(verbatim: entry.aiScoreReason)
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                if let screenshotValue = entry.screenshotValue {
                    LabeledContent("Read from screenshot", value: "\(format(screenshotValue)) \(AresL10n.tr(entry.metricUnit))")
                }
            }

            if entry.status == "approved" {
                Section("Ranking") {
                    LabeledContent("Votes", value: "\(voteCount)")
                    if let aresScore {
                        LabeledContent("Ares score", value: "\(aresScore)/100")
                    }
                }
            }
        }
        .navigationTitle("Achievement")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Sprint 3: share a styled card of this achievement.
            if entry.status == "approved" {
                ToolbarItem(placement: .topBarTrailing) {
                    AchievementShareButton(entry: entry, votes: voteCount)
                }
            }
        }
    }
}

// MARK: - AI proof check badge

struct AIProofCheckBadge: View {
    let entry: MonthlyAchievementEntry

    private var style: (title: String, icon: String, color: Color) {
        switch entry.aiVerdict ?? "" {
        case "valid": return ("AI: proof matches the result", "checkmark.shield.fill", AresPalette.success)
        case "mismatch": return ("AI: proof doesn't match the result", "exclamationmark.triangle.fill", AresPalette.destructive)
        case "unclear": return ("AI: proof is unclear", "questionmark.circle.fill", AresPalette.warning)
        case "unchecked": return ("AI check didn't run", "sparkles", AresPalette.neutral)
        default: return ("Not checked by AI", "sparkles", AresPalette.neutral)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(AresL10n.tr(style.title), systemImage: style.icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(style.color)
            if !entry.aiReason.isEmpty {
                Text(verbatim: entry.aiReason)
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            if let screenshotValue = entry.screenshotValue,
               entry.metricValue > 0,
               abs(entry.metricValue - screenshotValue) / max(screenshotValue, 0.0001) > 0.10 {
                Text(verbatim: AresL10n.tr("Screenshot shows") + " \(format(screenshotValue)) \(AresL10n.tr(entry.metricUnit))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AresPalette.warning)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.color.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}
