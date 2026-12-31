import Foundation
import SwiftUI
import Combine
import UIKit
import AVKit
import CoreTransferable
import UniformTypeIdentifiers
import FirebaseAuth
@preconcurrency import FirebaseFirestore

// Decodes Base64 proof images once and caches them, so scrolling the feed and
// the lists stays smooth (previously every redraw re-decoded the image).
enum AresImageDecoder {
    nonisolated(unsafe) private static let cache = NSCache<NSString, UIImage>()

    private static func key(_ value: String) -> NSString {
        NSString(string: "\(value.utf8.count)-\(value.suffix(48))")
    }

    static func cached(_ value: String) -> UIImage? {
        cache.object(forKey: key(value))
    }

    /// Decodes off the main thread and stores the result.
    static func decode(_ value: String) async -> UIImage? {
        if let hit = cached(value) { return hit }
        let k = key(value)
        // Sprint 3: proof photos kept on Cloudinary are saved as a link.
        if AresCloudinary.isCloudinaryLink(value) {
            guard let url = AresCloudinary.displayURL(for: value, width: 600),
                  let download = try? await URLSession.shared.data(from: url),
                  (download.1 as? HTTPURLResponse)?.statusCode == 200,
                  let original = UIImage(data: download.0) else { return nil }
            let image = await original.byPreparingForDisplay() ?? original
            cache.setObject(image, forKey: k)
            return image
        }
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let base64 = value.hasPrefix("data:")
                ? String(value.drop(while: { $0 != "," }).dropFirst())
                : value
            guard let data = Data(base64Encoded: base64), let original = UIImage(data: data) else { return nil }
            // Unpacked here, so the main thread doesn't have to when it is drawn.
            let image = original.preparingForDisplay() ?? original
            cache.setObject(image, forKey: k)
            return image
        }.value
    }
}

/// Small copies of photos kept as Data (profile photos, photos being posted), so
/// they are read once and not again every time the screen redraws.
@MainActor
enum AresPhotoThumbnails {
    private static let cache = NSCache<NSData, UIImage>()

    static func image(_ data: Data, maxSide: CGFloat = 400) -> UIImage? {
        let key = data as NSData
        if let hit = cache.object(forKey: key) { return hit }
        guard let original = UIImage(data: data) else { return nil }
        let scale = min(1, maxSide / max(original.size.width, original.size.height, 1))
        let size = CGSize(width: original.size.width * scale, height: original.size.height * scale)
        let image = original.preparingThumbnail(of: size) ?? original
        cache.setObject(image, forKey: key)
        return image
    }
}

// Sprint 5 (Humood): a full-screen, swipe-up feed of achievements, like TikTok
// or X — tap any proof photo to open it, then swipe between achievements.
// Each one shows the proof (photo or video), the AI's truth check out of 100%,
// a vote button and comments. All icons are SF Symbols (Apple's HIG).

// MARK: - Proof video player

/// Plays a short proof video stored as Base64 (data:video/mp4;base64,...).
struct AresProofVideo: View {
    let value: String
    var autoplay = true

    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
                    .onAppear {
                        if autoplay {
                            player.isMuted = true
                            player.play()
                            loop(player)
                        }
                    }
                    .onDisappear { player.pause() }
            } else {
                Color.black
                ProgressView().tint(.white)
            }
        }
        .task(id: value) { player = Self.makePlayer(from: value) }
    }

    private func loop(_ player: AVPlayer) {
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem, queue: .main
        ) { _ in
            player.seek(to: .zero)
            player.play()
        }
    }

    /// Writes the Base64 video to a temp file so AVPlayer can play it.
    static func makePlayer(from value: String) -> AVPlayer? {
        let encoded = value.hasPrefix("data:") ? String(value.drop(while: { $0 != "," }).dropFirst()) : value
        guard let data = Data(base64Encoded: encoded) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ares_proof_\(abs(value.hashValue)).mp4")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? data.write(to: url)
        }
        return AVPlayer(url: url)
    }
}

/// Shows the proof: the video if there is one, otherwise the photo.
struct AchievementProofMedia: View {
    let entry: MonthlyAchievementEntry
    var autoplay = true

    var body: some View {
        if !entry.proofVideoBase64.isEmpty {
            AresProofVideo(value: entry.proofVideoBase64, autoplay: autoplay)
        } else {
            AchievementProofImage(value: entry.proofImageBase64)
        }
    }
}

// MARK: - Truth confidence ring

/// A ring showing the AI's "how likely this is genuine" score out of 100%.
struct AITruthRing: View {
    let confidence: Int
    var size: CGFloat = 54

    private var color: Color {
        switch confidence {
        case 75...: return AresPalette.success
        case 45..<75: return AresPalette.warning
        default: return AresPalette.destructive
        }
    }

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.25), lineWidth: 5)
            Circle()
                .trim(from: 0, to: CGFloat(confidence) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -1) {
                Text(verbatim: "\(confidence)")
                    .font(.system(size: size * 0.32, weight: .bold).monospacedDigit())
                Text(verbatim: "%")
                    .font(.system(size: size * 0.2, weight: .semibold))
            }
            .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(Text("AI truth check"))
        .accessibilityValue(Text(verbatim: "\(confidence) percent"))
    }
}

// MARK: - The reel (full-screen vertical pager)

struct AchievementReelView: View {
    @ObservedObject var store: MonthlyAchievementStore
    let startID: String
    @Environment(\.dismiss) private var dismiss
    @State private var currentID: String?

    private var entries: [MonthlyAchievementEntry] { store.rankingEntries }

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(entries) { entry in
                    AchievementReelPage(store: store, entry: entry, onClose: { dismiss() })
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(entry.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $currentID)
        .ignoresSafeArea()
        .background(.black)
        .onAppear { currentID = startID }
        .statusBarHidden()
    }
}

/// One full-screen achievement in the reel.
private struct AchievementReelPage: View {
    @ObservedObject var store: MonthlyAchievementStore
    let entry: MonthlyAchievementEntry
    let onClose: () -> Void

    @State private var showingComments = false
    @State private var confirmingVote = false

    private var hasVoted: Bool { store.votedEntryID != nil }
    private var isMine: Bool { entry.userID == store.currentUserID }
    private var votedThis: Bool { store.votedEntryID == entry.id }
    private var canVote: Bool { !hasVoted && !isMine && entry.status == "approved" }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                // X-style: the media keeps its own shape (photo or video),
                // centred and fit to the screen — never cropped.
                AchievementProofMedia(entry: entry)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 6)
                Spacer(minLength: 0)
                bottomPanel
            }
        }
        .confirmationDialog("Vote for this achievement?", isPresented: $confirmingVote, titleVisibility: .visible) {
            Button("Vote") { store.vote(for: entry) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("You get one vote this month, and it can't be changed.")
        }
        .sheet(isPresented: $showingComments) {
            AchievementCommentsView(entry: entry)
        }
    }

    private var topBar: some View {
        HStack {
            Button(action: onClose) {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .accessibilityLabel(Text("Close"))
            Spacer()
            Text("Achievements")
                .font(.headline)
                .foregroundStyle(.white)
            Spacer()
            if let confidence = entry.aiConfidence {
                AITruthRing(confidence: confidence, size: 40)
            } else {
                Color.clear.frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var bottomPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AresProfilePhoto(userID: entry.userID, name: entry.username, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: entry.username)
                        .font(.headline)
                    Text(AresL10n.tr(entry.challengeTitle))
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
                Text("\(entry.metricValue.formatted(.number.precision(.fractionLength(0...2)))) \(AresL10n.tr(entry.metricUnit))")
                    .font(.title3.bold())
            }

            if !entry.description.isEmpty {
                Text(entry.description)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }

            // X-style action row along the bottom.
            HStack(spacing: 28) {
                actionButton(system: votedThis ? "trophy.fill" : "trophy",
                             label: "\(store.votes(for: entry))",
                             tint: votedThis ? AresPalette.warning : .white,
                             disabled: !canVote) {
                    confirmingVote = true
                }
                actionButton(system: "bubble.right", label: "\(entry.commentCount)", tint: .white) {
                    showingComments = true
                }
                if entry.status == "approved" {
                    AchievementShareButton(entry: entry, votes: store.votes(for: entry))
                        .labelStyle(.iconOnly)
                        .tint(.white)
                        .font(.title3)
                }
                Spacer()
                if !entry.proofVideoBase64.isEmpty {
                    Label("Video", systemImage: "play.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.top, 2)
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
        )
    }

    private func actionButton(system: String, label: String, tint: Color,
                              disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: system).font(.title3)
                Text(verbatim: label).font(.subheadline.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(tint)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
    }
}


// MARK: - Comments

struct AchievementComment: Identifiable {
    let id: String
    let userID: String
    let username: String
    let body: String
    let createdAt: Date
}

@MainActor
final class AchievementCommentsStore: ObservableObject {
    @Published private(set) var comments: [AchievementComment] = []
    @Published private(set) var isLoading = false
    @Published var draft = ""
    @Published var errorText: String?
    @Published var showError = false

    private let entryID: String
    private var db: Firestore { Firestore.firestore() }

    init(entryID: String) { self.entryID = entryID }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        guard let snapshot = try? await db.collection("achievementComments")
            .whereField("entryId", isEqualTo: entryID)
            .limit(to: 200)
            .getDocuments() else { return }
        comments = snapshot.documents.compactMap { document in
            let data = document.data()
            guard let userID = data["userId"] as? String,
                  let body = data["body"] as? String else { return nil }
            return AchievementComment(
                id: document.documentID,
                userID: userID,
                username: data["username"] as? String ?? AresL10n.tr("Ares member"),
                body: body,
                createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date()
            )
        }
        .sorted { $0.createdAt < $1.createdAt }
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let user = Auth.auth().currentUser else {
            errorText = AresL10n.tr("Sign in to comment.")
            showError = true
            return
        }
        let name = AppSession.active?.currentUser?.name ?? (user.email ?? AresL10n.tr("Ares member"))

        // Show the comment straight away; remove it only if the write fails.
        let optimistic = AchievementComment(id: "local-\(UUID().uuidString)", userID: user.uid,
                                            username: name, body: text, createdAt: Date())
        comments.append(optimistic)
        draft = ""

        do {
            _ = try await db.collection("achievementComments").addDocument(data: [
                "userId": user.uid,
                "username": String(name.prefix(60)),
                "entryId": entryID,
                "body": String(text.prefix(300)),
                "createdAt": FieldValue.serverTimestamp()
            ])
            await load()
        } catch {
            comments.removeAll { $0.id == optimistic.id }
            draft = text
            let ns = error as NSError
            if ns.domain == "FIRFirestoreErrorDomain" && ns.code == 7 {
                errorText = AresL10n.tr("Comments need the updated Firestore rules published. Open Firebase Console, paste the rules from Firebase/firestore.rules, and Publish.")
            } else {
                errorText = String(format: AresL10n.tr("Could not post: %@"), ns.localizedDescription)
            }
            showError = true
        }
    }

    func delete(_ comment: AchievementComment) async {
        guard comment.userID == Auth.auth().currentUser?.uid else { return }
        try? await db.collection("achievementComments").document(comment.id).delete()
        await load()
    }
}

struct AchievementCommentsView: View {
    let entry: MonthlyAchievementEntry
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store: AchievementCommentsStore
    @FocusState private var writing: Bool
    @State private var isSending = false

    init(entry: MonthlyAchievementEntry) {
        self.entry = entry
        _store = StateObject(wrappedValue: AchievementCommentsStore(entryID: entry.id))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                commentList
                composer
            }
            .background(AresPalette.background)
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await store.load() }
            .alert("Comment", isPresented: $store.showError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(verbatim: store.errorText ?? "")
            }
        }
        .tint(AresPalette.accent)
        .presentationDetents([.large])
    }

    private var commentList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if store.comments.isEmpty && !store.isLoading {
                    ContentUnavailableView("No comments yet", systemImage: "bubble.right",
                                           description: Text("Be the first to cheer this on."))
                        .padding(.top, 40)
                }
                ForEach(store.comments) { comment in
                    HStack(alignment: .top, spacing: 10) {
                        AresProfilePhoto(userID: comment.userID, name: comment.username, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(verbatim: comment.username)
                                    .font(.subheadline.weight(.semibold))
                                Text(comment.createdAt, format: .relative(presentation: .named))
                                    .font(.caption2)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                            Text(verbatim: comment.body)
                                .font(.subheadline)
                                .foregroundStyle(AresPalette.label)
                        }
                        Spacer(minLength: 0)
                        if comment.userID == Auth.auth().currentUser?.uid {
                            Button(role: .destructive) {
                                Task { await store.delete(comment) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .padding()
        }
    }

    private var canSend: Bool { !store.draft.trimmingCharacters(in: .whitespaces).isEmpty && !isSending }

    private func post() {
        guard canSend else { return }
        isSending = true
        writing = false
        Task {
            await store.send()
            isSending = false
        }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if let error = store.errorText {
                Text(verbatim: error)
                    .font(.footnote)
                    .foregroundStyle(AresPalette.destructive)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            HStack(spacing: 10) {
                TextField("Add a comment", text: $store.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .focused($writing)
                    .lineLimit(1...4)
                    .submitLabel(.send)
                    .onSubmit(post)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Button(action: post) {
                    if isSending {
                        ProgressView().frame(width: 60)
                    } else {
                        Text("Post")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(canSend ? AresPalette.onAccent : AresPalette.secondaryLabel)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(canSend ? AresPalette.accent : AresPalette.fill, in: Capsule())
                    }
                }
                .disabled(!canSend)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }
}

// MARK: - Picking and compressing a proof video

/// A video chosen in PhotosPicker, received as a file we can compress.
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("ares_pick_\(UUID().uuidString).mov")
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

enum AresProofVideoMaker {
    /// Largest video we store in a Firestore document (its hard limit is ~1 MB).
    static let maxBytes = 900_000
    /// Longest clip we keep.
    static let maxSeconds = 6.0

    enum MakeError: LocalizedError {
        case tooBig
        case failed
        var errorDescription: String? {
            switch self {
            case .tooBig: return AresL10n.tr("That video is too long. Trim it to a few seconds and try again.")
            case .failed: return AresL10n.tr("Could not prepare that video. Try a different one.")
            }
        }
    }

    /// Trims to the first few seconds and compresses to a small mp4, as Base64.
    static func makeBase64(from url: URL) async throws -> String {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let end = min(duration.seconds, maxSeconds)

        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("ares_proof_out_\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: out)

        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetLowQuality) else {
            throw MakeError.failed
        }
        export.outputURL = out
        export.outputFileType = .mp4
        export.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: end, preferredTimescale: 600))
        export.shouldOptimizeForNetworkUse = true

        // iOS 17-compatible export (the async throwing export() is iOS 18+).
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { continuation.resume() }
        }
        guard export.status == .completed, let data = try? Data(contentsOf: out) else {
            throw MakeError.failed
        }
        guard data.count <= maxBytes else { throw MakeError.tooBig }
        return "data:video/mp4;base64," + data.base64EncodedString()
    }
}
