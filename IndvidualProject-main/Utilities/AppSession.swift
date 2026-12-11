import SwiftUI
import Combine
import SwiftData

final class AppSession: ObservableObject {

    @Published var currentUser: User?
    @Published var needsProfileSetup = false

    /// True once the saved sign-in (if any) has been looked up at launch.
    @Published private(set) var hasRestored = false

    // The signed-in member is remembered on this device until they log out.
    private static let userIDKey = "ares.session.userID"
    private static let needsSetupKey = "ares.session.needsProfileSetup"

    /// The password typed at login or sign-up, kept in memory only (never saved) so the
    /// cloud account can be signed in. It is nil after the app restarts; Firebase keeps
    /// its own sign-in between launches, so it is only needed the first time.
    private(set) var cloudPassword: String?

    var isLoggedIn: Bool {
        currentUser != nil
    }

    func login(user: User, password: String? = nil) {
        // Set before currentUser: the cloud bridge reacts to currentUser changing.
        cloudPassword = password
        needsProfileSetup = false
        currentUser = user
        persist()
    }

    func startProfileSetup(for user: User, password: String? = nil) {
        cloudPassword = password
        needsProfileSetup = true
        currentUser = user
        persist()
    }

    func finishProfileSetup() {
        needsProfileSetup = false
        persist()
    }

    func logout() {
        cloudPassword = nil
        currentUser = nil
        needsProfileSetup = false
        UserDefaults.standard.removeObject(forKey: Self.userIDKey)
        UserDefaults.standard.removeObject(forKey: Self.needsSetupKey)
    }

    /// Signs the remembered member back in when the app opens.
    func restore(using context: ModelContext) {
        defer { hasRestored = true }
        guard currentUser == nil,
              let stored = UserDefaults.standard.string(forKey: Self.userIDKey),
              let userID = UUID(uuidString: stored) else { return }

        let descriptor = FetchDescriptor<User>(predicate: #Predicate { $0.id == userID })
        if let user = try? context.fetch(descriptor).first {
            currentUser = user
            needsProfileSetup = UserDefaults.standard.bool(forKey: Self.needsSetupKey)
        } else {
            // The account no longer exists on this device.
            logout()
        }
    }

    private func persist() {
        guard let currentUser else { return }
        UserDefaults.standard.set(currentUser.id.uuidString, forKey: Self.userIDKey)
        UserDefaults.standard.set(needsProfileSetup, forKey: Self.needsSetupKey)
    }
}

/// Restores the remembered sign-in as soon as the model container is available.
struct SessionRestoreModifier: ViewModifier {
    @ObservedObject var session: AppSession
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content.task {
            if !session.hasRestored {
                session.restore(using: modelContext)
            }
        }
    }
}
