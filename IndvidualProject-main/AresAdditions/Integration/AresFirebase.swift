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

    private var cancellable: AnyCancellable?
    private var lastName = ""
    private var lastEmail = ""
    private var lastPassword = ""

    func attach(to session: AppSession) {
        guard cancellable == nil else { return }
        cancellable = session.$currentUser.sink { [weak self] user in
            let name = user?.name
            let email = user?.email
            let password = user?.password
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

    private func connect() async {
        status = .connecting
        let email = lastEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if let existing = Auth.auth().currentUser, existing.email?.lowercased() == email {
            await finish(existing)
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

    private static func message(for error: Error) -> String {
        switch (error as NSError).code {
        case 17026: return "Cloud features need a password of at least 6 characters."
        case 17020: return "No internet connection. Cloud features will connect when you are online."
        case 17007, 17009: return "A cloud account with this email already exists with a different password."
        case 17010: return "Too many attempts. Try again in a few minutes."
        default: return error.localizedDescription
        }
    }
}

/// Shown in place of cloud screens while the Firebase sign-in is not (yet) available.
struct CloudAccountStatusView: View {
    @ObservedObject var bridge: FirebaseAccountBridge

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
                Button("Try Again") { bridge.retry() }.buttonStyle(.borderedProminent)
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
