import SwiftUI
import Combine
import FirebaseAuth
@preconcurrency import FirebaseFirestore

/// App roles. Roles live in Firestore at /appAdmins/{uid} with a `role` field.
/// Documents without a `role` field (created before roles existed) count as moderators.
/// The Firestore security rules are what actually enforce these permissions;
/// the app only uses the role to decide which controls to show.
enum AresRole: String, CaseIterable, Identifiable {
    case member
    case moderator
    case admin

    var id: String { rawValue }

    var title: String {
        switch self {
        case .member: return AresL10n.tr("Member")
        case .moderator: return AresL10n.tr("Moderator")
        case .admin: return AresL10n.tr("Admin")
        }
    }

    var systemImage: String {
        switch self {
        case .member: return "person"
        case .moderator: return "shield.lefthalf.filled"
        case .admin: return "crown"
        }
    }

    var isStaff: Bool { self != .member }

    static func from(staffDocumentRole value: String?) -> AresRole {
        value == AresRole.admin.rawValue ? .admin : .moderator
    }
}

/// Tracks the signed-in member's role and suspension status in real time,
/// so controls appear or disappear as soon as an admin changes them.
@MainActor
final class AresStaffSession: ObservableObject {
    static let shared = AresStaffSession()

    @Published private(set) var role: AresRole = .member
    @Published private(set) var isSuspended = false
    @Published private(set) var suspensionReason: String?
    /// Everyone's staff roles, so all members can see who is an admin or moderator.
    @Published private(set) var badges: [String: AresRole] = [:]

    var isStaff: Bool { role.isStaff }
    var isAdmin: Bool { role == .admin }
    var userID: String? { Auth.auth().currentUser?.uid }

    /// The role to show next to a member's name.
    func badge(for memberID: String) -> AresRole {
        memberID == userID ? role : badges[memberID] ?? .member
    }

    func loadBadges() async {
        guard let snapshot = try? await Firestore.firestore().collection("staffBadges").getDocuments() else { return }
        var loaded: [String: AresRole] = [:]
        for document in snapshot.documents {
            loaded[document.documentID] = AresRole.from(staffDocumentRole: document.data()["role"] as? String)
        }
        badges = loaded
    }

    private var authHandle: AuthStateDidChangeListenerHandle?
    private var roleListener: ListenerRegistration?
    private var suspensionListener: ListenerRegistration?
    private var listeningUserID: String?

    private init() {
        AresFirebase.configureIfNeeded()
        authHandle = Auth.auth().addStateDidChangeListener { _, user in
            let uid = user?.uid
            Task { @MainActor in AresStaffSession.shared.listen(to: uid) }
        }
    }

    /// Call once early (e.g. from the main tab view) to start listening.
    func start() {
        listen(to: Auth.auth().currentUser?.uid)
    }

    private func listen(to uid: String?) {
        guard uid != listeningUserID else { return }
        listeningUserID = uid
        roleListener?.remove()
        suspensionListener?.remove()
        roleListener = nil
        suspensionListener = nil
        role = .member
        isSuspended = false
        suspensionReason = nil

        guard let uid else { return }
        let db = Firestore.firestore()

        roleListener = db.collection("appAdmins").document(uid)
            .addSnapshotListener { snapshot, _ in
                let exists = snapshot?.exists == true
                let value = snapshot?.data()?["role"] as? String
                Task { @MainActor in
                    AresStaffSession.shared.role = exists ? AresRole.from(staffDocumentRole: value) : .member
                    if exists { await AresModeration.syncBadges() }
                }
            }

        suspensionListener = db.collection("suspendedUsers").document(uid)
            .addSnapshotListener { snapshot, _ in
                let exists = snapshot?.exists == true
                let reason = snapshot?.data()?["reason"] as? String
                Task { @MainActor in
                    AresStaffSession.shared.isSuspended = exists
                    AresStaffSession.shared.suspensionReason = reason
                }
            }
    }
}

/// Small capsule showing a staff role next to a name.
struct AresRoleBadge: View {
    let role: AresRole

    var body: some View {
        if role.isStaff {
            Label(role.title, systemImage: role.systemImage)
                .font(.caption2.weight(.bold))
                .labelStyle(.titleAndIcon)
                .foregroundStyle(AresPalette.label)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                // Tinted tag (system colour at low opacity) keeps the text solid
                // black or white, which stays readable on orange as well as blue.
                .background((role == .admin ? AresPalette.warning : AresPalette.accent).opacity(0.22), in: Capsule())
                .accessibilityLabel(role.title)
        }
    }
}
