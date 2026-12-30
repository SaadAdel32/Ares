import Foundation
import SwiftData

/// Sprint 3 – Saad: one weigh-in logged by the member (in kilograms, like the
/// weight stored in the profile).
@Model
final class WeightEntry {

    var id: UUID
    var userID: UUID
    var date: Date
    var weight: Double

    init(
        userID: UUID,
        date: Date,
        weight: Double
    ) {
        self.id = UUID()
        self.userID = userID
        self.date = date
        self.weight = weight
    }
}
