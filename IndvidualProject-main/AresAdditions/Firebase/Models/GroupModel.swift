import Foundation
@preconcurrency import FirebaseFirestore

// Decoded by Firestore off the main thread, so not main-actor isolated.
nonisolated struct GroupModel: Identifiable {
    
    @DocumentID var id: String?
    
    var name: String
    var description: String
    var memberCount: Int
    var isPublic: Bool
    var createdAt: Date
    /// Member who created the group (Sprint 3). Nil for groups made by admins.
    var ownerId: String? = nil
    /// Sprint 4: the post its owner pinned to the top of the group.
    var pinnedPostId: String? = nil
}

// Firestore decodes these value models from nonisolated SDK callbacks.
extension GroupModel: Codable {}
