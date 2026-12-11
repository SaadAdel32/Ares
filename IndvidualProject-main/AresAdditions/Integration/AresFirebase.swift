import SwiftUI
import Combine
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore

enum AresFirebase {
    static func configureIfNeeded() {
        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }
    }
}

/// Keeps a Firebase Authentication account in step with the (unchanged) local Ares account.
/// When an Ares user logs in, the same email/password signs in to Firebase (or creates the
/// Firebase account the first time). Community, Challenges, Achievements and cloud sync use it.
@MainActor
final class FirebaseAccountBridge: ObservableObject {

    enum Status: Equatable {
        case signedOut
        case connecting
        case connected
        case failed(String)
    }

    @Published private(set) var status: Status = .signedOut

    /// The app's bridge, so screens shown in sheets (like the Database Test Screen) can reach it.
    static weak var current: FirebaseAccountBridge?

    private var cancellable: AnyCancellable?
    private var lastName = ""
    private var lastEmail = ""
    private var lastPassword = ""

    func attach(to session: AppSession) {
        Self.current = self
        guard cancellable == nil else { return }
        cancellable = session.$currentUser.sink { [weak self, weak session] user in
            let name = user?.name
            let email = user?.email
            // The saved password is now a hash, so use the one typed at login (memory only).
            let password = user == nil ? nil : (session?.cloudPassword ?? "")
            Task { @MainActor in
                self?.handle(name: name, email: email, password: password)
            }
        }
    }

    private func handle(name: String?, email: String?, password: String?) {
        guard let name, let email, let password else {
            lastName = ""; lastEmail = ""; lastPassword = ""
            try? Auth.auth().signOut()
            status = .signedOut
            return
        }
        lastName = name
        lastEmail = email
        lastPassword = password
        Task { await connect() }
    }

    func retry() {
        guard !lastEmail.isEmpty else { return }
        Task { await connect() }
    }

    /// Connects with a password typed again, for a sign-in restored from an earlier launch
    /// that has no Firebase sign-in to reuse (so the member doesn't have to log out).
    func reconnect(password: String) {
        guard !lastEmail.isEmpty, !password.isEmpty else { return }
        lastPassword = password
        Task { await connect() }
    }

    /// Email of the signed-in Ares member the bridge is connecting.
    var memberEmail: String { lastEmail }

    private func connect() async {
        status = .connecting
        let email = lastEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if let existing = Auth.auth().currentUser, existing.email?.lowercased() == email {
            await finish(existing)
            return
        }

        guard !lastPassword.isEmpty else {
            // Restored from a previous launch and Firebase has no saved sign-in to reuse.
            status = .failed("Enter your password to connect cloud features.")
            return
        }

        do {
            let result = try await Auth.auth().signIn(withEmail: email, password: lastPassword)
            await finish(result.user)
        } catch {
            let code = (error as NSError).code
            // 17011 = user not found, 17004 = invalid credential (new accounts with enumeration protection)
            if code == 17011 || code == 17004 {
                do {
                    let result = try await Auth.auth().createUser(withEmail: email, password: lastPassword)
                    await finish(result.user)
                } catch {
                    status = .failed(Self.message(for: error))
                }
            } else {
                status = .failed(Self.message(for: error))
            }
        }
    }

    private func finish(_ firebaseUser: FirebaseAuth.User) async {
        if (firebaseUser.displayName ?? "").isEmpty, !lastName.isEmpty {
            let change = firebaseUser.createProfileChangeRequest()
            change.displayName = lastName
            try? await change.commitChanges()
        }

        let ref = Firestore.firestore().collection("users").document(firebaseUser.uid)
        let snapshot = try? await ref.getDocument()
        if snapshot?.exists == true {
            try? await ref.setData(["name": lastName, "email": lastEmail.lowercased()], merge: true)
        } else {
            try? await ref.setData([
                "name": lastName,
                "username": lastEmail.components(separatedBy: "@").first ?? lastName,
                "email": lastEmail.lowercased(),
                "fitnessLevel": "Beginner",
                "currentGoal": "",
                "language": "en",
                "isProfileComplete": true
            ])
        }
        status = .connected
    }

    /// Signs in to an existing cloud account so it can be restored on a device that
    /// doesn't have it saved yet (new phone or reinstalled app). Returns the member's name.
    static func fetchCloudAccount(email: String, password: String) async throws -> String {
        let result = try await Auth.auth().signIn(withEmail: email, password: password)
        let snapshot = try? await Firestore.firestore()
            .collection("users").document(result.user.uid).getDocument()
        let savedName = (snapshot?.data()?["name"] as? String) ?? result.user.displayName ?? ""
        let name = savedName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? (email.components(separatedBy: "@").first ?? email) : name
    }

    /// Message for a failed sign-in on the login screen.
    static func loginMessage(for error: Error) -> String {
        switch (error as NSError).code {
        case 17020: return "Could not reach the server. Check your internet connection."
        case 17010: return "Too many attempts. Try again in a few minutes."
        default: return "Incorrect email or password."
        }
    }

    /// Signs in to the Firebase account for this email, creating it the first time.
    /// Used by the Log In screen so a cloud problem is shown right away.
    static func signInOrCreate(email: String, password: String) async throws {
        AresFirebase.configureIfNeeded()
        do {
            _ = try await Auth.auth().signIn(withEmail: email, password: password)
        } catch {
            let code = (error as NSError).code
            // 17011 = user not found, 17004 = invalid credential (new accounts with enumeration protection)
            guard code == 17011 || code == 17004 else { throw error }
            _ = try await Auth.auth().createUser(withEmail: email, password: password)
        }
    }

    /// Readable message for a failed cloud sign-in.
    static func cloudMessage(for error: Error) -> String {
        message(for: error)
    }

    private static func message(for error: Error) -> String {
        switch (error as NSError).code {
        case 17026: return "Cloud features need a password of at least 6 characters."
        case 17020: return "No internet connection. Cloud features will connect when you are online."
        case 17007, 17009: return "A cloud account with this email already exists with a different password. Use \"Forgot password?\" on the Log In screen to reset it."
        case 17010: return "Too many attempts. Try again in a few minutes."
        case 17006: return "Email/Password sign-in is turned off in Firebase. Turn it on in Firebase Console > Authentication > Sign-in method."
        case 17999: return "Firebase returned an internal error. Check the API key in GoogleService-Info.plist and the app's bundle ID."
        case 17995: return "Firebase couldn't save the sign-in in the keychain. In Xcode, open Signing & Capabilities and add Keychain Sharing."
        case 17028: return "This app isn't allowed to use the Firebase project. Check the iOS app's bundle ID in Firebase Console > Project settings."
        default:
            let nsError = error as NSError
            return "\(nsError.localizedDescription) (code \(nsError.code))"
        }
    }
}

/// Shown in place of cloud screens while the Firebase sign-in is not (yet) available.
struct CloudAccountStatusView: View {
    @ObservedObject var bridge: FirebaseAccountBridge
    @State private var password = ""

    var body: some View {
        VStack(spacing: 14) {
            switch bridge.status {
            case .connecting:
                ProgressView()
                Text("Connecting to your Ares cloud account…")
            case .failed(let message):
                Image(systemName: "icloud.slash").font(.system(size: 44)).foregroundStyle(.secondary)
                Text("Cloud account unavailable").font(.headline)
                Text(AresL10n.tr(message)).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                // Connect with the password again, without logging out.
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                Button("Connect") {
                    bridge.reconnect(password: password)
                    password = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(password.isEmpty)
                Button("Try Again") { bridge.retry() }.buttonStyle(.bordered)
            default:
                Image(systemName: "icloud").font(.system(size: 44)).foregroundStyle(.secondary)
                Text("Preparing your cloud account…")
                Button("Try Again") { bridge.retry() }.buttonStyle(.bordered)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
