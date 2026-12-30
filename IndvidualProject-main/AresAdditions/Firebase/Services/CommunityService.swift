import Foundation
@preconcurrency import FirebaseFirestore

final class CommunityService {
    
    static let shared = CommunityService()
    
    private let db = FirebaseService.shared.db
    
    private init() {}
    
    func createPost(
        _ post: CommunityPostModel,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        do {
            let reference = try db
                .collection("communityPosts")
                .addDocument(from: post)
            
            completion(.success(reference.documentID))
        } catch {
            completion(.failure(error))
        }
    }
    
    func getPosts(
        completion: @escaping (Result<[CommunityPostModel], Error>) -> Void
    ) {
        db.collection("communityPosts")
            .order(by: "createdAt", descending: true)
            .getDocuments { snapshot, error in
                
                if let error = error {
                    completion(.failure(error))
                    return
                }
                
                guard let documents = snapshot?.documents else {
                    completion(.success([]))
                    return
                }
                
                do {
                    let posts = try documents.map {
                        try $0.data(as: CommunityPostModel.self)
                    }
                    
                    completion(.success(posts))
                } catch {
                    completion(.failure(error))
                }
            }
    }
    
    func updatePost(
        postId: String,
        fields: [String: Any],
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        db.collection("communityPosts")
            .document(postId)
            .updateData(fields) { error in
                
                if let error = error {
                    completion(.failure(error))
                } else {
                    completion(.success(()))
                }
            }
    }
    
    func deletePost(
        postId: String,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        db.collection("communityPosts")
            .document(postId)
            .delete { error in
                
                if let error = error {
                    completion(.failure(error))
                } else {
                    completion(.success(()))
                }
            }
    }
}
