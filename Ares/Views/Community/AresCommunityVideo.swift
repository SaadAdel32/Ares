import SwiftUI
import AVKit
import AVFoundation
import CoreTransferable
import UniformTypeIdentifiers

// MARK: - Community videos
//
// Post videos are uploaded to Cloudinary (Services/AresCloudinary.swift);
// Firestore keeps only the https link in the post's videoURL.

/// Plays a Cloudinary-hosted post video. The player is only created when the
/// person taps play, so scrolling the feed doesn't download every video.
struct CommunityPostVideo: View {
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

extension AresCloudinary {
    /// The first frame of an uploaded video as a JPEG, for "Share as Image".
    nonisolated static func videoFrameURL(for link: String) -> URL? {
        guard isCloudinaryLink(link), link.contains("/video/upload/") else { return nil }
        let frame = link.replacingOccurrences(of: "/video/upload/", with: "/video/upload/so_0,c_limit,w_1080/")
        guard let dot = frame.lastIndex(of: "."), let slash = frame.lastIndex(of: "/"), dot > slash else {
            return URL(string: frame + ".jpg")
        }
        return URL(string: frame[..<dot] + ".jpg")
    }
}
