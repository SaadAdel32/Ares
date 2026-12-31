import Foundation
import UIKit
import CryptoKit
import AuthenticationServices
import FirebaseCore
import FirebaseAuth

/// Sign in with Google (Sprint 4).
///
/// Opens Google's own page in the iOS sign-in window, so Ares never sees the Google
/// password, and passes the result to Firebase. It needs no extra package. Google must be
/// turned on in Firebase, and GoogleService-Info.plist must contain CLIENT_ID.
@MainActor
final class AresGoogleAuth: NSObject, ASWebAuthenticationPresentationContextProviding {

    static let shared = AresGoogleAuth()

    /// Kept while the Google page is open.
    private var webSession: ASWebAuthenticationSession?

    private static var oauth: AresGoogleOAuth? {
        AresGoogleOAuth(clientID: FirebaseApp.app()?.options.clientID)
    }

    /// False until GoogleService-Info.plist contains CLIENT_ID.
    static var isConfigured: Bool { oauth != nil }

    // MARK: - The signed-in member

    private static func isLinked(_ provider: String) -> Bool {
        Auth.auth().currentUser?.providerData.contains { $0.providerID == provider } ?? false
    }

    static var hasGoogle: Bool { isLinked("google.com") }

    /// False for a member who joined with Google and never chose an Ares password.
    static var hasPassword: Bool { isLinked("password") || !hasGoogle }

    // MARK: - Signing in

    /// Signs in, or creates the account when the Google account is new to Ares.
    func signIn() async throws -> AresSignInOutcome {
        let credential = try await googleCredential(emailHint: nil)
        do {
            return .signedIn(try await Auth.auth().signIn(with: credential).user)
        } catch {
            if let challenge = AresAuth.secondFactorChallenge(from: error) { return .needsSecondFactor(challenge) }
            throw error
        }
    }

    /// Confirms it's the same member before a sensitive change. Returns a challenge when
    /// the account also needs the authenticator-app code.
    func reauthenticate() async throws -> AresSecondFactorChallenge? {
        guard let user = Auth.auth().currentUser else { throw AresAuthError.notSignedIn }
        let hint = user.providerData.first { $0.providerID == "google.com" }?.email
        let credential = try await googleCredential(emailHint: hint)
        do {
            _ = try await user.reauthenticate(with: credential)
            return nil
        } catch {
            if let challenge = AresAuth.secondFactorChallenge(from: error) { return challenge }
            throw error
        }
    }

    /// The message to show, or nil when the member closed the Google page.
    static func message(for error: Error) -> String? {
        if error as? AresGoogleOAuth.Failure == .cancelled { return nil }
        if error is AresGoogleOAuth.Failure {
            return AresAccountL10n.tr("Google sign-in didn't work. Please try again.")
        }
        if (error as NSError).domain == NSURLErrorDomain {
            return AresL10n.tr("No internet connection. Check your connection and try again.")
        }
        switch AuthErrorCode(rawValue: (error as NSError).code) {
        case .userMismatch:
            return AresAccountL10n.tr("Choose the Google account you use for Ares.")
        case .accountExistsWithDifferentCredential:
            return AresAccountL10n.tr("This email already has an Ares password. Log in with it instead.")
        default:
            return AresAuth.message(for: error)
        }
    }

    // MARK: - Google's page

    private func googleCredential(emailHint: String?) async throws -> AuthCredential {
        guard let oauth = Self.oauth else {
            throw AresAuthError.validation(AresAccountL10n.tr("Google sign-in isn't set up yet."))
        }
        let state = AresGoogleOAuth.randomText()
        let verifier = AresGoogleOAuth.randomText()
        let challenge = AresGoogleOAuth.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        guard let page = oauth.signInURL(state: state, challenge: challenge, emailHint: emailHint) else {
            throw AresGoogleOAuth.Failure.invalidResponse
        }

        let callback = try await open(page, scheme: oauth.callbackScheme)
        let code = try AresGoogleOAuth.code(from: callback, state: state)
        let tokens = try await exchange(oauth.tokenRequestBody(code: code, verifier: verifier))
        return GoogleAuthProvider.credential(withIDToken: tokens.idToken, accessToken: tokens.accessToken)
    }

    private func open(_ page: URL, scheme: String) async throws -> URL {
        defer { webSession = nil }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            // @Sendable: iOS doesn't promise to call this on the main thread.
            let session = ASWebAuthenticationSession(url: page, callbackURLScheme: scheme) { @Sendable url, error in
                if let url {
                    continuation.resume(returning: url)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    continuation.resume(throwing: AresGoogleOAuth.Failure.cancelled)
                } else {
                    continuation.resume(throwing: error ?? AresGoogleOAuth.Failure.invalidResponse)
                }
            }
            session.presentationContextProvider = self
            guard session.canStart else {
                continuation.resume(throwing: AresGoogleOAuth.Failure.invalidResponse)
                return
            }
            webSession = session
            session.start()
        }
    }

    private func exchange(_ body: Data) async throws -> AresGoogleOAuth.Tokens {
        guard let endpoint = URL(string: "https://oauth2.googleapis.com/token") else {
            throw AresGoogleOAuth.Failure.invalidResponse
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let tokens = try? JSONDecoder().decode(AresGoogleOAuth.Tokens.self, from: data) else {
            throw AresGoogleOAuth.Failure.invalidResponse
        }
        return tokens
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        return windows.first { $0.isKeyWindow } ?? windows.first ?? ASPresentationAnchor()
    }
}

/// Texts for Google sign-in and Reset Password, translated in AresAccount.xcstrings.
nonisolated enum AresAccountL10n {
    static func tr(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: key, table: "AresAccount")
    }
}
