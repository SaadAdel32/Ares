import SwiftUI
import SwiftData

struct PlannerView: View {

    @EnvironmentObject var session: AppSession

    @Query(
        sort: \MealEntry.date,
        order: .forward
    )
    private var allMeals: [MealEntry]

    @State private var selectedDate = Date()
    @State private var selectedMealType = "Breakfast"
    @State private var showingFoodSearch = false

    private let mealTypes = [
        "Breakfast",
        "Lunch",
        "Dinner",
        "Snack"
    ]

    private var plannedMeals: [MealEntry] {

        guard let user = session.currentUser else {
            return []
        }

        return allMeals.filter { meal in
            meal.userID == user.id &&
            Calendar.current.isDate(
                meal.date,
                inSameDayAs: selectedDate
            )
        }
    }

    var body: some View {

        NavigationStack {

            List {

                // MARK: Date

                Section("Choose Day") {

                    DatePicker(
                        "Date",
                        selection: $selectedDate,
                        displayedComponents: .date
                    )
                }

                // MARK: Meal Type

                Section("Meal Type") {

                    Picker(
                        "Meal",
                        selection: $selectedMealType
                    ) {

                        ForEach(
                            mealTypes,
                            id: \.self
                        ) { mealType in

                            Text(AresL10n.tr(mealType))
                                .tag(mealType)
                        }
                    }
                    .pickerStyle(.menu)
                }

                // MARK: Add Food

                Section {

                    Button {

                        showingFoodSearch = true

                    } label: {

                        HStack {

                            Image(
                                systemName:
                                    "plus.circle.fill"
                            )

                            Text(
                                "Add Food to \(AresL10n.tr(selectedMealType))"
                            )

                            Spacer()
                        }
                    }
                }

                // MARK: Planned Meals

                Section(
                    "Meals for \(selectedDate.formatted(.dateTime.day().month().year()))"
                ) {

                    if plannedMeals.isEmpty {

                        Text(
                            "No meals planned for this day."
                        )
                        .foregroundStyle(.secondary)

                    } else {

                        ForEach(plannedMeals) { meal in

                            HStack {

                                VStack(
                                    alignment: .leading,
                                    spacing: 5
                                ) {

                                    Text(AresL10n.tr(meal.mealType))
                                        .font(.headline)

                                    Text(meal.foodName)

                                    Text(
                                        "\(Int(meal.quantity)) g"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(
                                        .secondary
                                    )
                                }

                                Spacer()

                                Text(
                                    "\(Int(meal.calories)) kcal"
                                )
                                .font(.caption)
                                .foregroundStyle(
                                    .secondary
                                )
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Meal Planner")
            .sheet(
                isPresented: $showingFoodSearch
            ) {

                FoodSearchView(
                    selectedMealType: selectedMealType,
                    selectedDate: selectedDate
                )
                .environmentObject(session)
            }
        }
    }
}
