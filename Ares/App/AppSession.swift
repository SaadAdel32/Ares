import SwiftUI
import Combine
import SwiftData
import FirebaseAuth

/// Security switches for the account system.
enum AresSecurityConfig {
    /// When true, every account must enroll an authenticator app (TOTP)
    /// before it can use the app. Off: two-factor authentication is optional
    /// and members can turn it on in Profile → Account & Security. Accounts
    /// that have it on are always asked for the code when signing in.
    static let requireTwoFactor = false
}

/// The signed-in member and where they are in the account flow.
///
/// Firebase Authentication owns the session: it keeps the member signed in
/// (in the Keychain) across launches until they sign out, and this object
/// mirrors that state. Nothing about the session is stored in UserDefaults.
@MainActor
final class AppSession: ObservableObject {

    enum Phase: Equatable {
        /// Waiting for Firebase to report the saved sign-in (first frame only).
        case restoring
        case signedOut
        /// Signed in, but the email address hasn't been confirmed yet.
        case verifyEmail
        /// Email confirmed, but no authenticator app is enrolled yet.
        case setUpTwoFactor
        /// Fully authenticated; the profile questionnaire isn't finished.
        case profileSetup
        /// Fully authenticated with a complete profile.
        case ready
    }

    /// The running session, for code that isn't handed one by the environment.
    private(set) static weak var active: AppSession?

    @Published private(set) var phase: Phase = .restoring
    @Published private(set) var currentUser: User?
    /// A one-off message for the sign-in screen (e.g. "your session ended").
    @Published var signedOutNotice: String?

    var hasRestored: Bool { phase != .restoring }
    var isLoggedIn: Bool { phase == .ready || phase == .profileSetup }
    var needsProfileSetup: Bool { phase == .profileSetup }

    /// First name to greet a returning member with. Only set once the member
    /// has been authenticated and the app is about to open their account.
    var authenticatedFirstName: String? {
        guard phase == .ready || phase == .profileSetup, let name = currentUser?.name else { return nil }
        let first = name.split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? nil : first
    }

    private var modelContext: ModelContext?
    private var authHandle: AuthStateDidChangeListenerHandle?
    private var evaluatedUID: String?
    private var syncTask: Task<Void, Never>?

    // MARK: - Lifecycle

    /// Called once the SwiftData container is available. Reads the session
    /// Firebase restored from the Keychain and starts following sign-in changes.
    func start(with context: ModelContext) {
        guard modelContext == nil else { return }
        modelContext = context
        Self.active = self
        AresProfileSync.scrubLegacyPasswords(in: context)
        // Session keys written by older builds (sign-in is now Firebase's job).
        UserDefaults.standard.removeObject(forKey: "ares.session.userID")
        UserDefaults.standard.removeObject(forKey: "ares.session.needsProfileSetup")

        // Firebase loads the saved session synchronously during configure(),
        // so this decides the first screen without waiting for the network.
        evaluate(Auth.auth().currentUser, validateOnline: true)

        authHandle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in
                guard let self else { return }
                // The listener also fires once at registration; skip if nothing changed.
                if user?.uid != self.evaluatedUID || user == nil {
                    self.evaluate(user, validateOnline: false)
                }
            }
        }
    }

    /// Re-reads the account from Firebase (after verifying an email, enrolling
    /// 2FA, returning to the app, …) and moves to the right screen.
    func refresh() async {
        guard Auth.auth().currentUser != nil else {
            evaluate(nil, validateOnline: false)
            return
        }
        do {
            let user = try await AresAuth.refreshCurrentUser()
            evaluate(user, validateOnline: false)
        } catch {
            if AresAuth.isSessionInvalid(error) {
                endSession(notice: AresL10n.tr("Your session has ended. Please sign in again."))
            }
            // Offline: keep the current state.
        }
    }

    // MARK: - Transitions used by the screens

    /// Called after a successful sign-in or registration.
    func didAuthenticate(_ user: FirebaseAuth.User) {
        signedOutNotice = nil
        evaluate(user, validateOnline: false)
    }

    func finishProfileSetup() {
        guard let user = currentUser else { return }
        user.isProfileComplete = true
        try? modelContext?.save()
        Task {
            try? await AresProfileSync.save(user)
            await AresSocialService.publish(from: user)
        }
        recomputePhase()
    }

    /// Saves the local profile and uploads it. Throws if the cloud save fails.
    func saveProfile() async throws {
        guard let user = currentUser else { throw AresAuthError.notSignedIn }
        try modelContext?.save()
        try await AresProfileSync.save(user)
        // Keeps the name, @username and photo that other members see up to date.
        await AresSocialService.publish(from: user)
    }

    func logout() {
        endSession(notice: nil)
    }

    // MARK: - Internals

    private func endSession(notice: String?) {
        syncTask?.cancel()
        AresAuth.signOut()
        currentUser = nil
        evaluatedUID = nil
        signedOutNotice = notice
        // Older builds cached a name here for "Welcome back" even after sign-out.
        UserDefaults.standard.removeObject(forKey: "ares.lastMemberFirstName")
        phase = .signedOut
    }

    private func evaluate(_ firebaseUser: FirebaseAuth.User?, validateOnline: Bool) {
        guard let firebaseUser, let modelContext else {
            currentUser = nil
            evaluatedUID = nil
            if phase != .signedOut { phase = .signedOut }
            return
        }

        evaluatedUID = firebaseUser.uid
        let user = AresProfileSync.localUser(for: firebaseUser, in: modelContext)
        currentUser = user
        recomputePhase()

        syncTask?.cancel()
        syncTask = Task { [weak self] in
            if validateOnline {
                do {
                    // Also refreshes a stale ID token after email verification.
                    _ = try await AresAuth.refreshCurrentUser()
                    guard !Task.isCancelled else { return }
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    if AresAuth.isSessionInvalid(error) {
                        // Deleted, disabled or revoked: the saved session is not valid.
                        self.endSession(notice: AresL10n.tr("Your session has ended. Please sign in again."))
                        return
                    }
                    // Offline: the cached Firebase session stays valid.
                }
            }
            guard let self, !Task.isCancelled,
                  let current = Auth.auth().currentUser, current.uid == user.firebaseUID else { return }
            if current.isEmailVerified {
                try? await AresProfileSync.sync(user, firebaseUser: current, in: modelContext)
                // Sprint 3 (Tariq): claim the @username chosen on Create Account.
                await AresProfileSync.claimPendingUsernameIfNeeded(for: user)
                await AresProfileSync.reserveUsernameIfNeeded(for: user)
                // After the sync, so the public profile gets the right @username.
                await AresSocialService.publish(from: user)
            }
            guard !Task.isCancelled else { return }
            self.recomputePhase()

            // Sprint 2: merge this device's food log with Firestore
            // (adds meals logged on other devices, uploads offline ones).
            if current.isEmailVerified, !Task.isCancelled {
                try? await AresMealSync.syncAll(for: user, in: modelContext)
                // Sprint 3: weigh-ins too.
                try? await AresWeightSync.syncAll(for: user, in: modelContext)
            }
        }
    }

    private func recomputePhase() {
        guard let firebaseUser = Auth.auth().currentUser, let user = currentUser,
              firebaseUser.uid == user.firebaseUID else {
            phase = .signedOut
            return
        }
        if !firebaseUser.isEmailVerified {
            phase = .verifyEmail
        } else if AresSecurityConfig.requireTwoFactor && firebaseUser.multiFactor.enrolledFactors.isEmpty {
            phase = .setUpTwoFactor
        } else if !user.hasCompletedProfile {
            phase = .profileSetup
        } else {
            phase = .ready
        }
    }
}

/// Starts the session as soon as the SwiftData container is available.
struct SessionRestoreModifier: ViewModifier {
    @ObservedObject var session: AppSession
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task { session.start(with: modelContext) }
            // Coming back to the app (e.g. after tapping the verification link
            // in Mail) re-checks the account.
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active, session.hasRestored {
                    Task { await session.refresh() }
                }
            }
    }
}
