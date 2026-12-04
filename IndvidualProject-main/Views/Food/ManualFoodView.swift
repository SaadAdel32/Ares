import SwiftUI
import SwiftData

struct ManualFoodView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var session: AppSession

    // MARK: - Meal / Date

    @State private var selectedMealType = "Breakfast"
    @State private var selectedDate = Date()

    private let mealTypes = [
        "Breakfast",
        "Lunch",
        "Dinner",
        "Snack"
    ]

    // MARK: - Food

    @State private var selectedDatabaseFood: Food?
    @State private var selectedUSDAFood: USDAFood?

    @State private var showingFoodDatabase = false
    @State private var showingManualSearch = false

    // MARK: - Online Search

    @State private var foodName = ""
    @State private var searchResults: [USDAFood] = []
    @State private var isSearching = false
    @State private var searchError = ""

    // MARK: - Quantity

    @State private var quantity = "100"

    // MARK: - Error

    @State private var errorMessage = ""

    private let foodService = USDAFoodService()

    // MARK: - Selected Food

    private var selectedFoodName: String? {

        if let food = selectedDatabaseFood {
            return food.name
        }

        if let food = selectedUSDAFood {
            return food.description
        }

        return nil
    }

    // MARK: - Nutrition

    private var amount: Double {
        Double(quantity) ?? 0
    }

    private var calories: Double {

        if let food = selectedDatabaseFood {
            return food.calories * amount / food.servingSize
        }

        if let food = selectedUSDAFood {
            return food.calories * amount / 100
        }

        return 0
    }

    private var protein: Double {

        if let food = selectedDatabaseFood {
            return food.protein * amount / food.servingSize
        }

        if let food = selectedUSDAFood {
            return food.protein * amount / 100
        }

        return 0
    }

    private var carbs: Double {

        if let food = selectedDatabaseFood {
            return food.carbs * amount / food.servingSize
        }

        if let food = selectedUSDAFood {
            return food.carbs * amount / 100
        }

        return 0
    }

    private var fat: Double {

        if let food = selectedDatabaseFood {
            return food.fat * amount / food.servingSize
        }

        if let food = selectedUSDAFood {
            return food.fat * amount / 100
        }

        return 0
    }

    // MARK: - Body

    var body: some View {

        NavigationStack {

            Form {

                // MARK: Meal Details

                Section("Meal Details") {

                    Picker(
                        "Meal",
                        selection: $selectedMealType
                    ) {

                        ForEach(
                            mealTypes,
                            id: \.self
                        ) { meal in

                            Text(AresL10n.tr(meal))
                                .tag(meal)
                        }
                    }

                    DatePicker(
                        "Date",
                        selection: $selectedDate,
                        displayedComponents: .date
                    )
                }

                // MARK: Choose Food

                Section("Choose Food") {

                    Button {

                        showingFoodDatabase = true

                    } label: {

                        HStack {

                            Image(
                                systemName:
                                    "list.bullet.rectangle"
                            )

                            Text(
                                "Choose from Food Database"
                            )

                            Spacer()

                            Image(
                                systemName:
                                    "chevron.right"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }

                    Button {

                        foodName = ""
                        searchResults = []
                        searchError = ""

                        showingManualSearch = true

                    } label: {

                        HStack {

                            Image(
                                systemName:
                                    "magnifyingglass"
                            )

                            Text(
                                "Search Online"
                            )

                            Spacer()

                            Image(
                                systemName:
                                    "chevron.right"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }

                    if let selectedFoodName {

                        VStack(
                            alignment: .leading,
                            spacing: 5
                        ) {

                            Text("Selected Food")
                                .font(.caption)
                                .foregroundStyle(
                                    .secondary
                                )

                            Text(selectedFoodName)
                                .font(.headline)
                        }
                        .padding(.vertical, 5)
                    }
                }

                // MARK: Quantity

                Section("Quantity") {

                    HStack {

                        TextField(
                            "Amount",
                            text: $quantity
                        )
                        .keyboardType(.decimalPad)

                        Text("grams")
                            .foregroundStyle(
                                .secondary
                            )
                    }
                }

                // MARK: Nutrition

                if selectedFoodName != nil {

                    Section("Nutrition") {

                        nutritionRow(
                            title: "Calories",
                            value:
                                "\(Int(calories)) kcal"
                        )

                        nutritionRow(
                            title: "Protein",
                            value:
                                "\(Int(protein)) g"
                        )

                        nutritionRow(
                            title: "Carbohydrates",
                            value:
                                "\(Int(carbs)) g"
                        )

                        nutritionRow(
                            title: "Fat",
                            value:
                                "\(Int(fat)) g"
                        )
                    }
                }

                // MARK: Error

                if !errorMessage.isEmpty {

                    Section {

                        Text(AresL10n.tr(errorMessage))
                            .foregroundStyle(AresPalette.destructive)
                    }
                }

                // MARK: Add

                Section {

                    Button {

                        addFood()

                    } label: {

                        HStack {

                            Spacer()

                            Image(
                                systemName:
                                    "plus.circle.fill"
                            )

                            Text("Add Food")
                                .fontWeight(.semibold)

                            Spacer()
                        }
                    }
                    .disabled(
                        selectedFoodName == nil
                        || amount <= 0
                    )
                }
            }
            .navigationTitle("Add Food")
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

            // MARK: Local Food Database

            .sheet(
                isPresented:
                    $showingFoodDatabase
            ) {

                FoodDatabasePickerView(
                    selectedFood:
                        Binding(
                            get: {
                                selectedDatabaseFood
                            },
                            set: { food in

                                selectedDatabaseFood =
                                    food

                                selectedUSDAFood =
                                    nil
                            }
                        )
                )
            }

            // MARK: Online Search

            .sheet(
                isPresented:
                    $showingManualSearch
            ) {

                onlineSearchView
            }
        }
    }

    // MARK: - Online Search View

    private var onlineSearchView: some View {

        NavigationStack {

            VStack(
                spacing: 0
            ) {

                // Search bar

                HStack(
                    spacing: 10
                ) {

                    TextField(
                        "Search food",
                        text: $foodName
                    )
                    .textFieldStyle(
                        .roundedBorder
                    )
                    .submitLabel(.search)
                    .onSubmit {
                        searchFood()
                    }

                    Button {

                        searchFood()

                    } label: {

                        Image(
                            systemName:
                                "magnifyingglass"
                        )
                        .font(.title3)
                    }
                    .buttonStyle(
                        .borderedProminent
                    )
                }
                .padding()

                // Error

                if !searchError.isEmpty {

                    Text(AresL10n.tr(searchError))
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.destructive)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                // Loading

                if isSearching {

                    Spacer()

                    ProgressView(
                        "Searching..."
                    )

                    Spacer()

                } else if !searchResults.isEmpty {

                    // Results

                    List {

                        ForEach(
                            searchResults
                        ) { food in

                            Button {

                                selectedUSDAFood =
                                    food

                                selectedDatabaseFood =
                                    nil

                                showingManualSearch =
                                    false

                            } label: {

                                VStack(
                                    alignment:
                                        .leading,
                                    spacing: 6
                                ) {

                                    Text(
                                        food.description
                                    )
                                    .font(.headline)
                                    .foregroundStyle(
                                        .primary
                                    )

                                    Text(
                                        "\(Int(food.calories)) kcal • " +
                                        "\(Int(food.protein))g protein • " +
                                        "\(Int(food.carbs))g carbs • " +
                                        "\(Int(food.fat))g fat / 100g"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(
                                        .secondary
                                    )
                                }
                                .padding(
                                    .vertical,
                                    6
                                )
                            }
                        }
                    }
                    .listStyle(.plain)

                } else {

                    // Empty state

                    Spacer()

                    VStack(
                        spacing: 12
                    ) {

                        Image(
                            systemName:
                                "fork.knife"
                        )
                        .font(
                            .system(
                                size: 45
                            )
                        )
                        .foregroundStyle(
                            .secondary
                        )

                        Text(
                            "Search for a food"
                        )
                        .font(.headline)

                        Text(
                            "Try chicken, rice, egg, apple, banana, or other foods."
                        )
                        .font(.caption)
                        .foregroundStyle(
                            .secondary
                        )
                        .multilineTextAlignment(
                            .center
                        )
                        .padding(
                            .horizontal,
                            30
                        )
                    }

                    Spacer()
                }
            }
            .navigationTitle(
                "Search Food"
            )
            .navigationBarTitleDisplayMode(
                .inline
            )
            .toolbar {

                ToolbarItem(
                    placement:
                        .topBarLeading
                ) {

                    Button("Cancel") {

                        showingManualSearch =
                            false
                    }
                }
            }
        }
    }

    // MARK: - Nutrition Row

    private func nutritionRow(
        title: String,
        value: String
    ) -> some View {

        HStack {

            Text(AresL10n.tr(title))

            Spacer()

            Text(value)
                .foregroundStyle(
                    .secondary
                )
        }
    }

    // MARK: - Search USDA

    private func searchFood() {

        let query =
            foodName
                .trimmingCharacters(
                    in: .whitespacesAndNewlines
                )

        print("SEARCH BUTTON PRESSED")
        print("QUERY:", query)

        guard !query.isEmpty else {

            searchError =
                "Please enter a food name."

            return
        }

        isSearching = true
        searchResults = []
        searchError = ""

        Task {

            do {

                let results =
                    try await foodService.searchFoods(
                        query: query
                    )

                print(
                    "USDA RESULTS:",
                    results.count
                )

                await MainActor.run {

                    searchResults =
                        results

                    isSearching =
                        false

                    if results.isEmpty {

                        searchError =
                            "No foods found. Try chicken, rice, egg, or apple."
                    }
                }

            } catch {

                print(
                    "USDA SEARCH ERROR:",
                    error
                )

                await MainActor.run {

                    searchResults = []

                    isSearching =
                        false

                    searchError =
                        "Search failed: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Save

    private func addFood() {

        guard let user =
                session.currentUser
        else {

            errorMessage =
                "No user is currently logged in."

            return
        }

        guard let foodName =
                selectedFoodName
        else {

            errorMessage =
                "Please choose a food."

            return
        }

        guard amount > 0 else {

            errorMessage =
                "Please enter a valid quantity."

            return
        }

        let meal = MealEntry(

            userID:
                user.id,

            date:
                selectedDate,

            mealType:
                selectedMealType,

            foodName:
                foodName,

            quantity:
                amount,

            calories:
                calories,

            protein:
                protein,

            carbs:
                carbs,

            fat:
                fat
        )

        modelContext.insert(meal)

        do {

            try modelContext.save()

            print(
                "FOOD ADDED SUCCESSFULLY"
            )

            dismiss()

        } catch {

            errorMessage =
                "Could not save the food: \(error.localizedDescription)"

            print(
                "MEAL SAVE ERROR:",
                error.localizedDescription
            )
        }
    }
}
