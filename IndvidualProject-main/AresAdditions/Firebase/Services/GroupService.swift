import Foundation
@preconcurrency import FirebaseFirestore

final class GroupService {
    
    static let shared = GroupService()
    
    private let db = FirebaseService.shared.db
    
    private init() {}
    
    func getGroups(
        completion: @escaping (Result<[GroupModel], Error>) -> Void
    ) {
        db.collection("groups")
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
                    let groups = try documents.map {
                        try $0.data(as: GroupModel.self)
                    }
                    
                    completion(.success(groups))
                } catch {
                    completion(.failure(error))
                }
            }
    }
}
