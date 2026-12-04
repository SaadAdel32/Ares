import SwiftUI
import AVFoundation
import CoreImage
import UIKit

/// Opening animation shown on every cold launch.
///
/// - First launch: the Spartan animation plays, then a welcome message and a
///   "Get Started" button appear. The user continues when ready.
/// - Returning users: the animation plays with a "Welcome back" message and the
///   app continues automatically. Tapping anywhere skips ahead.
/// - Reduce Motion: shows the final frame as a still image instead of the video.
///
/// The animation has a transparent background, so the screen follows the system
/// Light/Dark appearance (or the theme chosen in the app). AresSplash.mp4 stores
/// the colour image in its top half and the transparency mask in its bottom half;
/// they are recombined live while playing.
struct AresSplashView: View {
    let isFirstLaunch: Bool
    let memberName: String?
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var player: AVPlayer? = AresSplashView.makePlayer()
    @State private var videoReady = false
    @State private var showText = false
    @State private var finished = false

    /// The video is 4 s long; its figure has settled by about 1.8 s.
    private static let videoDuration: Double = 4.0
    private static let textDelay: Double = 1.8
    private static let returningHold: Double = 0.9

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width * 0.86, geometry.size.height * 0.52, 460)

            ZStack {
                AresPalette.systemBackground.ignoresSafeArea()

                VStack(spacing: 28) {
                    Spacer(minLength: 0)

                    artwork
                        .frame(width: side, height: side)
                        .accessibilityHidden(true)

                    message
                        .opacity(showText ? 1 : 0)
                        .offset(y: showText || reduceMotion ? 0 : 14)

                    Spacer(minLength: 0)

                    if isFirstLaunch {
                        Button(action: finish) {
                            Text("Get Started")
                                .font(.headline)
                                .frame(maxWidth: 360)
                                .frame(minHeight: 50)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .tint(AresPalette.accent)
                        .opacity(showText ? 1 : 0)
                        .disabled(!showText)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 20)
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: skip)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text("Skip"), skip)
        .statusBarHidden()
        .task { await run() }
    }

    @ViewBuilder
    private var artwork: some View {
        if let player, !reduceMotion {
            // Hidden until the transparency composition is attached.
            SplashVideoView(player: player)
                .opacity(videoReady ? 1 : 0)
        } else {
            Image("AresSplashPoster")
                .resizable()
                .scaledToFit()
        }
    }

    private var message: some View {
        VStack(spacing: 10) {
            Group {
                if isFirstLaunch {
                    Text("Welcome to Ares")
                } else if let memberName, !memberName.isEmpty {
                    Text("Welcome back, \(memberName)")
                } else {
                    Text("Welcome back")
                }
            }
            .font(.largeTitle.bold())
            .foregroundStyle(AresPalette.label)

            Text(isFirstLaunch
                 ? "Train smarter, eat better and grow with a community that has your back."
                 : "Ready to pick up where you left off?")
                .font(.body)
                .foregroundStyle(AresPalette.secondaryLabel)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Timeline

    private func run() async {
        if reduceMotion || player == nil {
            showText = true
            guard !isFirstLaunch else { return }
            try? await Task.sleep(for: .seconds(1.6))
            finish()
            return
        }

        if let item = player?.currentItem,
           let composition = await TransparentVideo.composition(for: item.asset) {
            item.videoComposition = composition
            videoReady = true
            player?.play()
        } else {
            // Couldn't prepare the video: fall back to the still image.
            player = nil
        }
        try? await Task.sleep(for: .seconds(Self.textDelay))
        withAnimation(.easeOut(duration: 0.6)) { showText = true }

        guard !isFirstLaunch else { return }
        try? await Task.sleep(for: .seconds(Self.videoDuration - Self.textDelay + Self.returningHold))
        finish()
    }

    /// Tap: on first launch, jump straight to the welcome text; otherwise continue.
    private func skip() {
        if isFirstLaunch {
            if !showText { withAnimation(.easeOut(duration: 0.3)) { showText = true } }
        } else {
            finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        player?.pause()
        onFinish()
    }

    private static func makePlayer() -> AVPlayer? {
        guard let url = Bundle.main.url(forResource: "AresSplash", withExtension: "mp4") else { return nil }
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true                       // never interrupts the user's music
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .pause             // holds on the final frame
        return player
    }
}

/// Recombines a "stacked alpha" video (colour on top, mask below) into
/// a transparent image stream.
enum TransparentVideo {
    nonisolated static func composition(for asset: AVAsset) async -> AVVideoComposition? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize) else { return nil }
        let width = size.width
        let half = size.height / 2
        let composition = try? await AVMutableVideoComposition.videoComposition(with: asset) { request in
            let source = request.sourceImage
            // Core Image's origin is bottom-left: the colour half is the upper rectangle.
            let colour = source
                .cropped(to: CGRect(x: 0, y: half, width: width, height: half))
                .transformed(by: CGAffineTransform(translationX: 0, y: -half))
            let mask = source.cropped(to: CGRect(x: 0, y: 0, width: width, height: half))
            let output = colour.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputMaskImageKey: mask
            ])
            request.finish(with: output.cropped(to: CGRect(x: 0, y: 0, width: width, height: half)), context: nil)
        }
        composition?.renderSize = CGSize(width: width, height: half)
        return composition
    }
}

/// Plays an AVPlayer in a layer with no controls.
private struct SplashVideoView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        // BGRA output keeps the alpha channel produced by the composition.
        view.playerLayer.pixelBufferAttributes = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        view.playerLayer.backgroundColor = UIColor.clear.cgColor
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: PlayerView, context: Context) {}

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
