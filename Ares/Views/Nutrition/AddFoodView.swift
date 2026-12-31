import SwiftUI
import SwiftData

struct AddFoodView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var session: AppSession

    let food: Food
    let mealType: String
    let selectedDate: Date

    @State private var quantity = "100"
    @State private var errorMessage = ""

    private var amount: Double {
        Double(quantity) ?? 0
    }

    private var calories: Double {
        food.calories * amount / food.servingSize
    }

    private var protein: Double {
        food.protein * amount / food.servingSize
    }

    private var carbs: Double {
        food.carbs * amount / food.servingSize
    }

    private var fat: Double {
        food.fat * amount / food.servingSize
    }

    var body: some View {

        Form {

            Section("Food") {

                HStack {

                    VStack(
                        alignment: .leading,
                        spacing: 5
                    ) {

                        Text(food.name)
                            .font(.headline)

                        Text(AresL10n.tr(food.category))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Text(
                        "\(Int(food.servingSize))g"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                HStack {

                    Text("Meal")

                    Spacer()

                    Text(AresL10n.tr(mealType))
                        .foregroundStyle(.secondary)
                }

                HStack {

                    Text("Date")

                    Spacer()

                    Text(
                        selectedDate.formatted(
                            .dateTime
                                .day()
                                .month()
                                .year()
                        )
                    )
                    .foregroundStyle(.secondary)
                }
            }

            Section("Quantity") {

                HStack {

                    TextField(
                        "Quantity",
                        text: $quantity
                    )
                    .keyboardType(.decimalPad)

                    Text("grams")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Nutrition") {

                nutritionRow(
                    title: "Calories",
                    value: "\(Int(calories)) kcal"
                )

                nutritionRow(
                    title: "Protein",
                    value: "\(Int(protein)) g"
                )

                nutritionRow(
                    title: "Carbohydrates",
                    value: "\(Int(carbs)) g"
                )

                nutritionRow(
                    title: "Fat",
                    value: "\(Int(fat)) g"
                )
            }

            if !errorMessage.isEmpty {

                Section {

                    Text(AresL10n.tr(errorMessage))
                        .foregroundStyle(AresPalette.destructive)
                }
            }

            Section {

                Button {

                    saveMeal()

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
                .disabled(amount <= 0)
            }
        }
        .navigationTitle(food.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func nutritionRow(
        title: String,
        value: String
    ) -> some View {

        HStack {

            Text(AresL10n.tr(title))

            Spacer()

            Text(value)
                .foregroundStyle(.secondary)
        }
    }

    private func saveMeal() {

        guard let currentUser = session.currentUser else {

            errorMessage =
                "No user is currently logged in."

            return
        }

        guard amount > 0 else {

            errorMessage =
                "Please enter a valid quantity."

            return
        }

        let newMeal = MealEntry(
            userID: currentUser.id,
            date: selectedDate,
            mealType: mealType,
            foodName: food.name,
            quantity: amount,
            calories: calories,
            protein: protein,
            carbs: carbs,
            fat: fat
        )

        modelContext.insert(newMeal)

        do {

            try modelContext.save()

            // Sprint 2: keep the meal in Firestore too.
            AresMealSync.upload(newMeal)

            print("================================")
            print("MEAL PLANNED SUCCESSFULLY")
            print("Food:", newMeal.foodName)
            print("Meal:", newMeal.mealType)
            print("Quantity:", newMeal.quantity)
            print("Calories:", newMeal.calories)
            print("Protein:", newMeal.protein)
            print("Carbs:", newMeal.carbs)
            print("Fat:", newMeal.fat)
            print("Date:", newMeal.date)
            print("User ID:", newMeal.userID)
            print("================================")

            dismiss()

        } catch {

            errorMessage =
                "Failed to save meal: \(error.localizedDescription)"

            print("MEAL SAVE FAILED")
            print(error.localizedDescription)
        }
    }
}

