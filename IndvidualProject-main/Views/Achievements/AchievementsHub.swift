import UIKit
import Foundation
import SwiftUI
import Combine
import Charts
import FirebaseAuth
import FirebaseFirestore

// Sprint 2 (Humood): the new Achievements structure — month hero, podium,
// members leaderboard and Instagram-style member profiles with past months
// and performance charts.

// MARK: - Shared helpers

extension MonthlyAchievementEntry {
    /// Builds an entry from a Firestore document (same fields as the store uses).
    init?(document: QueryDocumentSnapshot) {
        let data = document.data()
        guard
            let userID = data["userId"] as? String,
            let challengeTitle = data["challengeTitle"] as? String,
            let proof = data["proofImageBase64"] as? String
        else { return nil }
        self.init(
            id: document.documentID,
            userID: userID,
            username: data["username"] as? String ?? AresL10n.tr("Ares Member"),
            challengeTitle: challengeTitle,
            metricValue: (data["metricValue"] as? NSNumber)?.doubleValue ?? 0,
            metricUnit: data["metricUnit"] as? String ?? "",
            description: data["description"] as? String ?? "",
            proofImageBase64: proof,
            monthKey: data["monthKey"] as? String ?? MonthlyAchievementStore.currentMonthKey,
            status: data["status"] as? String ?? "pending",
            reviewNote: data["reviewNote"] as? String ?? "",
            createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date(),
            reviewedAt: (data["reviewedAt"] as? Timestamp)?.dateValue(),
            aiVerdict: data["aiVerdict"] as? String,
            aiReason: data["aiReason"] as? String ?? "",
            aiScore: (data["aiScore"] as? NSNumber)?.intValue,
            aiScoreReason: data["aiScoreReason"] as? String ?? "",
            screenshotValue: (data["screenshotValue"] as? NSNumber)?.doubleValue
        )
    }

    /// 3 = Gold (150%+ of the goal), 2 = Silver (125%+), 1 = Bronze (100%+).
    var badgeTier: Int? {
        guard target > 0 else { return nil }
        let fraction = metricValue / target
        if fraction >= 1.5 { return 3 }
        if fraction >= 1.25 { return 2 }
        if fraction >= 1.0 { return 1 }
        return nil
    }
}

enum AresMonth {
    /// "2026-12" for a date.
    static func key(for date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// The key `offset` months from now (-1 = last month).
    static func key(offset: Int) -> String {
        key(for: Calendar.current.date(byAdding: .month, value: offset, to: Date()) ?? Date())
    }

    static func date(for key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: 1))
    }

    /// "December 2026"
    static func title(for key: String) -> String {
        date(for: key)?.formatted(.dateTime.month(.wide).year()) ?? key
    }

    /// "Dec"
    static func shortTitle(for key: String) -> String {
        date(for: key)?.formatted(.dateTime.month(.abbreviated)) ?? key
    }

    static var daysLeft: Int {
        let calendar = Calendar.current
        let now = Date()
        guard let start = calendar.date(from: calendar.dateComponents([.year, .month], from: now)),
              let next = calendar.date(byAdding: .month, value: 1, to: start) else { return 0 }
        return max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: next).day ?? 0)
    }
}

/// Counts votes for a set of entries (Firestore allows 30 IDs per "in" query).
enum AchievementVoteCounter {
    static func counts(for entryIDs: [String]) async throws -> [String: Int] {
        var counts: [String: Int] = [:]
        let ids = Array(Set(entryIDs))
        var index = 0
        while index < ids.count {
            let chunk = Array(ids[index..<min(index + 30, ids.count)])
            let snapshot = try await Firestore.firestore().collection("monthlyAchievementVotes")
                .whereField("entryId", in: chunk)
                .getDocuments()
            for document in snapshot.documents {
                if let entryID = document.data()["entryId"] as? String {
                    counts[entryID, default: 0] += 1
                }
            }
            index += 30
        }
        return counts
    }
}

// MARK: - Stores

struct AchievementMember: Identifiable {
    let id: String
    let name: String
    let achievements: Int
    let votes: Int
    let lastDate: Date
}

/// Every member with an approved achievement, for the Members leaderboard.
@MainActor
final class AchievementCommunityStore: ObservableObject {
    /// Shared so the tab, the Hall of Fame and every profile use the same data.
    static let shared = AchievementCommunityStore()

    @Published private(set) var members: [AchievementMember] = []
    @Published private(set) var isLoading = false
    /// Sprint 3: every approved entry (all months) and its votes, used for the
    /// Hall of Fame, XP, levels, streaks and badges.
    @Published private(set) var entries: [MonthlyAchievementEntry] = []
    @Published private(set) var votes: [String: Int] = [:]

    func load() async {
        guard Auth.auth().currentUser != nil, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let snapshot = try await Firestore.firestore().collection("monthlyAchievementEntries")
                .whereField("status", isEqualTo: "approved")
                .getDocuments()
            let entries = snapshot.documents.compactMap(MonthlyAchievementEntry.init(document:))
            let votes = try await AchievementVoteCounter.counts(for: entries.map(\.id))
            self.entries = entries
            self.votes = votes

            members = Dictionary(grouping: entries, by: \.userID).map { userID, items in
                let newest = items.max { $0.createdAt < $1.createdAt }
                return AchievementMember(
                    id: userID,
                    name: newest?.username ?? AresL10n.tr("Ares Member"),
                    achievements: items.count,
                    votes: items.reduce(0) { $0 + votes[$1.id, default: 0] },
                    lastDate: newest?.createdAt ?? .distantPast
                )
            }
            .sorted {
                if $0.votes != $1.votes { return $0.votes > $1.votes }
                if $0.achievements != $1.achievements { return $0.achievements > $1.achievements }
                return $0.lastDate > $1.lastDate
            }
        } catch {
            // The list stays as it was; pull to refresh retries.
        }
    }
}

/// One member's approved achievements from every month, with their votes.
@MainActor
final class AchievementProfileStore: ObservableObject {
    @Published private(set) var entries: [MonthlyAchievementEntry] = []
    @Published private(set) var votes: [String: Int] = [:]
    @Published private(set) var isLoading = true
    @Published private(set) var errorMessage: String?

    func load(userID: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let snapshot = try await Firestore.firestore().collection("monthlyAchievementEntries")
                .whereField("userId", isEqualTo: userID)
                .whereField("status", isEqualTo: "approved")
                .getDocuments()
            entries = snapshot.documents.compactMap(MonthlyAchievementEntry.init(document:))
                .sorted { $0.createdAt > $1.createdAt }
            votes = try await AchievementVoteCounter.counts(for: entries.map(\.id))
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var totalVotes: Int { entries.reduce(0) { $0 + votes[$1.id, default: 0] } }
    var monthsActive: Int { Set(entries.map(\.monthKey)).count }
    func badgeCount(_ tier: Int) -> Int { entries.filter { $0.badgeTier == tier }.count }
    func entries(in monthKey: String) -> [MonthlyAchievementEntry] { entries.filter { $0.monthKey == monthKey } }
}

// MARK: - Avatar

struct AresMemberAvatar: View {
    let name: String
    var size: CGFloat = 40
    var ring = false

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "A" : letters.uppercased()
    }

    var body: some View {
        Text(verbatim: initials)
            .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
            .foregroundStyle(AresPalette.onAccent)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [AresPalette.accent, AresPalette.accent.opacity(0.65)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Circle()
            )
            .padding(ring ? 3 : 0)
            .overlay {
                if ring {
                    Circle().stroke(
                        AngularGradient(colors: [AresPalette.accent, .orange, .yellow, AresPalette.accent], center: .center),
                        lineWidth: 3
                    )
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - This Month: hero and podium

struct AchievementMonthHero: View {
    let entries: Int
    let votes: Int
    let myRank: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: AresMonth.title(for: MonthlyAchievementStore.currentMonthKey))
                        .font(.title2.bold())
                    Text("Monthly challenge")
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.onProminentSecondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(verbatim: "\(AresMonth.daysLeft)")
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    Text("days left")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AresPalette.onProminentSecondary)
                }
            }
            HStack(spacing: 10) {
                heroStat(value: "\(entries)", label: "Verified")
                heroStat(value: "\(votes)", label: "Votes")
                heroStat(value: myRank.map { "#\($0)" } ?? "—", label: "Your rank")
            }
        }
        .foregroundStyle(AresPalette.onAccent)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [AresPalette.accent, AresPalette.accent.opacity(0.75)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    private func heroStat(value: String, label: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: value)
                .font(.headline.monospacedDigit())
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AresPalette.onProminentSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(AresPalette.onProminent.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Top three of the month, shown 2nd · 1st · 3rd like a podium.
struct AchievementPodiumView: View {
    let entries: [MonthlyAchievementEntry]
    let score: (MonthlyAchievementEntry) -> Int

    private let medalColors: [Color] = [.yellow, Color(uiColor: .systemGray2), .orange]
    private let heights: [CGFloat] = [96, 70, 54]

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            ForEach([1, 0, 2], id: \.self) { place in
                if place < entries.count {
                    column(entries[place], place: place)
                } else {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
        }
        .padding(16)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func column(_ entry: MonthlyAchievementEntry, place: Int) -> some View {
        NavigationLink {
            AchievementProfileView(userID: entry.userID, name: entry.username)
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    AresMemberAvatar(name: entry.username, size: place == 0 ? 58 : 46, ring: place == 0)
                    Image(systemName: place == 0 ? "crown.fill" : "medal.fill")
                        .font(.caption)
                        .foregroundStyle(medalColors[place])
                        .padding(4)
                        .background(AresPalette.card, in: Circle())
                }
                Text(verbatim: entry.username)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: "\(score(entry))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AresPalette.secondaryLabel)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(medalColors[place].opacity(0.3))
                    .frame(height: heights[place])
                    .overlay(alignment: .top) {
                        Text(verbatim: "\(place + 1)")
                            .font(.title2.bold())
                            .padding(.top, 8)
                    }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(place + 1). \(entry.username)"))
    }
}

// MARK: - Members leaderboard

struct AchievementMembersContent: View {
    @ObservedObject var community: AchievementCommunityStore
    let myUserID: String?
    let myName: String
    @State private var search = ""
    // Sprint 4: rank everyone, or only me and the people I follow.
    @State private var onlyFollowing = false
    @State private var followingIDs: Set<String> = []

    private var filtered: [AchievementMember] {
        var list = community.members
        if onlyFollowing {
            list = list.filter { followingIDs.contains($0.id) || $0.id == myUserID }
        }
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return list }
        return list.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let myUserID {
                NavigationLink {
                    AchievementProfileView(userID: myUserID, name: myName)
                } label: {
                    HStack(spacing: 12) {
                        AresMemberAvatar(name: myName, size: 44, ring: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("My achievements profile")
                                .font(.headline)
                            Text("See how others see you")
                                .font(.caption)
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(AresPalette.tertiaryLabel)
                    }
                    .padding(14)
                    .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(AresPalette.secondaryLabel)
                TextField("Search members", text: $search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(10)
            .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Picker("Leaderboard", selection: $onlyFollowing) {
                Text(AresL10n.tr("Everyone")).tag(false)
                Text(AresL10n.tr("Following")).tag(true)
            }
            .pickerStyle(.segmented)
            .task(id: onlyFollowing) {
                if let me = AresSocialService.myID {
                    followingIDs = Set(await AresSocialService.followingIDs(of: me))
                }
            }

            if onlyFollowing && filtered.count <= 1 && !community.isLoading {
                ContentUnavailableView(
                    "Follow members to compare",
                    systemImage: "person.2",
                    description: Text("Your ranking against the people you follow shows here.")
                )
                .padding(.top, 10)
            }

            if community.isLoading && community.members.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 30)
            } else if filtered.isEmpty && !onlyFollowing {
                ContentUnavailableView("No members yet", systemImage: "person.3")
                    .padding(.top, 20)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, member in
                        NavigationLink {
                            AchievementProfileView(userID: member.id, name: member.name)
                        } label: {
                            HStack(spacing: 12) {
                                Text(verbatim: "\(index + 1)")
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(index < 3 ? AresPalette.accent : AresPalette.secondaryLabel)
                                    .frame(width: 24)
                                AresProfilePhoto(userID: member.id, name: member.name, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    let progress = community.progress(for: member.id)
                                    HStack(spacing: 6) {
                                        Text(verbatim: member.name)
                                            .font(.subheadline.weight(.semibold))
                                        AresLevelPill(level: progress.level)
                                        StreakFlame(streak: progress.streak)
                                    }
                                    Text("\(member.achievements) achievements · \(member.votes) votes")
                                        .font(.caption)
                                        .foregroundStyle(AresPalette.secondaryLabel)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.tertiaryLabel)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < filtered.count - 1 {
                            Divider().padding(.leading, 90)
                        }
                    }
                }
                .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }
}

// MARK: - Member profile (Instagram style)

private enum ProfileMetric: String, CaseIterable, Identifiable {
    case votes = "Votes"
    case score = "AI score"
    case count = "Achievements"
    var id: String { rawValue }
}

struct AchievementProfileView: View {
    let userID: String
    let name: String

    @StateObject private var store = AchievementProfileStore()
    @ObservedObject private var community = AchievementCommunityStore.shared
    @State private var metric: ProfileMetric = .votes
    @State private var showingRecap = false

    /// Sprint 3: XP, level, streak, badges and monthly wins.
    private var progress: MemberProgress { community.progress(for: userID) }

    private var isMe: Bool { Auth.auth().currentUser?.uid == userID }
    private let lastMonthKey = AresMonth.key(offset: -1)
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    /// The last six months, oldest first, for the chart.
    private var chartMonths: [String] { (-5...0).map { AresMonth.key(offset: $0) } }

    private func value(for monthKey: String) -> Double {
        let items = store.entries(in: monthKey)
        switch metric {
        case .votes: return Double(items.reduce(0) { $0 + store.votes[$1.id, default: 0] })
        case .count: return Double(items.count)
        case .score:
            guard !items.isEmpty else { return 0 }
            return Double(items.reduce(0) { $0 + $1.effectiveAIScore }) / Double(items.count)
        }
    }

    private var monthKeys: [String] {
        var seen = Set<String>()
        return store.entries.map(\.monthKey).filter { seen.insert($0).inserted }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                header
                socialCard
                XPProgressBar(progress: progress)
                sprint3Row
                badgesRow
                lastMonthCard
                performanceChart
                grid
            }
            .padding()
        }
        .background(AresPalette.background.ignoresSafeArea())
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.load(userID: userID)
            if community.entries.isEmpty { await community.load() }
        }
        .refreshable {
            await store.load(userID: userID)
            await community.load()
        }
        .sheet(isPresented: $showingRecap) {
            MonthlyRecapView(userID: userID, name: name, community: community)
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            AresMemberAvatar(name: name, size: 88, ring: true)
                .overlay(alignment: .top) {
                    if !progress.wins.isEmpty {
                        Image(systemName: "crown.fill")
                            .font(.title2)
                            .foregroundStyle(.yellow)
                            .offset(y: -22)
                            .accessibilityLabel("Achievement of the Month winner")
                    }
                }
            HStack(spacing: 6) {
                Text(verbatim: name)
                    .font(.title2.bold())
                if isMe {
                    Text("You")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(AresPalette.accent.opacity(0.15), in: Capsule())
                        .foregroundStyle(AresPalette.accent)
                }
            }
            HStack(spacing: 0) {
                stat("\(store.entries.count)", "Achievements")
                stat("\(store.totalVotes)", "Votes")
                stat("\(store.monthsActive)", "Months")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func stat(_ value: String, _ label: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: value)
                .font(.title3.bold().monospacedDigit())
            Text(label)
                .font(.caption)
                .foregroundStyle(AresPalette.secondaryLabel)
        }
        .frame(maxWidth: .infinity)
    }

    /// Badge collection link and, on your own profile, the monthly recap.
    /// Sprint 3: bio, followers, following, Follow and the member's posts.
    private var socialCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            AresSocialHeader(userID: userID, isMe: isMe)
            NavigationLink {
                AresMemberProfileDestination(userID: userID, name: name)
            } label: {
                Label(AresL10n.tr(isMe ? "My posts" : "Posts"), systemImage: "square.grid.2x2")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var sprint3Row: some View {
        HStack(spacing: 10) {
            NavigationLink {
                BadgeCollectionView(progress: progress, isMe: isMe)
            } label: {
                Label {
                    Text(verbatim: "\(progress.badges.count)/\(AchievementBadgeKind.allCases.count) " + AresL10n.tr("badges"))
                } icon: {
                    Image(systemName: "rosette")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            if isMe {
                Button {
                    showingRecap = true
                } label: {
                    Label("Monthly recap", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .aresProLocked("AI monthly recap")
            }
        }
        .controlSize(.large)
    }

    private var badgesRow: some View {
        HStack(spacing: 10) {
            badge(tier: 3, name: "Gold", color: .yellow)
            badge(tier: 2, name: "Silver", color: Color(uiColor: .systemGray2))
            badge(tier: 1, name: "Bronze", color: .orange)
        }
    }

    private func badge(tier: Int, name: LocalizedStringKey, color: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: "medal.fill")
                .font(.title2)
                .foregroundStyle(store.badgeCount(tier) > 0 ? color : AresPalette.tertiaryLabel)
            Text(verbatim: "\(store.badgeCount(tier))")
                .font(.headline.monospacedDigit())
            Text(name)
                .font(.caption2)
                .foregroundStyle(AresPalette.secondaryLabel)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var lastMonthCard: some View {
        let items = store.entries(in: lastMonthKey)
        let votes = items.reduce(0) { $0 + store.votes[$1.id, default: 0] }
        let best = items.max { $0.effectiveAIScore < $1.effectiveAIScore }
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: AresL10n.tr("Last month") + " · " + AresMonth.title(for: lastMonthKey))
                .font(.headline)
            if items.isEmpty {
                Text("No achievements last month.")
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.secondaryLabel)
            } else {
                HStack(spacing: 16) {
                    Label("\(items.count)", systemImage: "trophy.fill")
                    Label("\(votes)", systemImage: "hand.thumbsup.fill")
                    if let best {
                        Label(AresL10n.tr(best.challengeTitle), systemImage: "star.fill")
                            .lineLimit(1)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AresPalette.label)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var performanceChart: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Performance")
                .font(.headline)
            Picker("Metric", selection: $metric) {
                ForEach(ProfileMetric.allCases) { item in
                    Text(LocalizedStringKey(item.rawValue)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            Chart(chartMonths, id: \.self) { monthKey in
                BarMark(
                    x: .value("Month", AresMonth.shortTitle(for: monthKey)),
                    y: .value(metric.rawValue, value(for: monthKey))
                )
                .foregroundStyle(monthKey == MonthlyAchievementStore.currentMonthKey
                                 ? AresPalette.accent : AresPalette.accent.opacity(0.45))
                .cornerRadius(6)
            }
            .frame(height: 170)
            .animation(.easeInOut, value: metric)
        }
        .padding(16)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var grid: some View {
        if store.isLoading && store.entries.isEmpty {
            ProgressView().padding(.top, 20)
        } else if let error = store.errorMessage, store.entries.isEmpty {
            ContentUnavailableView("Couldn't load", systemImage: "wifi.exclamationmark", description: Text(verbatim: error))
        } else if store.entries.isEmpty {
            ContentUnavailableView("No achievements yet", systemImage: "trophy")
        } else {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(monthKeys, id: \.self) { monthKey in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: AresMonth.title(for: monthKey))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AresPalette.secondaryLabel)
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(store.entries(in: monthKey)) { entry in
                                NavigationLink {
                                    AchievementDetailsView(entry: entry, voteCount: store.votes[entry.id, default: 0], aresScore: nil)
                                } label: {
                                    ProofThumbnail(entry: entry, votes: store.votes[entry.id, default: 0])
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
    }
}

/// A square proof photo with the result on top, for the profile grid.
private struct ProofThumbnail: View {
    let entry: MonthlyAchievementEntry
    let votes: Int

    private var image: UIImage? {
        let prefix = "data:image/jpeg;base64,"
        guard entry.proofImageBase64.hasPrefix(prefix),
              let data = Data(base64Encoded: String(entry.proofImageBase64.dropFirst(prefix.count))) else { return nil }
        return UIImage(data: data)
    }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    AresPalette.fill.overlay { Image(systemName: "photo").foregroundStyle(AresPalette.secondaryLabel) }
                }
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    Text(verbatim: "\(entry.metricValue.formatted(.number.precision(.fractionLength(0...1)))) \(AresL10n.tr(entry.metricUnit))")
                    Spacer(minLength: 2)
                    Image(systemName: "hand.thumbsup.fill")
                    Text(verbatim: "\(votes)")
                }
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(6)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
            }
            .clipped()
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}
