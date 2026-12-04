import SwiftUI

struct FoodSearchView: View {

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var session: AppSession

    let selectedMealType: String
    let selectedDate: Date

    @State private var searchText = ""

    private var foods: [Food] {
        FoodDatabase.foods
    }

    private var filteredFoods: [Food] {

        let search = searchText
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            .lowercased()

        if search.isEmpty {
            return foods
        }

        return foods.filter { food in

            food.name
                .lowercased()
                .contains(search)
            ||
            food.category
                .lowercased()
                .contains(search)
        }
    }

    var body: some View {

        NavigationStack {

            List {

                Section(
                    searchText.isEmpty
                    ? "Recommended Foods"
                    : "Search Results"
                ) {

                    ForEach(
                        filteredFoods,
                        id: \.id
                    ) { food in

                        NavigationLink {

                            AddFoodView(
                                food: food,
                                mealType: selectedMealType,
                                selectedDate: selectedDate
                            )
                            .environmentObject(session)

                        } label: {

                            VStack(
                                alignment: .leading,
                                spacing: 6
                            ) {

                                Text(food.name)
                                    .font(.headline)

                                Text(AresL10n.tr(food.category))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                HStack(spacing: 12) {

                                    Text(
                                        "\(Int(food.calories)) kcal / 100g"
                                    )

                                    Text(
                                        "P \(Int(food.protein))g"
                                    )

                                    Text(
                                        "C \(Int(food.carbs))g"
                                    )

                                    Text(
                                        "F \(Int(food.fat))g"
                                    )
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .searchable(
                text: $searchText,
                prompt: "Search food"
            )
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
}
