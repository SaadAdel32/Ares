import SwiftUI
import UIKit

/// Opening animation shown on every cold launch.
///
/// - First launch: the Spartan animation plays, then a welcome message and a
///   "Get Started" button appear. The user continues when ready.
/// - Returning users: the animation plays and the app continues automatically.
///   "Welcome back, <name>" is only shown once the saved sign-in has actually
///   been restored (`memberName` is nil otherwise); a returning visitor who is
///   signed out sees a neutral message instead. Tapping anywhere skips ahead.
/// - Reduce Motion: shows the final frame as a still image instead of the video.
///
/// The animation has a transparent background, so the screen follows the system
/// Light/Dark appearance (or the theme chosen in the app). AresSplash.mp4 stores
/// the colour image in its top half and the transparency mask in its bottom half;
/// they are recombined frame by frame by `AresAnimatedLogo`.
struct AresSplashView: View {
    let isFirstLaunch: Bool
    /// First name of the member whose session was restored, or nil.
    let memberName: String?
    /// False while the saved sign-in is still being looked up. No greeting is
    /// shown, and the splash doesn't close, until this is true.
    var isReady: Bool = true
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showText = false
    @State private var finished = false
    @State private var timelineElapsed = false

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
                        .opacity(showText && isReady ? 1 : 0)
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
        // Both handlers read the current `isReady` (the async timeline in
        // `run()` holds a copy of this view made when it started).
        .onChange(of: isReady) { _, ready in
            if ready, timelineElapsed, !isFirstLaunch { finish() }
        }
        .onChange(of: timelineElapsed) { _, elapsed in
            if elapsed, isReady, !isFirstLaunch { finish() }
        }
    }

    private var artwork: some View {
        // Composites the transparent animation itself (see AresAnimatedLogo),
        // so it has no box or flicker in Light or Dark mode.
        AresAnimatedLogo(framing: .canvas)
    }

    private var message: some View {
        VStack(spacing: 10) {
            Group {
                if isFirstLaunch {
                    Text("Welcome to Ares")
                } else if let memberName, !memberName.isEmpty {
                    Text("Welcome back, \(memberName)")
                } else {
                    Text("Welcome to Ares")
                }
            }
            .font(.largeTitle.bold())
            .foregroundStyle(AresPalette.label)

            Text(isFirstLaunch
                 ? "Train smarter, eat better and grow with a community that has your back."
                 : (memberName == nil ? "Sign in to pick up where you left off." : "Ready to pick up where you left off?"))
                .font(.body)
                .foregroundStyle(AresPalette.secondaryLabel)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Timeline

    private func run() async {
        if reduceMotion {
            showText = true
            guard !isFirstLaunch else { return }
            try? await Task.sleep(for: .seconds(1.6))
            finishWhenReady()
            return
        }

        try? await Task.sleep(for: .seconds(Self.textDelay))
        withAnimation(.easeOut(duration: 0.6)) { showText = true }

        guard !isFirstLaunch else { return }
        try? await Task.sleep(for: .seconds(Self.videoDuration - Self.textDelay + Self.returningHold))
        finishWhenReady()
    }

    /// Ends the returning-user animation, or waits for `isReady` (handled by
    /// `onChange(of: isReady)`) if the sign-in hasn't been restored yet.
    private func finishWhenReady() {
        timelineElapsed = true
    }

    /// Tap: on first launch, jump straight to the welcome text; otherwise continue.
    private func skip() {
        if isFirstLaunch {
            if !showText { withAnimation(.easeOut(duration: 0.3)) { showText = true } }
        } else {
            timelineElapsed = true
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onFinish()
    }
}
