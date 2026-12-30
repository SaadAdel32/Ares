import Foundation
import FirebaseAuth
@preconcurrency import FirebaseFirestore

/// Remembers what a member has already seen in their account, so signing in on
/// another iPhone doesn't show old notifications as new.
///
/// Each value is kept on the iPhone and in users/{uid}/private/seen. The newest
/// one wins, whichever device it came from.
@MainActor
final class AresSeenMarkers {
    static let shared = AresSeenMarkers()

    enum Marker: String, CaseIterable {
        /// The Activity screen behind the bell.
        case activity
        /// Community's own Activity list, and what Clear Seen removed from it.
        case community, communityCleared

        fileprivate func key(_ uid: String) -> String {
            switch self {
            case .activity: return "ares.activity.seen.\(uid)"
            case .community: return "ares.community.activitySeen.\(uid)"
            case .communityCleared: return "ares.community.activityCleared.\(uid)"
            }
        }
    }

    private var uid: String? { Auth.auth().currentUser?.uid }
    /// Used until the account's values are known, so nothing old counts as new.
    private var firstUse: [String: Date] = [:]

    private init() {}

    private func document(_ uid: String) -> DocumentReference {
        Firestore.firestore().collection("users").document(uid).collection("private").document("seen")
    }

    /// The saved value, or nil when this account has none on this iPhone yet.
    func saved(_ marker: Marker) -> Date? {
        guard let uid else { return nil }
        return UserDefaults.standard.object(forKey: marker.key(uid)) as? Date
    }

    /// Anything newer than this is new to the member.
    func date(_ marker: Marker) -> Date {
        if let saved = saved(marker) { return saved }
        guard marker != .communityCleared, let uid else { return .distantPast }
        if let first = firstUse[uid] { return first }
        let now = Date()
        firstUse[uid] = now
        return now
    }

    func mark(_ marker: Marker, _ date: Date = Date()) {
        guard let uid else { return }
        UserDefaults.standard.set(date, forKey: marker.key(uid))
        document(uid).setData([marker.rawValue: Timestamp(date: date)], merge: true) { _ in }
    }

    /// Brings in what was seen on the member's other devices.
    func sync() async {
        guard let uid, let snapshot = try? await document(uid).getDocument(source: .server),
              self.uid == uid else { return }
        let data = snapshot.data() ?? [:]
        var missing: [String: Any] = [:]

        for marker in Marker.allCases {
            let remote = (data[marker.rawValue] as? Timestamp)?.dateValue()
            if saved(marker) == nil, remote == nil, marker == .communityCleared { continue }
            // Neither side has a value the first time: start from now.
            let local = saved(marker) ?? (remote == nil ? date(marker) : .distantPast)
            let newest = max(local, remote ?? .distantPast)
            UserDefaults.standard.set(newest, forKey: marker.key(uid))
            if newest.timeIntervalSince(remote ?? .distantPast) > 0.01 {
                missing[marker.rawValue] = Timestamp(date: newest)
            }
        }
        if !missing.isEmpty { try? await document(uid).setData(missing, merge: true) }
    }

    // MARK: Badges

    /// Badges the member hasn't been congratulated for yet, on any device.
    func newBadges(_ earned: Set<String>) async -> Set<String> {
        guard let uid else { return [] }
        let key = "ares.badges.seen.\(uid)"
        let local = UserDefaults.standard.stringArray(forKey: key)
        guard let snapshot = try? await document(uid).getDocument(source: .server), self.uid == uid else { return [] }
        let remote = snapshot.data()?["badges"] as? [String]

        let known = Set(local ?? []).union(remote ?? [])
        let all = known.union(earned)
        UserDefaults.standard.set(Array(all), forKey: key)
        if remote == nil || Set(remote ?? []) != all {
            try? await document(uid).setData(["badges": Array(all).sorted()], merge: true)
        }
        // First check for this account: these were earned before, so stay quiet.
        guard local != nil || remote != nil else { return [] }
        return earned.subtracting(known)
    }
}
