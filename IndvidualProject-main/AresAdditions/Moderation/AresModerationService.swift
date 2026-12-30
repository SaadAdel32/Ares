import Foundation
import FirebaseAuth
@preconcurrency import FirebaseFirestore

// MARK: - Models

/// Open reports about one post, one comment or one member.
struct ModerationReportGroup: Identifiable {
    let postID: String
    var reportIDs: [String]
    var latestReportAt: Date
    var post: CommunityPostModel?
    /// Sprint 4: set when a comment or a member was reported.
    var commentID: String? = nil
    var memberID: String? = nil
    var name = ""
    var commentText = ""
    var commentExists = false

    var id: String { Self.key(postID: postID, commentID: commentID) }
    var count: Int { reportIDs.count }

    static func key(postID: String, commentID: String?) -> String {
        commentID.map { postID + "/" + $0 } ?? postID
    }
}

struct StaffMember: Identifiable {
    let id: String          // Firebase Auth UID
    let name: String
    let email: String
    let role: AresRole
}

struct SuspendedMember: Identifiable {
    let id: String          // Firebase Auth UID
    let name: String
    let reason: String
    let suspendedAt: Date
}

struct MemberLookupResult: Identifiable {
    let id: String
    let name: String
    let email: String
}

enum AresModerationError: LocalizedError {
    case notSignedIn
    case notPermitted
    case cannotChangeOwnRole
    case memberNotFound
    case invalidInput(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return AresL10n.tr("Sign in to use moderation tools.")
        case .notPermitted: return AresL10n.tr("Your account doesn't have permission for this action.")
        case .cannotChangeOwnRole: return AresL10n.tr("You can't change or remove your own role. Ask another admin.")
        case .memberNotFound: return AresL10n.tr("No member was found with that email or user ID.")
        case .invalidInput(let message): return AresL10n.tr(message)
        }
    }
}

// MARK: - Actions

/// All moderation and admin actions. Each one is also enforced by the
/// Firestore security rules (see Firebase/firestore.rules), so a modified
/// client cannot do more than its role allows.
@MainActor
enum AresModeration {
    private static var db: Firestore { Firestore.firestore() }
    private static var staff: AresStaffSession { AresStaffSession.shared }

    private static func requireStaff() throws -> String {
        guard let uid = Auth.auth().currentUser?.uid else { throw AresModerationError.notSignedIn }
        guard staff.isStaff else { throw AresModerationError.notPermitted }
        return uid
    }

    private static func requireAdmin() throws -> String {
        let uid = try requireStaff()
        guard staff.isAdmin else { throw AresModerationError.notPermitted }
        return uid
    }

    /// Commits deletes in chunks below Firestore's 500-write batch limit.
    private static func deleteInBatches(_ references: [DocumentReference]) async throws {
        var start = 0
        while start < references.count {
            let batch = db.batch()
            for reference in references[start..<min(start + 450, references.count)] {
                batch.deleteDocument(reference)
            }
            try await batch.commit()
            start += 450
        }
    }

    // MARK: Permission diagnostics

    /// True for Firestore's "Missing or insufficient permissions" error.
    nonisolated static func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == FirestoreErrorDomain && nsError.code == 7
    }

    /// Works out why the server refused a staff action and says how to fix it.
    /// The checks mirror the Firestore rules: verified email in the ID token,
    /// a role document at appAdmins/{uid}, then the rules themselves.
    static func explainPermissionDenied() async -> String {
        guard let user = Auth.auth().currentUser else {
            return AresL10n.tr("You're signed out. Sign in again and retry.")
        }
        let email = user.email ?? ""
        let token = try? await user.getIDTokenResult(forcingRefresh: true)
        if token?.claims["email_verified"] as? Bool != true {
            return String(format: AresL10n.tr("The server refused this because %@ isn't verified yet. Open the verification email, then try again."), email)
        }
        let roleDocument = try? await db.collection("appAdmins").document(user.uid).getDocument()
        if roleDocument?.exists != true {
            return String(format: AresL10n.tr("This account (%@, user ID %@) has no staff role in this Firebase project, so the server refused the review. An admin must add appAdmins/%@ (role: admin or moderator)."), email, user.uid, user.uid)
        }
        return AresL10n.tr("Your staff role is set up correctly, so the security rules published on Firebase are out of date. Publish Firebase/firestore.rules (firebase deploy --only firestore:rules, or paste it into Firebase Console → Firestore → Rules → Publish), then try again.")
    }

    // MARK: Posts and comments

    /// Removes a post together with its comments and likes, and closes any open reports on it.
    static func deletePost(postID: String) async throws {
        let uid = try requireStaff()
        let postRef = db.collection("communityPosts").document(postID)
        let comments = try await postRef.collection("comments").getDocuments()
        let likes = try await postRef.collection("likes").getDocuments()
        let videoChunks = try await postRef.collection("videoChunks").getDocuments()
        let pollVotes = (try? await postRef.collection("pollVotes").getDocuments())?.documents ?? []
        try await deleteInBatches(comments.documents.map(\.reference)
            + likes.documents.map(\.reference)
            + videoChunks.documents.map(\.reference)
            + pollVotes.map(\.reference))
        try await postRef.delete()
        try await closeReports(postID: postID, status: "actioned", reviewerID: uid)
    }

    /// Removes a comment and its replies, and lowers the post's comment counter.
    static func deleteComment(postID: String, commentID: String) async throws {
        _ = try requireStaff()
        let postRef = db.collection("communityPosts").document(postID)
        let replies = try await postRef.collection("comments")
            .whereField("parentId", isEqualTo: commentID)
            .getDocuments()
        let references = [postRef.collection("comments").document(commentID)] + replies.documents.map(\.reference)
        try await deleteInBatches(references)

        let post = try await postRef.getDocument()
        let current = post.data()?["commentsCount"] as? Int ?? 0
        let updated = max(0, current - references.count)
        if updated < current {
            try await postRef.updateData(["commentsCount": updated])
        }
    }

    // MARK: Reports

    static func loadOpenReports() async throws -> [ModerationReportGroup] {
        _ = try requireStaff()
        let snapshot = try await db.collection("postReports")
            .whereField("status", isEqualTo: "pending")
            .limit(to: 300)
            .getDocuments()

        var groups: [String: ModerationReportGroup] = [:]
        for document in snapshot.documents {
            let data = document.data()
            guard let postID = data["postId"] as? String else { continue }
            let createdAt = (data["createdAt"] as? Timestamp)?.dateValue() ?? Date()
            let commentID = data["commentId"] as? String
            let key = ModerationReportGroup.key(postID: postID, commentID: commentID)
            if var existing = groups[key] {
                existing.reportIDs.append(document.documentID)
                existing.latestReportAt = max(existing.latestReportAt, createdAt)
                groups[key] = existing
            } else {
                groups[key] = ModerationReportGroup(
                    postID: postID, reportIDs: [document.documentID], latestReportAt: createdAt, post: nil,
                    commentID: commentID, memberID: data["memberId"] as? String,
                    name: data["memberName"] as? String ?? "", commentText: data["commentText"] as? String ?? ""
                )
            }
        }

        var result: [ModerationReportGroup] = []
        for var group in groups.values {
            if let commentID = group.commentID {
                let comment = try? await db.collection("communityPosts").document(group.postID)
                    .collection("comments").document(commentID).getDocument()
                group.commentExists = comment?.exists == true
                result.append(group)
                continue
            }
            if group.memberID != nil {
                result.append(group)
                continue
            }
            let post = try? await db.collection("communityPosts").document(group.postID).getDocument()
            if let post, post.exists {
                group.post = try? post.data(as: CommunityPostModel.self)
            }
            result.append(group)
        }
        return result.sorted {
            $0.count != $1.count ? $0.count > $1.count : $0.latestReportAt > $1.latestReportAt
        }
    }

    /// Marks these reports as reviewed without removing anything.
    static func dismissReports(_ group: ModerationReportGroup) async throws {
        let uid = try requireStaff()
        try await closeReports(group.reportIDs, status: "dismissed", reviewerID: uid)
    }

    /// Deletes a reported comment (with its replies) and closes its reports.
    static func deleteReportedComment(_ group: ModerationReportGroup) async throws {
        let uid = try requireStaff()
        guard let commentID = group.commentID else { return }
        try await deleteComment(postID: group.postID, commentID: commentID)
        try await closeReports(group.reportIDs, status: "actioned", reviewerID: uid)
    }

    private static func closeReports(postID: String, status: String, reviewerID: String) async throws {
        let snapshot = try await db.collection("postReports")
            .whereField("postId", isEqualTo: postID)
            .whereField("status", isEqualTo: "pending")
            .getDocuments()
        try await closeReports(snapshot.documents.map(\.documentID), status: status, reviewerID: reviewerID)
    }

    private static func closeReports(_ reportIDs: [String], status: String, reviewerID: String) async throws {
        guard !reportIDs.isEmpty else { return }
        let batch = db.batch()
        for reportID in reportIDs {
            batch.updateData([
                "status": status,
                "reviewedBy": reviewerID,
                "reviewedAt": FieldValue.serverTimestamp()
            ], forDocument: db.collection("postReports").document(reportID))
        }
        try await batch.commit()
    }

    // MARK: Suspensions

    /// Stops a member from posting and commenting in Community. Staff can't be suspended.
    static func suspend(userID: String, name: String, reason: String) async throws {
        let uid = try requireStaff()
        guard userID != uid else { throw AresModerationError.cannotChangeOwnRole }
        let cleanReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanReason.isEmpty, cleanReason.count <= 200 else {
            throw AresModerationError.invalidInput("Enter a reason (1–200 characters).")
        }
        try await db.collection("suspendedUsers").document(userID).setData([
            "name": name,
            "reason": cleanReason,
            "suspendedBy": uid,
            "suspendedAt": FieldValue.serverTimestamp()
        ])
    }

    static func unsuspend(userID: String) async throws {
        _ = try requireStaff()
        try await db.collection("suspendedUsers").document(userID).delete()
    }

    static func loadSuspendedMembers() async throws -> [SuspendedMember] {
        _ = try requireStaff()
        let snapshot = try await db.collection("suspendedUsers").limit(to: 200).getDocuments()
        return snapshot.documents.map { document in
            let data = document.data()
            return SuspendedMember(
                id: document.documentID,
                name: data["name"] as? String ?? AresL10n.tr("Ares Member"),
                reason: data["reason"] as? String ?? "",
                suspendedAt: (data["suspendedAt"] as? Timestamp)?.dateValue() ?? Date()
            )
        }
        .sorted { $0.suspendedAt > $1.suspendedAt }
    }

    static func isSuspended(userID: String) async -> Bool {
        (try? await db.collection("suspendedUsers").document(userID).getDocument().exists) ?? false
    }

    static func role(of userID: String) async -> AresRole {
        guard let snapshot = try? await db.collection("appAdmins").document(userID).getDocument(),
              snapshot.exists else { return .member }
        return AresRole.from(staffDocumentRole: snapshot.data()?["role"] as? String)
    }

    // MARK: Team (admin only)

    static func loadTeam() async throws -> [StaffMember] {
        _ = try requireStaff()
        let snapshot = try await db.collection("appAdmins").getDocuments()
        return snapshot.documents.map { document in
            let data = document.data()
            return StaffMember(
                id: document.documentID,
                name: data["name"] as? String ?? AresL10n.tr("Ares Member"),
                email: data["email"] as? String ?? "",
                role: AresRole.from(staffDocumentRole: data["role"] as? String)
            )
        }
        .sorted {
            $0.role != $1.role ? $0.role == .admin : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Finds a member by email (or by exact Firebase user ID).
    static func findMember(_ query: String) async throws -> MemberLookupResult {
        _ = try requireAdmin()
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw AresModerationError.memberNotFound }

        if clean.contains("@") {
            let snapshot = try await db.collection("users")
                .whereField("email", isEqualTo: clean.lowercased())
                .limit(to: 1)
                .getDocuments()
            guard let document = snapshot.documents.first else { throw AresModerationError.memberNotFound }
            let data = document.data()
            return MemberLookupResult(id: document.documentID,
                                      name: data["name"] as? String ?? AresL10n.tr("Ares Member"),
                                      email: data["email"] as? String ?? clean)
        }

        let document = try await db.collection("users").document(clean).getDocument()
        guard document.exists else { throw AresModerationError.memberNotFound }
        let data = document.data() ?? [:]
        return MemberLookupResult(id: document.documentID,
                                  name: data["name"] as? String ?? AresL10n.tr("Ares Member"),
                                  email: data["email"] as? String ?? "")
    }

    static func setRole(_ role: AresRole, for member: MemberLookupResult) async throws {
        let uid = try requireAdmin()
        guard member.id != uid else { throw AresModerationError.cannotChangeOwnRole }
        let reference = db.collection("appAdmins").document(member.id)
        let badge = db.collection("staffBadges").document(member.id)
        let batch = db.batch()
        if role == .member {
            batch.deleteDocument(reference)
            batch.deleteDocument(badge)
        } else {
            batch.setData([
                "role": role.rawValue,
                "name": member.name,
                "email": member.email,
                "grantedBy": uid,
                "grantedAt": FieldValue.serverTimestamp()
            ], forDocument: reference)
            batch.setData(["role": role.rawValue], forDocument: badge)
        }
        try await batch.commit()
    }

    /// Makes the public badges match the team list, for roles given before
    /// badges existed. Admins update everyone's; moderators only their own.
    static func syncBadges() async {
        guard let uid = Auth.auth().currentUser?.uid,
              let team = try? await loadTeam() else { return }
        await staff.loadBadges()
        let badges = db.collection("staffBadges")
        for member in team where staff.isAdmin || member.id == uid {
            guard staff.badges[member.id] != member.role else { continue }
            try? await badges.document(member.id).setData(["role": member.role.rawValue])
        }
        for memberID in staff.badges.keys where !team.contains(where: { $0.id == memberID }) {
            try? await badges.document(memberID).delete()
        }
        await staff.loadBadges()
    }

    // MARK: Groups (admin only)

    static func createGroup(name: String, description: String, isPublic: Bool) async throws {
        _ = try requireAdmin()
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(cleanName.count), cleanDescription.count <= 300 else {
            throw AresModerationError.invalidInput("Group names need 1–60 characters and descriptions up to 300.")
        }
        try await db.collection("groups").addDocument(data: [
            "name": cleanName,
            "description": cleanDescription,
            "isPublic": isPublic,
            "memberCount": 0,
            "createdAt": Timestamp(date: Date())
        ])
    }

    static func updateGroup(groupID: String, name: String, description: String, isPublic: Bool) async throws {
        _ = try requireAdmin()
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(cleanName.count), cleanDescription.count <= 300 else {
            throw AresModerationError.invalidInput("Group names need 1–60 characters and descriptions up to 300.")
        }
        try await db.collection("groups").document(groupID).updateData([
            "name": cleanName,
            "description": cleanDescription,
            "isPublic": isPublic
        ])
    }

    /// Deletes a group with its posts, members and bans. Moderators and admins
    /// can delete any group (the group's owner can too, from Community).
    static func deleteGroup(groupID: String) async throws {
        _ = try requireStaff()
        let groupRef = db.collection("groups").document(groupID)
        let posts = try await db.collection("communityPosts")
            .whereField("groupId", isEqualTo: groupID)
            .getDocuments()
        for post in posts.documents {
            try await deletePost(postID: post.documentID)
        }
        let members = try await groupRef.collection("members").getDocuments()
        let bans = try await groupRef.collection("bans").getDocuments()
        try await deleteGroupPlans(groupID: groupID)
        try await deleteInBatches(members.documents.map(\.reference) + bans.documents.map(\.reference))
        try await groupRef.delete()
    }

    /// Deletes a group's challenges and events with everything in them. Also
    /// used when the owner deletes their own group.
    static func deleteGroupPlans(groupID: String) async throws {
        let groupRef = db.collection("groups").document(groupID)
        for document in try await groupRef.collection("recapSteps").getDocuments().documents {
            try await document.reference.delete()
        }
        for (collection, inside) in [("challenges", "progress"), ("events", "going")] {
            for document in try await groupRef.collection(collection).getDocuments().documents {
                for item in try await document.reference.collection(inside).getDocuments().documents {
                    try await item.reference.delete()
                }
                try await document.reference.delete()
            }
        }
    }

    static func loadGroups() async throws -> [GroupModel] {
        let snapshot = try await db.collection("groups").getDocuments()
        return snapshot.documents.compactMap { try? $0.data(as: GroupModel.self) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
