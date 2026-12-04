import Foundation
import FirebaseFirestore

final class FirebaseService {
    
    static let shared = FirebaseService()
    
    let db = Firestore.firestore()
    
    private init() {}
}
