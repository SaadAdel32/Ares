import Foundation
import SwiftData

struct FoodDatabase {
    
    static let foods: [Food] = [
        
        Food(
            name: "Chicken Breast",
            category: "Meat",
            servingSize: 100,
            calories: 165,
            protein: 31,
            carbs: 0,
            fat: 3.6
        ),
        
        Food(
            name: "White Rice",
            category: "Grains",
            servingSize: 100,
            calories: 130,
            protein: 2.7,
            carbs: 28,
            fat: 0.3
        ),
        
        Food(
            name: "Brown Rice",
            category: "Grains",
            servingSize: 100,
            calories: 123,
            protein: 2.7,
            carbs: 25.6,
            fat: 1
        ),
        
        Food(
            name: "Egg",
            category: "Protein",
            servingSize: 100,
            calories: 155,
            protein: 13,
            carbs: 1.1,
            fat: 11
        ),
        
        Food(
            name: "Oats",
            category: "Grains",
            servingSize: 100,
            calories: 389,
            protein: 16.9,
            carbs: 66.3,
            fat: 6.9
        ),
        
        Food(
            name: "Banana",
            category: "Fruit",
            servingSize: 100,
            calories: 89,
            protein: 1.1,
            carbs: 22.8,
            fat: 0.3
        ),
        
        Food(
            name: "Apple",
            category: "Fruit",
            servingSize: 100,
            calories: 52,
            protein: 0.3,
            carbs: 13.8,
            fat: 0.2
        ),
        
        Food(
            name: "Greek Yogurt",
            category: "Dairy",
            servingSize: 100,
            calories: 59,
            protein: 10,
            carbs: 3.6,
            fat: 0.4
        ),
        
        Food(
            name: "Milk",
            category: "Dairy",
            servingSize: 100,
            calories: 61,
            protein: 3.2,
            carbs: 4.8,
            fat: 3.3
        ),
        
        Food(
            name: "Salmon",
            category: "Fish",
            servingSize: 100,
            calories: 208,
            protein: 20,
            carbs: 0,
            fat: 13
        ),
        
        Food(
            name: "Tuna",
            category: "Fish",
            servingSize: 100,
            calories: 132,
            protein: 28,
            carbs: 0,
            fat: 1.3
        )
    ]
}
