import Foundation
@preconcurrency import FirebaseFirestore

// Decoded by Firestore off the main thread, so not main-actor isolated.
nonisolated struct CommunityPostModel: Identifiable {
    
    var id: String? = nil
    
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
    /// Apple Health numbers shared with the post, shown as a graph.
    var healthStats: CommunityHealthStats? = nil
    /// A workout plan other members can save.
    var workout: CommunityWorkout? = nil
    /// How many days in a row the author had posted, counting this post's day.
    var streak: Int? = nil

    /// The author's streak while it can still be running, otherwise 0.
    var currentStreak: Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let streak, streak > 1,
              let yesterday = calendar.date(byAdding: .day, value: -1, to: today), createdAt >= yesterday else { return 0 }
        return streak
    }

    var photos: [String] { imageURLs ?? imageURL.map { [$0] } ?? [] }
}

nonisolated struct CommunityPoll: Codable, Equatable {
    var options: [String]
}

// Firestore decodes these value models from nonisolated SDK callbacks.
extension CommunityPostModel: Codable {
    private enum CodingKeys: String, CodingKey {
        case userId, username, type, title, content, imageURL, videoURL, likesCount, commentsCount, createdAt, groupId, poll, imageURLs, editedAt, healthStats, workout, streak
    }

    static func decode(from snapshot: DocumentSnapshot) throws -> CommunityPostModel {
        var value = try snapshot.data(as: CommunityPostModel.self)
        value.id = snapshot.documentID
        return value
    }
}
