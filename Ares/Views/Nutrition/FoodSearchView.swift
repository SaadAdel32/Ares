import SwiftUI

/// Food search used by the Meal Planner. Searches the USDA FoodData Central
/// database online (the old built-in food list was removed in Sprint 2).
struct FoodSearchView: View {

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var session: AppSession

    let selectedMealType: String
    let selectedDate: Date

    @State private var searchText = ""
    @State private var results: [USDAFood] = []
    @State private var isSearching = false
    @State private var message = ""

    private let foodService = USDAFoodService()

    var body: some View {

        NavigationStack {

            List {

                if isSearching {

                    HStack {
                        Spacer()
                        ProgressView("Searching…")
                        Spacer()
                    }
                    .listRowBackground(Color.clear)

                } else if results.isEmpty {

                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text(
                            message.isEmpty
                                ? AresL10n.tr("Search for a food, for example chicken, rice, egg or apple.")
                                : message
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
                    .listRowBackground(Color.clear)

                } else {

                    Section("Search Results") {

                        ForEach(results) { result in

                            NavigationLink {

                                AddFoodView(
                                    food: Food(
                                        name: result.description,
                                        category: "USDA FoodData Central",
                                        servingSize: 100,
                                        calories: result.calories,
                                        protein: result.protein,
                                        carbs: result.carbs,
                                        fat: result.fat
                                    ),
                                    mealType: selectedMealType,
                                    selectedDate: selectedDate
                                )
                                .environmentObject(session)

                            } label: {

                                VStack(
                                    alignment: .leading,
                                    spacing: 6
                                ) {

                                    Text(result.description)
                                        .font(.headline)

                                    HStack(spacing: 12) {

                                        Text("\(Int(result.calories)) kcal / 100g")

                                        Text("P \(Int(result.protein))g")

                                        Text("C \(Int(result.carbs))g")

                                        Text("F \(Int(result.fat))g")
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
            }
            .searchable(
                text: $searchText,
                prompt: "Search food"
            )
            .onSubmit(of: .search) {
                search()
            }
            .navigationTitle(
                "Add \(AresL10n.tr(selectedMealType))"
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {

                ToolbarItem(
                    placement: .topBarTrailing
                ) {

                    Button {

                        dismiss()

                    } label: {

                        Image(
                            systemName: "xmark"
                        )
                        .fontWeight(.semibold)
                    }
                }
            }
        }
    }

    // MARK: - USDA Search

    private func search() {

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        isSearching = true
        message = ""

        Task {
            do {
                let found = try await foodService.searchFoods(query: query)
                results = found
                if found.isEmpty {
                    message = AresL10n.tr("No foods found. Try chicken, rice, egg, or apple.")
                }
            } catch {
                results = []
                message = AresL10n.tr("Search failed:") + " " + error.localizedDescription
            }
            isSearching = false
        }
    }
}
