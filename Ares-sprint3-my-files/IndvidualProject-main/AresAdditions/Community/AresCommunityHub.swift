import SwiftUI
import Combine
import FirebaseAuth
@preconcurrency import FirebaseFirestore
import PhotosUI
import AVKit
import AVFoundation
import CoreTransferable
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

/// Plays a Cloudinary-hosted post video. The player is only created when the
/// person taps play, so scrolling the feed doesn't download every video.
private struct CommunityPostVideo: View {
    let link: String
    var maxHeight: CGFloat = 240

    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
                    .onDisappear { player.pause() }
            } else {
                Button {
                    guard let url = URL(string: link), url.scheme?.lowercased() == "https" else { return }
                    let newPlayer = AVPlayer(url: url)
                    player = newPlayer
                    newPlayer.play()
                } label: {
                    ZStack {
                        AresPalette.fill
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 54))
                            .foregroundStyle(AresPalette.accent)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play video")
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .frame(maxHeight: maxHeight)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// A video picked from the photo library, copied to a temporary file.
nonisolated struct PickedPostVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(ext)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedPostVideo(url: copy)
        }
    }

    var mimeType: String {
        UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "video/quicktime"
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

@MainActor
private final class CommunityStore: ObservableObject {
    @Published var posts: [CommunityPostModel] = []
    @Published var savedPosts: [CommunityPostModel] = []
    @Published var groups: [GroupModel] = []
    @Published var likedPostIDs: Set<String> = []
    @Published var savedPostIDs: Set<String> = []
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

            let postIDs = savedSnapshot.documents.map(\.documentID)
            var loadedPosts: [CommunityPostModel] = []

            for postID in postIDs {
                do {
                    let postSnapshot = try await db.collection("communityPosts")
                        .document(postID)
                        .getDocument()
                    guard postSnapshot.exists,
                          let post = try? postSnapshot.data(as: CommunityPostModel.self) else {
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

    /// Loads the public feed. `since` limits it to posts from that date onwards
    /// (the Today / Week / Month time filters); nil loads the latest posts.
    func load(since: Date? = nil) {
        isLoading = true
        likeCounts = [:]
        feedRequest += 1
        let request = feedRequest

        var query: Query = db.collection("communityPosts")
        if let since {
            query = query.whereField("createdAt", isGreaterThanOrEqualTo: Timestamp(date: since))
        }
        query
            .order(by: "createdAt", descending: true)
            .limit(to: since == nil ? 60 : 100)
            .getDocuments { [weak self] snapshot, error in
                guard let self else { return }
                DispatchQueue.main.async {
                    guard request == self.feedRequest else { return }
                    self.isLoading = false
                    if let error {
                        self.message = error.localizedDescription
                        return
                    }

                    let documents = snapshot?.documents ?? []
                    self.posts = documents.compactMap { document in
                        let data = document.data()
                        let audience = data["audience"] as? String ?? "public"
                        let groupID = data["groupId"] as? String
                        guard audience != "group", groupID == nil else { return nil }
                        return try? document.data(as: CommunityPostModel.self)
                    }
                    self.loadPostStates()
                }
            }

        GroupService.shared.getGroups { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let groups):
                    self?.groups = groups.filter { $0.isPublic }.sorted {
                        $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                    }
                    self?.loadGroupMemberships()
                case .failure(let error):
                    self?.message = error.localizedDescription
                }
            }
        }
    }

    private func loadPostStates() {
        guard let userID else {
            likedPostIDs = []
            savedPostIDs = []
            return
        }

        likedPostIDs = []
        savedPostIDs = []

        for post in posts {
            guard let postID = post.id else { continue }

            db.collection("communityPosts").document(postID)
                .collection("likes").document(userID)
                .getDocument { [weak self] snapshot, _ in
                    guard snapshot?.exists == true else { return }
                    DispatchQueue.main.async { self?.likedPostIDs.insert(postID) }
                }

            db.collection("users").document(userID)
                .collection("savedPosts").document(postID)
                .getDocument { [weak self] snapshot, _ in
                    guard snapshot?.exists == true else { return }
                    DispatchQueue.main.async { self?.savedPostIDs.insert(postID) }
                }
        }
    }

    private func loadGroupMemberships() {
        guard let userID else {
            joinedGroupIDs = []
            return
        }

        joinedGroupIDs = []
        for group in groups {
            guard let groupID = group.id else { continue }
            db.collection("groups").document(groupID)
                .collection("members").document(userID)
                .getDocument { [weak self] snapshot, _ in
                    guard snapshot?.exists == true else { return }
                    DispatchQueue.main.async { self?.joinedGroupIDs.insert(groupID) }
                }
        }
    }

    func publish(text: String, groupID: String?, category: String, imageData: Data?, video: PickedPostVideo? = nil, completion: @escaping (Bool) -> Void) {
        guard let userID else {
            message = "Sign in to publish a post."
            completion(false)
            return
        }

        if AresStaffSession.shared.isSuspended {
            message = "Your account is suspended from posting. Contact the Ares team if you think this is a mistake."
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

        if !AresCloudinary.isConfigured, let imageData, imageData.count > 430_000 {
            message = "The selected photo is too large. Choose a smaller image."
            completion(false)
            return
        }

        // Sprint 3: photos and videos go to Cloudinary first; Firestore keeps only the link.
        Task {
            var imageValue: String?
            var videoValue: String?
            do {
                if let imageData {
                    if AresCloudinary.isConfigured {
                        imageValue = try await AresCloudinary.upload(
                            data: imageData,
                            fileName: "post.jpg",
                            mimeType: "image/jpeg",
                            type: .image,
                            folder: "ares/community"
                        ).absoluteString
                    } else {
                        // Not set up yet: keep the old inline photo so posting still works.
                        imageValue = "data:image/jpeg;base64," + imageData.base64EncodedString()
                    }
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

            writePost(
                userID: userID,
                text: cleanText,
                groupID: groupID,
                category: category,
                imageValue: imageValue,
                videoValue: videoValue,
                completion: completion
            )
        }
    }

    private func writePost(
        userID: String,
        text cleanText: String,
        groupID: String?,
        category: String,
        imageValue: String?,
        videoValue: String?,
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
        if let imageValue { postData["imageURL"] = imageValue }
        if let videoValue { postData["videoURL"] = videoValue }
        if let groupID { postData["groupId"] = groupID }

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

    /// Staff-only: removes a post (with its comments and likes) and refreshes the feed.
    func removePostAsStaff(_ post: CommunityPostModel, completion: (() -> Void)? = nil) {
        guard let postID = post.id else { return }
        Task {
            do {
                try await AresModeration.deletePost(postID: postID)
                posts.removeAll { $0.id == postID }
                savedPosts.removeAll { $0.id == postID }
                completion?()
            } catch {
                message = error.localizedDescription
            }
        }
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
                self?.message = error == nil ? "Report sent for moderation review." : error?.localizedDescription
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
                } catch {
                    self.message = error.localizedDescription
                }
            }
        }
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
    @State private var timeFilter: FeedTimeFilter = .all
    @State private var postPendingRemoval: CommunityPostModel?
    @State private var suspendTarget: SuspendTarget?

    private var visiblePosts: [CommunityPostModel] {
        store.posts.filter { filter.matches($0.type) && timeFilter.includes($0.createdAt) }
    }

    // MARK: Header (same design as the Achievements monthly challenge header)

    private var communityHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Image(systemName: "person.3.fill")
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(AresPalette.onProminent)
                    .padding(12)
                    .background(AresPalette.onProminent.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))

                Spacer()

                Text("ARES COMMUNITY")
                    .font(.caption2.weight(.bold))
                    .tracking(1.1)
                    .foregroundStyle(AresPalette.onAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(AresPalette.onProminent.opacity(0.2), in: Capsule())
            }

            Text("Connect. Share. Grow.")
                .font(.title2.bold())
                .foregroundStyle(AresPalette.onAccent)

            Text("Share workouts, meals, milestones and progress with the Ares community.")
                .font(.subheadline)
                .foregroundStyle(AresPalette.onAccent)

            HStack(spacing: 8) {
                Label("Likes & comments", systemImage: "heart")
                Text("•")
                Label("Fitness groups", systemImage: "person.2")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(AresPalette.onAccent)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AresPalette.prominent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// Row with a count capsule and chevron, like Achievements' proof review queue row.
    private func navigationRow<Destination: View>(
        _ title: LocalizedStringKey,
        systemImage: String,
        count: Int?,
        destination: Destination
    ) -> some View {
        NavigationLink {
            destination
        } label: {
            HStack {
                Label(title, systemImage: systemImage)
                    .font(.headline)
                Spacer()
                if let count {
                    Text("\(count)")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(AresPalette.fill, in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .foregroundStyle(AresPalette.tertiaryLabel)
            }
            .padding(15)
            .frame(minHeight: 44)
            .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 17))
        }
        .buttonStyle(.plain)
    }

    // MARK: Body

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                communityHeader

                if staff.isSuspended {
                    AresCard {
                        Label {
                            Text("Your account is suspended from posting and commenting.")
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

                VStack(spacing: 12) {
                    navigationRow("Fitness Groups", systemImage: "person.2",
                                  count: store.groups.count,
                                  destination: FitnessGroupsView(store: store))
                    navigationRow("Saved Posts", systemImage: "bookmark",
                                  count: store.savedPostIDs.count,
                                  destination: SavedCommunityPostsView(store: store))
                    if staff.isStaff {
                        navigationRow("Moderation Center", systemImage: "shield.lefthalf.filled",
                                      count: nil,
                                      destination: AresModerationCenterView())
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Community feed")
                            .font(.title3.bold())
                        Spacer()
                        Menu {
                            Picker("Category", selection: $filter) {
                                ForEach(FeedFilter.allCases) { item in
                                    Text(AresL10n.tr(item.title)).tag(item)
                                }
                            }
                        } label: {
                            Label(AresL10n.tr(filter.title), systemImage: "line.3.horizontal.decrease.circle")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .accessibilityLabel("Filter by category")
                    }

                    Picker("Time", selection: $timeFilter) {
                        ForEach(FeedTimeFilter.allCases) { item in
                            Text(AresL10n.tr(item.title)).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    if visiblePosts.isEmpty && !store.isLoading {
                        let showingEverything = filter == .all && timeFilter == .all
                        ContentUnavailableView(
                            showingEverything ? LocalizedStringKey("No posts yet") : LocalizedStringKey("No matching posts"),
                            systemImage: "text.bubble",
                            description: Text(showingEverything
                                              ? LocalizedStringKey("Be the first to share a fitness update.")
                                              : LocalizedStringKey("Try another time range or category, or be the first to share."))
                        )
                        .padding(.top, 12)
                    }

                    ForEach(visiblePosts, id: \.id) { post in
                        postCard(post)
                    }
                }

                Text("Posts are visible to every Ares member. Report anything that breaks the community rules; moderators review every report.")
                    .font(.footnote)
                    .padding(.top, 4)
            }
            .padding()
        }
        .background(AresStyle.background)
        .refreshable { store.load(since: timeFilter.since) }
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
        .onAppear { store.load(since: timeFilter.since) }
        .onChange(of: timeFilter) { _, newValue in
            store.load(since: newValue.since)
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
            Button("Remove post", role: .destructive) { store.removePostAsStaff(post) }
            Button("Cancel", role: .cancel) { }
        } message: { _ in
            Text("It will be deleted for everyone. This can't be undone.")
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

    // MARK: Post card (same layout as the Achievements entry cards)

    private func postCard(_ post: CommunityPostModel) -> some View {
        AresCard {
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
                    if post.imageURL != nil {
                        CommunityPostImage(imageValue: post.imageURL, maxHeight: 220)
                    }
                    if let videoLink = post.videoURL {
                        CommunityPostVideo(link: videoLink, maxHeight: 220)
                    }
                }
            }
            .buttonStyle(.plain)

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
                if staff.isStaff {
                    Menu {
                        Button("Remove post", systemImage: "trash", role: .destructive) {
                            postPendingRemoval = post
                        }
                        if post.userId != store.userID {
                            Button("Suspend author", systemImage: "person.crop.circle.badge.xmark") {
                                suspendTarget = SuspendTarget(userID: post.userId, name: post.username)
                            }
                        }
                    } label: {
                        Image(systemName: "shield.lefthalf.filled")
                    }
                    .accessibilityLabel("Moderation actions")
                }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
            .foregroundStyle(AresPalette.label)
            .frame(minHeight: 44)
        }
    }
}

/// Time filters for the Community feed.
private enum FeedTimeFilter: String, CaseIterable, Identifiable {
    case today, week, month, all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .week: return "This Week"
        case .month: return "This Month"
        case .all: return "All Time"
        }
    }

    /// Start of the range: today from midnight, otherwise the last 7 or 30 days.
    var since: Date? {
        let calendar = Calendar.current
        let now = Date()
        switch self {
        case .today: return calendar.startOfDay(for: now)
        case .week: return calendar.date(byAdding: .day, value: -7, to: now)
        case .month: return calendar.date(byAdding: .day, value: -30, to: now)
        case .all: return nil
        }
    }

    func includes(_ date: Date) -> Bool {
        guard let since else { return true }
        return date >= since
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
                                        if post.imageURL != nil {
                                            CommunityPostImage(imageValue: post.imageURL, maxHeight: 220)
                                        }
                                        if let videoLink = post.videoURL {
                                            CommunityPostVideo(link: videoLink, maxHeight: 220)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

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
    @State private var videoAttachment: PickedPostVideo?
    @State private var isLoadingMedia = false
    @State private var isPublishing = false
    @State private var photoError: String?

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
                        Text("Share a workout, meal, gym milestone, or personal record.")
                        Spacer()
                        Text("\(text.count)/500")
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(AresPalette.label)
                }

                Section("Media attachment (optional)") {
                    // Videos need Cloudinary; photos work either way.
                    PhotosPicker(
                        selection: $selectedPhoto,
                        matching: AresCloudinary.isConfigured ? PHPickerFilter.any(of: [.images, .videos]) : PHPickerFilter.images
                    ) {
                        Label(
                            photoData == nil && videoAttachment == nil
                                ? (AresCloudinary.isConfigured ? "Attach Photo or Video" : "Attach Photo")
                                : "Change Attachment",
                            systemImage: "photo.on.rectangle"
                        )
                    }
                    if isLoadingMedia {
                        ProgressView()
                    }
                    if videoAttachment != nil {
                        Label("Video attached", systemImage: "video.fill")
                        Button("Remove Video", role: .destructive) {
                            if let url = videoAttachment?.url { try? FileManager.default.removeItem(at: url) }
                            videoAttachment = nil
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
                        store.publish(
                            text: text,
                            groupID: selectedGroupID.isEmpty ? nil : selectedGroupID,
                            category: category,
                            imageData: photoData,
                            video: videoAttachment
                        ) { success in
                            isPublishing = false
                            if success {
                                dismiss()
                            } else {
                                // Show the problem here; an alert behind this sheet wouldn't be seen.
                                photoError = store.message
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
                    .disabled(isPublishing || isLoadingMedia || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > 500)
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
                Task {
                    isLoadingMedia = true
                    defer { isLoadingMedia = false }
                    do {
                        // A video: keep it as a file and upload it when the post is published.
                        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                            guard let video = try await item.loadTransferable(type: PickedPostVideo.self) else {
                                photoError = "The selected video could not be prepared."
                                return
                            }
                            let size = (try? video.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                            guard size <= AresCloudinary.maxVideoBytes else {
                                try? FileManager.default.removeItem(at: video.url)
                                photoError = "This file is too large to upload. Choose a shorter video or a smaller photo."
                                return
                            }
                            photoData = nil
                            videoAttachment = video
                            photoError = nil
                            return
                        }

                        guard let raw = try await item.loadTransferable(type: Data.self),
                              let compressed = Self.compressedJPEG(from: raw) else {
                            await MainActor.run { photoError = "The selected image could not be prepared." }
                            return
                        }
                        await MainActor.run {
                            photoData = compressed
                            videoAttachment = nil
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
                    if currentPost.imageURL != nil {
                        CommunityPostImage(imageValue: currentPost.imageURL, maxHeight: 320)
                    }
                    if let videoLink = currentPost.videoURL {
                        CommunityPostVideo(link: videoLink, maxHeight: 320)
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
                            Button("Report Post", systemImage: "flag") { store.report(currentPost) }
                            if staff.isStaff {
                                Section("Moderation") {
                                    Button("Remove post", systemImage: "trash", role: .destructive) {
                                        confirmPostRemoval = true
                                    }
                                    if currentPost.userId != store.userID {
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
                store.removePostAsStaff(currentPost) { dismiss() }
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
            localError = "Your account is suspended from commenting. Contact the Ares team if you think this is a mistake."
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
    case all, workouts, meals, milestones, records

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .workouts: "Workouts"
        case .meals: "Meals"
        case .milestones: "Milestones"
        case .records: "Records"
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
        }
    }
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
                    Text(isMe ? "You haven’t posted yet. Share a workout, meal, or milestone." : "No public posts yet.")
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
                            }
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

    private var filteredGroups: [GroupModel] {
        guard !searchText.isEmpty else { return store.groups }
        return store.groups.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.description.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List {
            if filteredGroups.isEmpty {
                ContentUnavailableView("No groups found", systemImage: "person.3", description: Text("Try another search."))
            }
            ForEach(filteredGroups, id: \.id) { group in
                NavigationLink {
                    FitnessGroupDetailView(store: store, group: group)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(group.name).font(.headline)
                        Text(group.description).font(.subheadline).foregroundStyle(AresPalette.label)
                        Label("\(group.memberCount) members", systemImage: "person.2")
                            .font(.caption)
                        if store.isMember(group) {
                            Label("Joined", systemImage: "checkmark.circle.fill")
                                .font(.caption.bold())
                                .foregroundStyle(AresPalette.label)
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search fitness groups")
        .navigationTitle("Fitness Groups")
        .refreshable { store.load() }
    }
}

private struct FitnessGroupDetailView: View {
    @ObservedObject var store: CommunityStore
    let group: GroupModel
    @State private var groupPosts: [CommunityPostModel] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AresCard {
                    Text(group.name).font(.title2.bold())
                    Text(group.description)
                    Label("\(group.memberCount) members", systemImage: "person.2")
                    if store.isMember(group) {
                        // A disabled filled button greys its text out, which was hard
                        // to read. Show the joined state as plain, full-contrast text.
                        Label("Joined Group", systemImage: "checkmark.circle.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AresPalette.label)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(AresPalette.accent.opacity(0.18), in: Capsule())
                            .accessibilityAddTraits(.isStaticText)
                    } else {
                        Button {
                            store.joinGroup(group)
                        } label: {
                            Label("Join Group", systemImage: "person.badge.plus")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(AresPalette.accent)
                        .foregroundStyle(AresPalette.onAccent)
                    }
                }

                Text("Group Posts").font(.title3.bold())
                if groupPosts.isEmpty {
                    Text("No posts in this group yet.")
                        .foregroundStyle(AresPalette.label)
                }
                ForEach(groupPosts, id: \.id) { post in
                    NavigationLink {
                        CommunityPostDetailView(store: store, post: post)
                    } label: {
                        AresCard {
                            Text(post.username).fontWeight(.semibold)
                            Text(post.content).foregroundStyle(AresPalette.label)
                            if post.imageURL != nil {
                                CommunityPostImage(imageValue: post.imageURL, maxHeight: 180)
                            }
                            if let videoLink = post.videoURL {
                                CommunityPostVideo(link: videoLink, maxHeight: 180)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .background(AresStyle.background)
        .navigationTitle("Group Details")
        .onAppear {
            guard let groupID = group.id else { return }
            store.loadGroupPosts(groupID: groupID) { groupPosts = $0 }
        }
        .refreshable {
            guard let groupID = group.id else { return }
            store.loadGroupPosts(groupID: groupID) { groupPosts = $0 }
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
