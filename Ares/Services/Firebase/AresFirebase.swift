import SwiftUI
import Combine
import FirebaseCore
import FirebaseAuth

enum AresFirebase {
    static func configureIfNeeded() {
        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }
    }
}

/// Reports whether cloud features can be used.
///
/// Accounts now live in Firebase Authentication itself (see `AppSession` and
/// `AresAuth`), so there is no second, local password to keep in step. The
/// main screens are only shown to fully authenticated members, so this is
/// `.connected` whenever they are visible. It is kept so the Community and
/// Achievements screens can still show `CloudAccountStatusView` if the
/// Firebase session drops while they are open.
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
    private weak var session: AppSession?

    /// Email of the signed-in member.
    var memberEmail: String { Auth.auth().currentUser?.email ?? session?.currentUser?.email ?? "" }

    func attach(to session: AppSession) {
        Self.current = self
        guard cancellable == nil else { return }
        self.session = session
        cancellable = session.$phase.sink { [weak self] phase in
            self?.apply(phase)
        }
    }

    private func apply(_ phase: AppSession.Phase) {
        switch phase {
        case .restoring: status = .connecting
        case .signedOut: status = .signedOut
        case .verifyEmail: status = .failed("Verify your email address first.")
        case .setUpTwoFactor: status = .failed("Finish setting up two-factor authentication.")
        case .profileSetup, .ready: status = Auth.auth().currentUser == nil ? .signedOut : .connected
        }
    }

    func retry() {
        guard let session else { return }
        status = .connecting
        Task {
            await session.refresh()
            apply(session.phase)
        }
    }

    /// Firebase Authentication keeps the session itself, so no password is
    /// needed to reconnect: this just checks the session again.
    func reconnect(password: String) {
        retry()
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
