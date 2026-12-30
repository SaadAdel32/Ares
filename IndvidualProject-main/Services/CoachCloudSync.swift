import Foundation
import FirebaseAuth
@preconcurrency import FirebaseFirestore

/// Keeps the AI Coach data in Firestore, so the same account sees the same
/// plans, workouts, targets and weekly reviews on every phone.
///
/// Where it is stored (these collections already have owner-only rules in
/// Firebase/firestore.rules: a document can only be read or written by the
/// account in its `userId` field):
/// - `workoutPlans/{planID}`: one document per plan (`kind: "plan"`), plus
///   `workoutPlans/coach-state-{uid}` (`kind: "state"`) for the active plan.
/// - `workoutSessions/{sessionID}`: one document per finished workout.
/// - `aiRecommendations/coach-insights-{uid}`: approved targets and weekly reviews.
/// Each record is saved as the same JSON the phone already keeps in
/// UserDefaults (`data` field), so nothing about the models changes.
///
/// The phone copy stays as a cache: the tab opens instantly and works offline,
/// and Firestore sends the changes when the connection is back.
@MainActor final class CoachCloudSync {
    static let shared = CoachCloudSync()

    private var tokenHandle: IDTokenDidChangeListenerHandle?
    private var listeners: [ListenerRegistration] = []
    private var listenersFailed = false
    private(set) var userID: String?

    /// What Firestore holds right now, as JSON by record ID. Used to write only
    /// what changed and to tell local deletes from records not uploaded yet.
    private var cloudPlans: [String: String] = [:]
    private var cloudSessions: [String: String] = [:]
    private var cloudActiveID: String?
    private var cloudInsights: String?
    /// True while cloud data is being copied into the stores, so that copy is
    /// not sent straight back to Firestore.
    private var applying = false
    /// Uploads wait until Firestore's own copy has arrived once, so an old
    /// phone copy never overwrites newer changes made on another phone.
    private var plansLoaded = false
    private var sessionsLoaded = false
    private var insightsLoaded = false

    /// Sorted keys, so the same record is the same text on every phone. Without
    /// this, two phones would keep replacing each other's copy.
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    private let defaults = UserDefaults.standard
    private enum Keys {
        /// The account the data on this phone belongs to.
        static let owner = "coach.cloud.owner"
        /// Record IDs this phone has seen in Firestore. A record in this list
        /// that is no longer in Firestore was deleted on another phone.
        static let seenPlans = "coach.cloud.seenPlans"
        static let seenSessions = "coach.cloud.seenSessions"
        static let insightsSynced = "coach.cloud.insightsSynced"
    }

    private var db: Firestore { FirebaseService.shared.db }
    private var plansRef: CollectionReference { db.collection("workoutPlans") }
    private var sessionsRef: CollectionReference { db.collection("workoutSessions") }
    private var insightsRef: CollectionReference { db.collection("aiRecommendations") }

    private init() {}

    /// Starts following the signed-in account. Safe to call more than once.
    func start() {
        guard tokenHandle == nil else {
            if listenersFailed, let userID { attach(userID) }
            return
        }
        AresFirebase.configureIfNeeded()
        // Also fires when the ID token refreshes, for example right after the
        // email is verified, so a sync refused before verification retries.
        tokenHandle = Auth.auth().addIDTokenDidChangeListener { [weak self] _, user in
            let uid = user?.uid
            Task { @MainActor in self?.accountChanged(to: uid) }
        }
    }

    // MARK: Account changes

    private func accountChanged(to uid: String?) {
        if uid == userID {
            if listenersFailed, let uid { attach(uid) }
            return
        }
        // False when Firestore never answered, so this phone may hold the only copy.
        let synced = plansLoaded && sessionsLoaded && insightsLoaded
        detach()
        userID = uid
        guard let uid else {
            // Signed out: the next person on this phone must not see this data.
            // It is safe in Firestore. If it never got there, it stays until this
            // member signs in again; another account signing in clears it.
            if synced { clearPhoneCopy() }
            return
        }
        let owner = defaults.string(forKey: Keys.owner)
        if let owner, owner != uid {
            // Data on the phone belongs to another account: never upload it.
            clearPhoneCopy()
        }
        defaults.set(uid, forKey: Keys.owner)
        attach(uid)
    }

    private func clearPhoneCopy() {
        applying = true
        CoachStore.shared.replaceFromCloud(plans: [], activeID: nil, sessions: [])
        CoachInsightsStore.shared.replaceFromCloud(recommendations: [], reports: [], analyzedAt: nil)
        applying = false
        cloudPlans = [:]; cloudSessions = [:]; cloudActiveID = nil; cloudInsights = nil
        for key in [Keys.owner, Keys.seenPlans, Keys.seenSessions, Keys.insightsSynced] {
            defaults.removeObject(forKey: key)
        }
    }

    private func detach() {
        listeners.forEach { $0.remove() }
        listeners = []
        listenersFailed = false
        cloudPlans = [:]; cloudSessions = [:]; cloudActiveID = nil; cloudInsights = nil
        plansLoaded = false; sessionsLoaded = false; insightsLoaded = false
    }

    private func attach(_ uid: String) {
        listeners.forEach { $0.remove() }
        listenersFailed = false
        listeners = [
            plansRef.whereField("userId", isEqualTo: uid).addSnapshotListener { [weak self] snapshot, error in
                Task { @MainActor in self?.receivePlans(snapshot, error) }
            },
            sessionsRef.whereField("userId", isEqualTo: uid).addSnapshotListener { [weak self] snapshot, error in
                Task { @MainActor in self?.receiveSessions(snapshot, error) }
            },
            insightsRef.whereField("userId", isEqualTo: uid).addSnapshotListener { [weak self] snapshot, error in
                Task { @MainActor in self?.receiveInsights(snapshot, error) }
            }
        ]
    }

    private func failed(_ error: Error?) -> Bool {
        guard let error else { return false }
        // Usually "permission denied" before the email is verified. The
        // listener retries on the next token change or when the tab opens.
        print("Coach cloud sync: \(error.localizedDescription)")
        listenersFailed = true
        return true
    }

    // MARK: Firestore → phone

    private func receivePlans(_ snapshot: QuerySnapshot?, _ error: Error?) {
        guard !failed(error), let snapshot, let uid = userID else { return }
        var cloud: [(plan: CoachPlan, sortKey: Double)] = []
        var json: [String: String] = [:]
        var activeID: String?
        for document in snapshot.documents {
            let data = document.data()
            if (data["kind"] as? String) == "state" {
                activeID = data["activePlanId"] as? String
                continue
            }
            guard (data["kind"] as? String) == "plan", let text = data["data"] as? String,
                  let plan = try? JSONDecoder().decode(CoachPlan.self, from: Data(text.utf8)) else { continue }
            json[plan.id.uuidString] = text
            cloud.append((plan, (data["sortKey"] as? Double) ?? 0))
        }
        cloudPlans = json
        cloudActiveID = activeID

        let seen = Set(defaults.stringArray(forKey: Keys.seenPlans) ?? [])
        let store = CoachStore.shared
        // Plans made on this phone and not uploaded yet stay, and go up below.
        // Plans this phone saw in Firestore before that are gone now were
        // deleted on another phone (only trusted when the server answered).
        let notUploaded = store.plans.filter { plan in
            let id = plan.id.uuidString
            guard json[id] == nil else { return false }
            return !seen.contains(id) || snapshot.metadata.isFromCache
        }
        let merged = notUploaded + cloud.sorted { $0.sortKey > $1.sortKey }.map { $0.plan }
        var active = store.activeID
        if let activeID, let id = UUID(uuidString: activeID), merged.contains(where: { $0.id == id }) { active = id }
        if let current = active, !merged.contains(where: { $0.id == current }) { active = merged.first?.id }

        if !snapshot.metadata.isFromCache {
            defaults.set(Array(json.keys), forKey: Keys.seenPlans)
            plansLoaded = true
        }
        applying = true
        store.replaceFromCloud(plans: merged, activeID: active, sessions: nil)
        applying = false
        pushStore(uid: uid)
    }

    private func receiveSessions(_ snapshot: QuerySnapshot?, _ error: Error?) {
        guard !failed(error), let snapshot, let uid = userID else { return }
        var cloud: [CoachSession] = []
        var json: [String: String] = [:]
        for document in snapshot.documents {
            guard let text = document.data()["data"] as? String,
                  let session = try? JSONDecoder().decode(CoachSession.self, from: Data(text.utf8)) else { continue }
            json[session.id.uuidString] = text
            cloud.append(session)
        }
        cloudSessions = json

        let seen = Set(defaults.stringArray(forKey: Keys.seenSessions) ?? [])
        let store = CoachStore.shared
        let notUploaded = store.sessions.filter { session in
            let id = session.id.uuidString
            guard json[id] == nil else { return false }
            return !seen.contains(id) || snapshot.metadata.isFromCache
        }
        let merged = (notUploaded + cloud).sorted { $0.date > $1.date }
        if !snapshot.metadata.isFromCache {
            defaults.set(Array(json.keys), forKey: Keys.seenSessions)
            sessionsLoaded = true
        }
        applying = true
        store.replaceFromCloud(plans: nil, activeID: store.activeID, sessions: merged)
        applying = false
        pushStore(uid: uid)
    }

    private struct InsightsPayload: Codable {
        var recommendations: [CoachOverloadRecommendation]
        var reports: [CoachWeeklyReport]
        var analyzedAt: Date?
    }

    private func receiveInsights(_ snapshot: QuerySnapshot?, _ error: Error?) {
        guard !failed(error), let snapshot, let uid = userID else { return }
        let insights = CoachInsightsStore.shared
        let document = snapshot.documents.first { ($0.data()["kind"] as? String) == "coachInsights" }
        if !snapshot.metadata.isFromCache { insightsLoaded = true }
        guard let text = document?.data()["data"] as? String,
              let payload = try? JSONDecoder().decode(InsightsPayload.self, from: Data(text.utf8)) else {
            // Nothing in Firestore yet: upload what this phone has.
            if !snapshot.metadata.isFromCache { pushInsights(uid: uid) }
            return
        }
        cloudInsights = text
        var recommendations = payload.recommendations
        var reports = payload.reports
        if !defaults.bool(forKey: Keys.insightsSynced) {
            // First sync of this phone: keep targets and reviews made here
            // before sync existed, as well as the cloud ones.
            let cloudRecs = Set(recommendations.map(\.id)), cloudReports = Set(reports.map(\.id))
            recommendations += insights.recommendations.filter { !cloudRecs.contains($0.id) }
            reports += insights.reports.filter { !cloudReports.contains($0.id) }
            reports.sort { $0.weekStart > $1.weekStart }
            defaults.set(true, forKey: Keys.insightsSynced)
        }
        applying = true
        insights.replaceFromCloud(recommendations: recommendations, reports: reports,
                                  analyzedAt: max(payload.analyzedAt ?? .distantPast, insights.lastAnalyzedAt ?? .distantPast))
        applying = false
        pushInsights(uid: uid)
    }

    // MARK: Phone → Firestore

    /// Called by CoachStore after every change.
    func coachStoreChanged() {
        guard !applying, let uid = userID, !listeners.isEmpty else { return }
        pushStore(uid: uid)
    }

    /// Called by CoachInsightsStore after every change.
    func insightsChanged() {
        guard !applying, let uid = userID, !listeners.isEmpty else { return }
        pushInsights(uid: uid)
    }

    private func pushStore(uid: String) {
        guard plansLoaded && sessionsLoaded else { return }
        let store = CoachStore.shared
        let encoder = Self.encoder
        let batch = db.batch()
        var writes = 0

        var localPlans = Set<String>()
        for (index, plan) in store.plans.enumerated() {
            let id = plan.id.uuidString
            localPlans.insert(id)
            guard let data = try? encoder.encode(plan), let text = String(data: data, encoding: .utf8),
                  cloudPlans[id] != text else { continue }
            var fields: [String: Any] = ["userId": uid, "kind": "plan", "data": text,
                                         "updatedAt": FieldValue.serverTimestamp()]
            // New plans sort above older ones on every phone.
            if cloudPlans[id] == nil {
                fields["sortKey"] = Date().timeIntervalSince1970 - Double(index) * 0.001
            }
            batch.setData(fields, forDocument: plansRef.document(id), merge: true)
            cloudPlans[id] = text
            writes += 1
        }
        for id in cloudPlans.keys where !localPlans.contains(id) {
            batch.deleteDocument(plansRef.document(id))
            cloudPlans[id] = nil
            writes += 1
        }
        let active = store.activeID?.uuidString
        if active != cloudActiveID {
            batch.setData(["userId": uid, "kind": "state", "activePlanId": active ?? "",
                           "updatedAt": FieldValue.serverTimestamp()],
                          forDocument: plansRef.document("coach-state-\(uid)"), merge: true)
            cloudActiveID = active
            writes += 1
        }

        var localSessions = Set<String>()
        for session in store.sessions {
            let id = session.id.uuidString
            localSessions.insert(id)
            guard let data = try? encoder.encode(session), let text = String(data: data, encoding: .utf8),
                  cloudSessions[id] != text else { continue }
            batch.setData(["userId": uid, "kind": "session", "data": text,
                           "date": Timestamp(date: session.date)],
                          forDocument: sessionsRef.document(id))
            cloudSessions[id] = text
            writes += 1
        }
        for id in cloudSessions.keys where !localSessions.contains(id) {
            batch.deleteDocument(sessionsRef.document(id))
            cloudSessions[id] = nil
            writes += 1
        }

        guard writes > 0 else { return }
        // A batch holds up to 500 writes; the first upload of a long history
        // can be more, so very large uploads go in parts.
        if writes <= 450 {
            batch.commit { error in if let error { print("Coach cloud upload: \(error.localizedDescription)") } }
        } else {
            uploadInParts(uid: uid)
        }
    }

    /// First upload of a very long history, 400 writes at a time.
    private func uploadInParts(uid: String) {
        let encoder = Self.encoder
        var items: [(DocumentReference, [String: Any])] = []
        let now = Date().timeIntervalSince1970
        for (index, plan) in CoachStore.shared.plans.enumerated() {
            if let data = try? encoder.encode(plan), let text = String(data: data, encoding: .utf8) {
                items.append((plansRef.document(plan.id.uuidString),
                              ["userId": uid, "kind": "plan", "data": text, "sortKey": now - Double(index) * 0.001]))
            }
        }
        for session in CoachStore.shared.sessions {
            if let data = try? encoder.encode(session), let text = String(data: data, encoding: .utf8) {
                items.append((sessionsRef.document(session.id.uuidString),
                              ["userId": uid, "kind": "session", "data": text, "date": Timestamp(date: session.date)]))
            }
        }
        stride(from: 0, to: items.count, by: 400).forEach { start in
            let batch = db.batch()
            items[start..<min(start + 400, items.count)].forEach { batch.setData($0.1, forDocument: $0.0, merge: true) }
            batch.commit { error in if let error { print("Coach cloud upload: \(error.localizedDescription)") } }
        }
    }

    private func pushInsights(uid: String) {
        guard insightsLoaded else { return }
        let insights = CoachInsightsStore.shared
        let payload = InsightsPayload(recommendations: insights.recommendations, reports: insights.reports,
                                      analyzedAt: insights.lastAnalyzedAt)
        guard let data = try? Self.encoder.encode(payload), let text = String(data: data, encoding: .utf8),
              text != cloudInsights else { return }
        // Nothing to save for a new account with no targets or reviews.
        if cloudInsights == nil && payload.recommendations.isEmpty && payload.reports.isEmpty { return }
        cloudInsights = text
        insightsRef.document("coach-insights-\(uid)").setData(
            ["userId": uid, "kind": "coachInsights", "data": text, "updatedAt": FieldValue.serverTimestamp()]
        ) { error in if let error { print("Coach cloud upload: \(error.localizedDescription)") } }
    }
}
