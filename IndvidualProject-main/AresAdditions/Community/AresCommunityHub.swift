import SwiftUI
import Combine
import FirebaseAuth
@preconcurrency import FirebaseFirestore
import PhotosUI
import UniformTypeIdentifiers
import UIKit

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
                let encoded = String(imageValue.dropFirst("data:image/jpeg;base64,".count))
                if let data = Data(base64Encoded: encoded), let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                }
            } else if let imageValue, let url = URL(string: imageValue) {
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

/// A video post's playable preview; shows nothing for other posts.
private struct CommunityPostVideo: View {
    let post: CommunityPostModel
    var maxHeight: CGFloat = 240

    var body: some View {
        if post.hasVideo, let postID = post.id {
            AresVideoThumbnail(
                postID: postID,
                chunkCount: post.videoChunkCount ?? 0,
                duration: post.videoDuration,
                posterValue: post.imageURL,
                maxHeight: maxHeight
            )
        }
    }
}

/// Play symbol drawn over a video's poster where the card itself is a link.
private struct CommunityVideoBadge: View {
    var body: some View {
        Image(systemName: "play.circle.fill")
            .font(.system(size: 44))
            .symbolRenderingMode(.palette)
            .foregroundStyle(Color.white, Color.black.opacity(0.55))
            .accessibilityLabel("Video")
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

    private let db = Firestore.firestore()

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

        query.getDocuments { [weak self] snapshot, error in
            guard let self else { return }
            DispatchQueue.main.async {
                guard request == self.feedRequest else { return }
                self.isLoading = false
                if let error {
                    self.message = error.localizedDescription
                    return
                }
                self.posts = (snapshot?.documents ?? []).compactMap {
                    try? $0.data(as: CommunityPostModel.self)
                }
                self.loadPostStates()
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
    /// in private groups the member belongs to. Posts from deleted groups are hidden.
    func isVisibleInFeed(_ post: CommunityPostModel) -> Bool {
        guard let groupID = post.groupId else { return true }
        guard let group = self.group(for: post) else { return false }
        return group.isPublic || joinedGroupIDs.contains(groupID)
    }

    private func loadPostStates() {
        guard let userID else {
            likedPostIDs = []
            savedPostIDs = []
            return
        }

        likedPostIDs = []

        for post in posts {
            guard let postID = post.id else { continue }

            db.collection("communityPosts").document(postID)
                .collection("likes").document(userID)
                .getDocument { [weak self] snapshot, _ in
                    guard snapshot?.exists == true else { return }
                    DispatchQueue.main.async { self?.likedPostIDs.insert(postID) }
                }
        }
    }

    private func loadGroupMemberships() {
        guard let userID else {
            joinedGroupIDs = []
            return
        }

        joinedGroupIDs = []
        for group in allGroups {
            guard let groupID = group.id else { continue }
            db.collection("groups").document(groupID)
                .collection("members").document(userID)
                .getDocument { [weak self] snapshot, _ in
                    guard snapshot?.exists == true else { return }
                    DispatchQueue.main.async { self?.joinedGroupIDs.insert(groupID) }
                }
        }
    }

    func publish(text: String, groupID: String?, category: String, imageData: Data?,
                 video: AresPreparedVideo? = nil, completion: @escaping (Bool) -> Void) {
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

        var imageValue: String?
        if let imageData {
            guard imageData.count <= 430_000 else {
                message = "The selected photo is too large. Choose a smaller image."
                completion(false)
                return
            }
            imageValue = "data:image/jpeg;base64," + imageData.base64EncodedString()
        }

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
        if let imageValue { postData["imageURL"] = imageValue }
        if let groupID { postData["groupId"] = groupID }

        if let video {
            // A video post: its poster frame replaces any photo.
            postData["imageURL"] = video.poster.map { "data:image/jpeg;base64," + $0.base64EncodedString() }
            postData["videoChunkCount"] = video.chunkCount
            postData["videoDuration"] = video.duration
            let postReference = db.collection("communityPosts").document()
            Task {
                do {
                    // Pieces first, post last: the post only appears once its
                    // whole video is saved.
                    try await AresVideoStore.upload(video, postID: postReference.documentID, userID: userID)
                    try await postReference.setData(postData)
                    load()
                    completion(true)
                } catch {
                    message = "Could not publish post: \(error.localizedDescription)"
                    completion(false)
                }
            }
            return
        }

        db.collection("communityPosts").addDocument(data: postData) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.message = "Could not publish post: \(error.localizedDescription)"
                    completion(false)
                } else {
                    self.load()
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
                    if self?.likedPostIDs.contains(postID) == true {
                        self?.likedPostIDs.remove(postID)
                    } else {
                        self?.likedPostIDs.insert(postID)
                    }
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
        for document in comments.documents + likes.documents {
            try await document.reference.delete()
        }
        try await AresVideoStore.deleteChunks(postID: postID)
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

            let inviteReference = db.collection("groupInvites").document("\(groupID)_\(toUid)")
            if (try? await inviteReference.getDocument())?.exists == true {
                return .failed(AresL10n.tr("They've already been invited."))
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
            // Writing over an invite someone else sent is refused by the rules.
            if (error as NSError).code == FirestoreErrorCode.permissionDenied.rawValue {
                return .failed(AresL10n.tr("They've already been invited."))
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

    /// Joins the group and removes the invite, in one batch.
    func accept(_ invite: GroupInvite) async {
        guard let userID else { return }
        let groupReference = db.collection("groups").document(invite.groupID)
        let batch = db.batch()
        batch.setData([
            "userId": userID,
            "displayName": displayName,
            "joinedAt": FieldValue.serverTimestamp()
        ], forDocument: groupReference.collection("members").document(userID))
        batch.updateData(["memberCount": FieldValue.increment(Int64(1))], forDocument: groupReference)
        batch.deleteDocument(db.collection("groupInvites").document(invite.id))
        do {
            try await batch.commit()
            invites.removeAll { $0.id == invite.id }
            joinedGroupIDs.insert(invite.groupID)
            if allGroups.contains(where: { $0.id == invite.groupID }) {
                adjustMemberCount(groupID: invite.groupID, by: 1)
            } else if let group = try? await groupReference.getDocument(as: GroupModel.self) {
                allGroups.append(group)
                allGroups.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            }
        } catch {
            message = error.localizedDescription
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

    /// Removes another member and lowers the member count, in one batch.
    func removeMember(_ memberID: String, from group: GroupModel) async -> String? {
        guard let groupID = group.id else { return nil }
        let groupReference = db.collection("groups").document(groupID)
        let batch = db.batch()
        batch.deleteDocument(groupReference.collection("members").document(memberID))
        let currentCount = allGroups.first { $0.id == groupID }?.memberCount ?? group.memberCount
        if currentCount > 0 {
            batch.updateData(["memberCount": FieldValue.increment(Int64(-1))], forDocument: groupReference)
        }
        do {
            try await batch.commit()
            adjustMemberCount(groupID: groupID, by: -1)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Bans a person from the group: they are removed if they are a member,
    /// and can't join again or be invited until they are unbanned.
    func ban(userID memberID: String, name: String, from group: GroupModel) async -> String? {
        guard let userID, let groupID = group.id else { return nil }
        let groupReference = db.collection("groups").document(groupID)
        let memberReference = groupReference.collection("members").document(memberID)
        do {
            let isMember = try await memberReference.getDocument().exists
            let batch = db.batch()
            batch.setData([
                "userId": memberID,
                "displayName": String(name.prefix(100)),
                "bannedBy": userID,
                "createdAt": FieldValue.serverTimestamp()
            ], forDocument: groupReference.collection("bans").document(memberID))
            let currentCount = allGroups.first { $0.id == groupID }?.memberCount ?? group.memberCount
            if isMember {
                batch.deleteDocument(memberReference)
                if currentCount > 0 {
                    batch.updateData(["memberCount": FieldValue.increment(Int64(-1))], forDocument: groupReference)
                }
            }
            try await batch.commit()
            if isMember { adjustMemberCount(groupID: groupID, by: -1) }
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

    private var visiblePosts: [CommunityPostModel] {
        let matching = store.posts.filter {
            filter.matches($0.type) && sort.includes($0.createdAt) && store.isVisibleInFeed($0)
        }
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
                    statTile("Saved", value: store.savedPostIDs.count, icon: "bookmark.fill")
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

    // MARK: Body

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                summaryCard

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

                actionsSection

                VStack(alignment: .leading, spacing: 12) {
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

                    if visiblePosts.isEmpty && !store.isLoading {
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

                    ForEach(visiblePosts, id: \.id) { post in
                        postCard(post)
                    }
                }

                Text("Report posts that break the rules.")
                    .font(.footnote)
                    .padding(.top, 4)
            }
            .padding()
        }
        .background(AresStyle.background)
        .refreshable { store.load(sort: sort) }
        .overlay {
            if store.isLoading && store.posts.isEmpty {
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
        .onAppear { store.load(sort: sort) }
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

            NavigationLink {
                CommunityProfileView(store: store, userID: post.userId, name: post.username)
            } label: {
                HStack(alignment: .top) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(post.username)
                            .font(.headline)
                        Text(post.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                    }
                    Spacer(minLength: 6)
                    Label {
                        Text(AresL10n.tr(post.type))
                    } icon: {
                        Image(systemName: FeedFilter.symbol(for: post.type))
                            .foregroundStyle(AresPalette.accent)
                    }
                    .font(.caption2.weight(.semibold))
                }
            }
            .buttonStyle(.plain)

            NavigationLink {
                CommunityPostDetailView(store: store, post: post)
            } label: {
                VStack(alignment: .leading, spacing: 11) {
                    Text(post.content)
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                    if post.imageURL != nil && !post.hasVideo {
                        CommunityPostImage(imageValue: post.imageURL, maxHeight: 220)
                    }
                }
            }
            .buttonStyle(.plain)

            // Outside the link, so tapping plays the video instead of opening the post.
            CommunityPostVideo(post: post, maxHeight: 260)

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
                Spacer()
                Button {
                    store.toggleSaved(post)
                } label: {
                    Image(systemName: store.savedPostIDs.contains(post.id ?? "") ? "bookmark.fill" : "bookmark")
                }
                .accessibilityLabel("Save post")
                if staff.isStaff || store.managesGroup(of: post) {
                    Menu {
                        Button("Remove post", systemImage: "trash", role: .destructive) {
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
                        Image(systemName: staff.isStaff ? "shield.lefthalf.filled" : "ellipsis.circle")
                    }
                    .accessibilityLabel(staff.isStaff ? "Moderation actions" : "Group owner actions")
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
            } else if store.savedPosts.isEmpty {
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
                            Text("\(store.savedPosts.count)")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(AresPalette.onAccent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(AresPalette.accent, in: Capsule())
                        }
                        .padding(.horizontal, 3)

                        ForEach(store.savedPosts, id: \.id) { post in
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
                                        Text(post.content)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .multilineTextAlignment(.leading)
                                            .foregroundStyle(AresPalette.label)
                                        if post.imageURL != nil && !post.hasVideo {
                                            CommunityPostImage(imageValue: post.imageURL, maxHeight: 220)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

                                CommunityPostVideo(post: post, maxHeight: 260)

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
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var isPublishing = false
    @State private var photoError: String?
    @State private var video: AresPreparedVideo?
    @State private var isPreparingVideo = false
    @State private var publishError: String?

    private let categories = ["Workout", "Meal", "Gym Milestone", "Personal Record", "Progress", "Challenge", "Achievement", "General"]

    /// `initialText` and `initialCategory` let other features (for example the
    /// Apple Health activity summary) open this screen with a ready-made draft.
    /// The member can still edit everything before publishing.
    init(store: CommunityStore, initialText: String = "", initialCategory: String = "Workout") {
        _store = ObservedObject(wrappedValue: store)
        _text = State(initialValue: String(initialText.prefix(500)))
        _category = State(initialValue: initialCategory)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Post text") {
                    TextEditor(text: $text)
                        .frame(minHeight: 120)
                    HStack {
                        Text("Share a workout, meal or milestone.")
                        Spacer()
                        Text("\(text.count)/500")
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(AresPalette.label)
                }

                Section {
                    PhotosPicker(selection: $selectedPhoto, matching: .any(of: [.images, .videos])) {
                        Label(photoData == nil && video == nil
                              ? LocalizedStringKey("Attach Photo or Video")
                              : LocalizedStringKey("Change Photo or Video"),
                              systemImage: "photo.on.rectangle")
                    }
                    .disabled(isPreparingVideo || isPublishing)
                    if isPreparingVideo {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Preparing video…")
                        }
                    }
                    if let video {
                        ZStack {
                            if let poster = video.poster.flatMap(UIImage.init(data:)) {
                                Image(uiImage: poster)
                                    .resizable()
                                    .scaledToFit()
                            } else {
                                Rectangle().fill(Color.black).aspectRatio(16 / 9, contentMode: .fit)
                            }
                            CommunityVideoBadge()
                        }
                        .frame(maxHeight: 200)
                        .frame(maxWidth: .infinity)
                        Label(AresVideoStore.lengthText(video.duration), systemImage: "video.fill")
                            .monospacedDigit()
                        Button("Remove Video", role: .destructive) {
                            self.video = nil
                            selectedPhoto = nil
                        }
                    }
                    if let photoData, let image = UIImage(data: photoData) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 200)
                        Button("Remove Photo", role: .destructive) {
                            self.photoData = nil
                            selectedPhoto = nil
                        }
                    }
                    if let photoError {
                        Text(AresL10n.tr(photoError)).font(.caption).foregroundStyle(AresPalette.label)
                    }
                } header: {
                    Text("Media attachment (optional)")
                } footer: {
                    Text("Videos can be up to 60 seconds long.")
                }

                Section("Post category") {
                    Picker("Category", selection: $category) {
                        ForEach(categories, id: \.self) { item in
                            Text(AresL10n.tr(item)).tag(item)
                        }
                    }
                }

                Section("Audience / group") {
                    Picker("Share with", selection: $selectedGroupID) {
                        Text("Everyone").tag("")
                        ForEach(store.groups, id: \.id) { group in
                            Text(group.name).tag(group.id ?? "")
                        }
                    }
                }

                Section {
                    Button {
                        isPublishing = true
                        publishError = nil
                        store.publish(
                            text: text,
                            groupID: selectedGroupID.isEmpty ? nil : selectedGroupID,
                            category: category,
                            imageData: video == nil ? photoData : nil,
                            video: video
                        ) { success in
                            isPublishing = false
                            if success {
                                dismiss()
                            } else {
                                // Shown here, because the feed's alert is hidden behind this sheet.
                                publishError = store.message
                                store.message = nil
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if isPublishing {
                                ProgressView()
                                if video != nil {
                                    Text("Uploading video…")
                                        .padding(.leading, 6)
                                }
                            } else {
                                Text("Publish Post").fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isPublishing || isPreparingVideo
                              || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > 500)
                } footer: {
                    if let publishError {
                        Text(AresL10n.tr(publishError))
                            .foregroundStyle(AresPalette.destructive)
                    }
                }
            }
            .navigationTitle("Create Post")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: selectedPhoto) { _, item in
                guard let item else { return }
                let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
                if isVideo {
                    prepareVideo(from: item)
                    return
                }
                Task {
                    do {
                        guard let raw = try await item.loadTransferable(type: Data.self),
                              let compressed = Self.compressedJPEG(from: raw) else {
                            await MainActor.run { photoError = "The selected image could not be prepared." }
                            return
                        }
                        await MainActor.run {
                            photoData = compressed
                            video = nil
                            photoError = nil
                        }
                    } catch {
                        await MainActor.run { photoError = error.localizedDescription }
                    }
                }
            }
        }
        .tint(AresPalette.accent)
    }

    /// Copies, checks and compresses the chosen clip. A video replaces any photo.
    private func prepareVideo(from item: PhotosPickerItem) {
        isPreparingVideo = true
        photoError = nil
        Task {
            defer { isPreparingVideo = false }
            do {
                guard let picked = try await item.loadTransferable(type: AresPickedVideo.self) else {
                    throw AresVideoError.couldNotPrepare
                }
                let prepared = try await AresVideoStore.prepare(picked)
                video = prepared
                photoData = nil
            } catch {
                video = nil
                selectedPhoto = nil
                photoError = error.localizedDescription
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
    @ObservedObject private var staff = AresStaffSession.shared
    @Environment(\.dismiss) private var dismiss

    private let db = Firestore.firestore()

    private var currentPost: CommunityPostModel {
        store.posts.first(where: { $0.id == post.id }) ?? post
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AresCard {
                    HStack {
                        NavigationLink {
                            CommunityProfileView(store: store, userID: currentPost.userId, name: currentPost.username)
                        } label: {
                            Label(currentPost.username, systemImage: "person.crop.circle.fill")
                                .font(.headline)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Text(currentPost.createdAt, style: .date)
                            .font(.caption)
                            .foregroundStyle(AresPalette.label)
                    }
                    Text(AresL10n.tr(currentPost.type))
                        .font(.caption.bold())
                        .foregroundStyle(AresPalette.label)
                    Text(currentPost.content)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if currentPost.hasVideo {
                        CommunityPostVideo(post: currentPost, maxHeight: 360)
                    } else if currentPost.imageURL != nil {
                        CommunityPostImage(imageValue: currentPost.imageURL, maxHeight: 320)
                    }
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
                            if store.reportedPostIDs.contains(currentPost.id ?? "") {
                                Label("Reported", systemImage: "checkmark")
                            } else {
                                Button("Report Post", systemImage: "flag") { store.report(currentPost) }
                            }
                            if staff.isStaff || store.managesGroup(of: currentPost) {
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

                if comments.isEmpty {
                    Text("No comments yet. Start the discussion.")
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.label)
                }

                ForEach(comments.filter { $0.parentID == nil }) { comment in
                    AresCard {
                        HStack {
                            Text(comment.author).fontWeight(.semibold)
                            Spacer()
                            Text(comment.createdAt, style: .relative)
                                .font(.caption2)
                                .foregroundStyle(AresPalette.label)
                            if staff.isStaff {
                                commentModerationMenu(comment)
                            }
                        }
                        Text(comment.body)
                        Button("Reply") { replyToID = comment.id; replyToName = comment.author }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AresPalette.label)

                        ForEach(comments.filter { $0.parentID == comment.id }) { reply in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "arrow.turn.down.right")
                                    .foregroundStyle(AresPalette.label)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(reply.author).font(.subheadline.bold())
                                    Text(reply.body).font(.subheadline)
                                }
                                Spacer(minLength: 0)
                                if staff.isStaff {
                                    commentModerationMenu(reply)
                                }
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

                HStack(alignment: .bottom, spacing: 8) {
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
            Text(comment.parentID == nil
                 ? "The comment and its replies are deleted for everyone."
                 : "The reply is deleted for everyone.")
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

    private func commentModerationMenu(_ comment: CommunityComment) -> some View {
        Menu {
            Button("Delete comment", systemImage: "trash", role: .destructive) {
                commentPendingRemoval = comment
            }
            if !comment.userID.isEmpty, comment.userID != store.userID {
                Button("Suspend author", systemImage: "person.crop.circle.badge.xmark") {
                    suspendTarget = SuspendTarget(userID: comment.userID, name: comment.author)
                }
            }
        } label: {
            Image(systemName: "shield.lefthalf.filled")
                .font(.caption)
                .foregroundStyle(AresPalette.label)
        }
        .accessibilityLabel("Moderation actions")
    }

    private func deleteComment(_ comment: CommunityComment) {
        guard let postID = post.id else { return }
        Task {
            do {
                try await AresModeration.deleteComment(postID: postID, commentID: comment.id)
                comments.removeAll { $0.id == comment.id || $0.parentID == comment.id }
                store.load()
            } catch {
                localError = error.localizedDescription
            }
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
    case all, workouts, meals, milestones, records, challenges, general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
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
    @State private var memberRole: AresRole = .member
    @State private var suspendTarget: SuspendTarget?
    @ObservedObject private var staff = AresStaffSession.shared

    private var isMe: Bool { userID == store.userID }
    private var totalLikes: Int { posts.reduce(0) { $0 + store.likes(for: $1) } }
    private var totalComments: Int { posts.reduce(0) { $0 + $1.commentsCount } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AresCard {
                    HStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 54))
                            .foregroundStyle(AresPalette.label)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(name).font(.title2.bold())
                            Text(isMe ? "Your profile" : "Ares member")
                                .font(.subheadline)
                                .foregroundStyle(AresPalette.label)
                            AresRoleBadge(role: memberRole)
                        }
                    }
                    if staff.isStaff && !isMe && !memberRole.isStaff {
                        Button("Suspend member", systemImage: "person.crop.circle.badge.xmark", role: .destructive) {
                            suspendTarget = SuspendTarget(userID: userID, name: name)
                        }
                        .buttonStyle(.bordered)
                        .font(.subheadline.weight(.semibold))
                    }
                    HStack {
                        statView(value: posts.count, title: "Posts")
                        statView(value: totalLikes, title: "Likes")
                        statView(value: totalComments, title: "Comments")
                    }
                }

                Text("Activity").font(.title3.bold())

                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                } else if posts.isEmpty {
                    Text(isMe ? "No posts yet." : "No public posts yet.")
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.label)
                }

                ForEach(posts, id: \.id) { post in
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
                            Text(post.content)
                                .multilineTextAlignment(.leading)
                                .foregroundStyle(AresPalette.label)
                            if post.imageURL != nil {
                                CommunityPostImage(imageValue: post.imageURL, maxHeight: 180)
                                    .overlay { if post.hasVideo { CommunityVideoBadge() } }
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
            .padding()
        }
        .background(AresStyle.background)
        .navigationTitle(isMe ? "My Profile" : name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadPosts)
        .task { memberRole = await AresModeration.role(of: userID) }
        .sheet(item: $suspendTarget) { target in
            SuspendMemberSheet(target: target)
        }
        .refreshable { loadPosts() }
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
            posts = values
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
        .searchable(text: $searchText, prompt: "Search fitness groups")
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

    private var isOwner: Bool { store.isOwner(current) }
    private var canManage: Bool { store.canManage(current) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                summaryCard

                if canManage {
                    manageSection
                }

                Text("Group Posts")
                    .font(.title3)
                    .fontWeight(.bold)
                if groupPosts.isEmpty {
                    Text("No posts in this group yet.")
                }
                ForEach(groupPosts, id: \.id) { post in
                    groupPostCard(post)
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
        .task {
            loadPosts()
            if !store.isMember(current) {
                isBanned = await store.isBanned(from: current)
            }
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
                Label("You can't join this group.", systemImage: "hand.raised.fill")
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

            NavigationLink {
                GroupMembersView(store: store, group: current)
            } label: {
                manageRow("Members", subtitle: "Remove or ban members.", icon: "person.2")
            }
            .buttonStyle(.plain)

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
            HStack(alignment: .top) {
                NavigationLink {
                    CommunityPostDetailView(store: store, post: post)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(post.username).fontWeight(.semibold)
                        Text(post.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                if canManage {
                    Menu {
                        Button("Remove post", systemImage: "trash", role: .destructive) {
                            postPendingRemoval = post
                        }
                        if post.userId != store.userID && post.userId != current.ownerId {
                            Button("Ban from Group", systemImage: "hand.raised") {
                                banTarget = GroupBanTarget(userID: post.userId, name: post.username, group: current)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Group owner actions")
                }
            }

            NavigationLink {
                CommunityPostDetailView(store: store, post: post)
            } label: {
                VStack(alignment: .leading, spacing: 11) {
                    Text(post.content)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                    if post.imageURL != nil && !post.hasVideo {
                        CommunityPostImage(imageValue: post.imageURL, maxHeight: 180)
                    }
                }
            }
            .buttonStyle(.plain)

            CommunityPostVideo(post: post, maxHeight: 240)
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

/// Owner and moderator view of a group's members, with Remove and Ban.
private struct GroupMembersView: View {
    @ObservedObject var store: CommunityStore
    let group: GroupModel
    @State private var members: [GroupMember] = []
    @State private var isLoading = true
    @State private var pending: PendingAction?
    @State private var actionError: String?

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
                Text("Removed members can join again. Banned members can't join or be invited.")
            }
        }
        .navigationTitle("Members")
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
        let isGroupOwner = member.id == group.ownerId
        let isMe = member.id == store.userID
        return HStack(spacing: 12) {
            Image(systemName: "person.crop.circle.fill")
                .font(.title2)
                .foregroundStyle(AresPalette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(member.name)
                    .fontWeight(.semibold)
                if isGroupOwner {
                    Text("Owner")
                        .font(.caption)
                } else if let joinedAt = member.joinedAt {
                    Text(String(format: AresL10n.tr("Joined %@"),
                                joinedAt.formatted(date: .abbreviated, time: .omitted)))
                        .font(.caption)
                }
            }
            Spacer()
            if !isGroupOwner && !isMe {
                Menu {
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
            if !isGroupOwner && !isMe {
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
            members = try await store.loadMembers(of: group)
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
            members.removeAll { $0.id == action.member.id }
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
    @State private var name = ""
    @State private var description = ""
    @State private var isPrivate = false
    @State private var isCreating = false
    @State private var errorText: String?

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
            .navigationTitle("New Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isCreating {
                        ProgressView()
                    } else {
                        Button("Create") { create() }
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
                        TextField("Username", text: $username)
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


// MARK: - Sharing from other features (Sprint 2: Apple Health)

/// Opens the normal Create Post screen with a ready-made draft, so other parts of
/// Ares (such as the Apple Health activity summary) can share to Community without
/// duplicating the posting rules. Suspension, group membership, length limits and
/// Firestore rules are all enforced by the same `CommunityStore.publish` path.
struct AresShareToCommunityView: View {
    let draft: String
    var category: String = "Workout"

    @StateObject private var store = CommunityStore()

    var body: some View {
        CreateCommunityPostView(store: store, initialText: draft, initialCategory: category)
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
