import Foundation
import FirebaseAuth
@preconcurrency import FirebaseFirestore

// MARK: - Models

struct ModerationReportGroup: Identifiable {
    let postID: String
    var reportIDs: [String]
    var latestReportAt: Date
    var post: CommunityPostModel?

    var id: String { postID }
    var count: Int { reportIDs.count }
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

    // MARK: Posts and comments

    /// Removes a post together with its comments and likes, and closes any open reports on it.
    static func deletePost(postID: String) async throws {
        let uid = try requireStaff()
        let postRef = db.collection("communityPosts").document(postID)
        let comments = try await postRef.collection("comments").getDocuments()
        let likes = try await postRef.collection("likes").getDocuments()
        try await deleteInBatches(comments.documents.map(\.reference) + likes.documents.map(\.reference))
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
            if var existing = groups[postID] {
                existing.reportIDs.append(document.documentID)
                existing.latestReportAt = max(existing.latestReportAt, createdAt)
                groups[postID] = existing
            } else {
                groups[postID] = ModerationReportGroup(postID: postID, reportIDs: [document.documentID], latestReportAt: createdAt, post: nil)
            }
        }

        var result: [ModerationReportGroup] = []
        for var group in groups.values {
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

    /// Marks every pending report on a post as reviewed without removing the post.
    static func dismissReports(postID: String) async throws {
        let uid = try requireStaff()
        try await closeReports(postID: postID, status: "dismissed", reviewerID: uid)
    }

    private static func closeReports(postID: String, status: String, reviewerID: String) async throws {
        let snapshot = try await db.collection("postReports")
            .whereField("postId", isEqualTo: postID)
            .whereField("status", isEqualTo: "pending")
            .getDocuments()
        guard !snapshot.documents.isEmpty else { return }
        let batch = db.batch()
        for document in snapshot.documents {
            batch.updateData([
                "status": status,
                "reviewedBy": reviewerID,
                "reviewedAt": FieldValue.serverTimestamp()
            ], forDocument: document.reference)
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
        if role == .member {
            try await reference.delete()
        } else {
            try await reference.setData([
                "role": role.rawValue,
                "name": member.name,
                "email": member.email,
                "grantedBy": uid,
                "grantedAt": FieldValue.serverTimestamp()
            ])
        }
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

    /// Deletes a group and its membership records. Posts that were shared to the
    /// group stay in Firestore but no longer appear in the app.
    static func deleteGroup(groupID: String) async throws {
        _ = try requireAdmin()
        let groupRef = db.collection("groups").document(groupID)
        let members = try await groupRef.collection("members").getDocuments()
        try await deleteInBatches(members.documents.map(\.reference))
        try await groupRef.delete()
    }

    static func loadGroups() async throws -> [GroupModel] {
        let snapshot = try await db.collection("groups").getDocuments()
        return snapshot.documents.compactMap { try? $0.data(as: GroupModel.self) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
