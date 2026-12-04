
import Foundation

struct NutritionResult {
    let bmi: Double
    let calories: Double
    let protein: Double
    let carbs: Double
    let fat: Double
}

struct NutritionCalculator {

    static func calculate(
        age: Int,
        height: Double,
        weight: Double,
        goal: String
    ) -> NutritionResult {

        let heightInMeters = height / 100
        let bmi = weight / (heightInMeters * heightInMeters)

        let bmr =
            (10 * weight) +
            (6.25 * height) -
            (5 * Double(age)) +
            5

        let maintenanceCalories = bmr * 1.55

        var calories = maintenanceCalories

        switch goal {
        case "Lose Fat":
            calories = maintenanceCalories - 400

        case "Maintain Weight":
            calories = maintenanceCalories

        case "Gain Muscle":
            calories = maintenanceCalories + 250

        case "Gain Weight":
            calories = maintenanceCalories + 300

        default:
            calories = maintenanceCalories
        }

        let protein = weight * 1.8
        let fat = weight * 0.8

        let proteinCalories = protein * 4
        let fatCalories = fat * 9

        let remainingCalories =
            calories - proteinCalories - fatCalories

        let carbs = max(0, remainingCalories / 4)

        return NutritionResult(
            bmi: bmi,
            calories: calories,
            protein: protein,
            carbs: carbs,
            fat: fat
        )
    }
}
