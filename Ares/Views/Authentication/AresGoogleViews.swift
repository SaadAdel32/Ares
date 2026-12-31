import SwiftUI

private struct GoogleButtonLabel: View {
    let isWorking: Bool

    var body: some View {
        HStack(spacing: 10) {
            if isWorking {
                ProgressView()
            } else {
                Image("GoogleG").accessibilityHidden(true)
            }
            Text(AresAccountL10n.tr("Continue with Google")).font(.headline)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
    }
}

/// "or" and the Continue with Google button, used on Log In and Create Account.
/// A Google account that is new to Ares gets an account and goes on to the profile setup.
struct AresGoogleSignInSection: View {
    @EnvironmentObject private var session: AppSession
    @State private var isWorking = false
    @State private var errorMessage = ""
    @State private var challenge: AresSecondFactorChallenge?

    /// Release builds hide the button until Google is set up. Debug builds keep it,
    /// and tapping it says what is missing.
    private var isVisible: Bool {
        #if DEBUG
        return true
        #else
        return AresGoogleAuth.isConfigured
        #endif
    }

    var body: some View {
        if isVisible {
            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    VStack { Divider() }
                    Text(AresAccountL10n.tr("or"))
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                    VStack { Divider() }
                }
                Button(action: signIn) { GoogleButtonLabel(isWorking: isWorking) }
                    .buttonStyle(.bordered)
                    .tint(AresPalette.label)
                    .disabled(isWorking)
                if !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(AresPalette.destructive)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .sheet(item: $challenge) { pending in
                TwoFactorChallengeView(challenge: pending) { user in
                    challenge = nil
                    session.didAuthenticate(user)
                }
            }
        }
    }

    private func signIn() {
        errorMessage = ""
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                switch try await AresGoogleAuth.shared.signIn() {
                case .signedIn(let user): session.didAuthenticate(user)
                case .needsSecondFactor(let pending): challenge = pending
                }
            } catch {
                errorMessage = AresGoogleAuth.message(for: error) ?? ""
            }
        }
    }
}

/// Lets a member who signs in with Google confirm it's them before a sensitive change.
/// Shows nothing for accounts without Google.
struct AresGoogleConfirmSection: View {
    let onChallenge: (AresSecondFactorChallenge) -> Void
    let onSuccess: () -> Void

    @State private var isWorking = false
    @State private var errorMessage = ""

    var body: some View {
        if AresGoogleAuth.hasGoogle {
            Section {
                Button(action: confirm) { GoogleButtonLabel(isWorking: isWorking) }
                    .disabled(isWorking)
            } footer: {
                if errorMessage.isEmpty {
                    Text(AresAccountL10n.tr("You can confirm it's you with the Google account you use for Ares."))
                } else {
                    Text(errorMessage).foregroundStyle(AresPalette.destructive)
                }
            }
        }
    }

    private func confirm() {
        errorMessage = ""
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                if let pending = try await AresGoogleAuth.shared.reauthenticate() {
                    onChallenge(pending)
                } else {
                    onSuccess()
                }
            } catch {
                errorMessage = AresGoogleAuth.message(for: error) ?? ""
            }
        }
    }
}
