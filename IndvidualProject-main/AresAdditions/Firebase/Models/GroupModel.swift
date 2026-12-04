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
}

// Firestore decodes these value models from nonisolated SDK callbacks.
extension GroupModel: Codable {}
