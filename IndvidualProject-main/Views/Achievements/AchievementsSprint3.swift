import UIKit
import Foundation
import SwiftUI
import Combine
import FirebaseAuth

// Sprint 3 (Humood): XP and levels, streaks, badge collection with an unlock
// celebration, Hall of Fame, rank-change arrows, share card and AI monthly recap.
// Everything here is calculated from the approved entries and votes that
// AchievementCommunityStore already loads, so no new Firestore data is needed.

// MARK: - Levels

struct AresLevel: Equatable {
    let number: Int
    let name: String
    let minXP: Int
    let nextXP: Int?

    /// Progress from this level to the next, 0–1.
    func progress(xp: Int) -> Double {
        guard let nextXP, nextXP > minXP else { return 1 }
        return min(1, max(0, Double(xp - minXP) / Double(nextXP - minXP)))
    }
}

enum AresLevels {
    static let table: [(name: String, xp: Int)] = [
        ("Recruit", 0), ("Trainee", 200), ("Warrior", 500), ("Champion", 1000),
        ("Spartan", 1800), ("Hero", 3000), ("Legend", 5000)
    ]

    static func level(for xp: Int) -> AresLevel {
        var index = 0
        for (i, item) in table.enumerated() where xp >= item.xp { index = i }
        let next = index + 1 < table.count ? table[index + 1].xp : nil
        return AresLevel(number: index + 1, name: table[index].name, minXP: table[index].xp, nextXP: next)
    }
}

/// XP rules, shown to members in the badge collection.
enum AresXP {
    static let perAchievement = 100
    static let bronzeBonus = 50
    static let silverBonus = 100
    static let goldBonus = 200
    static let perVote = 10
    static let monthlyWin = 500

    static func xp(for entry: MonthlyAchievementEntry, votes: Int) -> Int {
        var total = perAchievement + votes * perVote
        switch entry.badgeTier ?? 0 {
        case 3: total += goldBonus
        case 2: total += silverBonus
        case 1: total += bronzeBonus
        default: break
        }
        return total
    }
}

// MARK: - Badges

enum AchievementBadgeKind: String, CaseIterable, Identifiable {
    case first, golden, goldRush, podium, champion, onFire, crowdFavourite, allRounder, completionist, spartan

    var id: String { rawValue }

    var title: String {
        switch self {
        case .first: return "First Step"
        case .golden: return "Golden"
        case .goldRush: return "Gold Rush"
        case .podium: return "Podium"
        case .champion: return "Champion"
        case .onFire: return "On Fire"
        case .crowdFavourite: return "Crowd Favourite"
        case .allRounder: return "All-Rounder"
        case .completionist: return "Completionist"
        case .spartan: return "Spartan"
        }
    }

    var detail: String {
        switch self {
        case .first: return "Get your first achievement approved."
        case .golden: return "Earn a Gold badge (150% of a goal)."
        case .goldRush: return "Earn 3 Gold badges."
        case .podium: return "Finish in the top 3 of a month."
        case .champion: return "Win Achievement of the Month."
        case .onFire: return "Keep a 3-month streak."
        case .crowdFavourite: return "Receive 10 votes in total."
        case .allRounder: return "Complete 3 different challenges."
        case .completionist: return "Complete all 5 challenges."
        case .spartan: return "Reach level 5."
        }
    }

    var icon: String {
        switch self {
        case .first: return "flag.fill"
        case .golden: return "medal.fill"
        case .goldRush: return "sparkles"
        case .podium: return "trophy.fill"
        case .champion: return "crown.fill"
        case .onFire: return "flame.fill"
        case .crowdFavourite: return "hand.thumbsup.fill"
        case .allRounder: return "circle.hexagongrid.fill"
        case .completionist: return "checkmark.seal.fill"
        case .spartan: return "shield.fill"
        }
    }

    var color: Color {
        switch self {
        case .golden, .goldRush, .champion: return .yellow
        case .onFire: return .orange
        default: return AresPalette.accent
        }
    }
}

// MARK: - Member progress

struct MonthWinner: Identifiable {
    let monthKey: String
    let entry: MonthlyAchievementEntry
    let votes: Int
    let score: Int
    var id: String { monthKey }
}

struct MemberProgress {
    let xp: Int
    let level: AresLevel
    let streak: Int
    let badges: Set<AchievementBadgeKind>
    let wins: [MonthWinner]

    static let empty = MemberProgress(xp: 0, level: AresLevels.level(for: 0), streak: 0, badges: [], wins: [])
}

extension AchievementCommunityStore {
    /// Same formula as the live ranking: 60% votes (vs. the month's most-voted) + 40% AI score.
    func monthScore(_ entry: MonthlyAchievementEntry, among monthEntries: [MonthlyAchievementEntry]) -> Int {
        let maxVotes = monthEntries.map { votes[$0.id, default: 0] }.max() ?? 0
        let share = maxVotes > 0 ? Double(votes[entry.id, default: 0]) / Double(maxVotes) * 100 : 0
        return Int((0.6 * share + 0.4 * Double(entry.effectiveAIScore)).rounded())
    }

    /// A month's approved entries, best first.
    func ranking(for monthKey: String) -> [MonthlyAchievementEntry] {
        let monthEntries = entries.filter { $0.monthKey == monthKey }
        return monthEntries.sorted {
            let left = monthScore($0, among: monthEntries)
            let right = monthScore($1, among: monthEntries)
            return left == right ? $0.createdAt < $1.createdAt : left > right
        }
    }

    /// The winner of every finished month, newest first.
    var winners: [MonthWinner] {
        let current = MonthlyAchievementStore.currentMonthKey
        let months = Set(entries.map(\.monthKey)).filter { $0 < current }.sorted(by: >)
        return months.compactMap { monthKey in
            let ranked = ranking(for: monthKey)
            guard let top = ranked.first else { return nil }
            return MonthWinner(
                monthKey: monthKey,
                entry: top,
                votes: votes[top.id, default: 0],
                score: monthScore(top, among: ranked)
            )
        }
    }

    func progress(for userID: String) -> MemberProgress {
        let mine = entries.filter { $0.userID == userID }
        guard !mine.isEmpty else { return .empty }

        let wins = winners.filter { $0.entry.userID == userID }
        let votesReceived = mine.reduce(0) { $0 + votes[$1.id, default: 0] }
        var xp = mine.reduce(0) { $0 + AresXP.xp(for: $1, votes: votes[$1.id, default: 0]) }
        xp += wins.count * AresXP.monthlyWin
        let level = AresLevels.level(for: xp)

        // Streak: months in a row with an approved entry, ending this month
        // (or last month, while this month has none yet).
        let months = Set(mine.map(\.monthKey))
        var offset = months.contains(AresMonth.key(offset: 0)) ? 0 : -1
        var streak = 0
        while months.contains(AresMonth.key(offset: offset)) {
            streak += 1
            offset -= 1
        }

        let golds = mine.filter { $0.badgeTier == 3 }.count
        let challenges = Set(mine.map(\.challengeTitle)).count
        let madePodium = months.contains { monthKey in
            ranking(for: monthKey).prefix(3).contains { $0.userID == userID }
        }

        var badges: Set<AchievementBadgeKind> = [.first]
        if golds >= 1 { badges.insert(.golden) }
        if golds >= 3 { badges.insert(.goldRush) }
        if madePodium { badges.insert(.podium) }
        if !wins.isEmpty { badges.insert(.champion) }
        if streak >= 3 { badges.insert(.onFire) }
        if votesReceived >= 10 { badges.insert(.crowdFavourite) }
        if challenges >= 3 { badges.insert(.allRounder) }
        if challenges >= MonthlyChallengeOption.allCases.count { badges.insert(.completionist) }
        if level.number >= 5 { badges.insert(.spartan) }

        return MemberProgress(xp: xp, level: level, streak: streak, badges: badges, wins: wins)
    }
}

// MARK: - Rank change since yesterday

/// Keeps yesterday's ranking on the device to show ▲/▼ next to each entry.
enum RankHistory {
    private struct Snapshot: Codable {
        var day: String
        var current: [String: Int]
        var previous: [String: Int]
    }

    /// Saves today's ranks and returns the ranks from the previous day.
    static func update(ranks: [String: Int]) -> [String: Int] {
        let key = "ares.rankHistory.\(MonthlyAchievementStore.currentMonthKey)"
        let today = Date().formatted(.iso8601.year().month().day())
        var snapshot = UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
            ?? Snapshot(day: today, current: ranks, previous: [:])

        if snapshot.day != today {
            snapshot.previous = snapshot.current
            snapshot.day = today
        }
        snapshot.current = ranks
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: key)
        }
        return snapshot.previous
    }
}

struct RankChangeIndicator: View {
    /// Positive = moved up.
    let change: Int?

    var body: some View {
        if let change, change != 0 {
            Label {
                Text(verbatim: "\(abs(change))")
            } icon: {
                Image(systemName: change > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
            }
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.bold).monospacedDigit())
            .foregroundStyle(change > 0 ? AresPalette.success : AresPalette.destructive)
            .accessibilityLabel(Text(verbatim: change > 0 ? "Moved up \(change)" : "Moved down \(abs(change))"))
        }
    }
}

// MARK: - Small views: level pill, streak, XP bar

struct AresLevelPill: View {
    let level: AresLevel

    var body: some View {
        Text(verbatim: "Lv \(level.number) · " + AresL10n.tr(level.name))
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(AresPalette.accent.opacity(0.15), in: Capsule())
            .foregroundStyle(AresPalette.accent)
    }
}

struct StreakFlame: View {
    let streak: Int

    var body: some View {
        if streak > 0 {
            Label {
                Text(verbatim: "\(streak)")
            } icon: {
                Image(systemName: "flame.fill")
            }
            .font(.caption2.weight(.bold).monospacedDigit())
            .foregroundStyle(.orange)
            .accessibilityLabel(Text("\(streak)-month streak"))
        }
    }
}

struct XPProgressBar: View {
    let progress: MemberProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                AresLevelPill(level: progress.level)
                StreakFlame(streak: progress.streak)
                Spacer()
                Text(verbatim: "\(progress.xp) XP")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            ProgressView(value: progress.level.progress(xp: progress.xp))
                .tint(AresPalette.accent)
            if let next = progress.level.nextXP {
                Text("\(next - progress.xp) XP to the next level")
                    .font(.caption2)
                    .foregroundStyle(AresPalette.secondaryLabel)
            } else {
                Text("Highest level reached")
                    .font(.caption2)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        }
        .padding(14)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Hall of Fame

struct HallOfFameContent: View {
    @ObservedObject var community: AchievementCommunityStore

    private struct XPLeader {
        let member: AchievementMember
        let progress: MemberProgress
    }

    /// Top three members by XP, all time.
    private var xpLeaders: [XPLeader] {
        var leaders: [XPLeader] = []
        for member in community.members {
            leaders.append(XPLeader(member: member, progress: community.progress(for: member.id)))
        }
        leaders.sort { $0.progress.xp > $1.progress.xp }
        return Array(leaders.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Legends of Ares", systemImage: "crown.fill")
                    .font(.title3.bold())
                    .foregroundStyle(AresPalette.onAccent)
                Text("Every Achievement of the Month winner.")
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.onProminentSecondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(colors: [AresPalette.accent, .orange.opacity(0.85)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )

            if !xpLeaders.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Top XP")
                        .font(.headline)
                    ForEach(Array(xpLeaders.enumerated()), id: \.offset) { index, item in
                        NavigationLink {
                            AchievementProfileView(userID: item.member.id, name: item.member.name)
                        } label: {
                            HStack(spacing: 12) {
                                Text(verbatim: "\(index + 1)")
                                    .font(.headline.monospacedDigit())
                                    .foregroundStyle(AresPalette.accent)
                                    .frame(width: 20)
                                AresMemberAvatar(name: item.member.name, size: 40, ring: index == 0)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: item.member.name)
                                        .font(.subheadline.weight(.semibold))
                                    AresLevelPill(level: item.progress.level)
                                }
                                Spacer()
                                Text(verbatim: "\(item.progress.xp) XP")
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(15)
                .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            Text("Monthly winners")
                .font(.headline)

            if community.isLoading && community.entries.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else if community.winners.isEmpty {
                ContentUnavailableView(
                    "No winners yet",
                    systemImage: "crown",
                    description: Text("The first winner is crowned when this month ends.")
                )
            } else {
                ForEach(community.winners) { winner in
                    NavigationLink {
                        AchievementProfileView(userID: winner.entry.userID, name: winner.entry.username)
                    } label: {
                        HStack(spacing: 14) {
                            AresMemberAvatar(name: winner.entry.username, size: 52, ring: true)
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: "crown.fill")
                                        .font(.caption)
                                        .foregroundStyle(.yellow)
                                        .offset(x: 4, y: -4)
                                }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: AresMonth.title(for: winner.monthKey))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AresPalette.accent)
                                Text(verbatim: winner.entry.username)
                                    .font(.headline)
                                Text(verbatim: "\(AresL10n.tr(winner.entry.challengeTitle)) · \(winner.entry.metricValue.formatted(.number.precision(.fractionLength(0...2)))) \(AresL10n.tr(winner.entry.metricUnit))")
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                            Spacer()
                            VStack(spacing: 2) {
                                Text(verbatim: "\(winner.votes)")
                                    .font(.headline.monospacedDigit())
                                Text("Votes")
                                    .font(.caption2)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                        }
                        .padding(14)
                        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Badge collection

struct BadgeCollectionView: View {
    let progress: MemberProgress
    let isMe: Bool
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                XPProgressBar(progress: progress)

                Text(verbatim: "\(progress.badges.count) / \(AchievementBadgeKind.allCases.count) " + AresL10n.tr("badges"))
                    .font(.headline)

                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(AchievementBadgeKind.allCases) { badge in
                        let unlocked = progress.badges.contains(badge)
                        VStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .fill(unlocked ? badge.color.opacity(0.2) : AresPalette.fill)
                                    .frame(width: 58, height: 58)
                                Image(systemName: unlocked ? badge.icon : "lock.fill")
                                    .font(.title2)
                                    .foregroundStyle(unlocked ? badge.color : AresPalette.tertiaryLabel)
                            }
                            Text(AresL10n.tr(badge.title))
                                .font(.caption.weight(.semibold))
                                .multilineTextAlignment(.center)
                            Text(AresL10n.tr(badge.detail))
                                .font(.caption2)
                                .foregroundStyle(AresPalette.secondaryLabel)
                                .multilineTextAlignment(.center)
                                .lineLimit(3)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .opacity(unlocked ? 1 : 0.7)
                        .accessibilityElement(children: .combine)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("How to earn XP")
                        .font(.headline)
                    Text("Approved achievement +\(AresXP.perAchievement) · Bronze +\(AresXP.bronzeBonus) · Silver +\(AresXP.silverBonus) · Gold +\(AresXP.goldBonus) · Each vote +\(AresXP.perVote) · Monthly win +\(AresXP.monthlyWin)")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
            }
            .padding()
        }
        .background(AresPalette.background.ignoresSafeArea())
        .navigationTitle(isMe ? "My badges" : "Badges")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Badge unlock celebration

/// Remembers which badges the member has already seen, per account.
enum BadgeUnlockTracker {
    private static func key(_ uid: String) -> String { "ares.badges.seen.\(uid)" }

    /// Returns badges that are new since the last check and marks them as seen.
    static func newBadges(_ badges: Set<AchievementBadgeKind>, uid: String) -> [AchievementBadgeKind] {
        let seen = Set(UserDefaults.standard.stringArray(forKey: key(uid)) ?? [])
        let fresh = badges.filter { !seen.contains($0.rawValue) }
        UserDefaults.standard.set(Array(seen.union(badges.map(\.rawValue))), forKey: key(uid))
        return AchievementBadgeKind.allCases.filter { fresh.contains($0) }
    }
}

struct BadgeUnlockOverlay: View {
    let badges: [AchievementBadgeKind]
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        if let badge = badges.first {
            ZStack {
                Color.black.opacity(0.6)
                    .ignoresSafeArea()
                    .onTapGesture(perform: onDismiss)

                if !reduceMotion {
                    ConfettiView()
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(badge.color.opacity(0.25))
                            .frame(width: 130, height: 130)
                        Image(systemName: badge.icon)
                            .font(.system(size: 58, weight: .bold))
                            .foregroundStyle(badge.color)
                    }
                    .scaleEffect(appeared ? 1 : 0.3)
                    .rotationEffect(.degrees(appeared || reduceMotion ? 0 : -30))

                    Text("Badge unlocked!")
                        .font(.title2.bold())
                    Text(AresL10n.tr(badge.title))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(badge.color)
                    Text(AresL10n.tr(badge.detail))
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.secondaryLabel)
                        .multilineTextAlignment(.center)
                    if badges.count > 1 {
                        Text("+\(badges.count - 1) more")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                    Button("Continue", action: onDismiss)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .padding(.top, 4)
                }
                .padding(28)
                .frame(maxWidth: 320)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .padding()
            }
            .sensoryFeedback(.success, trigger: appeared)
            .onAppear {
                withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.55)) {
                    appeared = true
                }
            }
            .accessibilityAddTraits(.isModal)
        }
    }
}

/// Simple falling confetti, drawn with SwiftUI shapes.
struct ConfettiView: View {
    private struct Piece: Identifiable {
        let id = UUID()
        let x: CGFloat
        let delay: Double
        let duration: Double
        let size: CGFloat
        let color: Color
        let spin: Double
    }

    @State private var fall = false
    private let pieces: [Piece] = (0..<70).map { _ in
        Piece(
            x: .random(in: 0...1),
            delay: .random(in: 0...0.6),
            duration: .random(in: 1.8...3.2),
            size: .random(in: 6...11),
            color: [Color.red, .orange, .yellow, .white, Color(red: 0.69, green: 0.20, blue: 0.12)].randomElement() ?? .red,
            spin: .random(in: 180...720)
        )
    }

    var body: some View {
        GeometryReader { geometry in
            ForEach(pieces) { piece in
                RoundedRectangle(cornerRadius: 2)
                    .fill(piece.color)
                    .frame(width: piece.size, height: piece.size * 1.6)
                    .rotationEffect(.degrees(fall ? piece.spin : 0))
                    .position(
                        x: piece.x * geometry.size.width,
                        y: fall ? geometry.size.height + 40 : -40
                    )
                    .animation(.easeIn(duration: piece.duration).delay(piece.delay), value: fall)
            }
        }
        .onAppear { fall = true }
    }
}

// MARK: - Share card

/// A styled image of an achievement to share on Instagram, WhatsApp and more.
struct AchievementShareCard: View {
    let entry: MonthlyAchievementEntry
    let votes: Int

    private var tierName: String? {
        switch entry.badgeTier ?? 0 {
        case 3: return "Gold"
        case 2: return "Silver"
        case 1: return "Bronze"
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(verbatim: "ARES")
                    .font(.system(size: 22, weight: .black, design: .rounded))
                    .tracking(4)
                Spacer()
                Text(verbatim: AresMonth.title(for: entry.monthKey))
                    .font(.footnote.weight(.semibold))
                    .opacity(0.85)
            }
            Spacer(minLength: 10)
            Text(verbatim: AresL10n.tr(entry.challengeTitle))
                .font(.title3.weight(.semibold))
                .opacity(0.9)
            Text(verbatim: "\(entry.metricValue.formatted(.number.precision(.fractionLength(0...2)))) \(AresL10n.tr(entry.metricUnit))")
                .font(.system(size: 56, weight: .heavy, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            HStack(spacing: 10) {
                if let tierName {
                    Label(AresL10n.tr(tierName), systemImage: "medal.fill")
                }
                Label("\(votes)", systemImage: "hand.thumbsup.fill")
            }
            .font(.subheadline.weight(.bold))
            Spacer(minLength: 10)
            HStack {
                Text(verbatim: entry.username)
                    .font(.headline)
                Spacer()
                Text(verbatim: "Verified on Ares")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.2), in: Capsule())
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(width: 360, height: 450)
        .background(
            LinearGradient(colors: [Color(red: 0.69, green: 0.20, blue: 0.12), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
    }
}

struct AchievementShareButton: View {
    let entry: MonthlyAchievementEntry
    let votes: Int
    @State private var image: Image?

    private var shareTitle: String { "\(entry.username) · Ares" }

    var body: some View {
        Group {
            if let image {
                ShareLink(
                    item: image,
                    preview: SharePreview(shareTitle, image: image)
                ) {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(AresPalette.accent)
                }
                .accessibilityLabel("Share achievement")
            } else {
                ProgressView()
            }
        }
        .task(id: entry.id) {
            let renderer = ImageRenderer(content: AchievementShareCard(entry: entry, votes: votes))
            renderer.scale = 3
            if let uiImage = renderer.uiImage {
                image = Image(uiImage: uiImage)
            }
        }
    }
}

// MARK: - AI monthly recap ("Wrapped")

extension AresAchievementAI {
    /// A short, personal recap of the member's month.
    static func monthlyRecap(name: String, month: String, achievements: Int, votes: Int,
                             xpGained: Int, rank: Int?, best: String, level: String) async throws -> String {
        let prompt = """
        Write a short, upbeat monthly recap for a fitness app member. Use their numbers.
        Name: \(name)
        Month: \(month)
        Approved achievements: \(achievements)
        Votes received: \(votes)
        XP earned: \(xpGained)
        Best rank: \(rank.map { "#\($0)" } ?? "unranked")
        Best result: \(best)
        Current level: \(level)

        Reply in at most 3 short sentences: one highlight, one encouragement,
        and one concrete challenge to try next month. No emojis, no markdown.
        """
        return try await AresOpenRouter.chatCompletion(
            systemPrompt: "You are an encouraging, concise fitness coach.",
            userPrompt: prompt,
            maxTokens: 200,
            temperature: 0.6,
            timeout: 45,
            apiKey: AresSecrets.achievementsAIKey
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct MonthlyRecapView: View {
    let userID: String
    let name: String
    @ObservedObject var community: AchievementCommunityStore
    @Environment(\.dismiss) private var dismiss
    @State private var aiText = ""
    @State private var isLoadingAI = true

    /// Last month if it has entries, otherwise this month.
    private var monthKey: String {
        let last = AresMonth.key(offset: -1)
        return community.entries.contains { $0.userID == userID && $0.monthKey == last } ? last : MonthlyAchievementStore.currentMonthKey
    }
    private var monthEntries: [MonthlyAchievementEntry] {
        community.entries.filter { $0.userID == userID && $0.monthKey == monthKey }
    }
    private var votes: Int { monthEntries.reduce(0) { $0 + community.votes[$1.id, default: 0] } }
    private var xpGained: Int { monthEntries.reduce(0) { $0 + AresXP.xp(for: $1, votes: community.votes[$1.id, default: 0]) } }
    private var bestRank: Int? {
        community.ranking(for: monthKey).firstIndex { $0.userID == userID }.map { $0 + 1 }
    }
    private var bestEntry: MonthlyAchievementEntry? { monthEntries.max { $0.effectiveAIScore < $1.effectiveAIScore } }
    private var bestText: String {
        guard let bestEntry else { return AresL10n.tr("No achievements yet") }
        return "\(AresL10n.tr(bestEntry.challengeTitle)): \(bestEntry.metricValue.formatted(.number.precision(.fractionLength(0...2)))) \(AresL10n.tr(bestEntry.metricUnit))"
    }

    var body: some View {
        NavigationStack {
            TabView {
                recapPage(color: AresPalette.accent) {
                    Text("Your month")
                        .font(.title3.weight(.semibold))
                        .opacity(0.85)
                    Text(verbatim: AresMonth.title(for: monthKey))
                        .font(.system(size: 40, weight: .heavy, design: .rounded))
                    Text("Swipe to see your recap")
                        .font(.subheadline)
                        .opacity(0.8)
                }
                recapPage(color: .orange) {
                    bigNumber("\(monthEntries.count)", label: "Achievements")
                    bigNumber("\(votes)", label: "Votes received")
                    bigNumber("+\(xpGained)", label: "XP earned")
                }
                recapPage(color: Color(red: 0.45, green: 0.12, blue: 0.08)) {
                    Text("Best moment")
                        .font(.title3.weight(.semibold))
                        .opacity(0.85)
                    Text(verbatim: bestText)
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                    if let bestRank {
                        Text(verbatim: "#\(bestRank)")
                            .font(.system(size: 64, weight: .heavy, design: .rounded))
                        Text("Best rank this month")
                            .font(.subheadline)
                            .opacity(0.8)
                    }
                }
                recapPage(color: .black) {
                    Label("Your AI coach says", systemImage: "sparkles")
                        .font(.title3.weight(.semibold))
                    if isLoadingAI {
                        ProgressView().tint(.white)
                    } else {
                        Text(verbatim: aiText)
                            .font(.title3)
                            .multilineTextAlignment(.center)
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("Monthly recap")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await loadAIText() }
        }
    }

    private func recapPage<Content: View>(color: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 18) {
            content()
        }
        .foregroundStyle(.white)
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [color, color.opacity(0.7), .black], startPoint: .top, endPoint: .bottom))
    }

    private func bigNumber(_ value: String, label: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: value)
                .font(.system(size: 52, weight: .heavy, design: .rounded).monospacedDigit())
            Text(label)
                .font(.subheadline.weight(.semibold))
                .opacity(0.85)
        }
    }

    private func loadAIText() async {
        let level = community.progress(for: userID).level
        do {
            aiText = try await AresAchievementAI.monthlyRecap(
                name: name,
                month: AresMonth.title(for: monthKey),
                achievements: monthEntries.count,
                votes: votes,
                xpGained: xpGained,
                rank: bestRank,
                best: bestText,
                level: "\(level.number) (\(level.name))"
            )
        } catch {
            // Without the AI, show a simple local summary.
            aiText = monthEntries.isEmpty
                ? AresL10n.tr("Join a challenge this month and submit your first achievement.")
                : AresL10n.tr("Great work this month. Keep your streak going and aim for a Gold badge next month.")
        }
        isLoadingAI = false
    }
}
