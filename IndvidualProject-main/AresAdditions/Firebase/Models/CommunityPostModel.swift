import Foundation
@preconcurrency import FirebaseFirestore

// Decoded by Firestore off the main thread, so not main-actor isolated.
nonisolated struct CommunityPostModel: Identifiable {
    
    @DocumentID var id: String?
    
    var userId: String
    var username: String
    var type: String
    var title: String
    var content: String
    var imageURL: String?
    var likesCount: Int
    var commentsCount: Int
    var createdAt: Date
    /// Set when the post was shared to a fitness group (Sprint 3).
    var groupId: String? = nil
    /// Video posts (Sprint 3): number of saved video pieces and clip length.
    /// The poster frame is stored in imageURL.
    var videoChunkCount: Int? = nil
    var videoDuration: Double? = nil

    var hasVideo: Bool { (videoChunkCount ?? 0) > 0 }
}

// Firestore decodes these value models from nonisolated SDK callbacks.
extension CommunityPostModel: Codable {}
