import Foundation
import SwiftUI
import Combine
import UIKit
import UserNotifications
import FirebaseAuth
@preconcurrency import FirebaseFirestore

// Sprint 4 (Humood): Activity (new followers and votes on my achievements)
// with an unread badge on the bell, phone notifications for new followers,
// and "Suggested for you" on Home.

// MARK: - Model

struct AresActivityItem: Identifiable, Hashable {
    enum Kind: Hashable {
        case follow
        case vote(achievement: String)
    }

    let id: String
    let actorID: String
    let kind: Kind
    let date: Date
}

// MARK: - Store

@MainActor
final class AresActivityStore: ObservableObject {
    static let shared = AresActivityStore()

    @Published private(set) var items: [AresActivityItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var unreadCount = 0

    private var pollTask: Task<Void, Never>?
    private var notifier = AresActivityNotifier()

    private var uid: String? { Auth.auth().currentUser?.uid }
    private var notifiedKey: String { "ares.activity.notified.\(uid ?? "none")" }

    private var lastSeen: Date {
        get { AresSeenMarkers.shared.date(.activity) }
        set { AresSeenMarkers.shared.mark(.activity, newValue) }
    }

    private var lastNotified: Date {
        get { UserDefaults.standard.object(forKey: notifiedKey) as? Date ?? Date() }
        set { UserDefaults.standard.set(newValue, forKey: notifiedKey) }
    }

    func isUnread(_ item: AresActivityItem) -> Bool { item.date > lastSeen }

    /// Checks for new activity now and then every minute while the app is open.
    func startPolling() {
        guard pollTask == nil else { return }
        notifier.requestPermissionOnce()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func refresh() async {
        guard let uid else {
            items = []
            unreadCount = 0
            return
        }
        isLoading = true
        defer { isLoading = false }

        // What was already seen on the member's other devices.
        await AresSeenMarkers.shared.sync()
        guard self.uid == uid else { return }

        async let followers = AresSocialService.recentFollowers()
        async let votes = Self.votesOnMyAchievements(uid: uid)

        var all: [AresActivityItem] = await followers.map {
            AresActivityItem(id: "follow_\($0.id)", actorID: $0.id, kind: .follow, date: $0.date)
        }
        all += await votes
        all.sort { $0.date > $1.date }
        let newest = Array(all.prefix(60))
        if items != newest { items = newest }

        let profiles = await AresSocialService.profiles(for: Array(Set(items.map(\.actorID))))
        for profile in profiles where !profile.displayName.isEmpty {
            AresProfileCache.shared.store(profile)
        }

        let unread = items.filter { $0.date > lastSeen }.count
        if unreadCount != unread { unreadCount = unread }
        notifyNewFollowers()
    }

    /// Called when the Activity screen opens.
    func markAllSeen() {
        lastSeen = Date()
        unreadCount = 0
    }

    private func notifyNewFollowers() {
        // First run on this device: start from now, so old followers don't all notify at once.
        if UserDefaults.standard.object(forKey: notifiedKey) == nil {
            lastNotified = Date()
            return
        }
        // Nothing the member already saw, here or on another device.
        let since = max(lastNotified, lastSeen)
        let fresh = items.filter { $0.kind == .follow && $0.date > since }
        guard let newest = fresh.first?.date else { return }
        lastNotified = newest
        let names = fresh.compactMap { AresProfileCache.shared.profile($0.actorID)?.displayName }
        notifier.notifyFollowers(names: names, count: fresh.count)
    }

    /// Votes on the signed-in member's achievements.
    private static func votesOnMyAchievements(uid: String) async -> [AresActivityItem] {
        let db = Firestore.firestore()
        guard let entries = try? await db.collection("monthlyAchievementEntries")
            .whereField("userId", isEqualTo: uid)
            .getDocuments() else { return [] }

        var titles: [String: String] = [:]
        for document in entries.documents {
            titles[document.documentID] = document.data()["challengeTitle"] as? String ?? ""
        }
        let ids = Array(titles.keys)
        var result: [AresActivityItem] = []
        var start = 0
        while start < ids.count {
            let chunk = Array(ids[start..<min(start + 30, ids.count)])
            start += 30
            guard let votes = try? await db.collection("monthlyAchievementVotes")
                .whereField("entryId", in: chunk)
                .getDocuments() else { continue }
            for vote in votes.documents {
                let data = vote.data()
                guard let voter = data["voterId"] as? String, voter != uid,
                      let entry = data["entryId"] as? String else { continue }
                let date = (data["createdAt"] as? Timestamp)?.dateValue() ?? Date.distantPast
                result.append(AresActivityItem(id: "vote_\(vote.documentID)", actorID: voter,
                                               kind: .vote(achievement: titles[entry] ?? ""), date: date))
            }
        }
        return result
    }
}

// MARK: - Phone notifications

/// Shows "X started following you" as a phone notification, also while the app is open.
final class AresActivityNotifier: NSObject, UNUserNotificationCenterDelegate {
    private static let askedKey = "ares.activity.notificationsAsked"

    func requestPermissionOnce() {
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil { center.delegate = self }
        guard !UserDefaults.standard.bool(forKey: Self.askedKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func notifyFollowers(names: [String], count: Int) {
        // Community notifications already include new followers when they are on.
        guard count > 0, !AresCommunityNotifier.shared.isEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = AresL10n.tr("New follower")
        if count == 1, let name = names.first {
            content.body = String(format: AresL10n.tr("%@ started following you."), name)
        } else {
            content.body = String(format: AresL10n.tr("%lld people started following you."), count)
        }
        content.sound = .default
        let request = UNNotificationRequest(identifier: "ares.follow.\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}

// MARK: - Bell button (top right of every tab)

struct AresActivityBell: View {
    let expandedHitTarget: Bool
    @ObservedObject private var store = AresActivityStore.shared
    @State private var showingActivity = false

    init(expandedHitTarget: Bool = false) {
        self.expandedHitTarget = expandedHitTarget
    }

    var body: some View {
        Button {
            showingActivity = true
        } label: {
            if expandedHitTarget {
                bellIcon.aresIPadToolbarHitTarget()
            } else {
                bellIcon
            }
        }
        .accessibilityLabel(Text("Activity"))
        .accessibilityValue(Text(verbatim: store.unreadCount > 0 ? "\(store.unreadCount)" : ""))
        .task { store.startPolling() }
        .sheet(isPresented: $showingActivity) {
            AresActivityView()
        }
    }

    private var bellIcon: some View {
        Image(systemName: store.unreadCount > 0 ? "bell.badge" : "bell")
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(AresPalette.accent)
            .overlay(alignment: .topTrailing) {
                if store.unreadCount > 0 {
                    Text(verbatim: store.unreadCount > 9 ? "9+" : "\(store.unreadCount)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(AresPalette.destructive, in: Capsule())
                        .offset(x: 9, y: -8)
                }
            }
    }
}

// MARK: - Activity screen

struct AresActivityView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = AresActivityStore.shared
    @ObservedObject private var cache = AresProfileCache.shared
    @State private var unreadIDs: Set<String> = []

    private var today: [AresActivityItem] {
        store.items.filter { Calendar.current.isDateInToday($0.date) }
    }

    private var earlier: [AresActivityItem] {
        store.items.filter { !Calendar.current.isDateInToday($0.date) }
    }

    var body: some View {
        NavigationStack {
            List {
                if store.items.isEmpty {
                    if store.isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        ContentUnavailableView(
                            "No activity yet",
                            systemImage: "bell",
                            description: Text("New followers and votes on your achievements show up here.")
                        )
                    }
                } else {
                    if !today.isEmpty {
                        Section("Today") { ForEach(today) { row($0) } }
                    }
                    if !earlier.isEmpty {
                        Section("Earlier") { ForEach(earlier) { row($0) } }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(AresPalette.background)
            .navigationTitle("Activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await store.refresh() }
            .task {
                await store.refresh()
                unreadIDs = Set(store.items.filter { store.isUnread($0) }.map(\.id))
                store.markAllSeen()
            }
        }
        .tint(AresPalette.accent)
    }

    @ViewBuilder
    private func row(_ item: AresActivityItem) -> some View {
        let name = cache.profile(item.actorID)?.displayName ?? AresL10n.tr("Ares member")
        HStack(spacing: 12) {
            NavigationLink {
                AresMemberProfileDestination(userID: item.actorID, name: name)
            } label: {
                HStack(spacing: 12) {
                    AresProfilePhoto(userID: item.actorID, name: name, size: 44)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: icon(for: item))
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(AresPalette.accent, in: Circle())
                                .overlay(Circle().stroke(AresPalette.card, lineWidth: 2))
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        (Text(verbatim: name).bold() + Text(verbatim: " ") + Text(message(for: item)))
                            .font(.subheadline)
                            .foregroundStyle(AresPalette.label)
                            .fixedSize(horizontal: false, vertical: true)
                        if item.date > Date.distantPast {
                            Text(item.date, format: .relative(presentation: .named))
                                .font(.caption)
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                    }
                }
            }
            Spacer(minLength: 6)
            if item.kind == .follow {
                AresFollowButton(userID: item.actorID)
                    .controlSize(.small)
            }
            if unreadIDs.contains(item.id) {
                Circle()
                    .fill(AresPalette.accent)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel(Text("New"))
            }
        }
    }

    private func icon(for item: AresActivityItem) -> String {
        switch item.kind {
        case .follow: return "person.fill.badge.plus"
        case .vote: return "hand.thumbsup.fill"
        }
    }

    private func message(for item: AresActivityItem) -> String {
        switch item.kind {
        case .follow:
            return AresL10n.tr("started following you.")
        case .vote(let achievement):
            if achievement.isEmpty { return AresL10n.tr("voted for your achievement.") }
            return String(format: AresL10n.tr("voted for your achievement \"%@\"."), AresL10n.tr(achievement))
        }
    }
}

// MARK: - Suggested for you (Home)

struct AresSuggestedPeopleRow: View {
    @State private var people: [AresPublicProfile] = []
    @State private var loaded = false

    var body: some View {
        if !people.isEmpty || !loaded {
            VStack(alignment: .leading, spacing: 10) {
                Text("Suggested for you")
                    .font(.title3.bold())
                    .foregroundStyle(AresPalette.label)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(people) { person in
                            card(person)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollClipDisabled()
            }
            .task {
                guard !loaded else { return }
                let found = await AresSocialService.suggestions()
                for person in found { AresProfileCache.shared.store(person) }
                people = found
                loaded = true
            }
        }
    }

    private func card(_ person: AresPublicProfile) -> some View {
        VStack(spacing: 8) {
            NavigationLink {
                AresMemberProfileDestination(userID: person.id, name: person.displayName)
            } label: {
                VStack(spacing: 6) {
                    AresProfilePhoto(userID: person.id, name: person.displayName, size: 60)
                    Text(verbatim: person.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AresPalette.label)
                        .lineLimit(1)
                    Text(verbatim: person.handle.isEmpty ? " " : person.handle)
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            AresFollowButton(userID: person.id)
                .controlSize(.small)
        }
        .frame(width: 132)
        .padding(.vertical, 14)
        .padding(.horizontal, 8)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
