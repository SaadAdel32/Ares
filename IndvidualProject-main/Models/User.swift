import Foundation
import SwiftData

@Model
final class User {

    var id: UUID

    var name: String
    var email: String
    var password: String

    var age: Int
    var height: Double
    var weight: Double
    var targetWeight: Double

    var goal: String

    var bmi: Double
    var dailyCalories: Double

    var proteinTarget: Double
    var carbsTarget: Double
    var fatTarget: Double

    init(
        name: String,
        email: String,
        password: String,
        age: Int = 0,
        height: Double = 0,
        weight: Double = 0,
        targetWeight: Double = 0,
        goal: String = "",
        bmi: Double = 0,
        dailyCalories: Double = 0,
        proteinTarget: Double = 0,
        carbsTarget: Double = 0,
        fatTarget: Double = 0
    ) {

        self.id = UUID()

        self.name = name
        self.email = email
        self.password = password

        self.age = age
        self.height = height
        self.weight = weight
        self.targetWeight = targetWeight

        self.goal = goal

        self.bmi = bmi
        self.dailyCalories = dailyCalories

        self.proteinTarget = proteinTarget
        self.carbsTarget = carbsTarget
        self.fatTarget = fatTarget
    }
}
