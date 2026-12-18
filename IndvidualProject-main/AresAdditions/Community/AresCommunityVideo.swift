import SwiftUI
import UIKit
import AVFoundation
import AVKit
import CoreMedia
import CoreTransferable
import UniformTypeIdentifiers
@preconcurrency import FirebaseFirestore

// MARK: - Community videos (Sprint 3)
//
// Videos are kept in Firestore, so they work on Firebase's free Spark plan
// (Firebase Storage now needs the paid Blaze plan). A clip is compressed on
// the phone, split into pieces of up to 900 KB, and saved as documents in
// communityPosts/{postId}/videoChunks/{index}. The pieces are uploaded first
// and the post last, so the feed never shows a post whose video is incomplete.
// Clips can be up to 60 seconds long.

enum AresVideoError: LocalizedError {
    case tooLong
    case tooLarge
    case couldNotPrepare
    case unavailable

    var errorDescription: String? {
        switch self {
        case .tooLong: return AresL10n.tr("Videos can be up to 60 seconds long.")
        case .tooLarge: return AresL10n.tr("This video is too large to share. Try a shorter clip.")
        case .couldNotPrepare: return AresL10n.tr("The selected video could not be prepared.")
        case .unavailable: return AresL10n.tr("This video isn't available.")
        }
    }
}

/// A video chosen in the photo picker, copied to a temporary file.
nonisolated struct AresPickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let fileExtension = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("ares-picked-\(UUID().uuidString)")
                .appendingPathExtension(fileExtension)
            try FileManager.default.copyItem(at: received.file, to: destination)
            return AresPickedVideo(url: destination)
        }
    }
}

/// A compressed clip ready to upload.
struct AresPreparedVideo: Equatable {
    let data: Data
    let duration: Double
    /// JPEG frame shown in the feed before the video plays.
    let poster: Data?

    var chunkCount: Int { AresVideoStore.chunkCount(for: data.count) }
}

enum AresVideoStore {
    static let maxDuration: Double = 60
    static let chunkSize = 900_000
    static let maxChunks = 12
    static var maxBytes: Int { chunkSize * maxChunks }

    private static var db: Firestore { Firestore.firestore() }

    static func chunkCount(for byteCount: Int) -> Int {
        (byteCount + chunkSize - 1) / chunkSize
    }

    // MARK: Preparing

    /// Checks the length, compresses the clip to an MP4 and takes a poster frame.
    static func prepare(_ picked: AresPickedVideo) async throws -> AresPreparedVideo {
        defer { try? FileManager.default.removeItem(at: picked.url) }

        let asset = AVURLAsset(url: picked.url)
        let duration = CMTimeGetSeconds(try await asset.load(.duration))
        guard duration.isFinite, duration > 0 else { throw AresVideoError.couldNotPrepare }
        // Half a second of leeway for clips trimmed to exactly a minute.
        guard duration <= maxDuration + 0.5 else { throw AresVideoError.tooLong }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ares-video-\(UUID().uuidString)")
            .appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality) else {
            throw AresVideoError.couldNotPrepare
        }
        session.shouldOptimizeForNetworkUse = true

        if #available(iOS 18.0, *) {
            try await session.export(to: outputURL, as: .mp4)
        } else {
            session.outputURL = outputURL
            session.outputFileType = .mp4
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously {
                    continuation.resume()
                }
            }
            guard session.status == .completed else {
                throw session.error ?? AresVideoError.couldNotPrepare
            }
        }

        let data = try Data(contentsOf: outputURL)
        guard !data.isEmpty else { throw AresVideoError.couldNotPrepare }
        guard data.count <= maxBytes else { throw AresVideoError.tooLarge }

        let poster = await posterFrame(for: asset, duration: duration)
        return AresPreparedVideo(data: data, duration: duration, poster: poster)
    }

    private static func posterFrame(for asset: AVAsset, duration: Double) async -> Data? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        let time = CMTime(seconds: min(0.5, duration / 2), preferredTimescale: 600)
        guard let frame = try? await generator.image(at: time) else { return nil }
        let image = UIImage(cgImage: frame.image)
        for quality in [0.6, 0.45, 0.3] {
            if let jpeg = image.jpegData(compressionQuality: quality), jpeg.count <= 250_000 {
                return jpeg
            }
        }
        return nil
    }

    // MARK: Uploading and deleting

    private static func chunksCollection(postID: String) -> CollectionReference {
        db.collection("communityPosts").document(postID).collection("videoChunks")
    }

    /// Saves the clip's pieces. If one fails, the pieces already saved are removed.
    static func upload(_ video: AresPreparedVideo, postID: String, userID: String) async throws {
        let count = video.chunkCount
        let collection = chunksCollection(postID: postID)
        do {
            for index in 0..<count {
                let start = index * chunkSize
                let end = min(start + chunkSize, video.data.count)
                try await collection.document(String(index)).setData([
                    "userId": userID,
                    "index": index,
                    "data": video.data.subdata(in: start..<end)
                ])
            }
        } catch {
            for index in 0..<count {
                try? await collection.document(String(index)).delete()
            }
            throw error
        }
    }

    /// Deletes every piece of a post's video (used before deleting the post).
    static func deleteChunks(postID: String) async throws {
        let snapshot = try await chunksCollection(postID: postID).getDocuments()
        for document in snapshot.documents {
            try await document.reference.delete()
        }
        try? FileManager.default.removeItem(at: cachedURL(postID: postID))
    }

    // MARK: Playing

    private static func cachedURL(postID: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AresVideos", isDirectory: true)
            .appendingPathComponent(postID)
            .appendingPathExtension("mp4")
    }

    /// Downloads and joins the pieces (once; later plays use the saved copy).
    static func localFile(postID: String, chunkCount: Int) async throws -> URL {
        let url = cachedURL(postID: postID)
        if FileManager.default.fileExists(atPath: url.path) { return url }

        let snapshot = try await chunksCollection(postID: postID)
            .order(by: "index")
            .getDocuments()
        let pieces = snapshot.documents.compactMap { $0.data()["data"] as? Data }
        guard pieces.count == chunkCount, chunkCount > 0 else { throw AresVideoError.unavailable }

        var data = Data()
        for piece in pieces { data.append(piece) }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
        return url
    }

    /// "0:32" style length label.
    static func lengthText(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded()).formatted(.time(pattern: .minuteSecond))
    }

    /// Decodes a "data:image/jpeg;base64," poster.
    static func image(fromDataURL value: String?) -> UIImage? {
        let prefix = "data:image/jpeg;base64,"
        guard let value, value.hasPrefix(prefix),
              let data = Data(base64Encoded: String(value.dropFirst(prefix.count))) else { return nil }
        return UIImage(data: data)
    }
}

// MARK: - Views

/// Poster frame with a play button and the clip length. Tapping plays the
/// video full screen.
struct AresVideoThumbnail: View {
    let postID: String
    let chunkCount: Int
    let duration: Double?
    let posterValue: String?
    var maxHeight: CGFloat = 240

    @State private var isPlaying = false

    var body: some View {
        Button {
            isPlaying = true
        } label: {
            ZStack {
                if let poster = AresVideoStore.image(fromDataURL: posterValue) {
                    Image(uiImage: poster)
                        .resizable()
                        .scaledToFit()
                } else {
                    Rectangle()
                        .fill(Color.black)
                        .aspectRatio(16 / 9, contentMode: .fit)
                }

                Image(systemName: "play.circle.fill")
                    .font(.system(size: 54))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, Color.black.opacity(0.55))
                    .shadow(radius: 4)
            }
            .frame(maxWidth: .infinity)
            .frame(maxHeight: maxHeight)
            .overlay(alignment: .bottomTrailing) {
                if let duration {
                    Label(AresVideoStore.lengthText(duration), systemImage: "video.fill")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.7), in: Capsule())
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play video")
        .fullScreenCover(isPresented: $isPlaying) {
            AresVideoPlayerScreen(postID: postID, chunkCount: chunkCount)
        }
    }
}

/// Full-screen player. Loads the clip, then plays it with the system controls.
struct AresVideoPlayerScreen: View {
    @Environment(\.dismiss) private var dismiss
    let postID: String
    let chunkCount: Int

    @State private var player: AVPlayer?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea(edges: .bottom)
                } else if let errorText {
                    ContentUnavailableView {
                        Label("Video unavailable", systemImage: "video.slash")
                    } description: {
                        Text(verbatim: errorText)
                    }
                    .foregroundStyle(Color.white)
                } else {
                    ProgressView("Loading video…")
                        .tint(Color.white)
                        .foregroundStyle(Color.white)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .task {
            do {
                let url = try await AresVideoStore.localFile(postID: postID, chunkCount: chunkCount)
                // Play sound even when the ring/silent switch is on silent.
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                let newPlayer = AVPlayer(url: url)
                player = newPlayer
                newPlayer.play()
            } catch {
                errorText = error.localizedDescription
            }
        }
        .onDisappear {
            player?.pause()
        }
    }
}
