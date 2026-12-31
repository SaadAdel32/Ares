import Foundation
import SwiftUI
import Combine
import UIKit
import PhotosUI
import FirebaseAuth
@preconcurrency import FirebaseFirestore

// Sprint 3 (Humood): people search, follow/unfollow, followers and following
// lists, public profile (photo, name, @username, bio) and community search.
//
// Firestore:
//   publicProfiles/{uid}  name, username, bio and a small photo anyone signed in can read
//   follows/{a}_{b}       member a follows member b
// Counts are read with Firestore's count() queries, so they never drift.

// MARK: - Model

struct AresPublicProfile: Identifiable, Hashable {
    let id: String
    var username: String
    var name: String
    var bio: String
    var photoBase64: String

    init(id: String, data: [String: Any]) {
        self.id = id
        username = data["username"] as? String ?? ""
        name = data["name"] as? String ?? ""
        bio = data["bio"] as? String ?? ""
        photoBase64 = data["photoBase64"] as? String ?? ""
    }

    var displayName: String {
        if !name.isEmpty { return name }
        if !username.isEmpty { return username }
        return AresL10n.tr("Ares member")
    }

    var handle: String { username.isEmpty ? "" : "@\(username)" }
}

// MARK: - Firestore

enum AresSocialService {
    private static var db: Firestore { Firestore.firestore() }
    private static var profiles: CollectionReference { db.collection("publicProfiles") }
    private static var follows: CollectionReference { db.collection("follows") }

    static var myID: String? { Auth.auth().currentUser?.uid }

    // MARK: Public profile

    /// Copies the member's name, username and photo to their public profile.
    /// The bio is kept, because it's only edited on the profile screen.
    static func publish(from user: User) async {
        guard let uid = myID else { return }
        let name = String(user.name.aresWithoutHiddenMarks.prefix(100))
        var fields: [String: Any] = [
            "userId": uid,
            "name": name,
            "nameLower": name.lowercased(),
            "photoBase64": thumbnail(from: user.profileImageData) ?? "",
            "updatedAt": FieldValue.serverTimestamp()
        ]
        // Empty until the profile has loaded; never clear the public @username then.
        if !user.username.isEmpty {
            fields["username"] = user.username
            fields["usernameLower"] = user.username.lowercased()
        }
        do {
            try await profiles.document(uid).setData(fields, merge: true)
            await AresProfileCache.shared.reload(uid)
        } catch {
            // Not fatal: the profile is published again on the next save.
        }
    }

    static func updateBio(_ bio: String) async throws {
        guard let uid = myID else { throw AresAuthError.notSignedIn }
        let clean = String(bio.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        let fields: [String: Any] = [
            "userId": uid,
            "bio": clean,
            "updatedAt": FieldValue.serverTimestamp()
        ]
        try await profiles.document(uid).setData(fields, merge: true)
        await AresProfileCache.shared.reload(uid)
    }

    static func profile(_ uid: String) async -> AresPublicProfile? {
        guard let snapshot = try? await profiles.document(uid).getDocument(),
              let data = snapshot.data() else { return nil }
        return AresPublicProfile(id: uid, data: data)
    }

    /// Profiles for a list of members, in the same order.
    static func profiles(for ids: [String]) async -> [AresPublicProfile] {
        var found: [String: AresPublicProfile] = [:]
        var start = 0
        while start < ids.count {
            let chunk = Array(ids[start..<min(start + 30, ids.count)])
            start += 30
            guard let snapshot = try? await profiles
                .whereField(FieldPath.documentID(), in: chunk)
                .getDocuments() else { continue }
            for document in snapshot.documents {
                found[document.documentID] = AresPublicProfile(id: document.documentID, data: document.data())
            }
        }
        return ids.map { found[$0] ?? AresPublicProfile(id: $0, data: [:]) }
    }

    /// Members whose username or name starts with the text.
    static func searchPeople(_ text: String) async -> [AresPublicProfile] {
        let query = text.aresWithoutHiddenMarks.trimmingCharacters(in: .whitespaces)
            .lowercased()
            .replacingOccurrences(of: "@", with: "")
        guard !query.isEmpty else { return [] }
        let end = query + "\u{f8ff}"

        var results: [String: AresPublicProfile] = [:]
        for field in ["usernameLower", "nameLower"] {
            guard let snapshot = try? await profiles
                .whereField(field, isGreaterThanOrEqualTo: query)
                .whereField(field, isLessThan: end)
                .limit(to: 15)
                .getDocuments() else { continue }
            for document in snapshot.documents {
                results[document.documentID] = AresPublicProfile(id: document.documentID, data: document.data())
            }
        }
        return results.values.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// Community groups whose name or description contains the text.
    static func searchGroups(_ text: String) async -> [GroupModel] {
        let query = text.aresWithoutHiddenMarks.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty,
              let snapshot = try? await db.collection("groups").limit(to: 100).getDocuments() else { return [] }
        let groups = snapshot.documents.compactMap { try? GroupModel.decode(from: $0) }
        // Private (invite-only) groups are only listed for their members, in Fitness Groups.
        return groups.filter {
            $0.isPublic
                && ($0.name.localizedCaseInsensitiveContains(query) || $0.description.localizedCaseInsensitiveContains(query))
        }
    }

    // MARK: Follows

    private static func followDocument(follower: String, following: String) -> DocumentReference {
        follows.document("\(follower)_\(following)")
    }

    static func isFollowing(_ uid: String) async -> Bool {
        guard let me = myID, me != uid,
              let snapshot = try? await followDocument(follower: me, following: uid).getDocument() else { return false }
        return snapshot.exists
    }

    static func follow(_ uid: String) async throws {
        guard let me = myID else { throw AresAuthError.notSignedIn }
        guard me != uid else { return }
        let fields: [String: Any] = [
            "userId": me,
            "followerId": me,
            "followingId": uid,
            "createdAt": FieldValue.serverTimestamp()
        ]
        try await followDocument(follower: me, following: uid).setData(fields)
    }

    static func unfollow(_ uid: String) async throws {
        guard let me = myID else { throw AresAuthError.notSignedIn }
        try await followDocument(follower: me, following: uid).delete()
    }

    static func followerCount(of uid: String) async -> Int {
        let query = follows.whereField("followingId", isEqualTo: uid)
        guard let result = try? await query.count.getAggregation(source: .server) else { return 0 }
        return result.count.intValue
    }

    static func followingCount(of uid: String) async -> Int {
        let query = follows.whereField("followerId", isEqualTo: uid)
        guard let result = try? await query.count.getAggregation(source: .server) else { return 0 }
        return result.count.intValue
    }

    static func followerIDs(of uid: String) async -> [String] {
        guard let snapshot = try? await follows
            .whereField("followingId", isEqualTo: uid)
            .limit(to: 300)
            .getDocuments() else { return [] }
        return snapshot.documents.compactMap { $0.data()["followerId"] as? String }
    }

    static func followingIDs(of uid: String) async -> [String] {
        guard let snapshot = try? await follows
            .whereField("followerId", isEqualTo: uid)
            .limit(to: 300)
            .getDocuments() else { return [] }
        return snapshot.documents.compactMap { $0.data()["followingId"] as? String }
    }

    // MARK: Sprint 4

    /// True when this member follows the signed-in member.
    static func followsMe(_ uid: String) async -> Bool {
        guard let me = myID, me != uid,
              let snapshot = try? await followDocument(follower: uid, following: me).getDocument() else { return false }
        return snapshot.exists
    }

    /// The signed-in member's followers with the date they followed, newest first.
    static func recentFollowers(limit: Int = 50) async -> [(id: String, date: Date)] {
        guard let me = myID,
              let snapshot = try? await follows
                .whereField("followingId", isEqualTo: me)
                .limit(to: 200)
                .getDocuments() else { return [] }
        let items: [(id: String, date: Date)] = snapshot.documents.compactMap { document in
            let data = document.data()
            guard let follower = data["followerId"] as? String else { return nil }
            let date = (data["createdAt"] as? Timestamp)?.dateValue() ?? Date.distantPast
            return (id: follower, date: date)
        }
        return Array(items.sorted { $0.date > $1.date }.prefix(limit))
    }

    /// Recently active members the signed-in member doesn't follow yet.
    static func suggestions(limit: Int = 12) async -> [AresPublicProfile] {
        guard let me = myID,
              let snapshot = try? await profiles
                .order(by: "updatedAt", descending: true)
                .limit(to: 40)
                .getDocuments() else { return [] }
        let following = Set(await followingIDs(of: me))
        let people = snapshot.documents
            .map { AresPublicProfile(id: $0.documentID, data: $0.data()) }
            .filter { $0.id != me && !following.contains($0.id) && !$0.displayName.isEmpty }
        return Array(people.prefix(limit))
    }

    /// Removes the member's public profile and their follows when the account is deleted.
    static func deleteMyData(uid: String) async {
        try? await profiles.document(uid).delete()
        for kind in AresProCode.Kind.allCases {
            try? await db.collection("proAccess").document(uid).collection("grants").document(kind.rawValue).delete()
        }
        if let snapshot = try? await follows.whereField("followerId", isEqualTo: uid).getDocuments() {
            for document in snapshot.documents {
                try? await document.reference.delete()
            }
        }
    }

    // MARK: Photo

    /// A small square JPEG (200 × 200) of the profile photo, as Base64.
    static func thumbnail(from data: Data?) -> String? {
        guard let data, let image = UIImage(data: data) else { return nil }
        let side: CGFloat = 200
        let scale = max(side / image.size.width, side / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let square = renderer.image { _ in
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                                  width: size.width, height: size.height))
        }
        for quality in [0.75, 0.5, 0.3] {
            if let jpeg = square.jpegData(compressionQuality: quality) {
                let base64 = jpeg.base64EncodedString()
                if base64.count <= 60_000 { return base64 }
            }
        }
        return nil
    }
}

// MARK: - Profile cache

/// Keeps loaded public profiles and decoded photos, so lists don't reload them.
@MainActor
final class AresProfileCache: ObservableObject {
    static let shared = AresProfileCache()

    @Published private(set) var profiles: [String: AresPublicProfile] = [:]
    private var images: [String: UIImage] = [:]
    private var loading: Set<String> = []

    func profile(_ uid: String) -> AresPublicProfile? { profiles[uid] }

    func image(_ uid: String) -> UIImage? {
        if let image = images[uid] { return image }
        guard let base64 = profiles[uid]?.photoBase64, !base64.isEmpty,
              let data = Data(base64Encoded: base64),
              let image = UIImage(data: data) else { return nil }
        images[uid] = image
        return image
    }

    func loadIfNeeded(_ uid: String) async {
        guard profiles[uid] == nil, !loading.contains(uid) else { return }
        await reload(uid)
    }

    func reload(_ uid: String) async {
        loading.insert(uid)
        defer { loading.remove(uid) }
        if let profile = await AresSocialService.profile(uid) {
            store(profile)
        }
    }

    func store(_ profile: AresPublicProfile) {
        // Setting the same profile again would redraw every photo on screen.
        guard profiles[profile.id] != profile else { return }
        if profiles[profile.id]?.photoBase64 != profile.photoBase64 { images[profile.id] = nil }
        profiles[profile.id] = profile
    }
}

// MARK: - Profile photo

/// A member's round profile photo, or their initials if they have none.
struct AresProfilePhoto: View {
    let userID: String?
    let name: String
    var size: CGFloat = 44
    /// The signed-in member's own photo from the device, shown straight away.
    var localData: Data? = nil

    @ObservedObject private var cache = AresProfileCache.shared

    private var image: UIImage? {
        if let localData, let image = AresPhotoThumbnails.image(localData) { return image }
        guard let userID else { return nil }
        return cache.image(userID)
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                AresMemberAvatar(name: name, size: size)
            }
        }
        .accessibilityHidden(true)
        .task(id: userID) {
            if let userID { await cache.loadIfNeeded(userID) }
        }
    }
}

// MARK: - Follow button

/// Who the signed-in member follows, shared by every Follow button so they all
/// change together.
@MainActor
final class AresFollowing: ObservableObject {
    static let shared = AresFollowing()

    @Published private(set) var ids: Set<String> = []
    @Published private(set) var loadedFor: String?
    private var loading: Task<Void, Never>?

    func loadIfNeeded() async {
        guard let me = AresSocialService.myID, loadedFor != me else { return }
        if let loading { return await loading.value }
        let task = Task {
            ids = Set(await AresSocialService.followingIDs(of: me))
            loadedFor = me
        }
        loading = task
        await task.value
        loading = nil
    }

    func set(_ userID: String, following: Bool) {
        if following { ids.insert(userID) } else { ids.remove(userID) }
    }
}

struct AresFollowButton: View {
    let userID: String
    /// Small version for the top of a post.
    var isCompact = false
    var onChange: (() -> Void)? = nil

    @Environment(\.controlSize) private var controlSize
    @ObservedObject private var follows = AresFollowing.shared
    @State private var followsMe = false
    @State private var isWorking = false

    private var isFollowing: Bool { follows.ids.contains(userID) }
    private var isLoaded: Bool { follows.loadedFor == AresSocialService.myID }

    private var title: String {
        if isFollowing { return "Following" }
        return followsMe ? "Follow back" : "Follow"
    }

    var body: some View {
        if userID != AresSocialService.myID {
            Button {
                Task { await toggle() }
            } label: {
                Text(AresL10n.tr(title))
                    .font((isCompact ? Font.caption : Font.subheadline).weight(.semibold))
                    .frame(minWidth: isCompact ? nil : 84)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(isCompact ? .mini : controlSize)
            .tint(isFollowing ? AresPalette.neutral : AresPalette.accent)
            .disabled(!isLoaded || isWorking)
            .sensoryFeedback(.selection, trigger: isFollowing)
            .task(id: userID) {
                await follows.loadIfNeeded()
                if !isCompact { followsMe = await AresSocialService.followsMe(userID) }
            }
        }
    }

    private func toggle() async {
        isWorking = true
        defer { isWorking = false }
        do {
            let wasFollowing = isFollowing
            if wasFollowing {
                try await AresSocialService.unfollow(userID)
            } else {
                try await AresSocialService.follow(userID)
            }
            follows.set(userID, following: !wasFollowing)
            onChange?()
        } catch {
            // Keeps the old state; the button can be tapped again.
        }
    }
}

// MARK: - Social header (bio, followers, following)

/// Shown on every member profile: @username, bio, follower and following counts,
/// and Follow (others) or Edit profile (yourself).
struct AresSocialHeader: View {
    let userID: String
    let isMe: Bool

    @ObservedObject private var cache = AresProfileCache.shared
    @State private var followers = 0
    @State private var following = 0
    @State private var followsMe = false
    @State private var showingEdit = false

    private var profile: AresPublicProfile? { cache.profile(userID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let handle = profile?.handle, !handle.isEmpty {
                    Text(verbatim: handle)
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                if followsMe {
                    Text("Follows you")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(AresPalette.fill, in: Capsule())
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
            }

            if let bio = profile?.bio, !bio.isEmpty {
                Text(verbatim: bio)
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.label)
                    .fixedSize(horizontal: false, vertical: true)
            } else if isMe {
                Text("Add a bio so people know what you train for.")
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }

            HStack(spacing: 0) {
                NavigationLink {
                    AresFollowListView(userID: userID, mode: .followers)
                } label: {
                    count(followers, "Followers")
                }
                NavigationLink {
                    AresFollowListView(userID: userID, mode: .following)
                } label: {
                    count(following, "Following")
                }
            }
            .buttonStyle(.plain)

            if isMe {
                Button {
                    showingEdit = true
                } label: {
                    Label("Edit profile", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            } else {
                AresFollowButton(userID: userID) {
                    Task { await loadCounts() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: userID) {
            await cache.loadIfNeeded(userID)
            await loadCounts()
            if !isMe { followsMe = await AresSocialService.followsMe(userID) }
        }
        .sheet(isPresented: $showingEdit, onDismiss: {
            Task { await cache.reload(userID) }
        }) {
            AresEditPublicProfileView(initialBio: profile?.bio ?? "")
        }
    }

    private func count(_ value: Int, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: "\(value)")
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(AresPalette.label)
            Text(AresL10n.tr(title))
                .font(.caption)
                .foregroundStyle(AresPalette.secondaryLabel)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func loadCounts() async {
        async let followerTotal = AresSocialService.followerCount(of: userID)
        async let followingTotal = AresSocialService.followingCount(of: userID)
        followers = await followerTotal
        following = await followingTotal
    }
}

// MARK: - Followers / following list

struct AresFollowListView: View {
    enum Mode { case followers, following }

    let userID: String
    let mode: Mode

    @State private var people: [AresPublicProfile] = []
    @State private var isLoading = true

    var body: some View {
        List {
            if isLoading {
                ProgressView().frame(maxWidth: .infinity)
            } else if people.isEmpty {
                ContentUnavailableView(
                    AresL10n.tr(mode == .followers ? "No followers yet" : "Not following anyone yet"),
                    systemImage: "person.2"
                )
            } else {
                ForEach(people) { person in
                    AresPersonRow(person: person)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background)
        .navigationTitle(AresL10n.tr(mode == .followers ? "Followers" : "Following"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        let ids = mode == .followers
            ? await AresSocialService.followerIDs(of: userID)
            : await AresSocialService.followingIDs(of: userID)
        let loaded = await AresSocialService.profiles(for: ids)
        for person in loaded where !person.name.isEmpty || !person.username.isEmpty {
            AresProfileCache.shared.store(person)
        }
        people = loaded
        isLoading = false
    }
}

/// One member in a list: photo, name, @username and a Follow button.
struct AresPersonRow: View {
    let person: AresPublicProfile

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink {
                AresMemberProfileDestination(userID: person.id, name: person.displayName)
            } label: {
                HStack(spacing: 12) {
                    AresProfilePhoto(userID: person.id, name: person.displayName, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: person.displayName)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AresPalette.label)
                        if !person.handle.isEmpty {
                            Text(verbatim: person.handle)
                                .font(.caption)
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            AresFollowButton(userID: person.id)
                .controlSize(.small)
        }
    }
}

// MARK: - Edit profile (photo + bio)

struct AresEditPublicProfileView: View {
    @Environment(\.dismiss) private var dismiss
    let initialBio: String

    @State private var bio = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var myLocalPhoto: Data? { photoData ?? AppSession.active?.currentUser?.profileImageData }
    private var myName: String { AppSession.active?.currentUser?.name ?? "" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        VStack(spacing: 10) {
                            AresProfilePhoto(userID: AresSocialService.myID, name: myName, size: 96, localData: myLocalPhoto)
                            PhotosPicker(selection: $photoItem, matching: .images) {
                                Text("Change photo")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }

                Section {
                    TextField("Write something about you", text: $bio, axis: .vertical)
                        .lineLimit(3...6)
                        .onChange(of: bio) { _, value in
                            if value.count > 300 { bio = String(value.prefix(300)) }
                        }
                } header: {
                    Text("Bio")
                } footer: {
                    Text(verbatim: "\(bio.count)/300")
                }

                if let errorMessage {
                    Section {
                        Text(verbatim: errorMessage)
                            .foregroundStyle(AresPalette.destructive)
                    }
                }
            }
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                    }
                }
            }
            .onAppear { bio = initialBio }
            .onChange(of: photoItem) { _, item in
                Task { photoData = try? await item?.loadTransferable(type: Data.self) }
            }
        }
        .tint(AresPalette.accent)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            if let photoData, let session = AppSession.active, let user = session.currentUser {
                // Same photo as Profile, made smaller so it syncs quickly.
                let photo = AresEditPublicProfileView.resized(photoData)
                // The link has to change with the photo. Without one, the photo itself is saved.
                user.profilePhotoURL = try? await AresCloudinary.upload(
                    data: photo,
                    fileName: "avatar.jpg",
                    mimeType: "image/jpeg",
                    type: .image,
                    folder: "ares/profiles"
                ).absoluteString
                user.profileImageData = photo
                try await session.saveProfile()
            }
            try await AresSocialService.updateBio(bio)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Keeps the stored profile photo under the size the database accepts.
    private static func resized(_ data: Data) -> Data {
        guard let image = UIImage(data: data) else { return data }
        let side: CGFloat = 400
        let scale = min(1, side / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return small.jpegData(compressionQuality: 0.6) ?? data
    }
}

// MARK: - My profile card on Home

/// The signed-in member's own card at the top of Home: photo, name, bio and
/// follower counts. Every member sees their own.
struct AresHomeProfileCard: View {
    @EnvironmentObject private var session: AppSession
    @ObservedObject private var cache = AresProfileCache.shared
    @State private var followers = 0
    @State private var following = 0
    private static var publishedThisLaunch = false

    private var uid: String? { AresSocialService.myID }
    private var name: String {
        let local = session.currentUser?.name ?? ""
        return local.isEmpty ? (uid.flatMap { cache.profile($0)?.displayName } ?? AresL10n.tr("Ares member")) : local
    }

    var body: some View {
        if let uid {
            NavigationLink {
                AresMemberProfileDestination(userID: uid, name: name)
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        AresProfilePhoto(userID: uid, name: name, size: 64,
                                         localData: session.currentUser?.profileImageData)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: name)
                                .font(.title3.bold())
                                .foregroundStyle(AresPalette.label)
                            if let handle = cache.profile(uid)?.handle, !handle.isEmpty {
                                Text(verbatim: handle)
                                    .font(.subheadline)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(AresPalette.tertiaryLabel)
                    }

                    if let bio = cache.profile(uid)?.bio, !bio.isEmpty {
                        Text(verbatim: bio)
                            .font(.subheadline)
                            .foregroundStyle(AresPalette.label)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }

                    HStack(spacing: 24) {
                        stat(followers, "Followers")
                        stat(following, "Following")
                        Spacer()
                        Text("My posts")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(AresPalette.accent)
                    }
                }
                .padding(16)
                .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
            .task(id: uid) {
                if !Self.publishedThisLaunch, let user = session.currentUser {
                    Self.publishedThisLaunch = true
                    await AresSocialService.publish(from: user)
                }
                await cache.loadIfNeeded(uid)
                async let followerTotal = AresSocialService.followerCount(of: uid)
                async let followingTotal = AresSocialService.followingCount(of: uid)
                followers = await followerTotal
                following = await followingTotal
            }
        }
    }

    private func stat(_ value: Int, _ title: String) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: "\(value)")
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(AresPalette.label)
            Text(AresL10n.tr(title))
                .font(.subheadline)
                .foregroundStyle(AresPalette.secondaryLabel)
        }
    }
}

// MARK: - Search (Home, Community, Achievements)

@MainActor
final class AresPeopleSearchModel: ObservableObject {
    @Published private(set) var people: [AresPublicProfile] = []
    @Published private(set) var groups: [GroupModel] = []
    @Published private(set) var isSearching = false
    @Published private(set) var lastQuery = ""

    private var task: Task<Void, Never>?

    func update(_ text: String) {
        task?.cancel()
        let query = text.aresWithoutHiddenMarks.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            people = []
            groups = []
            isSearching = false
            lastQuery = ""
            return
        }
        isSearching = true
        task = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            async let foundPeople = AresSocialService.searchPeople(query)
            async let foundGroups = AresSocialService.searchGroups(query)
            let results = await (foundPeople, foundGroups)
            guard !Task.isCancelled else { return }
            for person in results.0 { AresProfileCache.shared.store(person) }
            people = results.0
            groups = results.1
            lastQuery = query
            isSearching = false
        }
    }
}

struct AresSearchResultsView: View {
    @ObservedObject var model: AresPeopleSearchModel
    let query: String

    var body: some View {
        List {
            if model.isSearching && model.people.isEmpty && model.groups.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else if model.people.isEmpty && model.groups.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                if !model.people.isEmpty {
                    Section("People") {
                        ForEach(model.people) { person in
                            AresPersonRow(person: person)
                        }
                    }
                }
                if !model.groups.isEmpty {
                    Section("Communities") {
                        ForEach(model.groups, id: \.id) { group in
                            NavigationLink {
                                AresGroupDestination(group: group)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "person.3.fill")
                                        .font(.title3)
                                        .foregroundStyle(AresPalette.accent)
                                        .frame(width: 44, height: 44)
                                        .background(AresPalette.accent.opacity(0.12), in: Circle())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: group.name)
                                            .font(.body.weight(.semibold))
                                        Text("\(group.memberCount) members")
                                            .font(.caption)
                                            .foregroundStyle(AresPalette.secondaryLabel)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background)
    }
}

/// Adds "Search people and communities" to a tab. Results cover the tab
/// while there is text in the search field.
struct AresPeopleSearchModifier: ViewModifier {
    @State private var text = ""
    @StateObject private var model = AresPeopleSearchModel()

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    func body(content: Content) -> some View {
        ZStack {
            content
            if !query.isEmpty {
                AresSearchResultsView(model: model, query: query)
                    .transition(.opacity)
            }
        }
        .searchable(text: $text.aresClean, prompt: Text("Search people and communities"))
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onChange(of: text) { _, value in model.update(value) }
    }
}

extension View {
    /// Search bar for finding members to follow and communities to join.
    func aresPeopleSearch() -> some View {
        modifier(AresPeopleSearchModifier())
    }
}
