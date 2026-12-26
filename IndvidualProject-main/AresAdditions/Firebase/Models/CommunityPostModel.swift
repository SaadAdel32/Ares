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
    /// Set when the post was shared to a fitness group (Sprint 3).
    var groupId: String? = nil
    /// Sprint 4: answer options when the post is a poll (the post text is the question).
    var poll: CommunityPoll? = nil
    /// Sprint 4: every photo when the post has more than one (imageURL is the first).
    var imageURLs: [String]? = nil
    /// Sprint 4: when the author last edited the post.
    var editedAt: Date? = nil

    var photos: [String] { imageURLs ?? imageURL.map { [$0] } ?? [] }
}

nonisolated struct CommunityPoll: Codable, Equatable {
    var options: [String]
}

// Firestore decodes these value models from nonisolated SDK callbacks.
extension CommunityPostModel: Codable {}
