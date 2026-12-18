import SwiftUI
import SwiftData
import UIKit

@main
struct indvidualProject_main: App {

    @StateObject private var session = AppSession()
    @StateObject private var firebaseBridge = FirebaseAccountBridge()

    init() {
        AresL10n.apply(AppLanguage.stored)
        AresFirebase.configureIfNeeded()
        // Sprint 3 (Tariq): start Apple Health observers at launch, so new steps
        // still reach Ares when iOS wakes it in the background to deliver them.
        _ = AresHealthManager.shared
    }

    @AppStorage("appearanceMode")
    private var appearanceMode = "system"

    // Opening animation: shown on every cold launch, with a different
    // message for the very first launch and for returning users.
    // First launch continues into a short setup (language, then theme).
    @State private var showingSplash = true
    @State private var showingFirstRunSetup = false
    // Owned here, not by the setup view: choosing a language rebuilds the view tree.
    @State private var setupStep = 0
    // Read once at launch so the message doesn't change while the splash fades out.
    @State private var splashIsFirstLaunch = !UserDefaults.standard.bool(forKey: "ares.hasSeenOpening")
    @AppStorage("ares.hasSeenOpening")
    private var hasSeenOpening = false

    var body: some Scene {

        WindowGroup {

            ZStack {

                Group {

                    // Firebase Authentication decides which screen is shown.
                    switch session.phase {

                    case .restoring:
                        // Looking up the remembered sign-in (covered by the opening animation).
                        AresPalette.systemBackground.ignoresSafeArea()

                    case .signedOut:
                        WelcomeView()

                    case .verifyEmail:
                        VerifyEmailView()

                    case .setUpTwoFactor:
                        TwoFactorSetupView(isRequiredStep: true)

                    case .profileSetup:
                        ProfileSetupView()

                    case .ready:
                        MainTabView()
                            .environmentObject(firebaseBridge)
                    }
                }
                .environmentObject(session)

                if showingFirstRunSetup {
                    AresFirstRunSetupView(step: $setupStep) {
                        // Mark the opening as seen only once setup is complete, so
                        // closing the app halfway shows the setup again next time.
                        hasSeenOpening = true
                        withAnimation(.easeInOut(duration: 0.4)) {
                            showingFirstRunSetup = false
                        }
                    }
                    .transition(.opacity)
                    .zIndex(1)
                }

                if showingSplash {
                    AresSplashView(
                        isFirstLaunch: splashIsFirstLaunch,
                        // Only greet by name once the session has really been restored.
                        memberName: session.authenticatedFirstName,
                        isReady: session.hasRestored
                    ) {
                        if splashIsFirstLaunch {
                            showingFirstRunSetup = true
                        } else {
                            hasSeenOpening = true
                        }
                        withAnimation(.easeInOut(duration: 0.45)) {
                            showingSplash = false
                        }
                    }
                    .transition(.opacity)
                    .zIndex(2)
                }
            }
            // Firebase keeps members signed in between launches until they log out.
            .modifier(SessionRestoreModifier(session: session))
            .tint(AresPalette.accent)
            .aresLanguageEnvironment()
            // Apply the Appearance setting to every window (including sheets and
            // UIKit-backed views). "System" clears the override so the app follows
            // the device's Light/Dark setting live.
            .onAppear { applyAppearance(appearanceMode) }
            .onChange(of: appearanceMode) { _, mode in applyAppearance(mode) }
            .task {
                firebaseBridge.attach(to: session)
            }
        }

        .modelContainer(
            for: [
                User.self,
                Food.self,
                MealEntry.self
            ]
        )
    }

    private func applyAppearance(_ mode: String) {
        let style: UIUserInterfaceStyle
        switch mode {
        case "light": style = .light
        case "dark": style = .dark
        default: style = .unspecified
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}
