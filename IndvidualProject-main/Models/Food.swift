import Foundation
import SwiftData

@Model
final class Food {

    var id: UUID

    var name: String
    var category: String

    var servingSize: Double

    var calories: Double
    var protein: Double
    var carbs: Double
    var fat: Double

    init(
        name: String,
        category: String,
        servingSize: Double,
        calories: Double,
        protein: Double,
        carbs: Double,
        fat: Double
    ) {

        self.id = UUID()

        self.name = name
        self.category = category

        self.servingSize = servingSize

        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }
}
