import SwiftUI
import UIKit
import AVFoundation
import CoreMedia
import CoreVideo
import QuartzCore

/// The animated Ares logo (the Spartan lifting the dumbbell), with a real
/// transparent background in both Light and Dark mode.
///
/// `AresSplash.mp4` stores the colour image in its top half and the
/// transparency mask in its bottom half. Earlier builds recombined them with
/// an AVVideoComposition shown in an AVPlayerLayer, but AVPlayerLayer doesn't
/// reliably keep a composition's alpha channel: on many devices the
/// animation drew a black box (very visible in Light mode) or never became
/// "ready" and fell back to the still image. This view instead pulls each
/// decoded frame from `AVPlayerItemVideoOutput` and writes the mask into the
/// alpha channel of a premultiplied bitmap itself, so everything outside the
/// figure is fully transparent in both Light and Dark mode, with nothing
/// drawn around it.
struct AresAnimatedLogo: View {
    enum Framing {
        /// The whole 720×720 animation canvas (used by the opening screen).
        case canvas
        /// Cropped to the area the figure moves in (used for logo headers).
        case figure
    }

    var framing: Framing = .figure
    var playsAnimation = true
    var onFinished: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        AlphaVideoRepresentable(
            framing: framing,
            animate: playsAnimation && !reduceMotion,
            onFinished: onFinished
        )
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("Ares")
        .accessibilityAddTraits(.isImage)
    }
}

private struct AlphaVideoRepresentable: UIViewRepresentable {
    let framing: AresAnimatedLogo.Framing
    let animate: Bool
    let onFinished: () -> Void

    func makeUIView(context: Context) -> AlphaVideoView {
        let view = AlphaVideoView(framing: framing)
        view.onFinished = onFinished
        if animate { view.play() } else { view.showFinalFrame() }
        return view
    }

    func updateUIView(_ uiView: AlphaVideoView, context: Context) {
        uiView.onFinished = onFinished
    }

    static func dismantleUIView(_ uiView: AlphaVideoView, coordinator: ()) {
        uiView.stop()
    }
}

/// Renders the stacked-alpha video frame by frame into `layer.contents`.
final class AlphaVideoView: UIView {

    var onFinished: () -> Void = {}

    private let framing: AresAnimatedLogo.Framing
    private var player: AVPlayer?
    private var output: AVPlayerItemVideoOutput?
    private var displayLink: CADisplayLink?
    private var endObserver: NSObjectProtocol?
    private var lastBuffer: CVPixelBuffer?   // latest decoded 720×1440 stacked frame
    private var finished = false

    private static let canvas: CGFloat = 720

    init(framing: AresAnimatedLogo.Framing) {
        self.framing = framing
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        layer.contentsGravity = .resizeAspect
        layer.isOpaque = false
        // Nothing is drawn until the first decoded frame: the animation fades
        // in from fully transparent, so showing the still first would flash.
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Playback

    func play() {
        guard player == nil,
              let url = Bundle.main.url(forResource: "AresSplash", withExtension: "mp4") else {
            showFinalFrame()
            return
        }
        let item = AVPlayerItem(url: url)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true                               // never interrupts the user's music
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .pause                     // hold on the last frame
        self.player = player
        self.output = output

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }

        let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLink = link
        player.play()
    }

    func showFinalFrame() {
        stopPlayback()
        lastBuffer = nil
        render(poster: true)
    }

    func stop() {
        stopPlayback()
    }

    private func stopPlayback() {
        displayLink?.invalidate()
        displayLink = nil
        player?.pause()
        player = nil
        output = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        // Draw the exact last frame, then release the decoder.
        pullFrame()
        stopPlayback()
        onFinished()
    }

    fileprivate func pullFrame() {
        guard let output, let player else { return }
        let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
        let time = itemTime.isValid ? itemTime : player.currentTime()
        guard output.hasNewPixelBuffer(forItemTime: time),
              let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
        lastBuffer = buffer
        render(poster: false)
    }

    // MARK: Compositing

    /// Builds the visible frame. Transparency is written pixel by pixel from
    /// the mask into a premultiplied RGBA bitmap, so every pixel outside the
    /// figure is fully transparent (no black box in Light mode) and nothing
    /// is drawn around the figure in Dark mode.
    private func render(poster: Bool) {
        let image: CGImage?
        if poster {
            image = Self.posterImage(framing: framing)
        } else if let buffer = lastBuffer {
            image = Self.transparentFrame(from: buffer, crop: Self.cropRect(for: framing))
        } else {
            image = nil
        }
        guard let image else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)   // no cross-fade between frames
        layer.contents = image
        CATransaction.commit()
    }

    /// Mask values at or below this are treated as fully transparent. Video
    /// compression leaves a faint haze (values 1–6) in the "black" part of the
    /// mask, which otherwise shows as a dark film around the logo.
    private static let transparentThreshold = 8
    private static let opaqueThreshold = 247

    /// Recombines a stacked BGRA frame (colour on top, mask below).
    private static func transparentFrame(from buffer: CVPixelBuffer, crop: CGRect) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return nil }

        let width = CVPixelBufferGetWidth(buffer)
        let half = CVPixelBufferGetHeight(buffer) / 2
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let source = baseAddress.assumingMemoryBound(to: UInt8.self)

        // The crop is defined on the 720 px canvas; scale if the video differs.
        let scale = CGFloat(width) / canvas
        let x0 = max(0, Int((crop.minX * scale).rounded()))
        let y0 = max(0, Int((crop.minY * scale).rounded()))
        let outWidth = min(width - x0, Int((crop.width * scale).rounded()))
        let outHeight = min(half - y0, Int((crop.height * scale).rounded()))
        guard outWidth > 0, outHeight > 0 else { return nil }

        var pixels = [UInt8](repeating: 0, count: outWidth * outHeight * 4)
        pixels.withUnsafeMutableBufferPointer { out in
            for y in 0..<outHeight {
                let colourRow = source + (y0 + y) * rowBytes
                let maskRow = source + (y0 + y + half) * rowBytes
                var o = y * outWidth * 4
                for x in 0..<outWidth {
                    let s = (x0 + x) * 4
                    var alpha = Int(maskRow[s + 1])          // green channel of the grey mask
                    if alpha <= transparentThreshold { o += 4; continue }
                    if alpha >= opaqueThreshold { alpha = 255 }
                    // BGRA in, premultiplied RGBA out.
                    out[o] = UInt8(Int(colourRow[s + 2]) * alpha / 255)
                    out[o + 1] = UInt8(Int(colourRow[s + 1]) * alpha / 255)
                    out[o + 2] = UInt8(Int(colourRow[s]) * alpha / 255)
                    out[o + 3] = UInt8(alpha)
                    o += 4
                }
            }
        }

        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: outWidth, height: outHeight,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: outWidth * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    private static var cachedPosters: [String: CGImage] = [:]

    /// The final pose (a PNG with real transparency), cropped like the video.
    private static func posterImage(framing: AresAnimatedLogo.Framing) -> CGImage? {
        let key = framing == .canvas ? "canvas" : "figure"
        if let cached = cachedPosters[key] { return cached }
        guard let full = UIImage(named: "AresSplashPoster")?.cgImage else { return nil }
        let scale = CGFloat(full.width) / canvas
        let crop = cropRect(for: framing)
        let rect = CGRect(x: crop.minX * scale, y: crop.minY * scale,
                          width: crop.width * scale, height: crop.height * scale).integral
        let image = full.cropping(to: rect) ?? full
        cachedPosters[key] = image
        return image
    }

    /// Crop rectangles in top-left canvas coordinates. `.figure` contains the
    /// figure for every frame, including the dumbbell's whole swing.
    private static func cropRect(for framing: AresAnimatedLogo.Framing) -> CGRect {
        switch framing {
        case .canvas: return CGRect(x: 0, y: 0, width: canvas, height: canvas)
        case .figure: return CGRect(x: 93, y: 98, width: 620, height: 620)
        }
    }
}

/// CADisplayLink retains its target; the proxy keeps the view from leaking.
private final class DisplayLinkProxy: NSObject {
    weak var view: AlphaVideoView?
    init(_ view: AlphaVideoView) { self.view = view }
    @objc func tick() { view?.pullFrame() }
}
