import SwiftUI
import SwiftData
import UIKit

/// Sprint 3 – Saad: the AI review part, shown on the SAME screen as the meal
/// description or photo (no second screen is pushed any more).
///
/// In Sprint 2 the review was a separate screen pushed inside the sheet, and
/// tapping Save there did not add the meal. Now the entry screen keeps the
/// foods itself, shows these sections under its own form, and saves with the
/// same steps as the Choose Food screen.
struct AIFoodItemsEditor: View {

    @Binding var items: [AIFoodItem]

    private var totalCalories: Double { items.reduce(0) { $0 + $1.calories } }
    private var totalProtein: Double { items.reduce(0) { $0 + $1.protein } }
    private var totalCarbs: Double { items.reduce(0) { $0 + $1.carbs } }
    private var totalFat: Double { items.reduce(0) { $0 + $1.fat } }

    var body: some View {

        // MARK: Totals

        Section {
            HStack(spacing: 8) {
                totalTile("Calories", value: totalCalories, unit: "kcal")
                totalTile("Protein", value: totalProtein, unit: "g")
                totalTile("Carbs", value: totalCarbs, unit: "g")
                totalTile("Fat", value: totalFat, unit: "g")
            }
            .padding(.vertical, 4)
        } header: {
            Text("Check Your Meal")
        } footer: {
            Text("AI estimates can be wrong. Check each food and fix the name or amount before saving.")
        }

        // MARK: Foods

        Section {
            ForEach($items) { $item in
                itemEditor($item)
            }
            .onDelete { offsets in
                items.remove(atOffsets: offsets)
            }

            Button {
                items.append(.empty())
            } label: {
                Label("Add a Missing Food", systemImage: "plus.circle")
            }
        } header: {
            Text("Foods")
        } footer: {
            Text("Swipe left on a food to remove it. Changing the amount updates its calories and macros.")
        }
    }

    // MARK: - One Food

    private func itemEditor(_ item: Binding<AIFoodItem>) -> some View {

        let grams = Binding<Double>(
            get: { item.wrappedValue.grams },
            set: { item.wrappedValue.setGrams($0) }
        )

        return VStack(alignment: .leading, spacing: 10) {

            TextField("Food name", text: item.name)
                .font(.headline)

            HStack(spacing: 12) {
                numberField("Amount", value: grams, unit: "g")
                numberField("Calories", value: item.calories, unit: "kcal")
            }

            HStack(spacing: 12) {
                numberField("Protein", value: item.protein, unit: "g")
                numberField("Carbs", value: item.carbs, unit: "g")
                numberField("Fat", value: item.fat, unit: "g")
            }
        }
        .padding(.vertical, 4)
    }

    private func numberField(_ title: String, value: Binding<Double>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(AresL10n.tr(title))
                .font(.caption2)
                .foregroundStyle(AresPalette.secondaryLabel)

            HStack(spacing: 3) {
                TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad)
                    .fontWeight(.semibold)

                Text(AresL10n.tr(unit))
                    .font(.caption2)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(AresPalette.cardInset))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func totalTile(_ title: String, value: Double, unit: String) -> some View {
        VStack(spacing: 4) {
            Text(AresL10n.tr(title))
                .font(.caption2)
                .foregroundStyle(AresPalette.secondaryLabel)
            Text("\(Int(value.rounded()))")
                .font(.headline)
            Text(AresL10n.tr(unit))
                .font(.caption2)
                .foregroundStyle(AresPalette.secondaryLabel)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Saving

enum AIFoodSaveError: LocalizedError {
    case notLoggedIn
    case noFoods

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return AresL10n.tr("No user is currently logged in.")
        case .noFoods: return AresL10n.tr("Add at least one food with a name.")
        }
    }
}

/// Saves the reviewed foods as meal entries, exactly like Choose Food does:
/// insert into SwiftData, save, then upload to Firestore.
enum AIFoodSaver {

    @discardableResult
    static func save(
        _ items: [AIFoodItem],
        mealType: String,
        date: Date,
        user: User?,
        in context: ModelContext
    ) throws -> [MealEntry] {

        guard let user else { throw AIFoodSaveError.notLoggedIn }

        let foods = items.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !foods.isEmpty else { throw AIFoodSaveError.noFoods }

        var saved: [MealEntry] = []
        for food in foods {
            let meal = MealEntry(
                userID: user.id,
                date: date,
                mealType: mealType,
                foodName: food.name.trimmingCharacters(in: .whitespacesAndNewlines),
                quantity: max(food.grams, 0),
                calories: max(food.calories, 0),
                protein: max(food.protein, 0),
                carbs: max(food.carbs, 0),
                fat: max(food.fat, 0)
            )
            context.insert(meal)
            saved.append(meal)
        }

        try context.save()
        print("AI FOOD SAVE done – \(saved.count) food(s) for \(mealType)")

        AresMealSync.upload(saved)

        // Sprint 3: tells the Meals screen to reload and show a confirmation.
        NotificationCenter.default.post(
            name: .aresMealsSaved,
            object: nil,
            userInfo: ["count": saved.count, "mealType": mealType]
        )
        return saved
    }
}

extension Notification.Name {
    /// Posted after AI-estimated foods are saved to the food log.
    static let aresMealsSaved = Notification.Name("ares.mealsSaved")
}

/// Closes the keyboard so number fields commit their value before saving.
func aresHideKeyboard() {
    UIApplication.shared.sendAction(
        #selector(UIResponder.resignFirstResponder),
        to: nil, from: nil, for: nil
    )
}
