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
    /// Either a Cloudinary https link or, for older posts, an inline base64 JPEG.
    var imageURL: String?
    /// Sprint 3: Cloudinary https link for a video post (nil for photo or text posts).
    var videoURL: String?
    var likesCount: Int
    var commentsCount: Int
    var createdAt: Date
}

// Firestore decodes these value models from nonisolated SDK callbacks.
extension CommunityPostModel: Codable {}
