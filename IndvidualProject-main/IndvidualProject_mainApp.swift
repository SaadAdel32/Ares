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
    @AppStorage("ares.lastMemberFirstName")
    private var lastMemberFirstName = ""

    var body: some Scene {

        WindowGroup {

            ZStack {

                Group {

                    if !session.hasRestored {

                        // Looking up the remembered sign-in (covered by the opening animation).
                        AresPalette.systemBackground.ignoresSafeArea()

                    } else if !session.isLoggedIn {

                        WelcomeView()
                            .environmentObject(session)

                    } else if session.needsProfileSetup {

                        ProfileSetupView()
                            .environmentObject(session)

                    } else {

                        MainTabView()
                            .environmentObject(session)
                            .environmentObject(firebaseBridge)
                    }
                }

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
                        memberName: lastMemberFirstName.isEmpty ? nil : lastMemberFirstName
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
            // Keep members signed in between launches until they log out.
            .modifier(SessionRestoreModifier(session: session))
            // Remember the member's first name for the next "Welcome back".
            .onChange(of: session.currentUser?.name) { _, name in
                let first = (name ?? "").split(separator: " ").first.map(String.init) ?? ""
                if !first.isEmpty { lastMemberFirstName = first }
            }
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
