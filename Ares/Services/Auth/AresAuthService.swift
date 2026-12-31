import Foundation
import UIKit
import FirebaseAuth

/// A sign-in (or re-authentication) that still needs the member's
/// authenticator-app code before Firebase completes it.
struct AresSecondFactorChallenge: Identifiable {
    let id = UUID()
    let resolver: MultiFactorResolver

    /// The first enrolled authenticator-app (TOTP) factor, if any.
    var totpHint: MultiFactorInfo? {
        resolver.hints.first { $0.factorID == AresAuth.totpFactorID }
    }
}

/// Result of an email/password sign-in attempt.
enum AresSignInOutcome {
    case signedIn(FirebaseAuth.User)
    case needsSecondFactor(AresSecondFactorChallenge)
}

/// Errors produced by the app itself (Firebase errors are mapped by `message(for:)`).
enum AresAuthError: LocalizedError {
    case notSignedIn
    case emailNotVerified
    case unsupportedSecondFactor
    case invalidCode
    case validation(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return AresL10n.tr("Your session has ended. Please sign in again.")
        case .emailNotVerified: return AresL10n.tr("Verify your email address first.")
        case .unsupportedSecondFactor: return AresL10n.tr("This account uses a sign-in method this app doesn't support.")
        case .invalidCode: return AresL10n.tr("Enter the 6-digit code from your authenticator app.")
        case .validation(let message): return message
        }
    }
}

/// Every Firebase Authentication call the app makes goes through here.
///
/// Firebase Authentication is the single source of truth for accounts:
/// passwords are never stored by the app, sessions are persisted by Firebase in
/// the Keychain, and every Firestore request carries the Firebase ID token that
/// the security rules check.
@MainActor
enum AresAuth {

    static let totpFactorID = "totp"
    static let issuer = "Ares"

    private static var auth: Auth { Auth.auth() }

    static var currentUser: FirebaseAuth.User? { auth.currentUser }

    // MARK: - Registration and sign-in

    /// Creates the Firebase account and sends the verification email.
    static func register(name: String, email: String, password: String) async throws -> FirebaseAuth.User {
        auth.useAppLanguage()
        let result = try await auth.createUser(withEmail: email, password: password)
        let change = result.user.createProfileChangeRequest()
        change.displayName = name
        try? await change.commitChanges()
        // If this fails (e.g. the connection drops), the verification screen
        // that follows lets the member resend the email.
        try? await result.user.sendEmailVerification()
        return result.user
    }

    static func signIn(email: String, password: String) async throws -> AresSignInOutcome {
        let clean = password.aresWithoutHiddenMarks
        do {
            let result = try await auth.signIn(withEmail: email, password: clean)
            return .signedIn(result.user)
        } catch {
            // An older account may have been created with a hidden mark in its password.
            if clean != password, AuthErrorCode(rawValue: (error as NSError).code) != .secondFactorRequired {
                return try await signInExactly(email: email, password: password)
            }
            if let challenge = secondFactorChallenge(from: error) {
                return .needsSecondFactor(challenge)
            }
            throw error
        }
    }

    private static func signInExactly(email: String, password: String) async throws -> AresSignInOutcome {
        do {
            return .signedIn(try await auth.signIn(withEmail: email, password: password).user)
        } catch {
            if let challenge = secondFactorChallenge(from: error) { return .needsSecondFactor(challenge) }
            throw error
        }
    }

    /// Finishes a sign-in or re-authentication with an authenticator-app code.
    @discardableResult
    static func resolve(_ challenge: AresSecondFactorChallenge, code: String) async throws -> FirebaseAuth.User {
        let clean = code.filter(\.isNumber)
        guard clean.count == 6 else { throw AresAuthError.invalidCode }
        guard let hint = challenge.totpHint else { throw AresAuthError.unsupportedSecondFactor }
        let assertion = TOTPMultiFactorGenerator.assertionForSignIn(
            withEnrollmentID: hint.uid,
            oneTimePassword: clean
        )
        let result = try await challenge.resolver.resolveSignIn(with: assertion)
        return result.user
    }

    static func sendPasswordReset(to email: String) async throws {
        auth.useAppLanguage()
        try await auth.sendPasswordReset(withEmail: email)
    }

    static func signOut() {
        try? auth.signOut()
    }

    // MARK: - Session checks

    /// Asks Firebase for the account's current state. Throws if the account
    /// was deleted or disabled, or the refresh token was revoked.
    static func refreshCurrentUser() async throws -> FirebaseAuth.User {
        guard let user = auth.currentUser else { throw AresAuthError.notSignedIn }
        try await user.reload()
        let fresh = auth.currentUser ?? user
        // The email can be verified in Mail while an older ID token (with
        // email_verified == false) is still cached. Firestore rules read the
        // token, so mint a new one when they disagree.
        if fresh.isEmailVerified,
           let token = try? await fresh.getIDTokenResult(),
           token.claims["email_verified"] as? Bool != true {
            _ = try await fresh.getIDTokenResult(forcingRefresh: true)
        }
        return fresh
    }

    /// Errors that mean the stored session is no longer valid (as opposed to
    /// being offline), so the member must sign in again.
    static func isSessionInvalid(_ error: Error) -> Bool {
        if error is AresAuthError { return true }
        switch AuthErrorCode(rawValue: (error as NSError).code) {
        case .userNotFound, .userDisabled, .userTokenExpired, .invalidUserToken, .invalidCredential:
            return true
        default:
            return false
        }
    }

    static func isNetworkError(_ error: Error) -> Bool {
        AuthErrorCode(rawValue: (error as NSError).code) == .networkError
    }

    // MARK: - Email verification

    static func resendVerificationEmail() async throws {
        guard let user = auth.currentUser else { throw AresAuthError.notSignedIn }
        auth.useAppLanguage()
        try await user.sendEmailVerification()
    }

    /// Reloads the account and, once verified, forces a new ID token so the
    /// Firestore rules see `email_verified == true` straight away.
    static func checkEmailVerified() async throws -> Bool {
        let user = try await refreshCurrentUser()
        guard user.isEmailVerified else { return false }
        _ = try await user.getIDTokenResult(forcingRefresh: true)
        return true
    }

    // MARK: - Two-factor authentication (authenticator app / TOTP)

    static var hasSecondFactor: Bool {
        !(auth.currentUser?.multiFactor.enrolledFactors.isEmpty ?? true)
    }

    static var enrolledFactors: [MultiFactorInfo] {
        auth.currentUser?.multiFactor.enrolledFactors ?? []
    }

    /// Starts authenticator-app enrollment. Requires a verified email and a
    /// recent sign-in (Firebase returns `requiresRecentLogin` otherwise).
    static func beginTOTPEnrollment() async throws -> TOTPSecret {
        guard let user = auth.currentUser else { throw AresAuthError.notSignedIn }
        guard user.isEmailVerified else { throw AresAuthError.emailNotVerified }
        let session = try await user.multiFactor.session()
        return try await TOTPMultiFactorGenerator.generateSecret(with: session)
    }

    static func finishTOTPEnrollment(secret: TOTPSecret, code: String) async throws {
        guard let user = auth.currentUser else { throw AresAuthError.notSignedIn }
        let clean = code.filter(\.isNumber)
        guard clean.count == 6 else { throw AresAuthError.invalidCode }
        let assertion = TOTPMultiFactorGenerator.assertionForEnrollment(with: secret, oneTimePassword: clean)
        try await user.multiFactor.enroll(with: assertion, displayName: AresL10n.tr("Authenticator app"))
        _ = try? await user.getIDTokenResult(forcingRefresh: true)
    }

    static func qrCodeURL(for secret: TOTPSecret) -> String {
        let account = auth.currentUser?.email ?? "member"
        return secret.generateQRCodeURL(withAccountName: account, issuer: issuer)
    }

    static func removeSecondFactor(_ factor: MultiFactorInfo) async throws {
        guard let user = auth.currentUser else { throw AresAuthError.notSignedIn }
        try await user.multiFactor.unenroll(with: factor)
    }

    // MARK: - Sensitive account changes

    /// Confirms the member's password before a sensitive change. Returns a
    /// challenge when the account also needs the authenticator-app code.
    static func reauthenticate(password: String) async throws -> AresSecondFactorChallenge? {
        guard let user = auth.currentUser, let email = user.email else { throw AresAuthError.notSignedIn }
        let credential = EmailAuthProvider.credential(withEmail: email, password: password)
        do {
            _ = try await user.reauthenticate(with: credential)
            return nil
        } catch {
            if let challenge = secondFactorChallenge(from: error) { return challenge }
            throw error
        }
    }

    static func updatePassword(to newPassword: String) async throws {
        guard let user = auth.currentUser else { throw AresAuthError.notSignedIn }
        try await user.updatePassword(to: newPassword)
    }

    /// Sends a confirmation link to the new address. The sign-in email only
    /// changes after the member opens that link, so an unverified address can
    /// never become the account's email.
    static func requestEmailChange(to newEmail: String) async throws {
        guard let user = auth.currentUser else { throw AresAuthError.notSignedIn }
        auth.useAppLanguage()
        try await user.sendEmailVerification(beforeUpdatingEmail: newEmail)
    }

    static func updateDisplayName(_ name: String) async throws {
        guard let user = auth.currentUser else { throw AresAuthError.notSignedIn }
        let change = user.createProfileChangeRequest()
        change.displayName = name
        try await change.commitChanges()
    }

    static func deleteAccount() async throws {
        guard let user = auth.currentUser else { throw AresAuthError.notSignedIn }
        try await user.delete()
    }

    // MARK: - Helpers

    static func secondFactorChallenge(from error: Error) -> AresSecondFactorChallenge? {
        let nsError = error as NSError
        guard AuthErrorCode(rawValue: nsError.code) == .secondFactorRequired,
              let resolver = nsError.userInfo[AuthErrorUserInfoMultiFactorResolverKey] as? MultiFactorResolver
        else { return nil }
        return AresSecondFactorChallenge(resolver: resolver)
    }

    /// Human-readable message for any Firebase Authentication error.
    static func message(for error: Error) -> String {
        if let local = error as? AresAuthError { return local.errorDescription ?? "" }
        switch AuthErrorCode(rawValue: (error as NSError).code) {
        case .invalidEmail:
            return AresL10n.tr("Enter a valid email address, like name@example.com.")
        case .wrongPassword, .invalidCredential, .userNotFound:
            return AresL10n.tr("Incorrect email or password.")
        case .emailAlreadyInUse:
            return AresL10n.tr("An account with this email already exists. Sign in instead, or reset your password.")
        case .weakPassword:
            return AresL10n.tr("Choose a stronger password: at least 8 characters with letters and numbers.")
        case .networkError:
            return AresL10n.tr("No internet connection. Check your connection and try again.")
        case .tooManyRequests:
            return AresL10n.tr("Too many attempts. Try again in a few minutes.")
        case .userDisabled:
            return AresL10n.tr("This account has been disabled. Contact Ares support.")
        case .requiresRecentLogin:
            return AresL10n.tr("For your security, confirm your password and try again.")
        case .invalidVerificationCode:
            return AresL10n.tr("That code is incorrect or has expired. Enter the current code from your authenticator app.")
        case .secondFactorAlreadyEnrolled:
            return AresL10n.tr("Two-factor authentication is already set up for this account.")
        case .unverifiedEmail:
            return AresL10n.tr("Verify your email address first.")
        case .operationNotAllowed:
            return AresL10n.tr("This sign-in method isn't enabled for Ares yet. Please contact support.")
        case .userTokenExpired, .invalidUserToken:
            return AresL10n.tr("Your session has ended. Please sign in again.")
        default:
            return error.localizedDescription
        }
    }
}
