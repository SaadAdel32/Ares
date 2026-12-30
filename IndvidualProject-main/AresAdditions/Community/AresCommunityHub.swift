import SwiftUI
import Combine
import FirebaseAuth
@preconcurrency import FirebaseFirestore
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers
import UIKit
import UserNotifications
import BackgroundTasks

// MARK: - Ares Community / Challenges / Achievements
// This implementation uses the original project's existing Firebase models and services.
// It deliberately does not import FirebaseStorage or change the app's package dependencies.

private enum AresStyle {
    static let accent = AresPalette.accent
    static let background = AresPalette.background
    static let card = AresPalette.card
}

struct AresCommunityHubView: View {
    @EnvironmentObject var bridge: FirebaseAccountBridge
    @State private var currentUserID = Auth.auth().currentUser?.uid
    @State private var authListener: AuthStateDidChangeListenerHandle?

    var body: some View {
        NavigationStack {
            Group {
                if currentUserID == nil {
                    CloudAccountStatusView(bridge: bridge)
                        .aresGlobalNavigationControls()
                } else {
                    // Adds the shared More and Profile controls itself, plus Create Post.
                    CommunityHomeView()
                }
            }
            .navigationTitle("Community")
        }
        // Same order as the other tabs (Home, Meals) so the toolbar resolves the same colours.
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .onAppear {
            guard authListener == nil else { return }
            authListener = Auth.auth().addStateDidChangeListener { _, user in
                DispatchQueue.main.async { currentUserID = user?.uid }
            }
        }
        .onDisappear {
            if let authListener {
                Auth.auth().removeStateDidChangeListener(authListener)
                self.authListener = nil
            }
        }
    }
}

// MARK: - Shared UI

private struct AresCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            content
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(AresPalette.label)
        .background(AresStyle.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct CommunityPostImage: View {
    let imageValue: String?
    var maxHeight: CGFloat = 240

    var body: some View {
        Group {
            if let imageValue, imageValue.hasPrefix("data:image/jpeg;base64,") {
                CommunityInlineImage(value: imageValue)
            } else if let imageValue, let url = AresCloudinary.displayURL(for: imageValue, width: 600) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit()
                    case .failure:
                        Image(systemName: "photo")
                            .font(.largeTitle)
                            .foregroundStyle(AresPalette.label)
                            .frame(maxWidth: .infinity, minHeight: 100)
                    default:
                        ProgressView().frame(maxWidth: .infinity, minHeight: 100)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: maxHeight)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// A photo saved inside the post itself (posts from before Cloudinary).
private struct CommunityInlineImage: View {
    let value: String
    @State private var loaded: UIImage?

    var body: some View {
        Group {
            if let image = loaded ?? AresImageDecoder.cached(value) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                AresPalette.fill.frame(maxWidth: .infinity, minHeight: 100)
            }
        }
        .task(id: value) { loaded = await AresImageDecoder.decode(value) }
    }
}

/// A post's photos: one on its own, or several side by side to swipe through.
private struct CommunityPostPhotos: View {
    let post: CommunityPostModel
    var maxHeight: CGFloat = 240
    /// The photo on screen, for the dots.
    @State private var current: Int?

    var body: some View {
        let photos = post.photos
        if photos.count > 1 {
            VStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(photos.indices, id: \.self) { index in
                            CommunityPostImage(imageValue: photos[index], maxHeight: maxHeight)
                                .containerRelativeFrame(.horizontal)
                                .accessibilityLabel(String(format: AresL10n.tr("Photo %@ of %@"),
                                                           (index + 1).formatted(), photos.count.formatted()))
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $current)
                .frame(height: maxHeight)

                CommunityPhotoDots(count: photos.count, current: current ?? 0)
            }
        } else if let photo = photos.first {
            CommunityPostImage(imageValue: photo, maxHeight: maxHeight)
        }
    }
}

/// One dot for each photo; the photo on screen has the accent colour.
private struct CommunityPhotoDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(index == current ? AresPalette.accent : AresPalette.tertiaryLabel)
                    .frame(width: 7, height: 7)
                    .scaleEffect(index == current ? 1 : 0.8)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.2), value: current)
        // Each photo already says "Photo 2 of 4" to VoiceOver.
        .accessibilityHidden(true)
    }
}

// MARK: - Community data and actions

private struct CommunityComment: Identifiable {
    let id: String
    let userID: String
    let author: String
    let body: String
    let parentID: String?
    let createdAt: Date
}

/// A pending invitation to join a fitness group (Sprint 3).
private struct GroupInvite: Identifiable, Equatable {
    let id: String
    let groupID: String
    let groupName: String
    let fromID: String
    let fromName: String
    let createdAt: Date
}

/// A member of a fitness group, for the owner's member list.
private struct GroupMember: Identifiable, Equatable {
    let id: String
    let name: String
    let joinedAt: Date?
}

/// A person banned from a fitness group.
private struct GroupBan: Identifiable, Equatable {
    let id: String
    let name: String
    let bannedAt: Date?
}

/// A member this person blocked (Sprint 4).
private struct BlockedMember: Identifiable, Equatable {
    let id: String
    let name: String
}

/// One row in the Activity list (Sprint 4). Likes, comments, replies and
/// mentions are saved in users/{uid}/activity; followers come from `follows`
/// and invites from `groupInvites`, so nothing is stored twice.
private struct CommunityActivity: Identifiable, Equatable {
    enum Kind: String {
        case like, comment, reply, mention, follow, invite
    }

    let id: String
    let kind: Kind
    let fromID: String
    let fromName: String
    var postID: String? = nil
    /// Start of the comment or post, or the group's name for an invite.
    var detail: String = ""
    let createdAt: Date

    var text: String {
        switch kind {
        case .like: return String(format: AresL10n.tr("%@ liked your post"), fromName)
        case .comment: return String(format: AresL10n.tr("%@ commented on your post"), fromName)
        case .reply: return String(format: AresL10n.tr("%@ replied to your comment"), fromName)
        case .mention: return String(format: AresL10n.tr("%@ mentioned you"), fromName)
        case .follow: return String(format: AresL10n.tr("%@ started following you"), fromName)
        case .invite: return String(format: AresL10n.tr("%@ invited you to %@"), fromName, detail)
        }
    }
}

extension CommunityActivity {
    /// A row saved in users/{uid}/activity.
    init?(saved document: DocumentSnapshot) {
        guard let data = document.data(),
              let kind = (data["kind"] as? String).flatMap({ Kind(rawValue: $0) }),
              let fromID = data["fromUid"] as? String else { return nil }
        self.init(
            id: document.documentID,
            kind: kind,
            fromID: fromID,
            fromName: data["fromName"] as? String ?? "Ares Member",
            postID: data["postId"] as? String,
            detail: data["detail"] as? String ?? "",
            createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date()
        )
    }
}

/// The parts of a post its author can change.
private struct PostEdit {
    let content: String
    let type: String
    let editedAt: Date
}

/// Votes on one poll, and the option this member chose.
private struct PollResult: Equatable {
    var counts: [Int]
    var myChoice: Int?
    var total: Int { counts.reduce(0, +) }
}

/// A member opened from an @mention.
private struct MentionedMember: Identifiable, Hashable {
    let id: String
    let name: String
}

private enum InviteResult: Equatable {
    case sent(String)
    case failed(String)
}

@MainActor
private final class CommunityStore: ObservableObject {
    @Published var posts: [CommunityPostModel] = []
    @Published var savedPosts: [CommunityPostModel] = []
    /// Every group document, public and private (Sprint 3).
    @Published var allGroups: [GroupModel] = []
    /// Groups shown in the app: public groups, plus private ones the member belongs to.
    var groups: [GroupModel] {
        allGroups.filter { $0.isPublic || joinedGroupIDs.contains($0.id ?? "") }
    }
    /// Pending invitations to join a group (Sprint 3).
    @Published var invites: [GroupInvite] = []
    @Published var likedPostIDs: Set<String> = []
    @Published var savedPostIDs: Set<String> = []
    /// Posts this member reported in this session (shown as "Reported").
    @Published var reportedPostIDs: Set<String> = []
    @Published var joinedGroupIDs: Set<String> = []
    @Published var likeCounts: [String: Int] = [:]
    @Published var isLoading = false
    @Published var isLoadingSavedPosts = false
    @Published var message: String?

    // Sprint 4
    /// Posts by the members this person follows (the Following pill).
    @Published var followingPosts: [CommunityPostModel] = []
    @Published var isLoadingFollowing = false
    /// Recent posts that Search looks through.
    @Published var searchPool: [CommunityPostModel] = []
    @Published var isLoadingSearch = false
    @Published var blockedMembers: [BlockedMember] = []
    @Published var pollResults: [String: PollResult] = [:]
    @Published private var savedActivity: [CommunityActivity] = []
    @Published private var newFollowers: [CommunityActivity] = []
    @Published private(set) var activitySeenAt = Date.distantPast
    /// Edits and deletions made on this device, applied to every loaded list.
    @Published fileprivate var edits: [String: PostEdit] = [:]
    @Published fileprivate(set) var deletedPostIDs: Set<String> = []
    /// Comments ("post/comment") and members reported in this session.
    @Published fileprivate(set) var reportedIDs: Set<String> = []
    /// The most liked posts of the last 7 days.
    @Published fileprivate(set) var trendingPosts: [CommunityPostModel] = []

    private let db = Firestore.firestore()

    /// One listener per group on this member's own member document, so joining,
    /// being removed or being banned shows up straight away.
    nonisolated(unsafe) private var membershipListeners: [String: ListenerRegistration] = [:]
    private var membershipUserID: String?
    /// People offered for a mention, by group ID ("" outside private groups).
    private var mentionPools: [String: [AresPublicProfile]] = [:]

    deinit {
        for listener in membershipListeners.values { listener.remove() }
    }

    var userID: String? { Auth.auth().currentUser?.uid }
    var displayName: String { Auth.auth().currentUser?.displayName ?? "Ares Member" }

    /// Latest known like count (server value after a like/unlike, otherwise the loaded post value).
    func likes(for post: CommunityPostModel) -> Int {
        guard let id = post.id, let value = likeCounts[id] else { return post.likesCount }
        return value
    }

    /// Loads the signed-in user's saved-post references, then fetches the original posts.
    /// Deleted or no-longer-readable posts are skipped without hiding the remaining saves.
    func loadSavedPosts() {
        guard !isLoadingSavedPosts else { return }
        isLoadingSavedPosts = true
        Task { await refreshSavedPosts() }
    }

    func refreshSavedPosts() async {
        guard let userID else {
            savedPosts = []
            savedPostIDs = []
            isLoadingSavedPosts = false
            message = "Sign in to view your saved posts."
            return
        }

        isLoadingSavedPosts = true
        defer { isLoadingSavedPosts = false }

        do {
            let savedSnapshot = try await db.collection("users").document(userID)
                .collection("savedPosts")
                .order(by: "savedAt", descending: true)
                .limit(to: 100)
                .getDocuments()

            var loadedPosts: [CommunityPostModel] = []

            for savedDocument in savedSnapshot.documents {
                let postID = savedDocument.documentID
                do {
                    let postSnapshot = try await db.collection("communityPosts")
                        .document(postID)
                        .getDocument()
                    guard postSnapshot.exists else {
                        // The post was deleted: drop the bookmark so the Saved
                        // count matches what the Saved screen shows.
                        try? await savedDocument.reference.delete()
                        continue
                    }
                    guard let post = try? postSnapshot.data(as: CommunityPostModel.self) else {
                        continue
                    }
                    loadedPosts.append(post)
                } catch {
                    // A removed or inaccessible post should not block other saved posts.
                    continue
                }
            }

            savedPosts = loadedPosts
            savedPostIDs = Set(loadedPosts.compactMap(\.id))
        } catch {
            message = "Could not load saved posts: \(error.localizedDescription)"
        }
    }

    /// Increases with every feed request, so a slow older answer (for example
    /// after switching quickly between time filters) never replaces a newer one.
    private var feedRequest = 0

    /// The feed order chosen in the sort menu; kept so a reload after posting
    /// uses the same order.
    private(set) var feedSort: FeedSort = .newest

    /// Loads the feed, including posts shared to fitness groups (the view hides
    /// posts from private groups the member hasn't joined). `sort` changes the
    /// order or limits the feed to this week, month or year; nil keeps the
    /// current choice.
    func load(sort: FeedSort? = nil) {
        if let sort { feedSort = sort }
        let sort = feedSort
        isLoading = true
        likeCounts = [:]
        mentionPools = [:]
        Task {
            await AresStaffSession.shared.loadBadges()
            await loadTrending()
            await refreshSharedSteps()
        }
        feedRequest += 1
        let request = feedRequest

        var query: Query = db.collection("communityPosts")
        switch sort {
        case .newest:
            query = query.order(by: "createdAt", descending: true).limit(to: 60)
        case .oldest:
            query = query.order(by: "createdAt", descending: false).limit(to: 60)
        case .top:
            query = query.order(by: "likesCount", descending: true).limit(to: 60)
        case .thisWeek, .thisMonth, .thisYear:
            query = query
                .whereField("createdAt", isGreaterThanOrEqualTo: Timestamp(date: sort.since ?? Date()))
                .order(by: "createdAt", descending: true)
                .limit(to: 100)
        }

        let feedQuery = query
        Task {
            // Blocked members first, so their posts never appear for a moment.
            await loadBlockedMembers()
            guard request == feedRequest else { return }
            do {
                let snapshot = try await feedQuery.getDocuments()
                guard request == feedRequest else { return }
                posts = snapshot.documents.compactMap { try? $0.data(as: CommunityPostModel.self) }
                isLoading = false
                loadLikes(for: posts)
            } catch {
                guard request == feedRequest else { return }
                isLoading = false
                message = error.localizedDescription
            }
        }

        // Same list as the Saved screen, so the Saved count always matches it.
        if userID != nil { loadSavedPosts() }

        GroupService.shared.getGroups { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let groups):
                    self?.allGroups = groups.sorted {
                        $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                    }
                    self?.groupsLoaded = true
                    self?.loadGroupMemberships()
                    self?.loadInvites()
                case .failure(let error):
                    self?.message = error.localizedDescription
                }
            }
        }
    }

    /// True once the group list has loaded at least once.
    private var groupsLoaded = false

    /// The group a post was shared to, if it is still known.
    func group(for post: CommunityPostModel) -> GroupModel? {
        guard let groupID = post.groupId else { return nil }
        return allGroups.first { $0.id == groupID }
    }

    /// Feed visibility: posts outside groups, posts in public groups, and posts
    /// in private groups the member belongs to. Posts from deleted groups and
    /// from members this person blocked are hidden.
    func isVisibleInFeed(_ post: CommunityPostModel) -> Bool {
        guard !isBlocked(post.userId) else { return false }
        guard let groupID = post.groupId else { return true }
        guard let group = self.group(for: post) else { return false }
        return group.isPublic || joinedGroupIDs.contains(groupID)
    }

    /// Checks which of these posts the member already liked.
    private func loadLikes(for posts: [CommunityPostModel]) {
        guard let userID else {
            likedPostIDs = []
            savedPostIDs = []
            return
        }

        // Checked together and applied once, so the feed redraws once and not
        // once for every post.
        let postIDs = posts.compactMap(\.id)
        let before = likedPostIDs
        Task {
            var checked = Set<String>()
            var liked = Set<String>()
            await withTaskGroup(of: Optional<(id: String, isLiked: Bool)>.self) { tasks in
                for postID in postIDs {
                    tasks.addTask { await Self.likeState(of: postID, userID: userID) }
                }
                for await state in tasks {
                    guard let state else { continue }
                    checked.insert(state.id)
                    if state.isLiked { liked.insert(state.id) }
                }
            }
            guard self.userID == userID else { return }
            // Posts liked or unliked in the meantime keep what the member chose.
            let changed = before.symmetricDifference(likedPostIDs)
            let updated = likedPostIDs
                .subtracting(checked.subtracting(changed))
                .union(liked.subtracting(changed))
            if updated != likedPostIDs { likedPostIDs = updated }
        }
    }

    private static func likeState(of postID: String, userID: String) async -> (id: String, isLiked: Bool)? {
        guard let snapshot = try? await Firestore.firestore().collection("communityPosts").document(postID)
            .collection("likes").document(userID).getDocument() else { return nil }
        return (id: postID, isLiked: snapshot.exists)
    }

    private func loadGroupMemberships() {
        if membershipUserID != userID {
            for listener in membershipListeners.values { listener.remove() }
            membershipListeners = [:]
            joinedGroupIDs = []
            membershipUserID = userID
        }
        guard let userID else { return }

        let groupIDs = Set(allGroups.compactMap(\.id))
        joinedGroupIDs.formIntersection(groupIDs)
        for groupID in membershipListeners.keys where !groupIDs.contains(groupID) {
            membershipListeners.removeValue(forKey: groupID)?.remove()
        }
        for groupID in groupIDs where membershipListeners[groupID] == nil {
            membershipListeners[groupID] = db.collection("groups").document(groupID)
                .collection("members").document(userID)
                .addSnapshotListener { [weak self] snapshot, error in
                    let isMember = snapshot?.exists == true
                    let isFromCache = snapshot?.metadata.isFromCache ?? true
                    let failed = error != nil
                    DispatchQueue.main.async {
                        guard let self, self.membershipUserID == userID else { return }
                        if failed {
                            // Tried again on the next load.
                            self.membershipListeners.removeValue(forKey: groupID)?.remove()
                        } else if isMember {
                            if !self.joinedGroupIDs.contains(groupID) { self.joinedGroupIDs.insert(groupID) }
                        } else if !isFromCache, self.joinedGroupIDs.contains(groupID) {
                            self.joinedGroupIDs.remove(groupID)
                        }
                    }
                }
        }
    }

    func publish(text: String, groupID: String?, category: String, photos: [Data], video: PickedPostVideo? = nil, pollOptions: [String] = [], healthStats: CommunityHealthStats? = nil, workout: CommunityWorkout? = nil, completion: @escaping (Bool) -> Void) {
        guard let userID else {
            message = "Sign in to publish a post."
            completion(false)
            return
        }

        if AresStaffSession.shared.isSuspended {
            message = "Your account is suspended from posting."
            completion(false)
            return
        }

        if let groupID, !joinedGroupIDs.contains(groupID) {
            message = "Join the selected fitness group before posting to it."
            completion(false)
            return
        }

        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty, cleanText.count <= 500 else {
            message = "Post text must contain between 1 and 500 characters."
            completion(false)
            return
        }

        if video != nil, !AresCloudinary.isConfigured {
            message = "Video posts need Cloudinary to be set up."
            completion(false)
            return
        }

        if !AresCloudinary.isConfigured, let photo = photos.first, photo.count > 430_000 {
            message = "The selected photo is too large. Choose a smaller image."
            completion(false)
            return
        }

        // Sprint 3: photos and videos go to Cloudinary first; Firestore keeps only the link.
        Task {
            var imageValues: [String] = []
            var videoValue: String?
            do {
                if AresCloudinary.isConfigured {
                    for photo in photos.prefix(4) {
                        imageValues.append(try await AresCloudinary.upload(
                            data: photo,
                            fileName: "post.jpg",
                            mimeType: "image/jpeg",
                            type: .image,
                            folder: "ares/community"
                        ).absoluteString)
                    }
                } else if let photo = photos.first {
                    // Not set up yet: keep the old inline photo so posting still works.
                    imageValues = ["data:image/jpeg;base64," + photo.base64EncodedString()]
                }
                if let video {
                    defer { try? FileManager.default.removeItem(at: video.url) }
                    videoValue = try await AresCloudinary.upload(
                        fileURL: video.url,
                        mimeType: video.mimeType,
                        type: .video,
                        folder: "ares/community"
                    ).absoluteString
                }
            } catch {
                message = "Could not upload the media: \(error.localizedDescription)"
                completion(false)
                return
            }

            // Counting today, because this post is about to be published.
            let streak = await postingStreak(of: userID)

            writePost(
                userID: userID,
                text: cleanText,
                groupID: groupID,
                category: category,
                imageValues: imageValues,
                videoValue: videoValue,
                pollOptions: pollOptions,
                healthStats: healthStats,
                workout: workout,
                streak: streak,
                completion: completion
            )
        }
    }

    /// This member's posting streak including today. 1 when it can't be read.
    private func postingStreak(of userID: String) async -> Int {
        guard let snapshot = try? await db.collection("communityPosts")
            .whereField("userId", isEqualTo: userID).getDocuments() else { return 1 }
        let dates = snapshot.documents.compactMap { ($0.data()["createdAt"] as? Timestamp)?.dateValue() }
        return min(CommunityStreak.days(of: dates + [Date()]), 3650)
    }

    private func writePost(
        userID: String,
        text cleanText: String,
        groupID: String?,
        category: String,
        imageValues: [String],
        videoValue: String?,
        pollOptions: [String],
        healthStats: CommunityHealthStats?,
        workout: CommunityWorkout?,
        streak: Int,
        completion: @escaping (Bool) -> Void
    ) {
        // Create the full post in one Firestore write. This avoids the old
        // create-then-update sequence, which could fail on the metadata update
        // even after the post document had already been created.
        var postData: [String: Any] = [
            "userId": userID,
            "username": displayName,
            "authorDisplayName": displayName,
            "type": category,
            "title": category,
            "content": cleanText,
            "likesCount": 0,
            "commentsCount": 0,
            "audience": groupID == nil ? "public" : "group",
            "createdAt": FieldValue.serverTimestamp()
        ]
        if let first = imageValues.first { postData["imageURL"] = first }
        if imageValues.count > 1 { postData["imageURLs"] = imageValues }
        if let videoValue { postData["videoURL"] = videoValue }
        if let groupID { postData["groupId"] = groupID }
        if !pollOptions.isEmpty { postData["poll"] = ["options": pollOptions] }
        if streak > 1 { postData["streak"] = streak }
        if let workout {
            postData["workout"] = ["title": workout.title, "days": workout.days,
                                   "exercises": workout.exercises, "data": workout.data] as [String: Any]
        }
        if let healthStats {
            do {
                postData["healthStats"] = try Firestore.Encoder().encode(healthStats)
            } catch {
                message = "Could not publish post: \(error.localizedDescription)"
                completion(false)
                return
            }
        }

        let reference = db.collection("communityPosts").document()
        let postID = reference.documentID
        reference.setData(postData) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    if groupID != nil, (error as NSError).code == FirestoreErrorCode.permissionDenied.rawValue {
                        self.message = "You can't post to this group because you're not a member of it."
                    } else {
                        self.message = "Could not publish post: \(error.localizedDescription)"
                    }
                    completion(false)
                } else {
                    self.load()
                    self.recordMentions(in: cleanText, postID: postID, commentID: nil, groupID: groupID, alreadyTold: [])
                    completion(true)
                }
            }
        }
    }

    func toggleLike(_ post: CommunityPostModel) {
        guard let userID, let postID = post.id else {
            message = "Sign in to like posts."
            return
        }

        let postRef = db.collection("communityPosts").document(postID)
        let likeRef = postRef.collection("likes").document(userID)

        db.runTransaction({ transaction, errorPointer -> Any? in
            do {
                let likeSnapshot = try transaction.getDocument(likeRef)
                let postSnapshot = try transaction.getDocument(postRef)
                let currentCount = postSnapshot.data()?["likesCount"] as? Int ?? 0
                let newCount: Int

                if likeSnapshot.exists {
                    newCount = max(0, currentCount - 1)
                    transaction.deleteDocument(likeRef)
                    transaction.updateData(["likesCount": newCount], forDocument: postRef)
                } else {
                    newCount = currentCount + 1
                    transaction.setData(["userId": userID, "createdAt": FieldValue.serverTimestamp()], forDocument: likeRef)
                    transaction.updateData(["likesCount": newCount], forDocument: postRef)
                }
                return newCount
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }, completion: { [weak self] result, error in
            DispatchQueue.main.async {
                if let error {
                    self?.message = error.localizedDescription
                } else {
                    let isNowLiked = self?.likedPostIDs.contains(postID) == false
                    if isNowLiked {
                        self?.likedPostIDs.insert(postID)
                    } else {
                        self?.likedPostIDs.remove(postID)
                    }
                    self?.recordLike(isNowLiked, on: post, postID: postID)
                    if let count = result as? Int {
                        self?.likeCounts[postID] = count
                    }
                }
            }
        })
    }

    func toggleSaved(_ post: CommunityPostModel) {
        guard let userID, let postID = post.id else {
            message = "Sign in to save posts."
            return
        }

        let reference = db.collection("users").document(userID)
            .collection("savedPosts").document(postID)

        if savedPostIDs.contains(postID) {
            reference.delete { [weak self] error in
                DispatchQueue.main.async {
                    if let error {
                        self?.message = error.localizedDescription
                    } else {
                        self?.savedPostIDs.remove(postID)
                        self?.savedPosts.removeAll { $0.id == postID }
                    }
                }
            }
        } else {
            reference.setData(["postId": postID, "savedAt": FieldValue.serverTimestamp()]) { [weak self] error in
                DispatchQueue.main.async {
                    if let error {
                        self?.message = error.localizedDescription
                    } else {
                        self?.savedPostIDs.insert(postID)
                        if self?.savedPosts.contains(where: { $0.id == postID }) == false {
                            self?.savedPosts.insert(post, at: 0)
                        }
                    }
                }
            }
        }
    }

    /// Removes a post (with its comments and likes). Staff can remove any
    /// post; a group's owner can remove posts shared to their group.
    func removePost(_ post: CommunityPostModel, completion: (() -> Void)? = nil) {
        Task {
            if let error = await deletePost(post) {
                message = error
            } else {
                completion?()
            }
        }
    }

    /// Same as removePost, but returns the error text instead of showing it,
    /// for screens with their own alert. Nil means it worked.
    func deletePost(_ post: CommunityPostModel) async -> String? {
        guard let postID = post.id else { return nil }
        do {
            if AresStaffSession.shared.isStaff {
                // Also closes any open reports on the post.
                try await AresModeration.deletePost(postID: postID)
            } else {
                try await deletePostTree(postID: postID)
            }
            posts.removeAll { $0.id == postID }
            savedPosts.removeAll { $0.id == postID }
            followingPosts.removeAll { $0.id == postID }
            searchPool.removeAll { $0.id == postID }
            trendingPosts.removeAll { $0.id == postID }
            deletedPostIDs.insert(postID)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Deletes a post's comments and likes, then the post. One document at a
    /// time, because each delete is checked against the post's group owner.
    private func deletePostTree(postID: String) async throws {
        let postReference = db.collection("communityPosts").document(postID)
        let comments = try await postReference.collection("comments").getDocuments()
        let likes = try await postReference.collection("likes").getDocuments()
        let votes = (try? await postReference.collection("pollVotes").getDocuments())?.documents ?? []
        // Pieces of older video posts, from before videos moved to Cloudinary.
        let videoPieces = try await postReference.collection("videoChunks").getDocuments()
        for document in comments.documents + likes.documents + votes + videoPieces.documents {
            try await document.reference.delete()
        }
        try await postReference.delete()
    }

    func report(_ post: CommunityPostModel) {
        guard let userID, let postID = post.id else {
            message = "Sign in to report a post."
            return
        }

        // Use a new document per report. setData on a fixed ID becomes an
        // update on repeat reports, and update is intentionally denied by the
        // security rules.
        db.collection("postReports").addDocument(data: [
            "postId": postID,
            "reporterId": userID,
            "reason": "Review requested",
            "status": "pending",
            "createdAt": FieldValue.serverTimestamp()
        ]) { [weak self] error in
            DispatchQueue.main.async {
                // No pop-up on success: the menu item changes to "Reported".
                if let error {
                    self?.message = error.localizedDescription
                } else {
                    self?.reportedPostIDs.insert(postID)
                }
            }
        }
    }

    func joinGroup(_ group: GroupModel) {
        guard let userID, let groupID = group.id else {
            message = "Sign in to join a group."
            return
        }

        let memberDisplayName = displayName
        let memberReference = db.collection("groups").document(groupID)
            .collection("members").document(userID)

        memberReference.getDocument { [weak self] snapshot, error in
            // Convert Firebase callback values to simple Sendable values before
            // returning to the main actor. Do not capture Firestore/DocumentReference
            // objects in the SDK's @Sendable callback.
            let alreadyMember = snapshot?.exists == true
            let errorMessage = error?.localizedDescription

            Task { @MainActor [weak self] in
                guard let self else { return }

                if let errorMessage {
                    self.message = errorMessage
                    return
                }

                if alreadyMember {
                    self.joinedGroupIDs.insert(groupID)
                    return
                }

                let groupReference = self.db.collection("groups").document(groupID)
                let memberReference = groupReference.collection("members").document(userID)
                let batch = self.db.batch()
                batch.setData([
                    "userId": userID,
                    "displayName": memberDisplayName,
                    "joinedAt": FieldValue.serverTimestamp()
                ], forDocument: memberReference)
                batch.updateData(
                    ["memberCount": FieldValue.increment(Int64(1))],
                    forDocument: groupReference
                )

                do {
                    try await batch.commit()
                    self.joinedGroupIDs.insert(groupID)
                    self.adjustMemberCount(groupID: groupID, by: 1)
                    await self.deleteMyInvites(to: groupID)
                } catch {
                    self.message = error.localizedDescription
                }
            }
        }
    }

    // MARK: Sprint 3 – create, leave and invite

    private func adjustMemberCount(groupID: String, by change: Int) {
        guard let index = allGroups.firstIndex(where: { $0.id == groupID }) else { return }
        allGroups[index].memberCount = max(allGroups[index].memberCount + change, 0)
    }

    /// Creates a group and makes the member its first member, in one batch.
    func createGroup(name: String, description: String, isPublic: Bool) async -> Bool {
        guard let userID else {
            message = "Sign in to create a group."
            return false
        }
        guard !AresStaffSession.shared.isSuspended else {
            message = "Your account is suspended from posting."
            return false
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(cleanName.count), cleanDescription.count <= 300 else {
            message = "Group names need 1–60 characters and descriptions up to 300."
            return false
        }

        let groupReference = db.collection("groups").document()
        let memberReference = groupReference.collection("members").document(userID)
        let createdAt = Date()
        let batch = db.batch()
        batch.setData([
            "name": cleanName,
            "description": cleanDescription,
            "isPublic": isPublic,
            "memberCount": 1,
            "ownerId": userID,
            "ownerName": String(displayName.prefix(100)),
            "createdAt": Timestamp(date: createdAt)
        ], forDocument: groupReference)
        batch.setData([
            "userId": userID,
            "displayName": displayName,
            "joinedAt": FieldValue.serverTimestamp()
        ], forDocument: memberReference)

        do {
            try await batch.commit()
            let group = GroupModel(
                id: groupReference.documentID,
                name: cleanName,
                description: cleanDescription,
                memberCount: 1,
                isPublic: isPublic,
                createdAt: createdAt,
                ownerId: userID
            )
            joinedGroupIDs.insert(groupReference.documentID)
            allGroups.append(group)
            allGroups.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            loadGroupMemberships()
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    /// Removes the member from the group and lowers its member count, in one
    /// batch. Returns the error text, or nil when it worked.
    func leaveGroup(_ group: GroupModel) async -> String? {
        guard let userID, let groupID = group.id else { return nil }
        if addsRecapSteps(to: groupID) { try? await setAddsRecapSteps(false, to: groupID) }
        let groupReference = db.collection("groups").document(groupID)
        let batch = db.batch()
        batch.deleteDocument(groupReference.collection("members").document(userID))
        // Older groups may have a count of 0; never take it below zero.
        let currentCount = allGroups.first { $0.id == groupID }?.memberCount ?? group.memberCount
        if currentCount > 0 {
            batch.updateData(["memberCount": FieldValue.increment(Int64(-1))], forDocument: groupReference)
        }
        do {
            try await batch.commit()
            joinedGroupIDs.remove(groupID)
            adjustMemberCount(groupID: groupID, by: -1)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Invites a member to a group by their @username. Problems are returned
    /// to the invite screen and shown there, not as pop-ups.
    func invite(username raw: String, to group: GroupModel) async -> InviteResult {
        guard let userID, let groupID = group.id else { return .failed(AresL10n.tr("Sign in to invite members.")) }
        let name = AresProfileSync.normalizedUsername(raw)
        guard AresProfileSync.isValidUsername(name) else {
            return .failed(AresL10n.tr("Enter a valid username."))
        }
        do {
            let lookup = try await db.collection("usernames").document(name).getDocument()
            guard let toUid = lookup.data()?["uid"] as? String else {
                return .failed(AresL10n.tr("No member has that username."))
            }
            guard toUid != userID else { return .failed(AresL10n.tr("You're already in this group.")) }

            let alreadyMember = try await db.collection("groups").document(groupID)
                .collection("members").document(toUid).getDocument().exists
            if alreadyMember { return .failed(AresL10n.tr("They're already in this group.")) }

            let ban = try? await db.collection("groups").document(groupID)
                .collection("bans").document(toUid).getDocument()
            if ban?.exists == true {
                return .failed(AresL10n.tr("They're banned from this group, so they can't be invited."))
            }

            // Each member can invite the same person once. Invites sent before
            // that was possible don't have the sender in their ID.
            let olderInvite = try? await db.collection("groupInvites").document("\(groupID)_\(toUid)").getDocument()
            let inviteReference = db.collection("groupInvites").document("\(groupID)_\(toUid)_\(userID)")
            let invite = try? await inviteReference.getDocument()
            if invite?.exists == true || olderInvite?.data()?["fromUid"] as? String == userID {
                return .failed(AresL10n.tr("You've already invited them."))
            }

            try await inviteReference.setData([
                "groupId": groupID,
                "groupName": String(group.name.prefix(60)),
                "fromUid": userID,
                "fromName": String(displayName.prefix(100)),
                "toUid": toUid,
                "toUsername": name,
                "status": "pending",
                "createdAt": FieldValue.serverTimestamp()
            ])
            return .sent(name)
        } catch {
            if (error as NSError).code == FirestoreErrorCode.permissionDenied.rawValue {
                return .failed(AresL10n.tr("This invite can't be sent. Only members of the group can invite people."))
            }
            return .failed(error.localizedDescription)
        }
    }

    /// Loads invitations sent to this member.
    func loadInvites() {
        guard let userID else {
            invites = []
            return
        }
        db.collection("groupInvites")
            .whereField("toUid", isEqualTo: userID)
            .getDocuments { [weak self] snapshot, _ in
                let values = (snapshot?.documents ?? []).compactMap { document -> GroupInvite? in
                    let data = document.data()
                    guard let groupID = data["groupId"] as? String else { return nil }
                    return GroupInvite(
                        id: document.documentID,
                        groupID: groupID,
                        groupName: data["groupName"] as? String ?? "",
                        fromID: data["fromUid"] as? String ?? "",
                        fromName: data["fromName"] as? String ?? "",
                        createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date()
                    )
                }.sorted { $0.createdAt > $1.createdAt }
                DispatchQueue.main.async { self?.setInvites(values) }
            }
    }

    /// Keeps invites to groups that still exist and deletes the rest, so an
    /// invite to a deleted group never shows a Join button that can't work.
    private func setInvites(_ values: [GroupInvite]) {
        let values = values.filter { !isBlocked($0.fromID) }
        guard groupsLoaded else {
            invites = values
            return
        }
        let groupIDs = Set(allGroups.compactMap(\.id))
        invites = values.filter { groupIDs.contains($0.groupID) }
        for stale in values where !groupIDs.contains(stale.groupID) {
            db.collection("groupInvites").document(stale.id).delete()
        }
    }

    /// This member's invites to one group, from every sender.
    private func myInvites(to groupID: String) async throws -> [DocumentReference] {
        guard let userID else { return [] }
        return try await db.collection("groupInvites")
            .whereField("toUid", isEqualTo: userID)
            .getDocuments().documents
            .filter { $0.data()["groupId"] as? String == groupID }
            .map { $0.reference }
    }

    /// Invites are used up once the member is in, so one that was left over
    /// can't let them back into a private group after being removed.
    private func deleteMyInvites(to groupID: String) async {
        for reference in (try? await myInvites(to: groupID)) ?? [] {
            try? await reference.delete()
        }
        invites.removeAll { $0.groupID == groupID }
    }

    /// Joins the group and removes every invite to it, in one batch.
    func accept(_ invite: GroupInvite) async {
        guard let userID else { return }
        let groupReference = db.collection("groups").document(invite.groupID)
        do {
            let memberReference = groupReference.collection("members").document(userID)
            if try await memberReference.getDocument().exists {
                joinedGroupIDs.insert(invite.groupID)
                await deleteMyInvites(to: invite.groupID)
                return
            }
            let used = try await myInvites(to: invite.groupID)
            let batch = db.batch()
            batch.setData([
                "userId": userID,
                "displayName": displayName,
                "invitedBy": invite.fromID,
                "joinedAt": FieldValue.serverTimestamp()
            ], forDocument: memberReference)
            batch.updateData(["memberCount": FieldValue.increment(Int64(1))], forDocument: groupReference)
            for reference in used { batch.deleteDocument(reference) }
            try await batch.commit()

            invites.removeAll { $0.groupID == invite.groupID }
            joinedGroupIDs.insert(invite.groupID)
            if allGroups.contains(where: { $0.id == invite.groupID }) {
                adjustMemberCount(groupID: invite.groupID, by: 1)
            } else if let group = try? await groupReference.getDocument(as: GroupModel.self) {
                allGroups.append(group)
                allGroups.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                loadGroupMemberships()
            }
        } catch {
            let ban = try? await groupReference.collection("bans").document(userID).getDocument()
            message = ban?.exists == true ? "You're banned from this group." : error.localizedDescription
        }
    }

    func decline(_ invite: GroupInvite) async {
        do {
            try await db.collection("groupInvites").document(invite.id).delete()
            invites.removeAll { $0.id == invite.id }
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: Sprint 4 – pinned posts

    /// Pins a post to the top of its group, or removes the pin (nil).
    func setPinnedPost(_ post: CommunityPostModel?, in group: GroupModel) async -> String? {
        guard let groupID = group.id else { return nil }
        do {
            var fields: [String: Any] = ["pinnedPostId": FieldValue.delete()]
            if let postID = post?.id { fields["pinnedPostId"] = postID }
            try await db.collection("groups").document(groupID).updateData(fields)
            if let index = allGroups.firstIndex(where: { $0.id == groupID }) {
                allGroups[index].pinnedPostId = post?.id
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Sprint 4 – Following and Search

    private func loadPosts(by memberIDs: [String]) async throws -> [CommunityPostModel] {
        var loaded: [CommunityPostModel] = []
        var start = 0
        // Firestore accepts up to 30 values in one "in" query.
        while start < memberIDs.count {
            let chunk = Array(memberIDs[start..<min(start + 30, memberIDs.count)])
            start += 30
            let snapshot = try await db.collection("communityPosts")
                .whereField("userId", in: chunk)
                .getDocuments()
            loaded += snapshot.documents.compactMap { try? $0.data(as: CommunityPostModel.self) }
        }
        return loaded
    }

    func loadFollowingPosts() async {
        guard let userID else { return }
        isLoadingFollowing = true
        defer { isLoadingFollowing = false }
        let ids = await AresSocialService.followingIDs(of: userID)
        do {
            followingPosts = try await loadPosts(by: ids)
            loadLikes(for: followingPosts)
        } catch {
            message = error.localizedDescription
        }
    }

    /// Firestore can't search inside text, so Search looks through the newest
    /// 300 posts on the device.
    func loadSearchPool() async {
        guard !isLoadingSearch else { return }
        isLoadingSearch = true
        defer { isLoadingSearch = false }
        do {
            let snapshot = try await db.collection("communityPosts")
                .order(by: "createdAt", descending: true)
                .limit(to: 300)
                .getDocuments()
            searchPool = snapshot.documents.compactMap { try? $0.data(as: CommunityPostModel.self) }
            loadLikes(for: searchPool)
        } catch {
            message = error.localizedDescription
        }
    }

    /// Posts whose text, author, type, group or poll options contain every word.
    func searchPosts(_ text: String) -> [CommunityPostModel] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        // The loaded feed is searched too, so results show before the pool arrives.
        let pooled = Set(searchPool.compactMap { $0.id })
        let candidates = searchPool + posts.filter { !pooled.contains($0.id ?? "") }
        return candidates.sorted { $0.createdAt > $1.createdAt }.filter { post in
            guard isVisibleInFeed(post) else { return false }
            let content = ([post.content, post.username, post.type, AresL10n.tr(post.type),
                            self.group(for: post)?.name ?? ""] + (post.poll?.options ?? []))
                .joined(separator: " ")
            return words.allSatisfy { content.localizedCaseInsensitiveContains($0) }
        }
    }

    /// Posts in private groups stay in the group.
    func canShareAsImage(_ post: CommunityPostModel) -> Bool {
        guard post.groupId != nil else { return true }
        return self.group(for: post)?.isPublic == true
    }

    /// Saved posts, without ones by blocked members or from private groups
    /// this person is no longer in.
    var visibleSavedPosts: [CommunityPostModel] {
        savedPosts.filter { isVisibleInFeed($0) }
    }

    // MARK: Sprint 4 – personal block

    /// Shared by every Community screen, so a block applies everywhere at once.
    private static var blockCache: (userID: String, members: [BlockedMember])?

    func isBlocked(_ memberID: String) -> Bool {
        blockedMembers.contains { $0.id == memberID }
    }

    private func setBlockedMembers(_ members: [BlockedMember], for userID: String) {
        blockedMembers = members
        Self.blockCache = (userID, members)
    }

    func loadBlockedMembers() async {
        guard let userID else {
            blockedMembers = []
            return
        }
        if let cache = Self.blockCache, cache.userID == userID {
            blockedMembers = cache.members
            return
        }
        guard let snapshot = try? await db.collection("users").document(userID)
            .collection("blockedUsers").getDocuments() else { return }
        let members = snapshot.documents.map {
            BlockedMember(id: $0.documentID, name: $0.data()["name"] as? String ?? "Ares Member")
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        setBlockedMembers(members, for: userID)
    }

    /// Hides a member's posts, comments, invites and activity from this person
    /// only, and stops following them. They aren't told.
    func block(memberID: String, name: String) async -> String? {
        guard let userID, memberID != userID else { return nil }
        do {
            try await db.collection("users").document(userID)
                .collection("blockedUsers").document(memberID)
                .setData(["name": String(name.prefix(100)), "blockedAt": FieldValue.serverTimestamp()])
            let others = blockedMembers.filter { $0.id != memberID }
            setBlockedMembers(others + [BlockedMember(id: memberID, name: name)], for: userID)
            if await AresSocialService.isFollowing(memberID) {
                try? await AresSocialService.unfollow(memberID)
                AresFollowing.shared.set(memberID, following: false)
                followingPosts.removeAll { $0.userId == memberID }
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func unblock(_ memberID: String) async -> String? {
        guard let userID else { return nil }
        do {
            try await db.collection("users").document(userID)
                .collection("blockedUsers").document(memberID).delete()
            setBlockedMembers(blockedMembers.filter { $0.id != memberID }, for: userID)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Sprint 4 – polls

    /// Counts the votes on the server, so the numbers can't drift.
    func loadPoll(for post: CommunityPostModel) async {
        guard let userID, let postID = post.id, let options = post.poll?.options else { return }
        let votes = db.collection("communityPosts").document(postID).collection("pollVotes")
        do {
            var counts: [Int] = []
            for index in options.indices {
                let result = try await votes.whereField("option", isEqualTo: index)
                    .count.getAggregation(source: .server)
                counts.append(result.count.intValue)
            }
            let mine = try await votes.document(userID).getDocument().data()?["option"] as? Int
            pollResults[postID] = PollResult(counts: counts, myChoice: mine)
        } catch {
            // The poll still shows its options; pull to refresh tries again.
        }
    }

    /// Votes, or moves the member's vote to another option.
    func vote(_ option: Int, on post: CommunityPostModel) async {
        guard let userID, let postID = post.id, let options = post.poll?.options,
              options.indices.contains(option) else { return }
        guard pollResults[postID]?.myChoice != option else { return }
        do {
            try await db.collection("communityPosts").document(postID)
                .collection("pollVotes").document(userID)
                .setData(["userId": userID, "option": option, "votedAt": FieldValue.serverTimestamp()])
            await loadPoll(for: post)
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: Sprint 4 – mentions

    /// Finds the member behind an @username.
    func member(named username: String) async -> MentionedMember? {
        let name = username.lowercased()
        guard let snapshot = try? await db.collection("usernames").document(name).getDocument(),
              let uid = snapshot.data()?["uid"] as? String else { return nil }
        let profile = await AresSocialService.profile(uid)
        return MentionedMember(id: uid, name: profile?.displayName ?? name)
    }

    /// People to offer for a mention: members of a private group; otherwise
    /// anyone matching the text, or the people this member follows before
    /// anything is typed.
    func peopleToMention(matching query: String, groupID: String?) async -> [AresPublicProfile] {
        let group = groupID.flatMap { id in allGroups.first { $0.id == id } }
        let privateGroup = group?.isPublic == false ? group : nil
        var people: [AresPublicProfile]
        if privateGroup == nil && !query.isEmpty {
            people = await AresSocialService.searchPeople(query)
        } else {
            let key = privateGroup?.id ?? ""
            if let known = mentionPools[key] {
                people = known
            } else {
                var ids: [String] = []
                if let privateGroup {
                    ids = ((try? await loadMembers(of: privateGroup)) ?? []).map(\.id)
                } else if let userID {
                    ids = await AresSocialService.followingIDs(of: userID)
                }
                people = await AresSocialService.profiles(for: Array(ids.prefix(100)))
                mentionPools[key] = people
            }
            if !query.isEmpty {
                people = people.filter {
                    $0.username.localizedCaseInsensitiveContains(query) || $0.name.localizedCaseInsensitiveContains(query)
                }
            }
        }
        return people.filter { !$0.username.isEmpty && $0.id != userID && !isBlocked($0.id) }
    }

    /// Tells the members mentioned in a post or comment. In a private group,
    /// only its members are told.
    private func recordMentions(in text: String, postID: String, commentID: String?,
                                groupID: String?, alreadyTold: Set<String>, only: Set<String>? = nil) {
        let usernames = CommunityMentions.usernames(in: text).filter { only?.contains($0) ?? true }
        guard !usernames.isEmpty else { return }
        let group = groupID.flatMap { id in allGroups.first { $0.id == id } }
        Task {
            var told = alreadyTold
            for username in usernames {
                guard let uid = (try? await db.collection("usernames").document(username).getDocument())?
                    .data()?["uid"] as? String, !told.contains(uid) else { continue }
                if let group, let id = group.id, !group.isPublic {
                    let member = try? await db.collection("groups").document(id)
                        .collection("members").document(uid).getDocument()
                    guard member?.exists == true else { continue }
                }
                told.insert(uid)
                await record(.mention, for: uid, postID: postID, commentID: commentID, detail: text)
            }
        }
    }

    // MARK: Sprint 4 – activity

    /// Everything in the Activity list, newest first.
    var activity: [CommunityActivity] {
        let invited = invites.map {
            CommunityActivity(id: "invite_" + $0.id, kind: .invite, fromID: $0.fromID, fromName: $0.fromName,
                              detail: $0.groupName, createdAt: $0.createdAt)
        }
        return (savedActivity + newFollowers + invited)
            .filter { !isBlocked($0.fromID) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func markActivitySeen() {
        activitySeenAt = Date()
        AresSeenMarkers.shared.mark(.community, activitySeenAt)
    }

    /// Rows that Clear removes. Invites stay until they are answered.
    var clearableActivity: [CommunityActivity] { savedActivity + newFollowers }

    /// Deletes the likes, comments, replies and mentions already shown, and
    /// hides the followers already shown. Anything newer stays.
    func clearSeenActivity() async -> String? {
        guard let userID, let newest = clearableActivity.map(\.createdAt).max() else { return nil }
        // A moment later, because Date is less precise than Firestore's time.
        let cutoff = newest.addingTimeInterval(0.001)
        let seen = db.collection("users").document(userID).collection("activity")
            .whereField("createdAt", isLessThanOrEqualTo: Timestamp(date: cutoff))
            .limit(to: 400)
        do {
            while true {
                let documents = try await seen.getDocuments().documents
                guard !documents.isEmpty else { break }
                let batch = db.batch()
                for document in documents { batch.deleteDocument(document.reference) }
                try await batch.commit()
                if documents.count < 400 { break }
            }
        } catch {
            return error.localizedDescription
        }
        // Followers come from `follows`, which has to stay, so remember the time.
        AresSeenMarkers.shared.mark(.communityCleared, cutoff)
        savedActivity.removeAll { $0.createdAt <= cutoff }
        newFollowers.removeAll { $0.createdAt <= cutoff }
        return nil
    }

    func loadActivity() async {
        guard let userID else {
            savedActivity = []
            newFollowers = []
            return
        }
        await AresSeenMarkers.shared.sync()
        activitySeenAt = AresSeenMarkers.shared.date(.community)
        await loadBlockedMembers()

        if let snapshot = try? await db.collection("users").document(userID).collection("activity")
            .order(by: "createdAt", descending: true)
            .limit(to: 60)
            .getDocuments() {
            savedActivity = snapshot.documents.compactMap { CommunityActivity(saved: $0) }
        }

        if let snapshot = try? await db.collection("follows")
            .whereField("followingId", isEqualTo: userID)
            .limit(to: 300)
            .getDocuments() {
            let clearedAt = AresSeenMarkers.shared.date(.communityCleared)
            let recent = snapshot.documents.compactMap { document -> (id: String, date: Date)? in
                let data = document.data()
                guard let id = data["followerId"] as? String else { return nil }
                return (id: id, date: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date())
            }
            .filter { $0.date > clearedAt }
            .sorted { $0.date > $1.date }
            .prefix(30)
            let people = await AresSocialService.profiles(for: recent.map { $0.id })
            newFollowers = zip(recent, people).map { follow, person in
                CommunityActivity(id: "follow_" + follow.id, kind: .follow, fromID: follow.id,
                                  fromName: person.displayName, createdAt: follow.date)
            }
        }
    }

    /// Loads one post for the Activity list. Nil when it was deleted or this
    /// member can no longer see it.
    func loadPost(id: String) async -> CommunityPostModel? {
        guard let post = try? await db.collection("communityPosts").document(id)
            .getDocument(as: CommunityPostModel.self), isVisibleInFeed(post) else { return nil }
        loadLikes(for: [post])
        return post
    }

    /// Adds a row to another member's Activity list. Best effort: the like,
    /// comment or post itself has already been saved.
    private func record(_ kind: CommunityActivity.Kind, for recipientID: String, postID: String,
                        commentID: String?, detail: String) async {
        guard let userID, !recipientID.isEmpty, recipientID != userID else { return }
        var data: [String: Any] = [
            "kind": kind.rawValue,
            "fromUid": userID,
            "fromName": String(displayName.prefix(100)),
            "postId": postID,
            "detail": String(detail.prefix(100)),
            "createdAt": FieldValue.serverTimestamp()
        ]
        if let commentID { data["commentId"] = commentID }
        // Fixed IDs, so one like, comment or mention is only listed once.
        let id = kind == .like
            ? "like_\(postID)_\(userID)"
            : "\(kind.rawValue)_\(commentID ?? postID)"
        try? await db.collection("users").document(recipientID)
            .collection("activity").document(id).setData(data)
    }

    private func recordLike(_ isLiked: Bool, on post: CommunityPostModel, postID: String) {
        guard let userID, post.userId != userID else { return }
        Task {
            if isLiked {
                await record(.like, for: post.userId, postID: postID, commentID: nil, detail: post.content)
            } else {
                try? await db.collection("users").document(post.userId)
                    .collection("activity").document("like_\(postID)_\(userID)").delete()
            }
        }
    }

    /// Tells the post's author, the member being replied to and anyone mentioned.
    func recordComment(_ body: String, commentID: String, on post: CommunityPostModel, replyingTo parentAuthorID: String?) {
        guard let postID = post.id else { return }
        Task {
            var told: Set<String> = []
            if let parentAuthorID, !parentAuthorID.isEmpty {
                await record(.reply, for: parentAuthorID, postID: postID, commentID: commentID, detail: body)
                told.insert(parentAuthorID)
            }
            if !told.contains(post.userId) {
                await record(.comment, for: post.userId, postID: postID, commentID: commentID, detail: body)
                told.insert(post.userId)
            }
            recordMentions(in: body, postID: postID, commentID: commentID, groupID: post.groupId, alreadyTold: told)
        }
    }

    // MARK: Group management (owner or staff)

    /// The owner and staff (moderators and admins) can manage a group.
    func canManage(_ group: GroupModel) -> Bool {
        isOwner(group) || AresStaffSession.shared.isStaff
    }

    /// True when this member can remove a post because they manage its group.
    func managesGroup(of post: CommunityPostModel) -> Bool {
        guard let group = self.group(for: post) else { return false }
        return canManage(group)
    }

    func loadMembers(of group: GroupModel) async throws -> [GroupMember] {
        guard let groupID = group.id else { return [] }
        let snapshot = try await db.collection("groups").document(groupID)
            .collection("members").getDocuments()
        return snapshot.documents.map { document in
            let data = document.data()
            return GroupMember(
                id: document.documentID,
                name: data["displayName"] as? String ?? "Ares Member",
                joinedAt: (data["joinedAt"] as? Timestamp)?.dateValue()
            )
        }
        .sorted { first, second in
            // Owner first, then by name.
            if first.id == group.ownerId { return true }
            if second.id == group.ownerId { return false }
            return first.name.localizedCaseInsensitiveCompare(second.name) == .orderedAscending
        }
    }

    func loadBans(of group: GroupModel) async throws -> [GroupBan] {
        guard let groupID = group.id else { return [] }
        let snapshot = try await db.collection("groups").document(groupID)
            .collection("bans").getDocuments()
        return snapshot.documents.map { document in
            let data = document.data()
            return GroupBan(
                id: document.documentID,
                name: data["displayName"] as? String ?? "Ares Member",
                bannedAt: (data["createdAt"] as? Timestamp)?.dateValue()
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// True when the signed-in member is banned from the group.
    func isBanned(from group: GroupModel) async -> Bool {
        guard let userID, let groupID = group.id else { return false }
        let snapshot = try? await db.collection("groups").document(groupID)
            .collection("bans").document(userID).getDocument()
        return snapshot?.exists == true
    }

    /// Adds a member's removal to a batch: their member document, which is what
    /// gives them access to the group, and the member count. Returns false when
    /// they already left.
    private func addRemoval(of memberID: String, from groupID: String, to batch: WriteBatch) async throws -> Bool {
        let groupReference = db.collection("groups").document(groupID)
        let memberReference = groupReference.collection("members").document(memberID)
        guard try await memberReference.getDocument(source: .server).exists else { return false }
        batch.deleteDocument(memberReference)
        // Older groups may have a count of 0; never take it below zero.
        let count = try await groupReference.getDocument(source: .server).data()?["memberCount"] as? Int ?? 0
        if count > 0 {
            batch.updateData(["memberCount": FieldValue.increment(Int64(-1))], forDocument: groupReference)
        }
        return true
    }

    /// Removes another member from the group.
    func removeMember(_ memberID: String, from group: GroupModel) async -> String? {
        guard let groupID = group.id else { return nil }
        do {
            let batch = db.batch()
            guard try await addRemoval(of: memberID, from: groupID, to: batch) else { return nil }
            try await batch.commit()
            adjustMemberCount(groupID: groupID, by: -1)
            mentionPools[groupID] = nil
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Bans a person from the group: they are removed if they are a member,
    /// and can't join again or be invited until they are unbanned.
    func ban(userID memberID: String, name: String, from group: GroupModel) async -> String? {
        guard let userID, let groupID = group.id else { return nil }
        do {
            let batch = db.batch()
            batch.setData([
                "userId": memberID,
                "displayName": String(name.prefix(100)),
                "bannedBy": userID,
                "createdAt": FieldValue.serverTimestamp()
            ], forDocument: db.collection("groups").document(groupID).collection("bans").document(memberID))
            let wasMember = try await addRemoval(of: memberID, from: groupID, to: batch)
            try await batch.commit()
            if wasMember { adjustMemberCount(groupID: groupID, by: -1) }
            mentionPools[groupID] = nil
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func unban(_ memberID: String, from group: GroupModel) async -> String? {
        guard let groupID = group.id else { return nil }
        do {
            try await db.collection("groups").document(groupID)
                .collection("bans").document(memberID).delete()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Deletes the group with its posts, members and bans. The group document
    /// goes last, so a failure part-way leaves a group that can be deleted again.
    func deleteGroup(_ group: GroupModel) async -> String? {
        guard let groupID = group.id else { return nil }
        let groupReference = db.collection("groups").document(groupID)
        do {
            let groupPosts = try await db.collection("communityPosts")
                .whereField("groupId", isEqualTo: groupID)
                .getDocuments()
            for document in groupPosts.documents {
                if AresStaffSession.shared.isStaff {
                    try await AresModeration.deletePost(postID: document.documentID)
                } else {
                    try await deletePostTree(postID: document.documentID)
                }
            }
            try await AresModeration.deleteGroupPlans(groupID: groupID)
            let bans = try await groupReference.collection("bans").getDocuments()
            let members = try await groupReference.collection("members").getDocuments()
            for document in bans.documents + members.documents {
                try await document.reference.delete()
            }
            try await groupReference.delete()

            allGroups.removeAll { $0.id == groupID }
            joinedGroupIDs.remove(groupID)
            posts.removeAll { $0.groupId == groupID }
            savedPosts.removeAll { $0.groupId == groupID }
            invites.removeAll { $0.groupID == groupID }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func isOwner(_ group: GroupModel) -> Bool {
        guard let userID else { return false }
        return group.ownerId == userID
    }

    func isMember(_ group: GroupModel) -> Bool {
        guard let id = group.id else { return false }
        return joinedGroupIDs.contains(id)
    }

    func loadUserPosts(userID: String, completion: @escaping ([CommunityPostModel]) -> Void) {
        db.collection("communityPosts")
            .whereField("userId", isEqualTo: userID)
            .getDocuments { snapshot, error in
                if let error {
                    DispatchQueue.main.async { self.message = error.localizedDescription }
                    completion([])
                    return
                }
                let values = (snapshot?.documents ?? []).compactMap { document -> CommunityPostModel? in
                    let data = document.data()
                    let audience = data["audience"] as? String ?? "public"
                    guard audience != "group", data["groupId"] as? String == nil else { return nil }
                    return try? document.data(as: CommunityPostModel.self)
                }.sorted { $0.createdAt > $1.createdAt }
                DispatchQueue.main.async { completion(values) }
            }
    }

    func loadGroupPosts(groupID: String, completion: @escaping ([CommunityPostModel]) -> Void) {
        db.collection("communityPosts")
            .whereField("groupId", isEqualTo: groupID)
            .getDocuments { snapshot, error in
                if let error {
                    DispatchQueue.main.async { self.message = error.localizedDescription }
                    completion([])
                    return
                }
                let values = (snapshot?.documents ?? []).compactMap {
                    try? $0.data(as: CommunityPostModel.self)
                }.sorted { $0.createdAt > $1.createdAt }
                DispatchQueue.main.async { completion(values) }
            }
    }
}

// MARK: - Sprint 4: own posts, reports, group owners, trending

extension CommunityStore {
    /// A loaded post with the edits made on this device.
    func latest(_ post: CommunityPostModel) -> CommunityPostModel {
        guard let id = post.id, let edit = edits[id] else { return post }
        var post = post
        post.content = edit.content
        post.type = edit.type
        post.editedAt = edit.editedAt
        return post
    }

    func isMine(_ post: CommunityPostModel) -> Bool { post.userId == userID }

    func editPost(_ post: CommunityPostModel, text: String, category: String) async -> String? {
        guard let postID = post.id else { return nil }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...500).contains(clean.count) else {
            return "Post text must contain between 1 and 500 characters."
        }
        do {
            try await db.collection("communityPosts").document(postID).updateData([
                "content": clean,
                "type": category,
                "title": category,
                "editedAt": FieldValue.serverTimestamp()
            ])
        } catch {
            return error.localizedDescription
        }
        edits[postID] = PostEdit(content: clean, type: category, editedAt: Date())
        // Only people who weren't mentioned before are told.
        let known = Set(CommunityMentions.usernames(in: post.content))
        let added = CommunityMentions.usernames(in: clean).filter { !known.contains($0) }
        if !added.isEmpty {
            recordMentions(in: clean, postID: postID, commentID: nil, groupID: post.groupId,
                           alreadyTold: [], only: Set(added))
        }
        return nil
    }

    /// Deletes one of this member's own comments. Replies to it stay.
    func deleteOwnComment(_ commentID: String, on post: CommunityPostModel) async -> String? {
        guard let postID = post.id else { return nil }
        let postReference = db.collection("communityPosts").document(postID)
        let batch = db.batch()
        batch.deleteDocument(postReference.collection("comments").document(commentID))
        do {
            let count = try await postReference.getDocument().data()?["commentsCount"] as? Int ?? 0
            if count > 0 {
                batch.updateData([
                    "commentsCount": FieldValue.increment(Int64(-1)),
                    "lastDeletedCommentId": commentID
                ], forDocument: postReference)
            }
            try await batch.commit()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func reportComment(_ comment: CommunityComment, on post: CommunityPostModel) async -> String? {
        guard let postID = post.id else { return nil }
        return await sendReport(id: comment.id, [
            "postId": postID,
            "commentId": comment.id,
            "commentText": comment.body,
            "memberId": comment.userID,
            "memberName": comment.author
        ])
    }

    func reportMember(_ memberID: String, name: String) async -> String? {
        await sendReport(id: memberID, ["postId": "member_" + memberID, "memberId": memberID, "memberName": name])
    }

    private func sendReport(id: String, _ details: [String: String]) async -> String? {
        guard let userID else { return "Sign in to report a post." }
        var data: [String: Any] = details
        data["reporterId"] = userID
        data["reason"] = "Review requested"
        data["status"] = "pending"
        data["createdAt"] = FieldValue.serverTimestamp()
        do {
            try await db.collection("postReports").document().setData(data)
            reportedIDs.insert(id)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func updateGroup(_ group: GroupModel, name: String, description: String, isPublic: Bool) async -> String? {
        guard let groupID = group.id else { return nil }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(cleanName.count), cleanDescription.count <= 300 else {
            return "Group names need 1–60 characters and descriptions up to 300."
        }
        do {
            try await db.collection("groups").document(groupID).updateData([
                "name": cleanName, "description": cleanDescription, "isPublic": isPublic
            ])
            if let index = allGroups.firstIndex(where: { $0.id == groupID }) {
                allGroups[index].name = cleanName
                allGroups[index].description = cleanDescription
                allGroups[index].isPublic = isPublic
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Hands the group to another member, who then manages it.
    func makeOwner(_ member: GroupMember, of group: GroupModel) async -> String? {
        guard let groupID = group.id else { return nil }
        do {
            try await db.collection("groups").document(groupID).updateData([
                "ownerId": member.id, "ownerName": String(member.name.prefix(100))
            ])
            if let index = allGroups.firstIndex(where: { $0.id == groupID }) {
                allGroups[index].ownerId = member.id
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func loadTrending() async {
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        guard let snapshot = try? await db.collection("communityPosts")
            .whereField("createdAt", isGreaterThanOrEqualTo: Timestamp(date: weekAgo))
            .order(by: "createdAt", descending: true)
            .limit(to: 100)
            .getDocuments() else { return }
        trendingPosts = snapshot.documents
            .compactMap { try? $0.data(as: CommunityPostModel.self) }
            .filter { $0.likesCount > 0 }
            .sorted { $0.likesCount == $1.likesCount ? $0.createdAt > $1.createdAt : $0.likesCount > $1.likesCount }
    }
}

// MARK: - Sprint 4: group challenges, events and the weekly steps ranking

/// A shared step goal for a group, with a leaderboard.
private struct GroupChallenge: Identifiable, Hashable {
    let id: String
    let groupID: String
    let title: String
    let goal: Int
    let startsAt: Date
    let endsAt: Date

    var isOver: Bool { endsAt <= Date() }
    /// Late step data still counts for a day after the end (same as the rules).
    var acceptsSteps: Bool { Date() < endsAt.addingTimeInterval(23 * 60 * 60) }
}

private struct StepsEntry: Identifiable, Equatable {
    let id: String
    let name: String
    let steps: Int
    let updatedAt: Date
}

private struct GroupEvent: Identifiable, Hashable {
    let id: String
    let groupID: String
    let title: String
    let place: String
    let details: String
    let startsAt: Date
    let createdBy: String
    let createdByName: String
}

extension CommunityStore {
    private func challenges(in groupID: String) -> CollectionReference {
        db.collection("groups").document(groupID).collection("challenges")
    }

    private func events(in groupID: String) -> CollectionReference {
        db.collection("groups").document(groupID).collection("events")
    }

    /// Newest first.
    func loadChallenges(groupID: String) async throws -> [GroupChallenge] {
        try await challenges(in: groupID).order(by: "startsAt", descending: true).limit(to: 20)
            .getDocuments().documents.compactMap { document -> GroupChallenge? in
                let data = document.data()
                guard let title = data["title"] as? String, let goal = data["goal"] as? Int,
                      let start = data["startsAt"] as? Timestamp, let end = data["endsAt"] as? Timestamp else { return nil }
                return GroupChallenge(id: document.documentID, groupID: groupID, title: title, goal: goal,
                                      startsAt: start.dateValue(), endsAt: end.dateValue())
            }
    }

    /// Starts today and ends at midnight after `days` days.
    func createChallenge(title: String, goal: Int, days: Int, groupID: String) async throws {
        guard let userID else { throw AresAuthError.notSignedIn }
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: days, to: start) ?? start.addingTimeInterval(Double(days) * 86_400)
        try await challenges(in: groupID).document().setData([
            "title": title,
            "goal": goal,
            "startsAt": Timestamp(date: start),
            "endsAt": Timestamp(date: end),
            "createdBy": userID,
            "createdAt": FieldValue.serverTimestamp()
        ])
    }

    func deleteChallenge(_ challenge: GroupChallenge) async throws {
        let reference = challenges(in: challenge.groupID).document(challenge.id)
        for document in try await reference.collection("progress").getDocuments().documents {
            try await document.reference.delete()
        }
        try await reference.delete()
    }

    /// Most steps first. People who left the group aren't listed.
    func loadLeaderboard(_ challenge: GroupChallenge) async throws -> [StepsEntry] {
        let memberIDs = Set(try await db.collection("groups").document(challenge.groupID)
            .collection("members").getDocuments().documents.map(\.documentID))
        return try await challenges(in: challenge.groupID).document(challenge.id)
            .collection("progress").getDocuments().documents
            .filter { memberIDs.contains($0.documentID) }
            .map { document -> StepsEntry in
                let data = document.data()
                return StepsEntry(
                    id: document.documentID,
                    name: data["displayName"] as? String ?? "Ares Member",
                    steps: data["steps"] as? Int ?? 0,
                    updatedAt: (data["updatedAt"] as? Timestamp)?.dateValue() ?? Date()
                )
            }
            .sorted { $0.steps == $1.steps ? $0.name < $1.name : $0.steps > $1.steps }
    }

    /// Joins the challenge, or updates this member's steps in it.
    func shareSteps(in challenge: GroupChallenge) async throws {
        guard let userID else { throw AresAuthError.notSignedIn }
        guard challenge.acceptsSteps,
              let steps = await AresHealthManager.shared.steps(from: challenge.startsAt, to: min(Date(), challenge.endsAt))
        else { return }
        try await challenges(in: challenge.groupID).document(challenge.id)
            .collection("progress").document(userID).setData([
                "userId": userID,
                "displayName": String(displayName.prefix(100)),
                "steps": steps,
                "updatedAt": FieldValue.serverTimestamp()
            ])
        var joined = joinedChallenges
        joined[challenge.groupID + "/" + challenge.id] =
            [challenge.startsAt.timeIntervalSince1970, challenge.endsAt.timeIntervalSince1970]
        joinedChallenges = joined
    }

    func leaveChallenge(_ challenge: GroupChallenge) async throws {
        guard let userID else { return }
        try await challenges(in: challenge.groupID).document(challenge.id)
            .collection("progress").document(userID).delete()
        joinedChallenges[challenge.groupID + "/" + challenge.id] = nil
    }

    /// Challenges joined on this iPhone ("group/challenge": [start, end]), so
    /// their steps are updated whenever Community opens.
    private var joinedChallenges: [String: [Double]] {
        get { UserDefaults.standard.dictionary(forKey: "ares.community.challenges." + (userID ?? "")) as? [String: [Double]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "ares.community.challenges." + (userID ?? "")) }
    }

    private static var lastStepsShare: (userID: String, date: Date)?

    /// Updates the steps this member already shares, at most every 5 minutes.
    func refreshSharedSteps() async {
        guard let userID else { return }
        if let last = Self.lastStepsShare, last.userID == userID, Date().timeIntervalSince(last.date) < 300 { return }
        Self.lastStepsShare = (userID, Date())
        for (key, dates) in joinedChallenges {
            let parts = key.split(separator: "/").map(String.init)
            guard parts.count == 2, dates.count == 2 else { continue }
            let challenge = GroupChallenge(id: parts[1], groupID: parts[0], title: "", goal: 0,
                                           startsAt: Date(timeIntervalSince1970: dates[0]),
                                           endsAt: Date(timeIntervalSince1970: dates[1]))
            guard challenge.acceptsSteps else {
                joinedChallenges[key] = nil
                continue
            }
            do {
                try await shareSteps(in: challenge)
            } catch {
                // Deleted, or this member left the group.
                if AresModeration.isPermissionDenied(error) { joinedChallenges[key] = nil }
            }
        }
        if isInRanking { try? await shareWeek() }
        for groupID in recapGroups {
            do {
                try await shareRecapSteps(with: groupID)
            } catch {
                // This member left the group, or it was deleted.
                if AresModeration.isPermissionDenied(error) { recapGroups.removeAll { $0 == groupID } }
            }
        }
    }

    // MARK: Weekly recap

    private func recapSteps(in groupID: String) -> CollectionReference {
        db.collection("groups").document(groupID).collection("recapSteps")
    }

    /// Groups this member adds their weekly steps to.
    private var recapGroups: [String] {
        get { UserDefaults.standard.stringArray(forKey: "ares.community.recap." + (userID ?? "")) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "ares.community.recap." + (userID ?? "")) }
    }

    func addsRecapSteps(to groupID: String) -> Bool { recapGroups.contains(groupID) }

    func setAddsRecapSteps(_ adds: Bool, to groupID: String) async throws {
        guard let userID else { throw AresAuthError.notSignedIn }
        if adds {
            try await shareRecapSteps(with: groupID)
            if !recapGroups.contains(groupID) { recapGroups.append(groupID) }
        } else {
            try await recapSteps(in: groupID).document(userID).delete()
            recapGroups.removeAll { $0 == groupID }
        }
    }

    private func shareRecapSteps(with groupID: String) async throws {
        guard let userID else { return }
        let week = Self.week
        guard let steps = await AresHealthManager.shared.steps(from: week.start, to: Date()) else { return }
        try await recapSteps(in: groupID).document(userID).setData([
            "userId": userID,
            "displayName": String(displayName.prefix(100)),
            "steps": steps,
            "weekKey": week.key,
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    var recapWeekStart: Date { Self.week.start }

    /// This week's steps of the members who share them, most first.
    func loadRecapSteps(groupID: String) async -> [StepsEntry] {
        guard let snapshot = try? await recapSteps(in: groupID)
                .whereField("weekKey", isEqualTo: Self.week.key).getDocuments(),
              let members = try? await db.collection("groups").document(groupID).collection("members").getDocuments()
        else { return [] }
        let memberIDs = Set(members.documents.map(\.documentID))
        return snapshot.documents
            .filter { memberIDs.contains($0.documentID) && !isBlocked($0.documentID) }
            .map { document -> StepsEntry in
                let data = document.data()
                return StepsEntry(id: document.documentID, name: data["displayName"] as? String ?? "Ares Member",
                                  steps: data["steps"] as? Int ?? 0,
                                  updatedAt: (data["updatedAt"] as? Timestamp)?.dateValue() ?? Date())
            }
            .sorted { $0.steps > $1.steps }
    }

    // MARK: Events

    /// Upcoming events, soonest first (an event stays for 3 hours after it starts).
    func loadEvents(groupID: String) async throws -> [GroupEvent] {
        try await events(in: groupID)
            .whereField("startsAt", isGreaterThan: Timestamp(date: Date().addingTimeInterval(-3 * 60 * 60)))
            .order(by: "startsAt")
            .limit(to: 20)
            .getDocuments().documents.compactMap { document -> GroupEvent? in
                let data = document.data()
                guard let title = data["title"] as? String, let start = data["startsAt"] as? Timestamp else { return nil }
                return GroupEvent(
                    id: document.documentID, groupID: groupID, title: title,
                    place: data["place"] as? String ?? "", details: data["details"] as? String ?? "",
                    startsAt: start.dateValue(), createdBy: data["createdBy"] as? String ?? "",
                    createdByName: data["createdByName"] as? String ?? ""
                )
            }
    }

    func createEvent(title: String, place: String, details: String, startsAt: Date, groupID: String) async throws {
        guard let userID else { throw AresAuthError.notSignedIn }
        try await events(in: groupID).document().setData([
            "title": title,
            "place": place,
            "details": details,
            "startsAt": Timestamp(date: startsAt),
            "createdBy": userID,
            "createdByName": String(displayName.prefix(100)),
            "createdAt": FieldValue.serverTimestamp()
        ])
    }

    func deleteEvent(_ event: GroupEvent) async throws {
        let reference = events(in: event.groupID).document(event.id)
        for document in try await reference.collection("going").getDocuments().documents {
            try await document.reference.delete()
        }
        try await reference.delete()
    }

    func loadGoing(to event: GroupEvent) async throws -> [GroupMember] {
        let memberIDs = Set(try await db.collection("groups").document(event.groupID)
            .collection("members").getDocuments().documents.map(\.documentID))
        return try await events(in: event.groupID).document(event.id).collection("going")
            .getDocuments().documents
            .filter { memberIDs.contains($0.documentID) }
            .map { GroupMember(id: $0.documentID, name: $0.data()["displayName"] as? String ?? "Ares Member", joinedAt: nil) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func setGoing(_ isGoing: Bool, to event: GroupEvent) async throws {
        guard let userID else { throw AresAuthError.notSignedIn }
        let reference = events(in: event.groupID).document(event.id).collection("going").document(userID)
        if isGoing {
            try await reference.setData([
                "userId": userID,
                "displayName": String(displayName.prefix(100)),
                "createdAt": FieldValue.serverTimestamp()
            ])
        } else {
            try await reference.delete()
        }
    }

    // MARK: Weekly steps ranking

    /// Weeks start on Sunday for everyone, so the numbers can be compared.
    private static var week: (start: Date, key: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        let start = calendar.dateInterval(of: .weekOfYear, for: Date())?.start ?? calendar.startOfDay(for: Date())
        let parts = calendar.dateComponents([.year, .month, .day], from: start)
        return (start, String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
    }

    private var rankingKey: String { "ares.community.ranking." + (userID ?? "") }

    var isInRanking: Bool { UserDefaults.standard.bool(forKey: rankingKey) }

    /// Joining shares this member's steps for the week with their followers;
    /// leaving deletes them.
    func setInRanking(_ isIn: Bool) async throws {
        guard let userID else { throw AresAuthError.notSignedIn }
        if isIn {
            try await shareWeek()
        } else {
            try await db.collection("weeklySteps").document(userID).delete()
        }
        UserDefaults.standard.set(isIn, forKey: rankingKey)
    }

    private func shareWeek() async throws {
        guard let userID else { return }
        let week = Self.week
        guard let steps = await AresHealthManager.shared.steps(from: week.start, to: Date()) else { return }
        try await db.collection("weeklySteps").document(userID).setData([
            "userId": userID,
            "steps": steps,
            "weekKey": week.key,
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    /// This member and the people they follow who turned the ranking on.
    func loadRanking() async -> [StepsEntry] {
        guard let userID else { return [] }
        if isInRanking { try? await shareWeek() }
        let ids = [userID] + (await AresSocialService.followingIDs(of: userID)).filter { !isBlocked($0) }.prefix(100)
        let weekKey = Self.week.key
        var found: [String: StepsEntry] = [:]
        await withTaskGroup(of: StepsEntry?.self) { tasks in
            for id in ids {
                tasks.addTask { await Self.weekEntry(of: id, weekKey: weekKey) }
            }
            for await entry in tasks {
                if let entry { found[entry.id] = entry }
            }
        }
        let people = await AresSocialService.profiles(for: Array(found.keys))
        return people.compactMap { person in
            found[person.id].map { StepsEntry(id: $0.id, name: person.displayName, steps: $0.steps, updatedAt: $0.updatedAt) }
        }
        .sorted { $0.steps == $1.steps ? $0.name < $1.name : $0.steps > $1.steps }
    }

    private static func weekEntry(of memberID: String, weekKey: String) async -> StepsEntry? {
        guard let data = (try? await Firestore.firestore().collection("weeklySteps").document(memberID).getDocument())?.data(),
              data["weekKey"] as? String == weekKey, let steps = data["steps"] as? Int else { return nil }
        return StepsEntry(id: memberID, name: "", steps: steps,
                          updatedAt: (data["updatedAt"] as? Timestamp)?.dateValue() ?? Date())
    }
}

// MARK: - Community feed

struct CommunityHomeView: View {
    @StateObject private var store = CommunityStore()
    @ObservedObject private var staff = AresStaffSession.shared
    @State private var showingComposer = false
    @State private var filter: FeedFilter = .all
    @State private var sort: FeedSort = .newest
    @State private var postPendingRemoval: CommunityPostModel?
    @State private var banTarget: GroupBanTarget?
    @State private var suspendTarget: SuspendTarget?
    // Sprint 4
    @State private var searchText = ""
    @StateObject private var peopleSearch = AresPeopleSearchModel()
    @State private var shareTarget: CommunityPostModel?
    @State private var editTarget: CommunityPostModel?

    private var searchQuery: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var visiblePosts: [CommunityPostModel] {
        let source = filter == .following ? store.followingPosts : store.posts
        let matching = source.filter {
            filter.matches($0.type) && sort.includes($0.createdAt) && store.isVisibleInFeed($0)
        }
        .map { store.latest($0) }
        switch sort {
        case .oldest:
            return matching.sorted { $0.createdAt < $1.createdAt }
        case .top:
            // Uses the loaded counts so posts don't jump around while liking.
            return matching.sorted {
                $0.likesCount == $1.likesCount ? $0.createdAt > $1.createdAt : $0.likesCount > $1.likesCount
            }
        default:
            return matching.sorted { $0.createdAt > $1.createdAt }
        }
    }

    // MARK: Summary card (same layout as Meals' "Today's Nutrition" card)

    private var summaryCard: some View {
        VStack(spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Your Community")
                        .font(.headline)
                    Text("Groups, saved posts and invites")
                        .font(.caption)
                }
                Spacer()
                Image(systemName: "person.3.fill")
                    .font(.title2)
                    .foregroundStyle(AresPalette.accent)
            }

            HStack(spacing: 10) {
                NavigationLink {
                    FitnessGroupsView(store: store)
                } label: {
                    statTile("Groups", value: store.joinedGroupIDs.count, icon: "person.2.fill")
                }
                .accessibilityHint("Opens Fitness Groups")
                NavigationLink {
                    SavedCommunityPostsView(store: store)
                } label: {
                    statTile("Saved", value: store.visibleSavedPosts.count, icon: "bookmark.fill")
                }
                .accessibilityHint("Opens Saved Posts")
                NavigationLink {
                    GroupInvitesView(store: store)
                } label: {
                    statTile("Invites", value: store.invites.count, icon: "envelope.fill")
                }
                .accessibilityHint("Opens Group Invites")
            }
            .buttonStyle(.plain)
        }
        .padding()
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func statTile(_ title: LocalizedStringKey, value: Int, icon: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(AresPalette.accent)
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.caption)
            Text(value.formatted())
                .font(.title3)
                .fontWeight(.bold)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .foregroundStyle(AresPalette.label)
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions (same layout as Meals' "Add Food" rows)

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Get Involved")
                    .font(.title3)
                    .fontWeight(.bold)
                Text("Share an update or find people to train with.")
                    .font(.caption)
            }

            Button {
                showingComposer = true
            } label: {
                actionRow("Create Post", subtitle: "Share a workout, meal or milestone.",
                          icon: "square.and.pencil", badge: nil)
            }
            .buttonStyle(.plain)

            NavigationLink {
                StepsRankingView(store: store)
            } label: {
                actionRow("Weekly Steps Ranking", subtitle: "You and the people you follow.",
                          icon: "figure.walk", badge: nil)
            }
            .buttonStyle(.plain)

            if staff.isStaff {
                NavigationLink {
                    AresModerationCenterView()
                } label: {
                    actionRow("Moderation Center", subtitle: "Reports, members and groups.",
                              icon: "shield.lefthalf.filled", badge: nil)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Icon, title, short description and chevron, with an optional count
    /// capsule like AI Coach's "awaiting approval" badge.
    private func actionRow(_ title: LocalizedStringKey, subtitle: LocalizedStringKey, icon: String, badge: Int?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(AresPalette.accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .fontWeight(.semibold)
                Text(subtitle)
                    .font(.caption)
            }
            Spacer()
            if let badge, badge > 0 {
                Text("\(badge)")
                    .font(.caption.bold())
                    .monospacedDigit()
                    .foregroundStyle(AresPalette.onAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(AresPalette.accent, in: Capsule())
            }
            Image(systemName: "chevron.right")
                .font(.caption)
        }
        .padding()
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .foregroundStyle(AresPalette.label)
    }

    @ViewBuilder
    private var suspendedNotice: some View {
        if staff.isSuspended {
            AresCard {
                Label {
                    Text("Your account is suspended from posting.")
                } icon: {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(AresPalette.destructive)
                }
                .font(.subheadline.weight(.semibold))
                if let reason = staff.suspensionReason, !reason.isEmpty {
                    Text(verbatim: reason)
                        .font(.subheadline)
                }
            }
        }
    }

    /// The five most liked posts of the last 7 days.
    @ViewBuilder
    private var trendingSection: some View {
        let trending = store.trendingPosts.filter { store.isVisibleInFeed($0) }.prefix(5).map { store.latest($0) }
        if !trending.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Trending This Week")
                    .font(.title3)
                    .fontWeight(.bold)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(trending, id: \.id) { post in
                            NavigationLink {
                                CommunityPostDetailView(store: store, post: post)
                            } label: {
                                trendingCard(post)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    private func trendingCard(_ post: CommunityPostModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: post.username)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(verbatim: post.content)
                .font(.subheadline)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Label {
                Text(verbatim: store.likes(for: post).formatted()).monospacedDigit()
            } icon: {
                Image(systemName: "heart.fill").foregroundStyle(AresPalette.accent)
            }
            .font(.caption.weight(.semibold))
        }
        .padding()
        .frame(width: 220, height: 150, alignment: .topLeading)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var feedSection: some View {
        let posts = visiblePosts
        // Lazy: only the posts near the screen are built.
        return LazyVStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Community Feed")
                        .font(.title3)
                        .fontWeight(.bold)
                    Text("Latest posts from members.")
                        .font(.caption)
                }
                Spacer()
                sortMenu
            }

            categoryPills

            if filter == .following && store.isLoadingFollowing && posts.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
            } else if posts.isEmpty && !store.isLoading {
                emptyFeed
            }

            ForEach(posts, id: \.id) { post in
                postCard(post)
            }
        }
    }

    @ViewBuilder
    private var emptyFeed: some View {
        if filter == .following {
            ContentUnavailableView(
                "No posts from people you follow",
                systemImage: "person.2",
                description: Text("Open a member's profile and tap Follow.")
            )
            .padding(.top, 12)
        } else {
            let showingEverything = filter == .all && sort == .newest
            ContentUnavailableView(
                showingEverything ? LocalizedStringKey("No posts yet") : LocalizedStringKey("No matching posts"),
                systemImage: "text.bubble",
                description: Text(showingEverything
                                  ? LocalizedStringKey("Be the first to share a fitness update.")
                                  : LocalizedStringKey("Try another sort or post type."))
            )
            .padding(.top, 12)
        }
    }

    /// Public groups found by the search, plus matching private groups this member is in.
    private var foundGroups: [GroupModel] {
        let mine = store.groups.filter {
            store.isMember($0)
                && ($0.name.localizedCaseInsensitiveContains(searchQuery)
                    || $0.description.localizedCaseInsensitiveContains(searchQuery))
        }
        let mineIDs = Set(mine.compactMap { $0.id })
        return mine + peopleSearch.groups.filter { group in
            guard let id = group.id else { return false }
            return !mineIDs.contains(id)
        }
    }

    /// One search for people, communities and posts. People and communities use
    /// the same search as Home and Achievements.
    private var searchResults: some View {
        let posts = store.searchPosts(searchQuery)
        let people = peopleSearch.people.filter { !store.isBlocked($0.id) }
        let groups = foundGroups
        return LazyVStack(alignment: .leading, spacing: 12) {
            if posts.isEmpty && people.isEmpty && groups.isEmpty {
                if store.isLoadingSearch || peopleSearch.isSearching {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                } else {
                    ContentUnavailableView.search(text: searchQuery)
                }
            }
            if !people.isEmpty {
                Text("People").font(.title3.bold())
                ForEach(people) { person in
                    AresPersonRow(person: person)
                        .buttonStyle(.plain)
                        .padding()
                        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            if !groups.isEmpty {
                Text("Communities").font(.title3.bold())
                ForEach(groups, id: \.id) { group in
                    NavigationLink {
                        FitnessGroupDetailView(store: store, group: group)
                    } label: {
                        foundGroupRow(group)
                    }
                    .buttonStyle(.plain)
                }
            }
            if !posts.isEmpty {
                Text("Posts").font(.title3.bold())
                ForEach(posts, id: \.id) { post in
                    postCard(store.latest(post))
                }
            }
        }
    }

    private func foundGroupRow(_ group: GroupModel) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "person.3.fill")
                .font(.title3)
                .foregroundStyle(AresPalette.accent)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: group.name)
                    .font(.body.weight(.semibold))
                Text("\(group.memberCount) members")
                    .font(.caption)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
        }
        .padding()
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .foregroundStyle(AresPalette.label)
    }

    // MARK: Body

    var body: some View {
        feedScreen
            .searchable(text: $searchText.aresClean, prompt: "Search people, communities and posts")
            .onChange(of: searchText) { _, newValue in peopleSearch.update(newValue) }
            .onChange(of: searchQuery.isEmpty) { _, isEmpty in
                if !isEmpty { Task { await store.loadSearchPool() } }
            }
            .onChange(of: filter) { _, newValue in
                if newValue == .following { Task { await store.loadFollowingPosts() } }
            }
            .sheet(item: $shareTarget) { post in
                CommunityShareImageSheet(post: post)
            }
            .sheet(item: $editTarget) { post in
                EditPostView(store: store, post: post)
            }
    }

    private var feedScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if searchQuery.isEmpty {
                    summaryCard

                    suspendedNotice
                    actionsSection
                    trendingSection
                    feedSection
                } else {
                    searchResults
                }

                Text("Report posts that break the rules.")
                    .font(.footnote)
                    .padding(.top, 4)
            }
            .padding()
        }
        .background(AresStyle.background)
        .refreshable {
            store.load(sort: sort)
            if filter == .following { await store.loadFollowingPosts() }
        }
        .overlay {
            if store.isLoading && store.posts.isEmpty && searchQuery.isEmpty {
                ProgressView("Loading community feed…")
            }
        }
        .navigationTitle("Community")
        .tint(AresPalette.accent)
        .foregroundStyle(AresPalette.label)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingComposer = true } label: {
                    AresToolbarIcon(systemName: "plus")
                }
                .accessibilityLabel("New post")
            }
        }
        .aresGlobalNavigationControls()
        .onAppear {
            store.load(sort: sort)
            if filter == .following { Task { await store.loadFollowingPosts() } }
        }
        .onChange(of: sort) { _, newValue in
            store.load(sort: newValue)
        }
        .sheet(isPresented: $showingComposer) {
            CreateCommunityPostView(store: store)
        }
        .sheet(item: $suspendTarget) { target in
            SuspendMemberSheet(target: target)
        }
        .confirmationDialog("Remove this post?", isPresented: Binding(
            get: { postPendingRemoval != nil }, set: { if !$0 { postPendingRemoval = nil } }
        ), titleVisibility: .visible, presenting: postPendingRemoval) { post in
            Button("Remove post", role: .destructive) { store.removePost(post) }
            Button("Cancel", role: .cancel) { }
        } message: { _ in
            Text("It will be deleted for everyone. This can't be undone.")
        }
        .confirmationDialog(
            String(format: AresL10n.tr("Ban %@ from %@?"), banTarget?.name ?? "", banTarget?.group.name ?? ""),
            isPresented: Binding(get: { banTarget != nil }, set: { if !$0 { banTarget = nil } }),
            titleVisibility: .visible,
            presenting: banTarget
        ) { target in
            Button("Ban from Group", role: .destructive) {
                Task {
                    if let error = await store.ban(userID: target.userID, name: target.name, from: target.group) {
                        store.message = error
                    }
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: { _ in
            Text("They'll be removed and can't rejoin or be invited until you unban them.")
        }
        .alert("Community", isPresented: Binding(
            get: { store.message != nil },
            set: { if !$0 { store.message = nil } }
        )) {
            Button("OK", role: .cancel) { store.message = nil }
        } message: {
            Text(AresL10n.tr(store.message ?? ""))
        }
    }

    // MARK: Feed controls

    /// Sort and time range in one menu, like the sort buttons in Files and Mail.
    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $sort) {
                ForEach(FeedSort.orderOptions) { option in
                    Label(AresL10n.tr(option.title), systemImage: option.symbol).tag(option)
                }
            }
            Section("Show Posts From") {
                Picker("Show Posts From", selection: $sort) {
                    ForEach(FeedSort.rangeOptions) { option in
                        Label(AresL10n.tr(option.title), systemImage: option.symbol).tag(option)
                    }
                }
            }
        } label: {
            Label(AresL10n.tr(sort.title), systemImage: "arrow.up.arrow.down")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
        .accessibilityLabel("Sort posts")
        .accessibilityValue(Text(AresL10n.tr(sort.title)))
    }

    /// Post types as a horizontal row of pills.
    private var categoryPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(FeedFilter.allCases) { item in
                    let isSelected = item == filter
                    Button {
                        withAnimation(.snappy) { filter = item }
                    } label: {
                        Label(AresL10n.tr(item.title), systemImage: item.symbol)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .foregroundStyle(isSelected ? AresPalette.onAccent : AresPalette.label)
                            .background(isSelected ? AresPalette.accent : AresPalette.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .scrollClipDisabled()
    }

    // MARK: Post card (same layout as the Achievements entry cards)

    private func postCard(_ post: CommunityPostModel) -> some View {
        AresCard {
            if let group = store.group(for: post) {
                NavigationLink {
                    FitnessGroupDetailView(store: store, group: group)
                } label: {
                    GroupPostTag(group: group)
                }
                .buttonStyle(.plain)
            }

            HStack(alignment: .top) {
                NavigationLink {
                    CommunityProfileView(store: store, userID: post.userId, name: post.username)
                } label: {
                    HStack(alignment: .top) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.title2)
                        VStack(alignment: .leading, spacing: 3) {
                            CommunityMemberName(userID: post.userId, name: post.username, streak: post.currentStreak)
                            Text(post.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                            if post.editedAt != nil {
                                Text("Edited").font(.caption)
                            }
                            Label {
                                Text(AresL10n.tr(post.type))
                            } icon: {
                                Image(systemName: FeedFilter.symbol(for: post.type))
                                    .foregroundStyle(AresPalette.accent)
                            }
                            .font(.caption2.weight(.semibold))
                        }
                        Spacer(minLength: 6)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Hidden on your own posts.
                AresFollowButton(userID: post.userId, isCompact: true)
            }

            NavigationLink {
                CommunityPostDetailView(store: store, post: post)
            } label: {
                VStack(alignment: .leading, spacing: 11) {
                    CommunityText(text: post.content)
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                    if let stats = post.healthStats { CommunityHealthStatsCard(stats: stats) }
                    CommunityPostPhotos(post: post, maxHeight: 220)
                }
            }
            .buttonStyle(.plain)

            // Outside the link, so tapping plays the video instead of opening the post.
            if let videoLink = post.videoURL {
                CommunityPostVideo(link: videoLink, maxHeight: 220)
            }
            if let workout = post.workout { CommunityWorkoutCard(workout: workout) }
            CommunityPollView(store: store, post: post)

            HStack(spacing: 22) {
                Button {
                    store.toggleLike(post)
                } label: {
                    Label(
                        "\(store.likes(for: post))",
                        systemImage: store.likedPostIDs.contains(post.id ?? "") ? "heart.fill" : "heart"
                    )
                }
                .accessibilityLabel("Like")
                NavigationLink {
                    CommunityPostDetailView(store: store, post: post)
                } label: {
                    Label("\(post.commentsCount)", systemImage: "bubble.right")
                }
                .accessibilityLabel("Comments")
                if store.canShareAsImage(post) {
                    Button {
                        shareTarget = post
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share as Image")
                }
                Spacer()
                Button {
                    store.toggleSaved(post)
                } label: {
                    Image(systemName: store.savedPostIDs.contains(post.id ?? "") ? "bookmark.fill" : "bookmark")
                }
                .accessibilityLabel("Save post")
                if store.isMine(post) || staff.isStaff || store.managesGroup(of: post) {
                    Menu {
                        if store.isMine(post) && post.poll == nil {
                            Button("Edit Post", systemImage: "pencil") { editTarget = post }
                        }
                        Button(store.isMine(post) ? "Delete Post" : "Remove post", systemImage: "trash", role: .destructive) {
                            postPendingRemoval = post
                        }
                        if let group = store.group(for: post), store.canManage(group),
                           post.userId != store.userID, post.userId != group.ownerId {
                            Button("Ban from Group", systemImage: "hand.raised") {
                                banTarget = GroupBanTarget(userID: post.userId, name: post.username, group: group)
                            }
                        }
                        if staff.isStaff && post.userId != store.userID {
                            Button("Suspend author", systemImage: "person.crop.circle.badge.xmark") {
                                suspendTarget = SuspendTarget(userID: post.userId, name: post.username)
                            }
                        }
                    } label: {
                        Image(systemName: staff.isStaff && !store.isMine(post) ? "shield.lefthalf.filled" : "ellipsis.circle")
                    }
                    .accessibilityLabel("Post actions")
                }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
            .foregroundStyle(AresPalette.label)
            .frame(minHeight: 44)
        }
    }
}

/// Sort order and time range for the Community feed (one menu).
private enum FeedSort: String, CaseIterable, Identifiable {
    case newest, oldest, top, thisWeek, thisMonth, thisYear

    var id: String { rawValue }

    static let orderOptions: [FeedSort] = [.newest, .oldest, .top]
    static let rangeOptions: [FeedSort] = [.thisWeek, .thisMonth, .thisYear]

    var title: String {
        switch self {
        case .newest: return "Newest"
        case .oldest: return "Oldest"
        case .top: return "Top Posts"
        case .thisWeek: return "This Week"
        case .thisMonth: return "This Month"
        case .thisYear: return "This Year"
        }
    }

    var symbol: String {
        switch self {
        case .newest: return "arrow.down"
        case .oldest: return "arrow.up"
        case .top: return "heart"
        case .thisWeek: return "calendar.day.timeline.left"
        case .thisMonth: return "calendar"
        case .thisYear: return "calendar.badge.clock"
        }
    }

    /// Start of the current calendar week, month or year; nil for the sort orders.
    var since: Date? {
        let calendar = Calendar.current
        let now = Date()
        switch self {
        case .thisWeek: return calendar.dateInterval(of: .weekOfYear, for: now)?.start
        case .thisMonth: return calendar.dateInterval(of: .month, for: now)?.start
        case .thisYear: return calendar.dateInterval(of: .year, for: now)?.start
        default: return nil
        }
    }

    func includes(_ date: Date) -> Bool {
        guard let since else { return true }
        return date >= since
    }
}

/// A group-post author picked for a ban from the feed.
private struct GroupBanTarget: Identifiable {
    let userID: String
    let name: String
    let group: GroupModel
    var id: String { userID + "_" + (group.id ?? "") }
}

/// "Posted in" label at the top of a group post, linking to the group.
private struct GroupPostTag: View {
    let group: GroupModel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: group.isPublic ? "person.2.fill" : "lock.fill")
                .foregroundStyle(AresPalette.accent)
            Text(String(format: AresL10n.tr("Posted in %@"), group.name))
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(AresPalette.label)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AresPalette.cardInset, in: Capsule())
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the group")
    }
}

// MARK: - Saved Community Posts

private struct SavedCommunityPostsView: View {
    @ObservedObject var store: CommunityStore

    var body: some View {
        Group {
            if store.isLoadingSavedPosts && store.savedPosts.isEmpty {
                ProgressView("Loading saved posts…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.visibleSavedPosts.isEmpty {
                ContentUnavailableView(
                    "No saved posts yet",
                    systemImage: "bookmark",
                    description: Text("Bookmarked posts appear here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Your collection")
                                    .font(.title3.bold())
                                    .foregroundStyle(AresPalette.label)
                                Text("Posts you bookmarked in the Ares community.")
                                    .font(.subheadline)
                                    .foregroundStyle(AresPalette.label)
                            }
                            Spacer()
                            Text("\(store.visibleSavedPosts.count)")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(AresPalette.onAccent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(AresPalette.accent, in: Capsule())
                        }
                        .padding(.horizontal, 3)

                        ForEach(store.visibleSavedPosts, id: \.id) { post in
                            AresCard {
                                HStack(spacing: 10) {
                                    Image(systemName: "person.crop.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(AresPalette.label)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(post.username)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(AresPalette.label)
                                        Text(post.createdAt, style: .relative)
                                            .font(.caption)
                                            .foregroundStyle(AresPalette.label)
                                    }
                                    Spacer()
                                    Button {
                                        store.toggleSaved(post)
                                    } label: {
                                        Label("Remove", systemImage: "bookmark.slash")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(AresPalette.label)
                                }

                                NavigationLink {
                                    CommunityPostDetailView(store: store, post: post)
                                } label: {
                                    VStack(alignment: .leading, spacing: 10) {
                                        CommunityText(text: post.content)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .multilineTextAlignment(.leading)
                                            .foregroundStyle(AresPalette.label)
                                        if let stats = post.healthStats { CommunityHealthStatsCard(stats: stats) }
                                        CommunityPostPhotos(post: post, maxHeight: 220)
                                    }
                                }
                                .buttonStyle(.plain)

                                if let videoLink = post.videoURL {
                                    CommunityPostVideo(link: videoLink, maxHeight: 220)
                                }
                                if let workout = post.workout { CommunityWorkoutCard(workout: workout) }
                                CommunityPollView(store: store, post: post)

                                HStack {
                                    Label("\(store.likes(for: post)) likes", systemImage: "heart")
                                    Spacer()
                                    Label("\(post.commentsCount) comments", systemImage: "bubble.right")
                                }
                                .font(.caption)
                                .foregroundStyle(AresPalette.label)
                            }
                        }
                    }
                    .padding()
                }
                .refreshable { await store.refreshSavedPosts() }
            }
        }
        .background(AresStyle.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .navigationTitle("Saved Posts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.loadSavedPosts()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Refresh saved posts")
                .tint(AresPalette.accent)
            }
        }
        .onAppear { store.loadSavedPosts() }
        .alert("Saved Posts", isPresented: Binding(
            get: { store.message != nil },
            set: { if !$0 { store.message = nil } }
        )) {
            Button("OK", role: .cancel) { store.message = nil }
        } message: {
            Text(AresL10n.tr(store.message ?? ""))
        }
    }
}

// MARK: - Create Community Post

private struct CreateCommunityPostView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CommunityStore

    @State private var text = ""
    @State private var selectedGroupID = ""
    @State private var category = "Workout"
    @State private var selectedMedia: [PhotosPickerItem] = []
    @State private var photos: [Data] = []
    /// A picture passed in by another feature, used until the member picks or removes it.
    @State private var attachedImage: Data?
    /// Apple Health numbers shared with the post. The member can't change them.
    private let healthStats: CommunityHealthStats?
    @State private var workout: CommunityWorkout?
    @ObservedObject private var coach = CoachStore.shared
    @State private var videoAttachment: PickedPostVideo?
    @State private var isLoadingMedia = false
    @State private var isPublishing = false
    @State private var photoError: String?
    // Sprint 4
    @State private var hasPoll = false
    @State private var pollOptions = ["", "", "", ""]
    @State private var pollOptionCount = 2
    @State private var showingMentionPicker = false
    @State private var publishError: String?

    /// A post needs text, so shared stats or a workout without a description get a short one.
    private var postText: String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.isEmpty else { return clean }
        if healthStats != nil { return AresL10n.tr("My Apple Health activity") }
        if let workout { return String(format: AresL10n.tr("Try my workout: %@"), workout.title) }
        return ""
    }

    /// Only groups this member is in can be posted to.
    private var joinedGroups: [GroupModel] { store.groups.filter { store.isMember($0) } }
    /// True when the member left or was removed after choosing the group.
    private var lostSelectedGroup: Bool {
        !selectedGroupID.isEmpty && !store.joinedGroupIDs.contains(selectedGroupID)
    }

    /// The filled-in poll options, or nil while the poll isn't ready to post.
    private var readyPollOptions: [String]? {
        guard hasPoll else { return [] }
        let options = pollOptions.prefix(pollOptionCount)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard options.count >= 2, Set(options.map { $0.lowercased() }).count == options.count else { return nil }
        return options
    }

    static let categories = ["Workout", "Meal", "Gym Milestone", "Personal Record", "Progress", "Challenge", "Achievement", "General"]

    /// `initialText` and `initialCategory` let other features (for example the
    /// Apple Health activity summary) open this screen with a ready-made draft.
    /// The member can still edit everything before publishing.
    /// `initialImage` is a JPEG made in the app, such as a personal best card.
    init(store: CommunityStore, initialText: String = "", initialCategory: String = "Workout", initialImage: Data? = nil, healthStats: CommunityHealthStats? = nil,
         workout: CommunityWorkout? = nil) {
        self.healthStats = healthStats
        _workout = State(initialValue: workout)
        _store = ObservedObject(wrappedValue: store)
        _attachedImage = State(initialValue: initialImage)
        _text = State(initialValue: String(initialText.prefix(500)))
        _category = State(initialValue: initialCategory)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let healthStats {
                    Section {
                        CommunityHealthStatsCard(stats: healthStats)
                            .listRowInsets(EdgeInsets())
                    } footer: {
                        Text("These numbers come from Apple Health and can't be edited.")
                    }
                }

                Section(healthStats == nil ? LocalizedStringKey("Post text") : LocalizedStringKey("Description")) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextEditor(text: $text)
                            .frame(minHeight: 120)
                        MentionSuggestions(store: store, text: $text, groupID: selectedGroupID)
                    }
                    Button {
                        showingMentionPicker = true
                    } label: {
                        Label("Mention Someone", systemImage: "at")
                    }
                    HStack {
                        Text("Share a workout, meal or milestone.")
                        Spacer()
                        Text("\(text.count)/500")
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(AresPalette.label)
                }

                mediaSection

                workoutSection

                pollSection

                Section("Post category") {
                    Picker("Category", selection: $category) {
                        ForEach(Self.categories, id: \.self) { item in
                            Text(AresL10n.tr(item)).tag(item)
                        }
                    }
                }

                audienceSection

                publishSection
            }
            .sheet(isPresented: $showingMentionPicker) {
                MentionPicker(store: store, groupID: selectedGroupID) { username in
                    text = CommunityMentions.adding(username, to: text)
                }
            }
            .navigationTitle("Create Post")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            // Restarted when the choice changes, so an older one can't finish last.
            .task(id: selectedMedia) { await loadSelectedMedia() }
        }
        .tint(AresPalette.accent)
    }

    private var mediaSection: some View {
        Section {
            // Videos and several photos need Cloudinary; one photo works either way.
            PhotosPicker(
                selection: $selectedMedia,
                maxSelectionCount: AresCloudinary.isConfigured ? 4 : 1,
                selectionBehavior: .ordered,
                matching: AresCloudinary.isConfigured ? PHPickerFilter.any(of: [.images, .videos]) : PHPickerFilter.images
            ) {
                Label(
                    photos.isEmpty && videoAttachment == nil
                        ? (AresCloudinary.isConfigured ? "Attach Photos or Video" : "Attach Photo")
                        : "Change Attachment",
                    systemImage: "photo.on.rectangle"
                )
            }
            if isLoadingMedia {
                ProgressView()
            }
            if videoAttachment != nil {
                Label("Video attached", systemImage: "video.fill")
                Button("Remove Video", role: .destructive) { selectedMedia = [] }
            }
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(photos.indices, id: \.self) { index in
                            if let image = AresPhotoThumbnails.image(photos[index]) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 120, height: 120)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .accessibilityLabel(String(format: AresL10n.tr("Photo %@ of %@"),
                                                               (index + 1).formatted(), photos.count.formatted()))
                            }
                        }
                    }
                }
                Button(photos.count > 1 ? "Remove Photos" : "Remove Photo", role: .destructive) {
                    attachedImage = nil
                    photos = []
                    selectedMedia = []
                }
            }
            if let photoError {
                Text(AresL10n.tr(photoError)).font(.caption).foregroundStyle(AresPalette.label)
            }
        } header: {
            Text("Media attachment (optional)")
        } footer: {
            if AresCloudinary.isConfigured {
                Text("Up to 4 photos, or one video.")
            }
        }
    }

    /// Prepares the chosen photos, or the chosen video, for publishing.
    private func loadSelectedMedia() async {
        if let url = videoAttachment?.url { try? FileManager.default.removeItem(at: url) }
        videoAttachment = nil
        photos = []
        photoError = nil
        isLoadingMedia = !selectedMedia.isEmpty
        guard !selectedMedia.isEmpty else {
            if let attachedImage { photos = [attachedImage] }
            return
        }
        attachedImage = nil
        // A newer choice sets this itself.
        defer { if !Task.isCancelled { isLoadingMedia = false } }
        do {
            // A video: keep it as a file and upload it when the post is published.
            if let item = selectedMedia.first(where: { $0.supportedContentTypes.contains { $0.conforms(to: .movie) } }) {
                guard let video = try await item.loadTransferable(type: PickedPostVideo.self) else {
                    photoError = "The selected video could not be prepared."
                    return
                }
                let size = (try? video.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard !Task.isCancelled, size <= AresCloudinary.maxVideoBytes else {
                    try? FileManager.default.removeItem(at: video.url)
                    if !Task.isCancelled {
                        photoError = "This file is too large to upload. Choose a shorter video or a smaller photo."
                    }
                    return
                }
                videoAttachment = video
                if selectedMedia.count > 1 { photoError = "Only the video is attached. A post can have photos or a video." }
                return
            }

            var prepared: [Data] = []
            for item in selectedMedia {
                guard let raw = try await item.loadTransferable(type: Data.self),
                      let compressed = Self.compressedJPEG(from: raw) else {
                    if !Task.isCancelled { photoError = "The selected image could not be prepared." }
                    return
                }
                prepared.append(compressed)
            }
            if !Task.isCancelled { photos = prepared }
        } catch {
            if !Task.isCancelled { photoError = error.localizedDescription }
        }
    }

    private var audienceSection: some View {
        Section {
            Picker("Share with", selection: $selectedGroupID) {
                Text("Everyone").tag("")
                ForEach(joinedGroups, id: \.id) { group in
                    Text(group.name).tag(group.id ?? "")
                }
                if lostSelectedGroup {
                    Text("Choose again").tag(selectedGroupID)
                }
            }
        } header: {
            Text("Audience / group")
        } footer: {
            if lostSelectedGroup {
                Text("You're no longer in that group. Choose who to share with.")
                    .foregroundStyle(AresPalette.destructive)
            } else {
                Text("You can only post to groups you've joined.")
            }
        }
    }

    private var publishSection: some View {
        Section {
            Button {
                isPublishing = true
                publishError = nil
                store.publish(
                    text: postText,
                    groupID: selectedGroupID.isEmpty ? nil : selectedGroupID,
                    category: category,
                    photos: photos,
                    video: videoAttachment,
                    pollOptions: readyPollOptions ?? [],
                    healthStats: healthStats,
                    workout: workout
                ) { success in
                    isPublishing = false
                    if success {
                        dismiss()
                    } else {
                        // Show the problem here; an alert behind this sheet wouldn't be seen.
                        publishError = store.message
                        store.message = nil
                    }
                }
            } label: {
                HStack {
                    Spacer()
                    if isPublishing { ProgressView() }
                    else { Text("Publish Post").fontWeight(.semibold) }
                    Spacer()
                }
            }
            .disabled(isPublishing || isLoadingMedia || lostSelectedGroup || readyPollOptions == nil || postText.isEmpty || text.count > 500)
        } footer: {
            if let publishError {
                Text(AresL10n.tr(publishError)).foregroundStyle(AresPalette.destructive)
            }
        }
    }

    @ViewBuilder
    private var workoutSection: some View {
        if workout != nil || !coach.plans.isEmpty {
            Section {
                if let workout {
                    CommunityWorkoutCard(workout: workout, showsButton: false)
                        .listRowInsets(EdgeInsets())
                    Button("Remove Workout", role: .destructive) { self.workout = nil }
                } else {
                    Menu {
                        ForEach(coach.plans) { plan in
                            Button(CoachText.t(plan.title)) { workout = CommunityWorkout(plan: plan) }
                        }
                    } label: {
                        Label("Attach a Workout", systemImage: "dumbbell")
                    }
                }
            } header: {
                Text("Workout (optional)")
            } footer: {
                Text("Members can save your plan and train with it.")
            }
        }
    }

    private var pollSection: some View {
        Section {
            Toggle(isOn: $hasPoll) {
                Label("Add a Poll", systemImage: "chart.bar.xaxis")
            }
            if hasPoll {
                ForEach(0..<pollOptionCount, id: \.self) { index in
                    TextField(String(format: AresL10n.tr("Option %@"), (index + 1).formatted()), text: $pollOptions[index])
                        .onChange(of: pollOptions[index]) { _, value in
                            if value.count > 40 { pollOptions[index] = String(value.prefix(40)) }
                        }
                }
                if pollOptionCount < 4 {
                    Button("Add Option", systemImage: "plus.circle") { pollOptionCount += 1 }
                }
                if pollOptionCount > 2 {
                    Button("Remove Last Option", systemImage: "minus.circle", role: .destructive) {
                        pollOptionCount -= 1
                        pollOptions[pollOptionCount] = ""
                    }
                }
            }
        } header: {
            Text("Poll (optional)")
        } footer: {
            if hasPoll {
                Text("Your post text is the question. Add 2 to 4 different options.")
            }
        }
    }

    private static func compressedJPEG(from rawData: Data) -> Data? {
        guard let original = UIImage(data: rawData) else { return nil }
        let originalSize = original.size
        let longestSide = max(originalSize.width, originalSize.height)
        guard longestSide > 0 else { return nil }

        var dimension = min(longestSide, 1280)
        for _ in 0..<7 {
            let ratio = dimension / longestSide
            let size = CGSize(width: originalSize.width * ratio, height: originalSize.height * ratio)
            UIGraphicsBeginImageContextWithOptions(size, true, 1)
            original.draw(in: CGRect(origin: .zero, size: size))
            let resized = UIGraphicsGetImageFromCurrentImageContext()
            UIGraphicsEndImageContext()

            if let data = resized?.jpegData(compressionQuality: 0.48), data.count <= 430_000 {
                return data
            }
            dimension *= 0.82
        }
        return original.jpegData(compressionQuality: 0.25).flatMap { $0.count <= 430_000 ? $0 : nil }
    }
}

/// Sprint 4: change the text and category of your own post.
private struct EditPostView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CommunityStore
    let post: CommunityPostModel

    @State private var text: String
    @State private var category: String
    @State private var isSaving = false
    @State private var errorText: String?

    init(store: CommunityStore, post: CommunityPostModel) {
        _store = ObservedObject(wrappedValue: store)
        self.post = post
        _text = State(initialValue: post.content)
        _category = State(initialValue: post.type)
    }

    private var categories: [String] {
        let all = CreateCommunityPostView.categories
        return all.contains(post.type) ? all : [post.type] + all
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 140)
                    MentionSuggestions(store: store, text: $text, groupID: post.groupId)
                } header: {
                    Text("Post text")
                } footer: {
                    Text(verbatim: "\(text.count)/500").monospacedDigit()
                }
                Section("Post category") {
                    Picker("Category", selection: $category) {
                        ForEach(categories, id: \.self) { item in
                            Text(AresL10n.tr(item)).tag(item)
                        }
                    }
                }
                if let errorText {
                    Text(AresL10n.tr(errorText)).foregroundStyle(AresPalette.destructive)
                }
            }
            .navigationTitle("Edit Post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { save() }
                            .disabled(text.count > 500 || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        .tint(AresPalette.accent)
    }

    private func save() {
        isSaving = true
        Task {
            errorText = await store.editPost(post, text: text, category: category)
            isSaving = false
            if errorText == nil { dismiss() }
        }
    }
}

// MARK: - Post detail, likes, comments and replies

private struct CommunityPostDetailView: View {
    @ObservedObject var store: CommunityStore
    let post: CommunityPostModel

    @State private var comments: [CommunityComment] = []
    @State private var replyToID: String?
    @State private var replyToName = ""
    @State private var draft = ""
    @State private var isSending = false
    @State private var localError: String?
    @State private var confirmPostRemoval = false
    @State private var commentPendingRemoval: CommunityComment?
    @State private var suspendTarget: SuspendTarget?
    // Sprint 4
    @State private var mentionedMember: MentionedMember?
    @State private var shareTarget: CommunityPostModel?
    @State private var editTarget: CommunityPostModel?
    @State private var confirmBlock = false
    @State private var showingMentionPicker = false
    @ObservedObject private var staff = AresStaffSession.shared
    @Environment(\.dismiss) private var dismiss

    private let db = Firestore.firestore()

    private var currentPost: CommunityPostModel {
        store.latest(store.posts.first(where: { $0.id == post.id }) ?? post)
    }

    /// Comments that aren't replies, and replies whose comment was deleted.
    private var topComments: [CommunityComment] {
        let ids = Set(visibleComments.map(\.id))
        return visibleComments.filter { comment in comment.parentID.map { !ids.contains($0) } ?? true }
    }

    /// Comments from members this person didn't block.
    private var visibleComments: [CommunityComment] {
        comments.filter { !store.isBlocked($0.userID) }
    }

    private func openMention(_ username: String) {
        Task {
            if let member = await store.member(named: username) {
                mentionedMember = member
            } else {
                localError = "No member has that username."
            }
        }
    }

    var body: some View {
        postScreen
            .navigationDestination(item: $mentionedMember) { member in
                CommunityProfileView(store: store, userID: member.id, name: member.name)
            }
            .sheet(item: $shareTarget) { post in
                CommunityShareImageSheet(post: post)
            }
            .sheet(item: $editTarget) { post in
                EditPostView(store: store, post: post)
            }
            .sheet(isPresented: $showingMentionPicker) {
                MentionPicker(store: store, groupID: post.groupId) { username in
                    draft = CommunityMentions.adding(username, to: draft)
                }
            }
            .confirmationDialog(
                String(format: AresL10n.tr("Block %@?"), currentPost.username),
                isPresented: $confirmBlock, titleVisibility: .visible
            ) {
                Button("Block Member", role: .destructive) {
                    Task {
                        localError = await store.block(memberID: currentPost.userId, name: currentPost.username)
                        if localError == nil { dismiss() }
                    }
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("You won't see their posts, comments or activity. They aren't told.")
            }
    }

    private var postScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AresCard {
                    HStack(alignment: .top) {
                        NavigationLink {
                            CommunityProfileView(store: store, userID: currentPost.userId, name: currentPost.username)
                        } label: {
                            HStack(alignment: .top) {
                                Image(systemName: "person.crop.circle.fill")
                                    .font(.title2)
                                CommunityMemberName(userID: currentPost.userId, name: currentPost.username, streak: currentPost.currentStreak)
                            }
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        AresFollowButton(userID: currentPost.userId, isCompact: true)
                    }
                    HStack(spacing: 6) {
                        Text(currentPost.createdAt, style: .date)
                        Text(AresL10n.tr(currentPost.type)).bold()
                        if currentPost.editedAt != nil { Text("Edited") }
                    }
                    .font(.caption)
                    .foregroundStyle(AresPalette.label)
                    CommunityText(text: currentPost.content, onMention: openMention)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let stats = currentPost.healthStats { CommunityHealthStatsCard(stats: stats) }
                    CommunityPostPhotos(post: currentPost, maxHeight: 320)
                    if let videoLink = currentPost.videoURL {
                        CommunityPostVideo(link: videoLink, maxHeight: 320)
                    }
                    if let workout = currentPost.workout { CommunityWorkoutCard(workout: workout) }
                    CommunityPollView(store: store, post: currentPost)
                    HStack(spacing: 18) {
                        Button {
                            store.toggleLike(currentPost)
                        } label: {
                            Label(
                                "Like · \(store.likes(for: currentPost))",
                                systemImage: store.likedPostIDs.contains(currentPost.id ?? "") ? "heart.fill" : "heart"
                            )
                        }
                        Button {
                            store.toggleSaved(currentPost)
                        } label: {
                            Label(
                                store.savedPostIDs.contains(currentPost.id ?? "") ? "Saved" : "Save",
                                systemImage: store.savedPostIDs.contains(currentPost.id ?? "") ? "bookmark.fill" : "bookmark"
                            )
                        }
                        Spacer()
                        Menu {
                            if store.isMine(currentPost) {
                                if currentPost.poll == nil {
                                    Button("Edit Post", systemImage: "pencil") { editTarget = currentPost }
                                }
                                Button("Delete Post", systemImage: "trash", role: .destructive) { confirmPostRemoval = true }
                            }
                            if store.canShareAsImage(currentPost) {
                                Button("Share as Image", systemImage: "square.and.arrow.up") { shareTarget = currentPost }
                            }
                            if store.isMine(currentPost) {
                                EmptyView()
                            } else if store.reportedPostIDs.contains(currentPost.id ?? "") {
                                Label("Reported", systemImage: "checkmark")
                            } else {
                                Button("Report Post", systemImage: "flag") { store.report(currentPost) }
                            }
                            if currentPost.userId != store.userID {
                                Button("Block Member", systemImage: "nosign", role: .destructive) { confirmBlock = true }
                            }
                            if !store.isMine(currentPost), staff.isStaff || store.managesGroup(of: currentPost) {
                                Section("Moderation") {
                                    Button("Remove post", systemImage: "trash", role: .destructive) {
                                        confirmPostRemoval = true
                                    }
                                    if staff.isStaff && currentPost.userId != store.userID {
                                        Button("Suspend author", systemImage: "person.crop.circle.badge.xmark") {
                                            suspendTarget = SuspendTarget(userID: currentPost.userId, name: currentPost.username)
                                        }
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel("Post actions")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(AresPalette.label)
                }

                Text("Comments & Replies")
                    .font(.title3.bold())

                if visibleComments.isEmpty {
                    Text("No comments yet. Start the discussion.")
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.label)
                }

                ForEach(topComments) { comment in
                    AresCard {
                        HStack(alignment: .top) {
                            CommunityMemberName(userID: comment.userID, name: comment.author, font: .body.weight(.semibold))
                            Spacer()
                            Text(comment.createdAt, style: .relative)
                                .font(.caption2)
                                .foregroundStyle(AresPalette.label)
                            commentMenu(comment)
                        }
                        CommunityText(text: comment.body, onMention: openMention)
                        Button("Reply") { replyToID = comment.id; replyToName = comment.author }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AresPalette.label)

                        ForEach(visibleComments.filter { $0.parentID == comment.id }) { reply in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "arrow.turn.down.right")
                                    .foregroundStyle(AresPalette.label)
                                VStack(alignment: .leading, spacing: 3) {
                                    CommunityMemberName(userID: reply.userID, name: reply.author, font: .subheadline.bold())
                                    CommunityText(text: reply.body, onMention: openMention).font(.subheadline)
                                }
                                Spacer(minLength: 0)
                                commentMenu(reply)
                            }
                            .padding(.leading, 10)
                        }
                    }
                }

                if replyToID != nil {
                    HStack {
                        Label("Replying to \(replyToName)", systemImage: "arrowshape.turn.up.left")
                            .font(.caption)
                        Spacer()
                        Button("Cancel") { replyToID = nil }
                            .font(.caption)
                    }
                }

                MentionSuggestions(store: store, text: $draft, groupID: post.groupId)

                commentField
            }
            .padding()
        }
        .background(AresStyle.background)
        .navigationTitle("Community Post")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { loadComments() }
        .confirmationDialog("Remove this post?", isPresented: $confirmPostRemoval, titleVisibility: .visible) {
            Button("Remove post", role: .destructive) {
                store.removePost(currentPost) { dismiss() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("It will be deleted for everyone. This can't be undone.")
        }
        .confirmationDialog("Delete this comment?", isPresented: Binding(
            get: { commentPendingRemoval != nil }, set: { if !$0 { commentPendingRemoval = nil } }
        ), titleVisibility: .visible, presenting: commentPendingRemoval) { comment in
            Button("Delete comment", role: .destructive) { deleteComment(comment) }
            Button("Cancel", role: .cancel) { }
        } message: { comment in
            Text(comment.parentID == nil && staff.isStaff
                 ? "The comment and its replies are deleted for everyone."
                 : "It will be deleted for everyone. This can't be undone.")
        }
        .sheet(item: $suspendTarget) { target in
            SuspendMemberSheet(target: target)
        }
        .alert("Post", isPresented: Binding(
            get: { localError != nil || store.message != nil },
            set: { if !$0 { localError = nil; store.message = nil } }
        )) {
            Button("OK", role: .cancel) { localError = nil; store.message = nil }
        } message: {
            Text(AresL10n.tr(localError ?? store.message ?? ""))
        }
    }

    private var commentField: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                showingMentionPicker = true
            } label: {
                Image(systemName: "at")
                    .foregroundStyle(AresPalette.accent)
                    .frame(minWidth: 44, minHeight: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mention Someone")
            TextField("Write a comment or reply…", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
            Button {
                sendComment()
            } label: {
                if isSending { ProgressView() }
                else { Image(systemName: "paperplane.fill") }
            }
            .disabled(isSending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .buttonStyle(.borderedProminent)
            .tint(AresPalette.accent)
            .foregroundStyle(AresPalette.onAccent)
            .accessibilityLabel("Send comment")
        }
    }

    private func commentMenu(_ comment: CommunityComment) -> some View {
        let isMine = comment.userID == store.userID
        return Menu {
            if isMine || staff.isStaff {
                Button("Delete comment", systemImage: "trash", role: .destructive) {
                    commentPendingRemoval = comment
                }
            }
            if !isMine {
                if store.reportedIDs.contains(comment.id) {
                    Label("Reported", systemImage: "checkmark")
                } else {
                    Button("Report Comment", systemImage: "flag") {
                        Task { localError = await store.reportComment(comment, on: post) }
                    }
                }
            }
            if staff.isStaff, !isMine, !comment.userID.isEmpty {
                Button("Suspend author", systemImage: "person.crop.circle.badge.xmark") {
                    suspendTarget = SuspendTarget(userID: comment.userID, name: comment.author)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(AresPalette.label)
                .frame(minWidth: 44, minHeight: 32, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Comment actions")
    }

    private func deleteComment(_ comment: CommunityComment) {
        guard let postID = post.id else { return }
        Task {
            if staff.isStaff {
                do {
                    try await AresModeration.deleteComment(postID: postID, commentID: comment.id)
                } catch {
                    localError = error.localizedDescription
                    return
                }
            } else if let error = await store.deleteOwnComment(comment.id, on: post) {
                localError = error
                return
            }
            loadComments()
            store.load()
        }
    }

    private func loadComments() {
        guard let postID = post.id else { return }
        db.collection("communityPosts").document(postID)
            .collection("comments")
            .order(by: "createdAt")
            .getDocuments { snapshot, error in
                if let error {
                    DispatchQueue.main.async { localError = error.localizedDescription }
                    return
                }
                let values = (snapshot?.documents ?? []).map { document in
                    let data = document.data()
                    return CommunityComment(
                        id: document.documentID,
                        userID: data["userId"] as? String ?? "",
                        author: data["author"] as? String ?? "Ares Member",
                        body: data["body"] as? String ?? "",
                        parentID: data["parentId"] as? String,
                        createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date()
                    )
                }
                DispatchQueue.main.async { comments = values }
            }
    }

    private func sendComment() {
        guard let userID = store.userID, let postID = post.id else {
            localError = "Sign in to comment."
            return
        }
        if AresStaffSession.shared.isSuspended {
            localError = "Your account is suspended from commenting."
            return
        }
        let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 300 else {
            localError = "Comments must contain between 1 and 300 characters."
            return
        }

        isSending = true
        var data: [String: Any] = [
            "userId": userID,
            "author": store.displayName,
            "body": clean,
            "createdAt": FieldValue.serverTimestamp()
        ]
        if let replyToID { data["parentId"] = replyToID }

        let postRef = db.collection("communityPosts").document(postID)
        let commentRef = postRef.collection("comments").document()
        let commentID = commentRef.documentID
        let batch = db.batch()
        batch.setData(data, forDocument: commentRef)
        batch.updateData([
            "commentsCount": FieldValue.increment(Int64(1)),
            "lastCommentId": commentRef.documentID
        ], forDocument: postRef)
        batch.commit { error in
            DispatchQueue.main.async {
                if let error {
                    isSending = false
                    localError = "Could not send comment: \(error.localizedDescription)"
                } else {
                    isSending = false
                    let parentAuthor = comments.first { $0.id == replyToID }?.userID
                    store.recordComment(clean, commentID: commentID, on: post, replyingTo: parentAuthor)
                    draft = ""
                    replyToID = nil
                    replyToName = ""
                    loadComments()
                    store.load()
                }
            }
        }
    }
}

// MARK: - Feed filter

private enum FeedFilter: String, CaseIterable, Identifiable {
    case all, following, workouts, meals, milestones, records, challenges, general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .following: "Following"
        case .workouts: "Workouts"
        case .meals: "Meals"
        case .milestones: "Milestones"
        case .records: "Records"
        case .challenges: "Challenges"
        case .general: "General"
        }
    }

    /// SF Symbol for the filter pill.
    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .following: return "person.2"
        case .workouts: return FeedFilter.symbol(for: "Workout")
        case .meals: return FeedFilter.symbol(for: "Meal")
        case .milestones: return FeedFilter.symbol(for: "Gym Milestone")
        case .records: return FeedFilter.symbol(for: "Personal Record")
        case .challenges: return FeedFilter.symbol(for: "Challenge")
        case .general: return FeedFilter.symbol(for: "General")
        }
    }

    /// SF Symbol shown next to a post's category.
    static func symbol(for type: String) -> String {
        switch type {
        case "Workout": return "figure.strengthtraining.traditional"
        case "Meal": return "fork.knife"
        case "Gym Milestone", "Progress", "Achievement": return "flag.checkered"
        case "Personal Record", "Personal Best": return "trophy"
        case "Challenge": return "flame"
        default: return "text.bubble"
        }
    }

    func matches(_ type: String) -> Bool {
        switch self {
        case .all: return true
        case .following: return true // The feed loads these posts by author.
        case .workouts: return type == "Workout"
        case .meals: return type == "Meal"
        case .milestones: return type == "Gym Milestone" || type == "Progress" || type == "Achievement"
        case .records: return type == "Personal Record" || type == "Personal Best"
        case .challenges: return type == "Challenge"
        case .general: return !FeedFilter.knownTypes.contains(type)
        }
    }

    /// Types that have their own pill; anything else counts as General.
    private static let knownTypes: Set<String> = [
        "Workout", "Meal", "Gym Milestone", "Progress", "Achievement",
        "Personal Record", "Personal Best", "Challenge"
    ]
}

// MARK: - User profile and community activity

private struct CommunityProfileView: View {
    @ObservedObject var store: CommunityStore
    let userID: String
    let name: String

    @State private var posts: [CommunityPostModel] = []
    @State private var isLoading = true
    @State private var suspendTarget: SuspendTarget?
    @State private var confirmBlock = false
    @State private var blockError: String?
    @ObservedObject private var staff = AresStaffSession.shared

    private var isBlocked: Bool { store.isBlocked(userID) }
    private var isMe: Bool { userID == store.userID }
    private var memberRole: AresRole { staff.badge(for: userID) }
    private var totalLikes: Int { posts.reduce(0) { $0 + store.likes(for: $1) } }
    private var totalComments: Int { posts.reduce(0) { $0 + $1.commentsCount } }
    private var streak: Int { CommunityStreak.days(of: posts.map(\.createdAt)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AresCard {
                    HStack(spacing: 14) {
                        AresProfilePhoto(userID: userID, name: name, size: 72,
                                         localData: isMe ? AppSession.active?.currentUser?.profileImageData : nil)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(name).font(.title2.bold())
                            Text(isMe ? "Your profile" : "Ares member")
                                .font(.subheadline)
                                .foregroundStyle(AresPalette.label)
                            AresRoleBadge(role: memberRole)
                            if !isBlocked && streak > 1 {
                                Label {
                                    Text(verbatim: String(format: AresL10n.tr("%@-day posting streak"), streak.formatted()))
                                } icon: {
                                    Image(systemName: "flame.fill").foregroundStyle(Color(uiColor: .systemOrange))
                                }
                                .font(.caption.weight(.semibold))
                            }
                        }
                    }
                    if staff.isStaff && !isMe && !memberRole.isStaff {
                        Button("Suspend member", systemImage: "person.crop.circle.badge.xmark", role: .destructive) {
                            suspendTarget = SuspendTarget(userID: userID, name: name)
                        }
                        .buttonStyle(.bordered)
                        .font(.subheadline.weight(.semibold))
                    }
                    if isBlocked {
                        Label("You blocked this member.", systemImage: "nosign")
                            .font(.subheadline.weight(.semibold))
                        Button("Unblock") {
                            Task { blockError = await store.unblock(userID) }
                        }
                        .buttonStyle(.bordered)
                    } else {
                        AresSocialHeader(userID: userID, isMe: isMe)
                        HStack {
                            statView(value: posts.count, title: "Posts")
                            statView(value: totalLikes, title: "Likes")
                            statView(value: totalComments, title: "Comments")
                        }
                    }
                }

                if isMe && !store.blockedMembers.isEmpty {
                    NavigationLink {
                        BlockedMembersView(store: store)
                    } label: {
                        AresCard {
                            HStack {
                                Label("Blocked Members", systemImage: "nosign")
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }

                if !isBlocked {
                    activitySection
                }
            }
            .padding()
        }
        .background(AresStyle.background)
        .navigationTitle(isMe ? "My Profile" : name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isMe && !isBlocked {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if store.reportedIDs.contains(userID) {
                            Label("Reported", systemImage: "checkmark")
                        } else {
                            Button("Report Member", systemImage: "flag") {
                                Task { blockError = await store.reportMember(userID, name: name) }
                            }
                        }
                        Button("Block Member", systemImage: "nosign", role: .destructive) { confirmBlock = true }
                    } label: {
                        AresToolbarIcon(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Member actions")
                }
            }
        }
        .onAppear(perform: loadPosts)
        .task {
            await store.loadBlockedMembers()
            await staff.loadBadges()
        }
        .sheet(item: $suspendTarget) { target in
            SuspendMemberSheet(target: target)
        }
        .confirmationDialog(
            String(format: AresL10n.tr("Block %@?"), name),
            isPresented: $confirmBlock, titleVisibility: .visible
        ) {
            Button("Block Member", role: .destructive) {
                Task { blockError = await store.block(memberID: userID, name: name) }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("You won't see their posts, comments or activity. They aren't told.")
        }
        .alert("Community", isPresented: Binding(
            get: { blockError != nil }, set: { if !$0 { blockError = nil } }
        )) {
            Button("OK", role: .cancel) { blockError = nil }
        } message: {
            Text(AresL10n.tr(blockError ?? ""))
        }
        .refreshable { loadPosts() }
    }

    @ViewBuilder
    private var activitySection: some View {
        Text(AresL10n.tr(isMe ? "My posts" : "Posts")).font(.title3.bold())

        if isLoading {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
        } else if posts.isEmpty {
            Text(isMe ? "No posts yet." : "No public posts yet.")
                .font(.subheadline)
                .foregroundStyle(AresPalette.label)
        }

        ForEach(posts.filter { !store.deletedPostIDs.contains($0.id ?? "") }.map { store.latest($0) }, id: \.id) { post in
            NavigationLink {
                CommunityPostDetailView(store: store, post: post)
            } label: {
                AresCard {
                    HStack {
                        Text(post.type.uppercased())
                            .font(.caption2.bold())
                            .foregroundStyle(AresPalette.label)
                        Spacer()
                        Text(post.createdAt, style: .date)
                            .font(.caption)
                            .foregroundStyle(AresPalette.label)
                    }
                    CommunityText(text: post.content)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(AresPalette.label)
                    if post.poll != nil {
                        Label("Poll", systemImage: "chart.bar.xaxis")
                            .font(.caption.weight(.semibold))
                    }
                    // The whole card is a link here; the button is on the post itself.
                    if let workout = post.workout { CommunityWorkoutCard(workout: workout, showsButton: false) }
                    if let stats = post.healthStats { CommunityHealthStatsCard(stats: stats) }
                    CommunityPostPhotos(post: post, maxHeight: 180)
                    if let videoLink = post.videoURL {
                        CommunityPostVideo(link: videoLink, maxHeight: 180)
                    }
                    HStack(spacing: 18) {
                        Label("\(store.likes(for: post))", systemImage: "heart")
                        Label("\(post.commentsCount)", systemImage: "bubble.right")
                    }
                    .font(.caption)
                    .foregroundStyle(AresPalette.label)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func statView(value: Int, title: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.title3.bold()).monospacedDigit()
            Text(AresL10n.tr(title)).font(.caption).foregroundStyle(AresPalette.label)
        }
        .frame(maxWidth: .infinity)
    }

    private func loadPosts() {
        store.loadUserPosts(userID: userID) { values in
            posts = values.filter { !store.deletedPostIDs.contains($0.id ?? "") }
            isLoading = false
        }
    }
}

// Reachable from the app-wide More menu, without adding another tab-bar item.
struct AresCommunityMoreView: View {
    @StateObject private var store = CommunityStore()

    var body: some View {
        List {
            if let userID = store.userID {
                NavigationLink {
                    CommunityProfileView(store: store, userID: userID, name: store.displayName)
                } label: {
                    Label("My Community Profile & Activity", systemImage: "person.crop.circle")
                }
            }
            NavigationLink {
                FitnessGroupsView(store: store)
            } label: {
                Label("Fitness Groups", systemImage: "person.3")
            }
        }
        .navigationTitle("Community More")
        .onAppear { store.load() }
    }
}

// MARK: - Fitness groups

private struct FitnessGroupsView: View {
    @ObservedObject var store: CommunityStore
    @State private var searchText = ""
    @State private var showingCreate = false

    private func matches(_ group: GroupModel) -> Bool {
        searchText.isEmpty
            || group.name.localizedCaseInsensitiveContains(searchText)
            || group.description.localizedCaseInsensitiveContains(searchText)
    }

    private var myGroups: [GroupModel] { store.groups.filter { store.isMember($0) && matches($0) } }
    private var otherGroups: [GroupModel] { store.groups.filter { !store.isMember($0) && matches($0) } }

    var body: some View {
        List {
            if myGroups.isEmpty && otherGroups.isEmpty {
                ContentUnavailableView {
                    Label("No groups found", systemImage: "person.3")
                } description: {
                    Text("Create a group for your training partners.")
                } actions: {
                    Button("Create Group") { showingCreate = true }
                        .buttonStyle(.borderedProminent)
                }
            }
            if !myGroups.isEmpty {
                Section("Your Groups") {
                    ForEach(myGroups, id: \.id) { group in groupRow(group) }
                }
            }
            if !otherGroups.isEmpty {
                Section("Discover") {
                    ForEach(otherGroups, id: \.id) { group in groupRow(group) }
                }
            }
        }
        .searchable(text: $searchText.aresClean, prompt: "Search fitness groups")
        .navigationTitle("Fitness Groups")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingCreate = true } label: {
                    AresToolbarIcon(systemName: "plus")
                }
                .accessibilityLabel("Create group")
            }
        }
        .refreshable { store.load() }
        .sheet(isPresented: $showingCreate) {
            CreateGroupView(store: store)
        }
    }

    private func groupRow(_ group: GroupModel) -> some View {
        NavigationLink {
            FitnessGroupDetailView(store: store, group: group)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: group.isPublic ? "person.2.fill" : "lock.fill")
                    .font(.title3)
                    .foregroundStyle(AresPalette.accent)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.name)
                        .fontWeight(.semibold)
                    if !group.description.isEmpty {
                        Text(group.description)
                            .font(.caption)
                            .lineLimit(2)
                    }
                    Text(String(format: AresL10n.tr("%@ members"), group.memberCount.formatted()))
                        .font(.caption)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

private struct FitnessGroupDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CommunityStore
    @ObservedObject private var staff = AresStaffSession.shared
    let group: GroupModel
    @State private var groupPosts: [CommunityPostModel] = []
    @State private var showingInvite = false
    @State private var showingEdit = false
    @State private var editTarget: CommunityPostModel?
    @State private var confirmingLeave = false
    @State private var confirmingDelete = false
    @State private var isDeleting = false
    @State private var isBanned = false
    @State private var postPendingRemoval: CommunityPostModel?
    @State private var banTarget: GroupBanTarget?
    @State private var actionError: String?

    /// The latest copy, so the member count updates after joining or leaving.
    private var current: GroupModel {
        store.allGroups.first { $0.id == group.id } ?? group
    }

    /// The pinned post first, then newest first, without blocked members.
    private var shownPosts: [CommunityPostModel] {
        let visible = groupPosts
            .filter { !store.isBlocked($0.userId) && !store.deletedPostIDs.contains($0.id ?? "") }
            .map { store.latest($0) }
        return visible.filter { isPinned($0) } + visible.filter { !isPinned($0) }
    }

    private func isPinned(_ post: CommunityPostModel) -> Bool {
        post.id != nil && post.id == current.pinnedPostId
    }

    private var isOwner: Bool { store.isOwner(current) }
    private var canManage: Bool { store.canManage(current) }
    /// A private group is closed to anyone who isn't in it (or was removed).
    private var canSeeGroup: Bool { current.isPublic || store.isMember(current) || canManage }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                summaryCard

                if canManage {
                    manageSection
                } else if canSeeGroup {
                    membersLink(subtitle: "See who's in this group.")
                }

                if canSeeGroup {
                    GroupRecapCard(store: store, group: current, posts: shownPosts)

                    GroupPlansSection(store: store, group: current)

                    Text("Group Posts")
                        .font(.title3)
                        .fontWeight(.bold)
                    if shownPosts.isEmpty {
                        Text("No posts in this group yet.")
                    }
                    ForEach(shownPosts, id: \.id) { post in
                        groupPostCard(post)
                    }
                }
            }
            .padding()
        }
        .background(AresStyle.background)
        .foregroundStyle(AresPalette.label)
        .navigationTitle("Group Details")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(isDeleting)
        .overlay {
            if isDeleting {
                ProgressView("Deleting group…")
                    .padding()
                    .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .sheet(isPresented: $showingInvite) {
            InviteMemberSheet(store: store, group: current)
        }
        .sheet(isPresented: $showingEdit) {
            CreateGroupView(store: store, editing: current)
        }
        .sheet(item: $editTarget) { post in
            EditPostView(store: store, post: post)
        }
        .confirmationDialog("Leave this group?", isPresented: $confirmingLeave, titleVisibility: .visible) {
            Button("Leave Group", role: .destructive) {
                Task { actionError = await store.leaveGroup(current) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if !current.isPublic {
                Text("You'll need a new invite to rejoin.")
            }
        }
        .confirmationDialog("Delete this group?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Group", role: .destructive) { deleteGroup() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The group, its posts and its member list will be deleted for everyone. This can't be undone.")
        }
        .confirmationDialog("Remove this post?", isPresented: Binding(
            get: { postPendingRemoval != nil }, set: { if !$0 { postPendingRemoval = nil } }
        ), titleVisibility: .visible, presenting: postPendingRemoval) { post in
            Button("Remove post", role: .destructive) {
                Task {
                    if let error = await store.deletePost(post) {
                        actionError = error
                    } else {
                        groupPosts.removeAll { $0.id == post.id }
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It will be deleted for everyone. This can't be undone.")
        }
        .confirmationDialog(
            String(format: AresL10n.tr("Ban %@ from %@?"), banTarget?.name ?? "", current.name),
            isPresented: Binding(get: { banTarget != nil }, set: { if !$0 { banTarget = nil } }),
            titleVisibility: .visible,
            presenting: banTarget
        ) { target in
            Button("Ban from Group", role: .destructive) {
                Task { actionError = await store.ban(userID: target.userID, name: target.name, from: current) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("They'll be removed and can't rejoin or be invited until you unban them.")
        }
        .alert("Community", isPresented: Binding(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) { actionError = nil }
        } message: {
            Text(AresL10n.tr(actionError ?? ""))
        }
        // Runs again when this member joins, leaves, is removed or is banned.
        .task(id: store.isMember(current)) {
            loadPosts()
            isBanned = store.isMember(current) ? false : await store.isBanned(from: current)
        }
        .refreshable { loadPosts() }
    }

    // MARK: Summary and membership

    private var summaryCard: some View {
        AresCard {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(current.name)
                        .font(.title2.bold())
                    Label(current.isPublic ? LocalizedStringKey("Public group") : LocalizedStringKey("Private group"),
                          systemImage: current.isPublic ? "globe" : "lock.fill")
                        .font(.caption)
                }
                Spacer()
                Image(systemName: "person.2.fill")
                    .font(.title2)
                    .foregroundStyle(AresPalette.accent)
            }
            if !current.description.isEmpty {
                Text(current.description)
            }
            Text(String(format: AresL10n.tr("%@ members"), current.memberCount.formatted()))
                .font(.subheadline.weight(.semibold))

            if store.isMember(current) {
                Button {
                    showingInvite = true
                } label: {
                    Label("Invite Members", systemImage: "person.crop.circle.badge.plus")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(AresPalette.accent)
                .foregroundStyle(AresPalette.onAccent)

                if isOwner {
                    // The owner deletes the group instead of leaving it, so a
                    // group always has someone who can manage it.
                    Label("You own this group.", systemImage: "crown")
                        .font(.footnote.weight(.semibold))
                    Text("To leave, make another member the owner first.")
                        .font(.footnote)
                } else {
                    Button(role: .destructive) {
                        confirmingLeave = true
                    } label: {
                        Label("Leave Group", systemImage: "rectangle.portrait.and.arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            } else if isBanned {
                Label("You're banned from this group.", systemImage: "hand.raised.fill")
                    .font(.subheadline.weight(.semibold))
            } else if current.isPublic {
                Button {
                    store.joinGroup(current)
                } label: {
                    Label("Join Group", systemImage: "person.badge.plus")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(AresPalette.accent)
                .foregroundStyle(AresPalette.onAccent)
            } else {
                Label("Invite only", systemImage: "lock.fill")
                    .font(.subheadline.weight(.semibold))
            }
        }
    }

    // MARK: Management (owner, moderators and admins)

    private var manageSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Manage Group")
                    .font(.title3)
                    .fontWeight(.bold)
                Text(isOwner
                     ? LocalizedStringKey("Only you can see these options.")
                     : LocalizedStringKey("You can manage this group as a moderator."))
                    .font(.caption)
            }

            membersLink(subtitle: "Remove or ban members.")

            if isOwner || staff.isAdmin {
                Button {
                    showingEdit = true
                } label: {
                    manageRow("Edit Group", subtitle: "Name, description and privacy.", icon: "pencil")
                }
                .buttonStyle(.plain)
            }

            NavigationLink {
                GroupBansView(store: store, group: current)
            } label: {
                manageRow("Banned", subtitle: "People who can't join this group.", icon: "hand.raised")
            }
            .buttonStyle(.plain)

            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                Label("Delete Group", systemImage: "trash")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    private func membersLink(subtitle: LocalizedStringKey) -> some View {
        NavigationLink {
            GroupMembersView(store: store, group: current)
        } label: {
            manageRow("Members", subtitle: subtitle, icon: "person.2")
        }
        .buttonStyle(.plain)
    }

    private func manageRow(_ title: LocalizedStringKey, subtitle: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(AresPalette.accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .fontWeight(.semibold)
                Text(subtitle)
                    .font(.caption)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
        }
        .padding()
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .foregroundStyle(AresPalette.label)
    }

    // MARK: Posts

    private func groupPostCard(_ post: CommunityPostModel) -> some View {
        AresCard {
            if isPinned(post) {
                Label {
                    Text("Pinned")
                } icon: {
                    Image(systemName: "pin.fill").foregroundStyle(AresPalette.accent)
                }
                .font(.caption.weight(.semibold))
            }
            HStack(alignment: .top) {
                NavigationLink {
                    CommunityPostDetailView(store: store, post: post)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        CommunityMemberName(userID: post.userId, name: post.username,
                                            font: .body.weight(.semibold),
                                            isGroupOwner: post.userId == current.ownerId,
                                            streak: post.currentStreak)
                        Text(post.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                if canManage || store.isMine(post) {
                    Menu {
                        if canManage {
                            Button(isPinned(post) ? "Unpin Post" : "Pin to Top",
                                   systemImage: isPinned(post) ? "pin.slash" : "pin") {
                                Task { actionError = await store.setPinnedPost(isPinned(post) ? nil : post, in: current) }
                            }
                        }
                        if store.isMine(post) && post.poll == nil {
                            Button("Edit Post", systemImage: "pencil") { editTarget = post }
                        }
                        Button(store.isMine(post) ? "Delete Post" : "Remove post", systemImage: "trash", role: .destructive) {
                            postPendingRemoval = post
                        }
                        if canManage && post.userId != store.userID && post.userId != current.ownerId {
                            Button("Ban from Group", systemImage: "hand.raised") {
                                banTarget = GroupBanTarget(userID: post.userId, name: post.username, group: current)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Post actions")
                }
            }

            NavigationLink {
                CommunityPostDetailView(store: store, post: post)
            } label: {
                VStack(alignment: .leading, spacing: 11) {
                    CommunityText(text: post.content)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                    if let stats = post.healthStats { CommunityHealthStatsCard(stats: stats) }
                    CommunityPostPhotos(post: post, maxHeight: 180)
                }
            }
            .buttonStyle(.plain)

            if let videoLink = post.videoURL {
                CommunityPostVideo(link: videoLink, maxHeight: 180)
            }
            if let workout = post.workout { CommunityWorkoutCard(workout: workout) }
            CommunityPollView(store: store, post: post)
        }
    }

    private func loadPosts() {
        guard let groupID = group.id else { return }
        store.loadGroupPosts(groupID: groupID) { groupPosts = $0 }
    }

    private func deleteGroup() {
        isDeleting = true
        Task {
            let error = await store.deleteGroup(current)
            isDeleting = false
            if let error {
                actionError = error
            } else {
                dismiss()
            }
        }
    }
}

/// What happened in the group since Sunday: steps, posts and who stood out.
private struct GroupRecapCard: View {
    @ObservedObject var store: CommunityStore
    let group: GroupModel
    /// Every post in the group this member can see.
    let posts: [CommunityPostModel]

    @ObservedObject private var health = AresHealthManager.shared
    @State private var steps: [StepsEntry] = []
    @State private var addsSteps = false
    @State private var isWorking = false
    @State private var errorText: String?

    private var weekPosts: [CommunityPostModel] { posts.filter { $0.createdAt >= store.recapWeekStart } }

    var body: some View {
        let week = weekPosts
        let authors = Dictionary(grouping: week, by: \.userId)
        let mostActive = authors.values.max { $0.count < $1.count }
        let mostLiked = week.filter { store.likes(for: $0) > 0 }.max { store.likes(for: $0) < store.likes(for: $1) }

        AresCard {
            HStack(alignment: .firstTextBaseline) {
                Text("Weekly Recap")
                    .font(.title3)
                    .fontWeight(.bold)
                Spacer()
                Text("Since Sunday").font(.caption)
            }

            HStack {
                stat(steps.reduce(0) { $0 + $1.steps }, "Steps")
                stat(week.count, "Posts")
                stat(authors.count, "Members posted")
            }

            if let top = steps.first, top.steps > 0 {
                row("Top stepper", name: top.name,
                    value: String(format: AresL10n.tr("%@ steps"), top.steps.formatted()), icon: "figure.walk")
            }
            if let mostActive, let first = mostActive.first {
                row("Most active", name: first.username,
                    value: String(format: AresL10n.tr("Posts: %@"), mostActive.count.formatted()), icon: "text.bubble")
            }
            if let mostLiked {
                NavigationLink {
                    CommunityPostDetailView(store: store, post: mostLiked)
                } label: {
                    row("Most liked", name: mostLiked.username,
                        value: String(format: AresL10n.tr("Likes: %@"), store.likes(for: mostLiked).formatted()),
                        detail: mostLiked.content, icon: "heart.fill", opens: true)
                }
                .buttonStyle(.plain)
            }

            if store.isMember(group) {
                Divider()
                if health.state == .connected {
                    Toggle("Add My Steps", isOn: Binding(get: { addsSteps }, set: { setAddsSteps($0) }))
                        .tint(AresPalette.accent)
                        .disabled(isWorking)
                    Text("Members of this group can see your steps for this week.").font(.caption)
                } else {
                    NavigationLink("Connect Apple Health to add your steps") { AresAppleHealthView() }
                        .font(.subheadline)
                }
                if let errorText {
                    Text(verbatim: errorText).font(.caption).foregroundStyle(AresPalette.destructive)
                }
            }
        }
        .task(id: store.isMember(group)) { await load() }
    }

    private func stat(_ value: Int, _ title: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: value.formatted())
                .font(.title3.bold())
                .monospacedDigit()
            Text(title).font(.caption)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func row(_ title: LocalizedStringKey, name: String, value: String, detail: String = "",
                     icon: String, opens: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(AresPalette.accent)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption)
                Text(verbatim: name).font(.subheadline.weight(.semibold))
                if !detail.isEmpty {
                    Text(verbatim: detail).font(.caption).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            Text(verbatim: value).font(.caption.weight(.semibold)).monospacedDigit()
            if opens { Image(systemName: "chevron.right").font(.caption) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        guard let groupID = group.id else { return }
        addsSteps = store.addsRecapSteps(to: groupID)
        steps = await store.loadRecapSteps(groupID: groupID)
    }

    private func setAddsSteps(_ value: Bool) {
        guard let groupID = group.id else { return }
        addsSteps = value
        isWorking = true
        errorText = nil
        Task {
            do {
                try await store.setAddsRecapSteps(value, to: groupID)
            } catch {
                errorText = error.localizedDescription
            }
            await load()
            isWorking = false
        }
    }
}

/// A group's members. The owner and moderators also get Remove and Ban.
private struct GroupMembersView: View {
    @ObservedObject var store: CommunityStore
    let group: GroupModel
    @State private var members: [GroupMember] = []
    @State private var isLoading = true
    @State private var pending: PendingAction?
    @State private var actionError: String?

    /// The latest copy, so the owner changes here after a transfer.
    private var current: GroupModel { store.allGroups.first { $0.id == group.id } ?? group }
    private var canManage: Bool { store.canManage(current) }
    @State private var newOwner: GroupMember?

    private struct PendingAction: Identifiable {
        let member: GroupMember
        let ban: Bool
        var id: String { member.id + (ban ? "_ban" : "_remove") }
    }

    var body: some View {
        List {
            if members.isEmpty && !isLoading {
                ContentUnavailableView("No members", systemImage: "person.2")
            }
            Section {
                ForEach(members) { member in
                    memberRow(member)
                }
            } footer: {
                if canManage {
                    Text("Removed members can join again. Banned members can't join or be invited.")
                }
            }
        }
        .navigationTitle("Members")
        .confirmationDialog(
            String(format: AresL10n.tr("Make %@ the owner?"), newOwner?.name ?? ""),
            isPresented: Binding(get: { newOwner != nil }, set: { if !$0 { newOwner = nil } }),
            titleVisibility: .visible,
            presenting: newOwner
        ) { member in
            Button("Make Owner") {
                Task {
                    actionError = await store.makeOwner(member, of: current)
                    await load()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("They'll manage the group from now on. Only they can give it back.")
        }
        .overlay {
            if isLoading && members.isEmpty { ProgressView() }
        }
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(
            pending.map { action in
                String(format: AresL10n.tr(action.ban ? "Ban %@ from %@?" : "Remove %@ from %@?"),
                       action.member.name, group.name)
            } ?? "",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible,
            presenting: pending
        ) { action in
            Button(action.ban ? "Ban from Group" : "Remove from Group", role: .destructive) {
                Task { await perform(action) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(action.ban
                 ? LocalizedStringKey("They'll be removed and can't rejoin or be invited until you unban them.")
                 : LocalizedStringKey("They can join again later."))
        }
        .alert("Community", isPresented: Binding(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) { actionError = nil }
        } message: {
            Text(AresL10n.tr(actionError ?? ""))
        }
    }

    private func memberRow(_ member: GroupMember) -> some View {
        let isGroupOwner = member.id == current.ownerId
        let isMe = member.id == store.userID
        return HStack(spacing: 12) {
            Image(systemName: "person.crop.circle.fill")
                .font(.title2)
                .foregroundStyle(AresPalette.accent)
            VStack(alignment: .leading, spacing: 2) {
                CommunityMemberName(userID: member.id, name: member.name,
                                    font: .body.weight(.semibold), isGroupOwner: isGroupOwner)
                if !isGroupOwner, let joinedAt = member.joinedAt {
                    Text(String(format: AresL10n.tr("Joined %@"),
                                joinedAt.formatted(date: .abbreviated, time: .omitted)))
                        .font(.caption)
                }
            }
            Spacer()
            if canManage && !isGroupOwner && !isMe {
                Menu {
                    Button("Make Owner", systemImage: "crown") { newOwner = member }
                    Button("Remove from Group", systemImage: "person.badge.minus") {
                        pending = PendingAction(member: member, ban: false)
                    }
                    Button("Ban from Group", systemImage: "hand.raised", role: .destructive) {
                        pending = PendingAction(member: member, ban: true)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(String(format: AresL10n.tr("Actions for %@"), member.name))
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canManage && !isGroupOwner && !isMe {
                Button("Ban", systemImage: "hand.raised") {
                    pending = PendingAction(member: member, ban: true)
                }
                .tint(AresPalette.destructive)
                Button("Remove", systemImage: "person.badge.minus") {
                    pending = PendingAction(member: member, ban: false)
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            members = try await store.loadMembers(of: current)
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func perform(_ action: PendingAction) async {
        let error = action.ban
            ? await store.ban(userID: action.member.id, name: action.member.name, from: group)
            : await store.removeMember(action.member.id, from: group)
        if let error {
            actionError = error
        } else {
            // Read the list again, so it shows who is really in the group.
            await load()
        }
    }
}

/// People banned from a group, with Unban.
private struct GroupBansView: View {
    @ObservedObject var store: CommunityStore
    let group: GroupModel
    @State private var bans: [GroupBan] = []
    @State private var isLoading = true
    @State private var actionError: String?

    var body: some View {
        List {
            if bans.isEmpty && !isLoading {
                ContentUnavailableView("No one is banned", systemImage: "hand.raised",
                                       description: Text("Ban people from a post or the member list."))
            }
            ForEach(bans) { ban in
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.badge.xmark")
                        .font(.title2)
                        .foregroundStyle(AresPalette.destructive)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ban.name)
                            .fontWeight(.semibold)
                        if let bannedAt = ban.bannedAt {
                            Text(String(format: AresL10n.tr("Banned %@"),
                                        bannedAt.formatted(date: .abbreviated, time: .omitted)))
                                .font(.caption)
                        }
                    }
                    Spacer()
                    Button("Unban") {
                        Task {
                            if let error = await store.unban(ban.id, from: group) {
                                actionError = error
                            } else {
                                bans.removeAll { $0.id == ban.id }
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(AresPalette.accent)
                }
            }
        }
        .navigationTitle("Banned")
        .overlay {
            if isLoading && bans.isEmpty { ProgressView() }
        }
        .task { await load() }
        .refreshable { await load() }
        .alert("Community", isPresented: Binding(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) { actionError = nil }
        } message: {
            Text(AresL10n.tr(actionError ?? ""))
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            bans = try await store.loadBans(of: group)
        } catch {
            actionError = error.localizedDescription
        }
    }
}

/// Sprint 3: any member can create a public or private (invite-only) group.
private struct CreateGroupView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CommunityStore
    /// The group being edited, or nil for a new one.
    let editing: GroupModel?
    @State private var name: String
    @State private var description: String
    @State private var isPrivate: Bool
    @State private var isCreating = false
    @State private var errorText: String?

    init(store: CommunityStore, editing: GroupModel? = nil) {
        _store = ObservedObject(wrappedValue: store)
        self.editing = editing
        _name = State(initialValue: editing?.name ?? "")
        _description = State(initialValue: editing?.description ?? "")
        _isPrivate = State(initialValue: editing.map { !$0.isPublic } ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Group") {
                    TextField("Name", text: $name)
                    TextField("Description (optional)", text: $description, axis: .vertical)
                        .lineLimit(2...4)
                }
                Section {
                    Toggle(isOn: $isPrivate) {
                        Label("Private group", systemImage: "lock.fill")
                    }
                } footer: {
                    Text(isPrivate
                         ? LocalizedStringKey("Only people you invite can join.")
                         : LocalizedStringKey("Anyone in Ares can find and join it."))
                }
                if let errorText {
                    Section {
                        Text(errorText)
                            .foregroundStyle(AresPalette.destructive)
                    }
                }
            }
            .tint(AresPalette.accent)
            .navigationTitle(editing == nil ? LocalizedStringKey("New Group") : LocalizedStringKey("Edit Group"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isCreating {
                        ProgressView()
                    } else {
                        Button(editing == nil ? LocalizedStringKey("Create") : LocalizedStringKey("Save")) { create() }
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    private func create() {
        isCreating = true
        errorText = nil
        Task {
            if let editing {
                let error = await store.updateGroup(editing, name: name, description: description, isPublic: !isPrivate)
                isCreating = false
                errorText = error.map { AresL10n.tr($0) }
                if error == nil { dismiss() }
                return
            }
            let created = await store.createGroup(name: name, description: description, isPublic: !isPrivate)
            isCreating = false
            if created {
                // No pop-up: the new group appears under Your Groups.
                dismiss()
            } else {
                errorText = AresL10n.tr(store.message ?? "")
                store.message = nil
            }
        }
    }
}

/// Sprint 3: invite a member to a group by their @username.
private struct InviteMemberSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CommunityStore
    let group: GroupModel
    @State private var username = ""
    @State private var isSending = false
    @State private var result: InviteResult?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 4) {
                        Text(verbatim: "@")
                        TextField("Username", text: $username.aresClean)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.send)
                            .onSubmit(send)
                    }
                } header: {
                    Text(group.name)
                } footer: {
                    Text("They'll see the invite in Community.")
                }

                Section {
                    Button(action: send) {
                        HStack {
                            Text("Send Invite")
                            Spacer()
                            if isSending { ProgressView() }
                        }
                    }
                    .disabled(isSending || AresProfileSync.normalizedUsername(username).isEmpty)

                    switch result {
                    case .sent(let name):
                        Label(String(format: AresL10n.tr("Invite sent to @%@."), name), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(AresPalette.success)
                    case .failed(let reason):
                        Text(reason)
                            .foregroundStyle(AresPalette.destructive)
                    case nil:
                        EmptyView()
                    }
                }
            }
            .tint(AresPalette.accent)
            .navigationTitle("Invite Members")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func send() {
        guard !isSending else { return }
        isSending = true
        Task {
            let outcome = await store.invite(username: username, to: group)
            isSending = false
            result = outcome
            if case .sent = outcome { username = "" }
        }
    }
}

/// Sprint 3: invitations sent to this member, with Join and Decline.
private struct GroupInvitesView: View {
    @ObservedObject var store: CommunityStore
    @State private var working: Set<String> = []

    var body: some View {
        List {
            if store.invites.isEmpty {
                ContentUnavailableView("No invites", systemImage: "envelope",
                                       description: Text("Group invites appear here."))
            } else {
                Section {
                    ForEach(store.invites) { invite in
                        VStack(alignment: .leading, spacing: 10) {
                            Label(invite.groupName, systemImage: "person.2.fill")
                                .font(.headline)
                            Text(String(format: AresL10n.tr("Invited by %@"), invite.fromName))
                                .font(.caption)
                            HStack {
                                Button("Decline", role: .destructive) {
                                    respond(invite, accept: false)
                                }
                                .buttonStyle(.bordered)
                                Spacer()
                                Button("Join Group") {
                                    respond(invite, accept: true)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(AresPalette.accent)
                                .foregroundStyle(AresPalette.onAccent)
                            }
                            .disabled(working.contains(invite.id))
                        }
                        .padding(.vertical, 4)
                    }
                } footer: {
                    Text("Joining adds you to the group straight away.")
                }
            }
        }
        .navigationTitle("Group Invites")
        .onAppear { store.loadInvites() }
        .refreshable { store.loadInvites() }
    }

    private func respond(_ invite: GroupInvite, accept: Bool) {
        working.insert(invite.id)
        Task {
            if accept {
                await store.accept(invite)
            } else {
                await store.decline(invite)
            }
            working.remove(invite.id)
        }
    }
}

// MARK: - Member name

/// A member's name with their @username, and a badge for admins, moderators
/// and the owner of the group being shown.
private struct CommunityMemberName: View {
    let userID: String
    let name: String
    var font: Font = .headline
    var isGroupOwner = false
    /// Days in a row the member has posted. Shown from 2.
    var streak = 0

    @ObservedObject private var staff = AresStaffSession.shared
    @ObservedObject private var cache = AresProfileCache.shared

    var body: some View {
        let handle = cache.profile(userID)?.handle ?? ""
        let role = staff.badge(for: userID)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(verbatim: name)
                    .font(font)
                if streak > 1 { CommunityStreakBadge(days: streak) }
            }
            if !handle.isEmpty {
                Text(verbatim: handle)
                    .font(.caption)
            }
            if role.isStaff || isGroupOwner {
                HStack(spacing: 6) {
                    AresRoleBadge(role: role)
                    if isGroupOwner {
                        Label("Group Owner", systemImage: "key.fill")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(AresPalette.accent.opacity(0.22), in: Capsule())
                    }
                }
            }
        }
        .foregroundStyle(AresPalette.label)
        .multilineTextAlignment(.leading)
        .task(id: userID) {
            if !userID.isEmpty { await cache.loadIfNeeded(userID) }
        }
    }
}

// MARK: - Sprint 4: mentions

/// Finds and marks @usernames in posts and comments.
private enum CommunityMentions {
    static let scheme = "ares-mention:"

    private static let pattern = try? NSRegularExpression(
        pattern: "(?<![A-Za-z0-9._@])@([A-Za-z0-9][A-Za-z0-9._]{2,19})"
    )

    /// Ranges of "@username" and the names without "@". A full stop at the
    /// end of a sentence isn't part of the name.
    static func matches(in text: String) -> [(range: Range<String.Index>, username: String)] {
        guard let pattern else { return [] }
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard var range = Range(match.range, in: text) else { return nil }
            while text[range].hasSuffix(".") {
                range = range.lowerBound..<text.index(before: range.upperBound)
            }
            let username = text[range].dropFirst().lowercased()
            guard username.count >= 3 else { return nil }
            return (range: range, username: username)
        }
    }

    /// Up to 10 different usernames, in order.
    static func usernames(in text: String) -> [String] {
        var found: [String] = []
        for match in matches(in: text) where !found.contains(match.username) {
            found.append(match.username)
        }
        return Array(found.prefix(10))
    }

    /// Text with its mentions in bold, and tappable when `linked`.
    static func attributed(_ text: String, linked: Bool) -> AttributedString {
        var result = AttributedString()
        var position = text.startIndex
        for match in matches(in: text) {
            result += AttributedString(String(text[position..<match.range.lowerBound]))
            var mention = AttributedString(String(text[match.range]))
            mention.inlinePresentationIntent = .stronglyEmphasized
            if linked { mention.link = URL(string: scheme + match.username) }
            result += mention
            position = match.range.upperBound
        }
        result += AttributedString(String(text[position...]))
        return result
    }

    /// Adds "@username " to the end, finishing the name being typed if it
    /// is the start of this one.
    static func adding(_ username: String, to text: String) -> String {
        if let typed = unfinished(in: text), username.hasPrefix(typed.lowercased()),
           let at = text.lastIndex(of: "@") {
            return String(text[..<at]) + "@" + username + " "
        }
        let needsSpace = text.last.map { !$0.isWhitespace } ?? false
        return text + (needsSpace ? " @" : "@") + username + " "
    }

    /// The name being typed at the end of the text ("Great job @tar" gives
    /// "tar", and a lone "@" gives an empty name).
    static func unfinished(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        let name = text[text.index(after: at)...]
        guard name.count <= 20,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_") }) else { return nil }
        if at > text.startIndex {
            let before = text[text.index(before: at)]
            guard !before.isLetter, !before.isNumber else { return nil }
        }
        return String(name)
    }
}

/// Post or comment text with @mentions marked. With `onMention`, tapping a
/// mention opens that member.
private struct CommunityText: View {
    let text: String
    var onMention: (@MainActor (String) -> Void)? = nil

    var body: some View {
        Text(CommunityMentions.attributed(text, linked: onMention != nil))
            .environment(\.openURL, OpenURLAction { url in
                let link = url.absoluteString
                guard link.hasPrefix(CommunityMentions.scheme), let onMention else { return .systemAction }
                onMention(String(link.dropFirst(CommunityMentions.scheme.count)))
                return .handled
            })
    }
}

/// Members matching the @name being typed. Tapping one completes it.
private struct MentionSuggestions: View {
    @ObservedObject var store: CommunityStore
    @Binding var text: String
    var groupID: String?
    @State private var people: [AresPublicProfile] = []

    private var query: String? { CommunityMentions.unfinished(in: text) }

    var body: some View {
        VStack(spacing: 0) {
            if query != nil && !people.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(people) { person in
                            Button {
                                complete(person.username)
                            } label: {
                                HStack(spacing: 6) {
                                    AresProfilePhoto(userID: person.id, name: person.displayName, size: 24)
                                    Text(verbatim: person.handle)
                                        .font(.subheadline.weight(.semibold))
                                }
                                .padding(.horizontal, 10)
                                .frame(minHeight: 44)
                                .background(AresPalette.cardInset, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .task(id: query) {
            guard let query else {
                people = []
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let found = await store.peopleToMention(matching: query, groupID: groupID)
            guard !Task.isCancelled else { return }
            people = found
        }
    }

    private func complete(_ username: String) {
        guard let at = text.lastIndex(of: "@") else { return }
        text = String(text[...at]) + username + " "
    }
}

/// Choose who to mention: the people this member follows (or a private
/// group's members), with search.
private struct MentionPicker: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CommunityStore
    let groupID: String?
    let onPick: (String) -> Void

    @State private var searchText = ""
    @State private var people: [AresPublicProfile] = []
    @State private var isLoading = true

    private var query: String {
        searchText.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            List {
                if people.isEmpty {
                    if isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if query.isEmpty {
                        ContentUnavailableView("Search for a member", systemImage: "at",
                                               description: Text("Type a name or @username."))
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
                ForEach(people) { person in
                    Button {
                        onPick(person.username)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            AresProfilePhoto(userID: person.id, name: person.displayName, size: 40)
                            CommunityMemberName(userID: person.id, name: person.displayName,
                                                font: .body.weight(.semibold))
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .searchable(text: $searchText.aresClean, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Name or @username")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("Mention Someone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task(id: query) {
                isLoading = true
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                let found = await store.peopleToMention(matching: query, groupID: groupID)
                guard !Task.isCancelled else { return }
                people = found
                isLoading = false
            }
        }
        .tint(AresPalette.accent)
    }
}

// MARK: - Sprint 4: polls

/// A post's poll: tap an option to vote, tap another to change it. Results
/// show once the member has voted. Empty for posts without a poll.
private struct CommunityPollView: View {
    @ObservedObject var store: CommunityStore
    let post: CommunityPostModel
    @State private var isVoting = false

    private var result: PollResult? { post.id.flatMap { store.pollResults[$0] } }

    var body: some View {
        if let options = post.poll?.options {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(options.indices, id: \.self) { index in
                    optionRow(options[index], index: index)
                }
                if let result {
                    Text(result.myChoice == nil
                         ? AresL10n.tr("Tap an option to vote.")
                         : String(format: AresL10n.tr("%@ votes"), result.total.formatted()))
                        .font(.caption)
                }
            }
            .foregroundStyle(AresPalette.label)
            .disabled(isVoting)
            .task(id: post.id) {
                if result == nil { await store.loadPoll(for: post) }
            }
        }
    }

    private func optionRow(_ title: String, index: Int) -> some View {
        let isMine = result?.myChoice == index
        let share = shownShare(of: index)
        return Button {
            isVoting = true
            Task {
                await store.vote(index, on: post)
                isVoting = false
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isMine ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(AresPalette.accent)
                Text(verbatim: title)
                    .fontWeight(isMine ? .semibold : .regular)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if let share {
                    Text(verbatim: share.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit()
                        .fontWeight(.semibold)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(alignment: .leading) {
                GeometryReader { area in
                    AresPalette.accent.opacity(0.25)
                        .frame(width: area.size.width * (share ?? 0))
                }
            }
            .background(AresPalette.cardInset)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isMine ? .isSelected : [])
    }

    /// Part of all votes for an option, or nil until the member votes.
    private func shownShare(of index: Int) -> Double? {
        guard let result, result.myChoice != nil, result.total > 0,
              result.counts.indices.contains(index) else { return nil }
        return Double(result.counts[index]) / Double(result.total)
    }
}

// MARK: - Sprint 4: activity list

/// Likes, comments, replies, mentions, new followers and group invites in one
/// list, newest first. Each row opens what it is about; an invite opens
/// Community › Group Invites.
private struct CommunityActivityView: View {
    @ObservedObject var store: CommunityStore
    @State private var isLoading = true
    /// Rows newer than this were new when the list was opened.
    @State private var newSince = Date.distantFuture
    @State private var confirmingClear = false
    @State private var isClearing = false
    @State private var clearError: String?
    @ObservedObject private var notifier = AresCommunityNotifier.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                Toggle("iPhone Notifications", isOn: Binding(
                    get: { notifier.isEnabled },
                    set: { value in Task { await notifier.setEnabled(value) } }
                ))
                .tint(AresPalette.accent)
                if notifier.isBlockedInSettings {
                    Button("Open Settings", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                }
            } footer: {
                Text(notifier.isBlockedInSettings
                     ? LocalizedStringKey("Notifications for Ares are off in Settings.")
                     : LocalizedStringKey("Shows new activity in Notification Center. When Ares is closed, iOS decides how often it can check, so some may arrive late."))
            }

            if store.activity.isEmpty {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    ContentUnavailableView(
                        "No activity yet",
                        systemImage: "bell",
                        description: Text("Likes, comments, mentions, followers and invites appear here.")
                    )
                }
            }
            ForEach(store.activity) { item in
                NavigationLink {
                    destination(for: item)
                } label: {
                    row(item)
                }
            }
        }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Clear Seen") { confirmingClear = true }
                    .disabled(isLoading || isClearing || store.clearableActivity.isEmpty)
            }
        }
        .confirmationDialog("Clear seen activity?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear Seen", role: .destructive) {
                isClearing = true
                Task {
                    clearError = await store.clearSeenActivity()
                    isClearing = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Group invites stay until you join or decline.")
        }
        .alert("Community", isPresented: Binding(
            get: { clearError != nil }, set: { if !$0 { clearError = nil } }
        )) {
            Button("OK", role: .cancel) { clearError = nil }
        } message: {
            Text(AresL10n.tr(clearError ?? ""))
        }
        .task {
            await notifier.refreshPermission()
            guard isLoading else { return }
            await store.loadActivity()
            newSince = store.activitySeenAt
            store.markActivitySeen()
            isLoading = false
        }
        .refreshable {
            store.loadInvites()
            await store.loadActivity()
            store.markActivitySeen()
        }
    }

    @ViewBuilder
    private func destination(for item: CommunityActivity) -> some View {
        switch item.kind {
        case .invite:
            GroupInvitesView(store: store)
        case .follow:
            CommunityProfileView(store: store, userID: item.fromID, name: item.fromName)
        case .like, .comment, .reply, .mention:
            ActivityPostView(store: store, postID: item.postID ?? "")
        }
    }

    private func row(_ item: CommunityActivity) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol(for: item.kind))
                .font(.title3)
                .foregroundStyle(AresPalette.accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.text)
                    .fontWeight(item.createdAt > newSince ? .bold : .regular)
                if !item.detail.isEmpty && item.kind != .invite {
                    Text(verbatim: item.detail)
                        .font(.caption)
                        .lineLimit(2)
                }
                Text(item.createdAt.formatted(.relative(presentation: .named)))
                    .font(.caption)
            }
        }
        .foregroundStyle(AresPalette.label)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func symbol(for kind: CommunityActivity.Kind) -> String {
        switch kind {
        case .like: return "heart.fill"
        case .comment: return "bubble.right.fill"
        case .reply: return "arrowshape.turn.up.left.fill"
        case .mention: return "at"
        case .follow: return "person.fill.badge.plus"
        case .invite: return "envelope.fill"
        }
    }
}

/// Loads the post an activity row is about.
private struct ActivityPostView: View {
    @ObservedObject var store: CommunityStore
    let postID: String
    @State private var post: CommunityPostModel?
    @State private var isLoading = true

    var body: some View {
        Group {
            if let post {
                CommunityPostDetailView(store: store, post: post)
            } else if isLoading {
                ProgressView()
            } else {
                ContentUnavailableView(
                    "Post unavailable",
                    systemImage: "text.bubble",
                    description: Text("It was removed, or you can't see it any more.")
                )
            }
        }
        .task {
            guard post == nil, !postID.isEmpty else {
                isLoading = false
                return
            }
            post = await store.loadPost(id: postID)
            isLoading = false
        }
    }
}

// MARK: - Sprint 4: blocked members

private struct BlockedMembersView: View {
    @ObservedObject var store: CommunityStore
    @State private var errorText: String?

    var body: some View {
        List {
            if store.blockedMembers.isEmpty {
                ContentUnavailableView("No blocked members", systemImage: "nosign")
            }
            Section {
                ForEach(store.blockedMembers) { member in
                    HStack {
                        Text(verbatim: member.name)
                        Spacer()
                        Button("Unblock") {
                            Task { errorText = await store.unblock(member.id) }
                        }
                        .buttonStyle(.bordered)
                        .tint(AresPalette.accent)
                    }
                }
            } footer: {
                if let errorText {
                    Text(AresL10n.tr(errorText)).foregroundStyle(AresPalette.destructive)
                }
            }
        }
        .navigationTitle("Blocked Members")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Sprint 4: share a post as an image

/// Previews the image and opens the iOS share sheet.
private struct CommunityShareImageSheet: View {
    @Environment(\.dismiss) private var dismiss
    let post: CommunityPostModel
    @State private var image: Image?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let image {
                        image
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .accessibilityLabel("Preview")
                        ShareLink(item: image, preview: SharePreview(post.username + " · Ares", image: image)) {
                            Label("Share Image", systemImage: "square.and.arrow.up")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                    }
                }
                .padding()
            }
            .background(AresPalette.background)
            .navigationTitle("Share as Image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(AresPalette.accent)
        .task {
            // The photo has to be loaded first: a rendered view can't wait for a download.
            let media = await loadMedia()
            let renderer = ImageRenderer(content: CommunityShareCard(post: post, media: media))
            renderer.scale = 3
            if let rendered = renderer.uiImage { image = Image(uiImage: rendered) }
        }
    }

    private func loadMedia() async -> UIImage? {
        let inlinePrefix = "data:image/jpeg;base64,"
        if let value = post.imageURL, value.hasPrefix(inlinePrefix) {
            return Data(base64Encoded: String(value.dropFirst(inlinePrefix.count))).flatMap(UIImage.init(data:))
        }
        let link = post.imageURL.flatMap { AresCloudinary.displayURL(for: $0, width: 360) }
            ?? post.videoURL.flatMap { AresCloudinary.videoFrameURL(for: $0) }
        guard let link, let download = try? await URLSession.shared.data(from: link) else { return nil }
        return UIImage(data: download.0)
    }
}

/// The picture that is shared, in the style of the Achievements share card.
private struct CommunityShareCard: View {
    let post: CommunityPostModel
    let media: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(verbatim: "ARES")
                    .font(.system(size: 22, weight: .black, design: .rounded))
                    .tracking(4)
                Spacer()
                Label(AresL10n.tr(post.type), systemImage: FeedFilter.symbol(for: post.type))
                    .font(.footnote.weight(.semibold))
            }
            if let media {
                Image(uiImage: media)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Text(CommunityMentions.attributed(post.content, linked: false))
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let stats = post.healthStats {
                CommunityHealthStatsCard(stats: stats)
                    .environment(\.colorScheme, .dark)
            }
            ForEach(post.poll?.options ?? [], id: \.self) { option in
                Label(option, systemImage: "circle")
                    .font(.subheadline)
            }
            HStack {
                Text(verbatim: post.username)
                    .font(.headline)
                Spacer()
                Text(post.createdAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(width: 360)
        .background(
            LinearGradient(colors: [Color(red: 0.69, green: 0.20, blue: 0.12), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
    }
}

// MARK: - Opened from other parts of Ares

/// Opens a fitness group from outside the Community tab, for example from
/// "Search people and communities" on Home (Services/AresSocial.swift).
/// Same screen as Community › Fitness Groups › a group.
struct AresGroupDestination: View {
    let group: GroupModel

    @StateObject private var store = CommunityStore()

    var body: some View {
        FitnessGroupDetailView(store: store, group: group)
            .task { store.load() }
            .alert("Community", isPresented: Binding(
                get: { store.message != nil },
                set: { if !$0 { store.message = nil } }
            )) {
                Button("OK", role: .cancel) { store.message = nil }
            } message: {
                Text(AresL10n.tr(store.message ?? ""))
            }
    }
}

/// A post, the group invites or the Activity list, opened from a notification.
struct AresCommunityLinkView: View {
    let destination: AresRouter.Destination

    @StateObject private var store = CommunityStore()

    var body: some View {
        Group {
            switch destination {
            case .post(let postID): ActivityPostView(store: store, postID: postID)
            case .groupInvites: GroupInvitesView(store: store)
            default: CommunityActivityView(store: store)
            }
        }
        .task { store.load() }
        .alert("Community", isPresented: Binding(
            get: { store.message != nil },
            set: { if !$0 { store.message = nil } }
        )) {
            Button("OK", role: .cancel) { store.message = nil }
        } message: {
            Text(AresL10n.tr(store.message ?? ""))
        }
    }
}

/// A member's Community profile and posts, opened from outside the Community
/// tab: the Home profile card, people search and Achievements › member profile
/// (Services/AresSocial.swift, Views/Achievements/AchievementsHub.swift).
struct AresMemberProfileDestination: View {
    let userID: String
    let name: String

    @StateObject private var store = CommunityStore()

    var body: some View {
        CommunityProfileView(store: store, userID: userID, name: name)
            .task { store.load() }
            .alert("Community", isPresented: Binding(
                get: { store.message != nil },
                set: { if !$0 { store.message = nil } }
            )) {
                Button("OK", role: .cancel) { store.message = nil }
            } message: {
                Text(AresL10n.tr(store.message ?? ""))
            }
    }
}

/// Opens the normal Create Post screen with a ready-made draft, so other parts of
/// Ares (such as the Apple Health activity summary) can share to Community without
/// duplicating the posting rules. Suspension, group membership, length limits and
/// Firestore rules are all enforced by the same `CommunityStore.publish` path.
struct AresShareToCommunityView: View {
    let draft: String
    var category: String = "Workout"
    var imageData: Data? = nil
    var healthStats: CommunityHealthStats? = nil
    var workout: CommunityWorkout? = nil

    @StateObject private var store = CommunityStore()

    var body: some View {
        CreateCommunityPostView(store: store, initialText: draft, initialCategory: category, initialImage: imageData, healthStats: healthStats, workout: workout)
            .task { store.load() }
            .alert("Community", isPresented: Binding(
                get: { store.message != nil },
                set: { if !$0 { store.message = nil } }
            )) {
                Button("OK", role: .cancel) { store.message = nil }
            } message: {
                Text(AresL10n.tr(store.message ?? ""))
            }
    }
}

// MARK: - Sprint 4: group challenges and events

/// The Challenges and Events part of a group's page.
private struct GroupPlansSection: View {
    @ObservedObject var store: CommunityStore
    let group: GroupModel

    @State private var challenges: [GroupChallenge] = []
    @State private var events: [GroupEvent] = []
    @State private var sheet: PlanSheet?
    @State private var errorText: String?

    private enum PlanSheet: String, Identifiable {
        case challenge, event
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("Challenges", canAdd: store.canManage(group), label: "New Challenge") { sheet = .challenge }
            if challenges.isEmpty {
                Text("No challenges yet.")
            }
            ForEach(challenges.prefix(3)) { challenge in
                NavigationLink {
                    GroupChallengeView(store: store, group: group, challenge: challenge)
                } label: {
                    row(challenge.title,
                        detail: challenge.isOver
                            ? AresL10n.tr("Finished")
                            : String(format: AresL10n.tr("Goal: %@ steps"), challenge.goal.formatted()),
                        icon: "figure.walk")
                }
                .buttonStyle(.plain)
            }

            header("Events", canAdd: store.isMember(group), label: "New Event") { sheet = .event }
                .padding(.top, 8)
            if events.isEmpty {
                Text("No upcoming events.")
            }
            ForEach(events.prefix(5)) { event in
                NavigationLink {
                    GroupEventView(store: store, group: group, event: event)
                } label: {
                    row(event.title, detail: event.startsAt.formatted(date: .abbreviated, time: .shortened), icon: "calendar")
                }
                .buttonStyle(.plain)
            }
            if let errorText {
                Text(AresL10n.tr(errorText)).font(.caption)
            }
        }
        .foregroundStyle(AresPalette.label)
        .onAppear { Task { await load() } }
        .sheet(item: $sheet, onDismiss: { Task { await load() } }) { kind in
            switch kind {
            case .challenge: CreateChallengeView(store: store, groupID: group.id ?? "")
            case .event: CreateEventView(store: store, groupID: group.id ?? "")
            }
        }
    }

    private func header(_ title: LocalizedStringKey, canAdd: Bool, label: LocalizedStringKey, add: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
                .font(.title3)
                .fontWeight(.bold)
            Spacer()
            if canAdd {
                Button(action: add) {
                    AresToolbarIcon(systemName: "plus")
                        .font(.title3)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(label))
            }
        }
    }

    private func row(_ title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(AresPalette.accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).fontWeight(.semibold)
                Text(verbatim: detail).font(.caption)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption)
        }
        .padding()
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }

    private func load() async {
        guard let groupID = group.id else { return }
        do {
            challenges = try await store.loadChallenges(groupID: groupID)
            events = try await store.loadEvents(groupID: groupID)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private struct CreateChallengeView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CommunityStore
    let groupID: String

    @State private var title = ""
    @State private var goal = 100_000
    @State private var days = 7
    @State private var isSaving = false
    @State private var errorText: String?

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isReady: Bool {
        (1...60).contains(cleanTitle.count) && (1_000...100_000_000).contains(goal)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Challenge") {
                    TextField("Name", text: $title)
                    LabeledContent("Step goal") {
                        TextField("Step goal", value: $goal, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    Picker("Length", selection: $days) {
                        ForEach([7, 14, 30], id: \.self) { value in
                            Text(String(format: AresL10n.tr("%@ days"), value.formatted())).tag(value)
                        }
                    }
                }
                Section {
                    if let errorText {
                        Text(AresL10n.tr(errorText)).foregroundStyle(AresPalette.destructive)
                    }
                } footer: {
                    Text("Everyone who joins adds their steps towards one shared goal, starting today.")
                }
            }
            .navigationTitle("New Challenge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Create") { save() }.disabled(!isReady)
                    }
                }
            }
        }
        .tint(AresPalette.accent)
    }

    private func save() {
        isSaving = true
        Task {
            do {
                try await store.createChallenge(title: cleanTitle, goal: goal, days: days, groupID: groupID)
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
            isSaving = false
        }
    }
}

/// One challenge: progress towards the shared goal, and the leaderboard.
private struct GroupChallengeView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CommunityStore
    @ObservedObject private var health = AresHealthManager.shared
    let group: GroupModel
    let challenge: GroupChallenge

    @State private var entries: [StepsEntry] = []
    @State private var isLoading = true
    @State private var isWorking = false
    @State private var confirmingDelete = false
    @State private var errorText: String?

    private var total: Int { entries.reduce(0) { $0 + $1.steps } }
    private var hasJoined: Bool { entries.contains { $0.id == store.userID } }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: challenge.title).font(.title2.bold())
                    ProgressView(value: min(Double(total) / Double(max(challenge.goal, 1)), 1))
                        .tint(AresPalette.accent)
                    Text(String(format: AresL10n.tr("%@ of %@ steps"), total.formatted(), challenge.goal.formatted()))
                        .font(.headline)
                        .monospacedDigit()
                    if total >= challenge.goal {
                        Label("Goal reached", systemImage: "checkmark.seal.fill").font(.subheadline.weight(.semibold))
                    }
                    Text(challenge.isOver
                         ? AresL10n.tr("Finished")
                         : String(format: AresL10n.tr("Ends %@"),
                                  challenge.endsAt.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted)))
                        .font(.subheadline)
                }
                .padding(.vertical, 4)
            }

            if store.isMember(group) && !challenge.isOver {
                joinSection
            }

            Section {
                if entries.isEmpty {
                    if isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("No one has joined yet.")
                    }
                }
                StepsLeaderboard(entries: entries, userID: store.userID)
            } header: {
                Text("Leaderboard")
            } footer: {
                Text("Steps update when each member opens Community.")
            }
        }
        .navigationTitle("Challenge")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.canManage(group) {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Delete Challenge", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    } label: {
                        AresToolbarIcon(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Challenge actions")
                }
            }
        }
        .confirmationDialog("Delete this challenge?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Challenge", role: .destructive) {
                run {
                    try await store.deleteChallenge(challenge)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It will be deleted for everyone. This can't be undone.")
        }
        .alert("Community", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: {
            Text(AresL10n.tr(errorText ?? ""))
        }
        .task {
            await load()
            // Already joined: bring this member's own steps up to date.
            if hasJoined && challenge.acceptsSteps {
                try? await store.shareSteps(in: challenge)
                await load()
            }
        }
        .refreshable { await load() }
    }

    private var joinSection: some View {
        Section {
            if health.state != .connected {
                NavigationLink("Connect Apple Health to join") { AresAppleHealthView() }
            } else if hasJoined {
                Button("Leave Challenge", role: .destructive) {
                    run {
                        try await store.leaveChallenge(challenge)
                        await load()
                    }
                }
                .disabled(isWorking)
            } else {
                Button("Join Challenge") {
                    run {
                        try await store.shareSteps(in: challenge)
                        await load()
                    }
                }
                .disabled(isWorking)
            }
        } footer: {
            Text("Joining shares your step total for these dates with this group. Leaving removes it.")
        }
    }

    private func load() async {
        do {
            entries = try await store.loadLeaderboard(challenge)
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    private func run(_ action: @escaping () async throws -> Void) {
        isWorking = true
        Task {
            do { try await action() } catch { errorText = error.localizedDescription }
            isWorking = false
        }
    }
}

/// Rows with place, photo, name and steps.
private struct StepsLeaderboard: View {
    let entries: [StepsEntry]
    let userID: String?

    var body: some View {
        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            HStack(spacing: 12) {
                Text(verbatim: (index + 1).formatted())
                    .font(.headline)
                    .monospacedDigit()
                    .frame(minWidth: 24)
                AresProfilePhoto(userID: entry.id, name: entry.name, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: entry.name)
                        .fontWeight(entry.id == userID ? .bold : .regular)
                    Text(entry.updatedAt.formatted(.relative(presentation: .named)))
                        .font(.caption)
                }
                Spacer(minLength: 8)
                Text(verbatim: entry.steps.formatted())
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
            .foregroundStyle(AresPalette.label)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct CreateEventView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CommunityStore
    let groupID: String

    @State private var title = ""
    @State private var place = ""
    @State private var details = ""
    @State private var startsAt = Date().addingTimeInterval(24 * 60 * 60)
    @State private var isSaving = false
    @State private var errorText: String?

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Event") {
                    TextField("Name", text: $title)
                    TextField("Place (optional)", text: $place)
                    DatePicker("Starts", selection: $startsAt, in: Date()...)
                    TextField("Details (optional)", text: $details, axis: .vertical)
                        .lineLimit(2...5)
                }
                if let errorText {
                    Text(AresL10n.tr(errorText)).foregroundStyle(AresPalette.destructive)
                }
            }
            .navigationTitle("New Event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Create") { save() }
                            .disabled(!(1...60).contains(cleanTitle.count) || place.count > 100 || details.count > 300)
                    }
                }
            }
        }
        .tint(AresPalette.accent)
    }

    private func save() {
        isSaving = true
        Task {
            do {
                try await store.createEvent(
                    title: cleanTitle,
                    place: place.trimmingCharacters(in: .whitespacesAndNewlines),
                    details: details.trimmingCharacters(in: .whitespacesAndNewlines),
                    startsAt: startsAt,
                    groupID: groupID
                )
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
            isSaving = false
        }
    }
}

/// One event, with a Going button and the list of who's coming.
private struct GroupEventView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CommunityStore
    let group: GroupModel
    let event: GroupEvent

    @State private var going: [GroupMember] = []
    @State private var isLoading = true
    @State private var isWorking = false
    @State private var confirmingDelete = false
    @State private var errorText: String?

    private var isGoing: Bool { going.contains { $0.id == store.userID } }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: event.title).font(.title2.bold())
                    Label(event.startsAt.formatted(date: .complete, time: .shortened), systemImage: "calendar")
                    if !event.place.isEmpty {
                        Label(event.place, systemImage: "mappin.and.ellipse")
                    }
                    if !event.details.isEmpty {
                        Text(verbatim: event.details)
                    }
                    Text(String(format: AresL10n.tr("Planned by %@"), event.createdByName))
                        .font(.caption)
                }
                .padding(.vertical, 4)
            }

            if store.isMember(group) {
                Section {
                    Button {
                        run {
                            try await store.setGoing(!isGoing, to: event)
                            await load()
                        }
                    } label: {
                        Label(isGoing ? LocalizedStringKey("You're going") : LocalizedStringKey("Going"),
                              systemImage: isGoing ? "checkmark.circle.fill" : "circle")
                            .fontWeight(.semibold)
                    }
                    .disabled(isWorking || isLoading)
                }
            }

            Section {
                if going.isEmpty && !isLoading {
                    Text("No one yet.")
                }
                ForEach(going) { member in
                    HStack(spacing: 12) {
                        AresProfilePhoto(userID: member.id, name: member.name, size: 36)
                        Text(verbatim: member.name)
                    }
                }
            } header: {
                Text(String(format: AresL10n.tr("Going (%@)"), going.count.formatted()))
            }
        }
        .navigationTitle("Event")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.canManage(group) || event.createdBy == store.userID {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Delete Event", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    } label: {
                        AresToolbarIcon(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Event actions")
                }
            }
        }
        .confirmationDialog("Delete this event?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Event", role: .destructive) {
                run {
                    try await store.deleteEvent(event)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It will be deleted for everyone. This can't be undone.")
        }
        .alert("Community", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: {
            Text(AresL10n.tr(errorText ?? ""))
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            going = try await store.loadGoing(to: event)
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    private func run(_ action: @escaping () async throws -> Void) {
        isWorking = true
        Task {
            do { try await action() } catch { errorText = error.localizedDescription }
            isWorking = false
        }
    }
}

// MARK: - Sprint 4: weekly steps ranking

/// This week's steps for the member and the people they follow. Only people
/// who turned it on are listed.
private struct StepsRankingView: View {
    @ObservedObject var store: CommunityStore
    @ObservedObject private var health = AresHealthManager.shared

    @State private var entries: [StepsEntry] = []
    @State private var isIn = false
    @State private var isLoading = true
    @State private var isWorking = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                if health.state == .connected {
                    Toggle("Show Me in the Ranking", isOn: Binding(get: { isIn }, set: { setIn($0) }))
                        .tint(AresPalette.accent)
                        .disabled(isWorking)
                } else {
                    NavigationLink("Connect Apple Health to join") { AresAppleHealthView() }
                }
                if let errorText {
                    Text(AresL10n.tr(errorText)).foregroundStyle(AresPalette.destructive)
                }
            } footer: {
                Text("When this is on, anyone who follows you can see your steps for this week. Turning it off deletes them.")
            }

            Section {
                if entries.isEmpty {
                    if isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("No one you follow is in the ranking yet.")
                    }
                }
                StepsLeaderboard(entries: entries, userID: store.userID)
            } header: {
                Text("This Week")
            } footer: {
                Text("Weeks start on Sunday. Steps update when each member opens Community.")
            }
        }
        .navigationTitle("Weekly Steps Ranking")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        isIn = store.isInRanking
        entries = await store.loadRanking()
        isLoading = false
    }

    private func setIn(_ value: Bool) {
        isIn = value
        isWorking = true
        errorText = nil
        Task {
            do {
                try await store.setInRanking(value)
            } catch {
                errorText = error.localizedDescription
            }
            await load()
            isWorking = false
        }
    }
}

// MARK: - Sprint 4: iPhone notifications for Community

/// Shows new likes, comments, mentions, followers and invites in Notification
/// Center. There is no server: while Ares is open it hears about them straight
/// away, and while it is closed it looks when iOS wakes it (background refresh,
/// or new steps from Apple Health).
@MainActor
final class AresCommunityNotifier: ObservableObject {
    static let shared = AresCommunityNotifier()
    /// Also listed in Ares-Info.plist (BGTaskSchedulerPermittedIdentifiers).
    nonisolated static let backgroundTaskID = "polytechnic.IndvidualProject-main.community"

    private enum Source: String, CaseIterable {
        case activity, follows, groupInvites
    }

    @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: AresCommunityNotifier.enabledKey)
    @Published private(set) var isBlockedInSettings = false

    private static let enabledKey = "ares.community.notifications"
    private var listeners: [ListenerRegistration] = []
    private var lastBackgroundCheck: Date?
    private var userID: String? { Auth.auth().currentUser?.uid }

    private init() {}

    func setEnabled(_ enabled: Bool) async {
        if enabled {
            // Shows the iOS permission alert only the first time.
            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            isBlockedInSettings = !granted
            isEnabled = granted
        } else {
            isEnabled = false
        }
        UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
        stop()
        if isEnabled {
            // Only what happens from now on.
            for source in Source.allCases { setLastShown(Date(), for: source) }
            start()
        }
    }

    func refreshPermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        isBlockedInSettings = settings.authorizationStatus == .denied
    }

    // MARK: While Ares is open

    func start() {
        guard isEnabled, listeners.isEmpty, let userID else { return }
        for source in Source.allCases {
            // First time for this account on this iPhone: start from now.
            if lastShown(source) == nil { setLastShown(Date(), for: source) }
            listeners.append(query(for: source, userID: userID).addSnapshotListener { [weak self] snapshot, _ in
                guard let self, let documents = snapshot?.documents else { return }
                Task { @MainActor in await self.show(documents, from: source, for: userID) }
            })
        }
    }

    func stop() {
        listeners.forEach { $0.remove() }
        listeners = []
    }

    // MARK: While Ares is closed

    /// Asks iOS to wake Ares later. iOS picks the time.
    static func scheduleBackgroundCheck() {
        guard shared.isEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: backgroundTaskID)
        request.earliestBeginDate = Date().addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Looks for new activity once, at most every 15 minutes.
    func checkInBackground() async {
        guard isEnabled, let userID else { return }
        if let lastBackgroundCheck, Date().timeIntervalSince(lastBackgroundCheck) < 15 * 60 { return }
        lastBackgroundCheck = Date()
        for source in Source.allCases {
            guard let snapshot = try? await query(for: source, userID: userID).getDocuments(source: .server) else { continue }
            await show(snapshot.documents, from: source, for: userID)
        }
    }

    // MARK: Showing

    private func query(for source: Source, userID: String) -> Query {
        let db = Firestore.firestore()
        switch source {
        case .activity:
            return db.collection("users").document(userID).collection("activity")
                .order(by: "createdAt", descending: true).limit(to: 20)
        case .follows:
            return db.collection("follows").whereField("followingId", isEqualTo: userID).limit(to: 300)
        case .groupInvites:
            return db.collection("groupInvites").whereField("toUid", isEqualTo: userID)
        }
    }

    private func show(_ documents: [QueryDocumentSnapshot], from source: Source, for userID: String) async {
        guard isEnabled, self.userID == userID else { return }
        // What was already seen on the member's other devices isn't shown again.
        await AresSeenMarkers.shared.sync()
        guard isEnabled, self.userID == userID else { return }
        var last = lastShown(source) ?? Date()
        if let seen = AresSeenMarkers.shared.saved(.community) { last = max(last, seen) }
        if source == .follows, let seen = AresSeenMarkers.shared.saved(.activity) { last = max(last, seen) }
        let new = documents
            .compactMap { document -> (document: QueryDocumentSnapshot, date: Date)? in
                guard let date = (document.data()["createdAt"] as? Timestamp)?.dateValue(), date > last else { return nil }
                return (document, date)
            }
            .sorted { $0.date < $1.date }
        guard let newest = new.last?.date else { return }
        // Saved first, so two checks close together don't show the same thing twice.
        setLastShown(newest, for: source)

        for (document, date) in new.suffix(10) {
            guard let item = await makeItem(from: document, source: source, date: date) else { continue }
            let block = try? await Firestore.firestore().collection("users").document(userID)
                .collection("blockedUsers").document(item.fromID).getDocument()
            guard block?.exists != true else { continue }

            let content = UNMutableNotificationContent()
            content.title = "Ares"
            content.body = item.text + (item.kind == .invite || item.detail.isEmpty ? "" : "\n" + item.detail)
            content.sound = .default
            content.threadIdentifier = "community"
            // What a tap opens (see AresRouter).
            content.userInfo = ["kind": item.kind.rawValue, "postID": item.postID ?? ""]
            let request = UNNotificationRequest(identifier: "community_" + item.id, content: content, trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    private func makeItem(from document: QueryDocumentSnapshot, source: Source, date: Date) async -> CommunityActivity? {
        let data = document.data()
        switch source {
        case .activity:
            return CommunityActivity(saved: document)
        case .follows:
            guard let fromID = data["followerId"] as? String else { return nil }
            let name = await AresSocialService.profile(fromID)?.displayName ?? AresL10n.tr("Ares member")
            return CommunityActivity(id: document.documentID, kind: .follow, fromID: fromID, fromName: name, createdAt: date)
        case .groupInvites:
            return CommunityActivity(id: document.documentID, kind: .invite,
                                     fromID: data["fromUid"] as? String ?? "",
                                     fromName: data["fromName"] as? String ?? "Ares Member",
                                     detail: data["groupName"] as? String ?? "", createdAt: date)
        }
    }

    private func key(_ source: Source) -> String { "\(Self.enabledKey).\(userID ?? "").\(source.rawValue)" }
    private func lastShown(_ source: Source) -> Date? { UserDefaults.standard.object(forKey: key(source)) as? Date }
    private func setLastShown(_ date: Date, for source: Source) { UserDefaults.standard.set(date, forKey: key(source)) }
}
