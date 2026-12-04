import SwiftUI

struct FoodDatabasePickerView: View {

    @Environment(\.dismiss) private var dismiss

    @Binding var selectedFood: Food?

    @State private var searchText = ""

    private var filteredFoods: [Food] {

        let cleanSearch =
            searchText
                .trimmingCharacters(
                    in: .whitespacesAndNewlines
                )

        if cleanSearch.isEmpty {
            return FoodDatabase.foods
        }

        return FoodDatabase.foods.filter {

            $0.name.localizedCaseInsensitiveContains(
                cleanSearch
            )
        }
    }

    var body: some View {

        NavigationStack {

            List {

                ForEach(
                    filteredFoods,
                    id: \.id
                ) { food in

                    Button {

                        selectedFood = food
                        dismiss()

                    } label: {

                        HStack {

                            VStack(
                                alignment: .leading,
                                spacing: 5
                            ) {

                                Text(food.name)
                                    .font(.headline)
                                    .foregroundStyle(
                                        .primary
                                    )

                                Text(AresL10n.tr(food.category))
                                    .font(.caption)
                                    .foregroundStyle(
                                        .secondary
                                    )
                            }

                            Spacer()

                            VStack(
                                alignment: .trailing,
                                spacing: 3
                            ) {

                                Text(
                                    "\(Int(food.calories)) kcal"
                                )
                                .font(.subheadline)
                                .fontWeight(.semibold)

                                Text(
                                    "per \(Int(food.servingSize))g"
                                )
                                .font(.caption)
                                .foregroundStyle(
                                    .secondary
                                )
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .searchable(
                text: $searchText,
                prompt: "Search food"
            )
            .navigationTitle("Food Database")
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
        }
    }
}
