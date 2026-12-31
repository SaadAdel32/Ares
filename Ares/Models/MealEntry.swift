import Foundation
import SwiftData

@Model
final class MealEntry {

    var id: UUID
    var userID: UUID
    var date: Date

    var mealType: String
    var foodName: String
    var quantity: Double

    var calories: Double
    var protein: Double
    var carbs: Double
    var fat: Double

    init(
        userID: UUID,
        date: Date,
        mealType: String,
        foodName: String,
        quantity: Double,
        calories: Double,
        protein: Double,
        carbs: Double,
        fat: Double
    ) {
        self.id = UUID()
        self.userID = userID
        self.date = date
        self.mealType = mealType
        self.foodName = foodName
        self.quantity = quantity
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }
}
