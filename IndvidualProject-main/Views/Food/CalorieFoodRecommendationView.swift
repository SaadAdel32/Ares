
import SwiftUI
import SwiftData

struct CalorieFoodRecommendationView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var session: AppSession

    @Query private var meals: [MealEntry]

    @State private var selectedMealType = "Breakfast"
    @State private var selectedDate = Date()
    @State private var calorieBudget = ""

    @State private var recommendations: [USDAFood] = []
    @State private var isSearching = false
    @State private var errorMessage = ""
    @State private var hasSearched = false

    private let foodService = USDAFoodService()

    private let mealTypes = [
        "Breakfast",
        "Lunch",
        "Dinner",
        "Snack"
    ]

    // MARK: - Current User Meals

    private var currentUserMeals: [MealEntry] {
        guard let userID = session.currentUser?.id else {
            return []
        }

        return meals.filter {
            $0.userID == userID &&
            Calendar.current.isDate(
                $0.date,
                inSameDayAs: selectedDate
            )
        }
    }

    // MARK: - Nutrition Totals

    private var totalCalories: Double {
        currentUserMeals.reduce(0) { $0 + $1.calories }
    }

    private var totalProtein: Double {
        currentUserMeals.reduce(0) { $0 + $1.protein }
    }

    private var totalCarbs: Double {
        currentUserMeals.reduce(0) { $0 + $1.carbs }
    }

    private var totalFat: Double {
        currentUserMeals.reduce(0) { $0 + $1.fat }
    }

    // MARK: - User Targets

    private var user: User? {
        session.currentUser
    }

    private var calorieTarget: Double {
        user?.dailyCalories ?? 0
    }

    private var proteinTarget: Double {
        user?.proteinTarget ?? 0
    }

    private var carbsTarget: Double {
        user?.carbsTarget ?? 0
    }

    private var fatTarget: Double {
        user?.fatTarget ?? 0
    }

    private var remainingProtein: Double {
        max(proteinTarget - totalProtein, 0)
    }

    private var remainingCarbs: Double {
        max(carbsTarget - totalCarbs, 0)
    }

    private var remainingFat: Double {
        max(fatTarget - totalFat, 0)
    }

    private var remainingCalories: Double {
        max(calorieTarget - totalCalories, 0)
    }

    private var budget: Double {
        Double(calorieBudget) ?? 0
    }

    // MARK: - Meal Food Keywords

    private var searchQueries: [String] {
        switch selectedMealType {

        case "Breakfast":
            return [
                "egg",
                "oatmeal",
                "greek yogurt",
                "whole wheat bread"
            ]

        case "Lunch":
            return [
                "chicken breast",
                "rice",
                "tuna",
                "pasta"
            ]

        case "Dinner":
            return [
                "chicken breast",
                "salmon",
                "beef steak",
                "pasta"
            ]

        case "Snack":
            return [
                "apple",
                "banana",
                "greek yogurt",
                "almonds"
            ]

        default:
            return ["chicken"]
        }
    }

    private var preferredKeywords: [String] {
        switch selectedMealType {

        case "Breakfast":
            return [
                "egg", "oat", "yogurt", "bread",
                "toast", "cereal", "banana",
                "milk", "cheese", "pancake"
            ]

        case "Lunch":
            return [
                "chicken", "rice", "beef", "fish",
                "tuna", "salmon", "pasta",
                "turkey", "potato", "lentil",
                "sandwich", "salad"
            ]

        case "Dinner":
            return [
                "chicken", "salmon", "beef",
                "steak", "fish", "pasta",
                "turkey", "rice", "potato",
                "shrimp", "lentil", "soup"
            ]

        case "Snack":
            return [
                "apple", "banana", "berry",
                "berries", "yogurt", "almond",
                "walnut", "peanut", "cheese",
                "orange", "grape", "popcorn"
            ]

        default:
            return []
        }
    }

    // MARK: - Excluded Foods

    private let excludedKeywords = [
        "baby food",
        "babyfood",
        "infant",
        "toddler",
        "formula",
        "breast milk",
        "breastmilk",
        "gerber",
        "beech-nut",
        "cereal for babies",
        "baby cereal",
        "protein powder",
        "protein supplement",
        "meal replacement",
        "weight loss shake",
        "diet shake",
        "energy drink",
        "vitamin supplement",
        "dietary supplement",
        "pet food",
        "dog food",
        "cat food"
    ]

    // MARK: - Nutrition Priority

    private var nutritionPriority: String {

        let proteinPercentage =
            proteinTarget > 0
            ? totalProtein / proteinTarget
            : 1

        let carbsPercentage =
            carbsTarget > 0
            ? totalCarbs / carbsTarget
            : 1

        let fatPercentage =
            fatTarget > 0
            ? totalFat / fatTarget
            : 1

        if proteinPercentage <= carbsPercentage &&
            proteinPercentage <= fatPercentage {
            return "Protein"
        }

        if carbsPercentage <= fatPercentage {
            return "Carbs"
        }

        return "Fat"
    }

    private var recommendationMessage: String {
        "These foods were selected based on your meal type, calorie budget, and available nutritional information. Portions are estimates, and you can combine foods to make a complete meal."
    }

    // MARK: - Body

    var body: some View {

        NavigationStack {

            Form {

                Section("Meal Details") {

                    Picker(
                        "Meal",
                        selection: $selectedMealType
                    ) {
                        ForEach(mealTypes, id: \.self) { meal in
                            Text(AresL10n.tr(meal)).tag(meal)
                        }
                    }

                    DatePicker(
                        "Date",
                        selection: $selectedDate,
                        displayedComponents: .date
                    )
                }

                Section("Calorie Budget") {

                    HStack {
                        TextField(
                            "Calories",
                            text: $calorieBudget
                        )
                        .keyboardType(.numberPad)

                        Text("kcal")
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        findFood()
                    } label: {

                        HStack {
                            Spacer()

                            if isSearching {
                                ProgressView()
                            } else {
                                Image(systemName: "sparkles")

                                Text("Find Recommendations")
                                    .fontWeight(.semibold)
                            }

                            Spacer()
                        }
                    }
                    .disabled(
                        budget <= 0 || isSearching
                    )
                }

                if user != nil {

                    Section("Selected Day Nutrition") {

                        nutritionProgressRow(
                            title: "Calories",
                            current: totalCalories,
                            target: calorieTarget,
                            unit: "kcal"
                        )

                        nutritionProgressRow(
                            title: "Protein",
                            current: totalProtein,
                            target: proteinTarget,
                            unit: "g"
                        )

                        nutritionProgressRow(
                            title: "Carbohydrates",
                            current: totalCarbs,
                            target: carbsTarget,
                            unit: "g"
                        )

                        nutritionProgressRow(
                            title: "Fat",
                            current: totalFat,
                            target: fatTarget,
                            unit: "g"
                        )

                        Text(
                            "\(Int(remainingCalories)) kcal remaining for this day"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }

                if !recommendations.isEmpty {

                    Section("Why These Foods?") {

                        VStack(
                            alignment: .leading,
                            spacing: 8
                        ) {

                            Image(systemName: "lightbulb.fill")
                                .foregroundStyle(.yellow)

                            Text(AresL10n.tr(recommendationMessage))
                                .font(.subheadline)

                            Text(
                                "Meal type: \(AresL10n.tr(selectedMealType))"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }

                    Section(
                        "Recommended \(AresL10n.tr(selectedMealType)) Foods"
                    ) {

                        ForEach(recommendations) { food in
                            foodRecommendationRow(food)
                        }
                    }
                }

                if hasSearched &&
                    recommendations.isEmpty &&
                    !isSearching &&
                    errorMessage.isEmpty {

                    Section {
                        Text(
                            "No suitable foods were found. Try a different meal type or calorie budget."
                        )
                        .foregroundStyle(.secondary)
                    }
                }

                if !errorMessage.isEmpty {

                    Section {
                        Text(AresL10n.tr(errorMessage))
                            .foregroundStyle(AresPalette.destructive)
                    }
                }
            }
            .navigationTitle(
                "Smart Food Recommendations"
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {

                ToolbarItem(
                    placement: .topBarLeading
                ) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
            .onChange(of: selectedMealType) { _, _ in
                recommendations = []
                hasSearched = false
            }
            .onChange(of: calorieBudget) { _, _ in
                recommendations = []
                hasSearched = false
            }
        }
    }

    // MARK: - Nutrition Progress Row

    private func nutritionProgressRow(
        title: String,
        current: Double,
        target: Double,
        unit: String
    ) -> some View {

        VStack(
            alignment: .leading,
            spacing: 6
        ) {

            HStack {
                Text(AresL10n.tr(title))

                Spacer()

                Text(
                    "\(Int(current)) / \(Int(target)) \(unit)"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            ProgressView(
                value: min(
                    max(current / max(target, 1), 0),
                    1
                )
            )
        }
    }

    // MARK: - Recommendation Row

    private func foodRecommendationRow(
        _ food: USDAFood
    ) -> some View {

        let grams = recommendedGrams(for: food)

        let portionCalories =
            food.calories * grams / 100

        let portionProtein =
            food.protein * grams / 100

        let portionCarbs =
            food.carbs * grams / 100

        let portionFat =
            food.fat * grams / 100

        return VStack(
            alignment: .leading,
            spacing: 10
        ) {

            Text(food.description)
                .font(.headline)

            Text(
                "\(Int(portionCalories)) kcal for \(Int(grams))g"
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)

            HStack(spacing: 12) {

                Text(
                    "P \(Int(portionProtein))g"
                )

                Text(
                    "C \(Int(portionCarbs))g"
                )

                Text(
                    "F \(Int(portionFat))g"
                )
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Text(
                "Suggested portion: \(Int(grams))g"
            )
            .font(.caption)
            .fontWeight(.semibold)

            Button {
                addFood(food)
            } label: {

                HStack {
                    Spacer()

                    Image(
                        systemName: "plus.circle.fill"
                    )

                    Text(
                        "Add to \(AresL10n.tr(selectedMealType))"
                    )
                    .fontWeight(.semibold)

                    Spacer()
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.vertical, 6)
    }

    // MARK: - Realistic Portions

    private func recommendedGrams(
        for food: USDAFood
    ) -> Double {

        guard food.calories > 0 else {
            return 100
        }

        let name = food.description.lowercased()

        var baseGrams = 150.0
        var minimumGrams = 75.0
        var maximumGrams = 250.0

        if name.contains("oil") ||
            name.contains("butter") {

            baseGrams = 15
            minimumGrams = 5
            maximumGrams = 25

        } else if name.contains("almond") ||
                    name.contains("walnut") ||
                    name.contains("peanut") ||
                    name.contains("nuts") {

            baseGrams = 30
            minimumGrams = 15
            maximumGrams = 50

        } else if name.contains("cheese") {

            baseGrams = 40
            minimumGrams = 20
            maximumGrams = 80

        } else if name.contains("bread") ||
                    name.contains("toast") {

            baseGrams = 70
            minimumGrams = 30
            maximumGrams = 120

        } else if name.contains("rice") ||
                    name.contains("pasta") ||
                    name.contains("potato") {

            baseGrams = 180
            minimumGrams = 80
            maximumGrams = 250

        } else if name.contains("chicken") ||
                    name.contains("beef") ||
                    name.contains("salmon") ||
                    name.contains("fish") ||
                    name.contains("turkey") {

            baseGrams = 150
            minimumGrams = 75
            maximumGrams = 220

        } else if name.contains("yogurt") {

            baseGrams = 170
            minimumGrams = 100
            maximumGrams = 250

        } else if name.contains("egg") {

            baseGrams = 100
            minimumGrams = 50
            maximumGrams = 150

        } else if name.contains("apple") ||
                    name.contains("banana") ||
                    name.contains("orange") {

            baseGrams = 150
            minimumGrams = 80
            maximumGrams = 220
        }

        let desiredCalories = min(
            budget,
            food.calories * baseGrams / 100
        )

        let calculatedGrams =
            desiredCalories / food.calories * 100

        let portion = min(
            max(calculatedGrams, minimumGrams),
            maximumGrams
        )

        return (portion / 5).rounded() * 5
    }

    // MARK: - Food Filtering

    private func isSuitableFood(
        _ food: USDAFood
    ) -> Bool {

        let name = food.description.lowercased()

        guard food.calories.isFinite,
              food.calories > 0,
              food.calories < 900 else {
            return false
        }

        guard food.protein.isFinite,
              food.carbs.isFinite,
              food.fat.isFinite else {
            return false
        }

        for excluded in excludedKeywords {
            if name.contains(excluded) {
                return false
            }
        }

        guard preferredKeywords.contains(
            where: { name.contains($0) }
        ) else {
            return false
        }

        let grams = recommendedGrams(for: food)

        let portionCalories =
            food.calories * grams / 100

        guard portionCalories > 0,
              portionCalories <= budget else {
            return false
        }

        return true
    }

    // MARK: - Recommendation Score

    private func recommendationScore(
        _ food: USDAFood
    ) -> Double {

        let name = food.description.lowercased()

        let grams = recommendedGrams(for: food)

        let portionCalories =
            food.calories * grams / 100

        var score = 0.0

        // Prioritize recognizable foods for the meal.
        for keyword in preferredKeywords {
            if name.contains(keyword) {
                score += 100
                break
            }
        }

        // Reward portions that make reasonable use
        // of the selected calorie budget.
        let budgetDifference =
            abs(budget - portionCalories)

        score += max(
            0,
            100 - budgetDifference / max(budget, 1) * 100
        )

        // Consider the user's nutritional progress.
        switch nutritionPriority {

        case "Protein":
            score += min(
                food.protein * grams / 100,
                remainingProtein
            ) * 2

        case "Carbs":
            score += min(
                food.carbs * grams / 100,
                remainingCarbs
            )

        case "Fat":
            score += min(
                food.fat * grams / 100,
                remainingFat
            )

        default:
            break
        }

        // Slightly favor familiar main-meal proteins.
        if selectedMealType == "Lunch" ||
            selectedMealType == "Dinner" {

            if name.contains("chicken") ||
                name.contains("salmon") ||
                name.contains("beef") ||
                name.contains("turkey") ||
                name.contains("fish") {

                score += 40
            }
        }

        return score
    }

    // MARK: - Find Recommendations

    private func findFood() {

        guard budget > 0 else {
            errorMessage =
                "Please enter a valid calorie budget."
            return
        }

        errorMessage = ""
        recommendations = []
        isSearching = true
        hasSearched = true

        let queries = searchQueries
        let mealType = selectedMealType

        Task {

            var allResults: [USDAFood] = []
            var failedSearches = 0

            for query in queries {

                do {
                    let results =
                        try await foodService.searchFoods(
                            query: query
                        )

                    allResults.append(
                        contentsOf: results
                    )

                } catch {
                    failedSearches += 1

                    print(
                        "USDA SEARCH ERROR:",
                        query,
                        error.localizedDescription
                    )

                    // Stop if the API rate limit is reached.
                    let nsError = error as NSError

                    if nsError.domain == "USDA" &&
                        nsError.code == 429 {
                        break
                    }
                }
            }

            // Ignore results if the user changed meals
            // while the search was running.
            guard selectedMealType == mealType else {
                isSearching = false
                return
            }

            var uniqueFoods: [Int: USDAFood] = [:]

            for food in allResults {
                uniqueFoods[food.fdcId] = food
            }

            let filtered = uniqueFoods.values.filter {
                isSuitableFood($0)
            }

            let sorted = filtered.sorted {
                recommendationScore($0) >
                recommendationScore($1)
            }

            recommendations = Array(
                sorted.prefix(10)
            )

            if recommendations.isEmpty &&
                failedSearches == queries.count {

                errorMessage =
                    "Could not connect to the USDA food database. Please try again later."

            } else if recommendations.isEmpty &&
                        failedSearches > 0 {

                errorMessage =
                    "No suitable foods were found. Some online searches could not be completed."
            }

            isSearching = false
        }
    }

    // MARK: - Add Food

    private func addFood(
        _ food: USDAFood
    ) {

        guard let user = session.currentUser else {
            errorMessage =
                "No user is currently logged in."
            return
        }

        guard food.calories > 0 else {
            errorMessage =
                "This food does not have valid calorie information."
            return
        }

        let grams = recommendedGrams(for: food)

        let calories =
            food.calories * grams / 100

        let protein =
            food.protein * grams / 100

        let carbs =
            food.carbs * grams / 100

        let fat =
            food.fat * grams / 100

        let meal = MealEntry(
            userID: user.id,
            date: selectedDate,
            mealType: selectedMealType,
            foodName: food.description,
            quantity: grams,
            calories: calories,
            protein: protein,
            carbs: carbs,
            fat: fat
        )

        modelContext.insert(meal)

        do {
            try modelContext.save()
            // Sprint 2: keep the meal in Firestore too.
            AresMealSync.upload(meal)
            dismiss()

        } catch {
            errorMessage =
                "Could not save the food: \(error.localizedDescription)"
        }
    }
}
