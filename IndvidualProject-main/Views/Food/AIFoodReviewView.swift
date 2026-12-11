import SwiftUI
import SwiftData
import UIKit

/// Sprint 2 – Saad: the review screen shared by AI text entry and AI photo
/// recognition. The AI's estimate is only a starting point: the member can
/// rename a food, change its amount (nutrients scale with it), fix any value,
/// remove a wrong food or add a missing one, and only then save.
struct AIFoodReviewView: View {

    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var session: AppSession

    @Binding var items: [AIFoodItem]
    @Binding var mealType: String
    @Binding var date: Date

    /// Set to true after saving; the screen that opened the sheet sees it and
    /// closes the whole Add-with-AI sheet.
    @Binding var didSave: Bool

    @State private var errorMessage = ""
    @State private var showingError = false

    /// What happened on the last Save tap, shown at the top of the screen.
    @State private var saveStatus = ""
    @State private var showingSaved = false
    @State private var savedSummary = ""

    private let mealTypes = ["Breakfast", "Lunch", "Dinner", "Snack"]

    private var totalCalories: Double { items.reduce(0) { $0 + $1.calories } }
    private var totalProtein: Double { items.reduce(0) { $0 + $1.protein } }
    private var totalCarbs: Double { items.reduce(0) { $0 + $1.carbs } }
    private var totalFat: Double { items.reduce(0) { $0 + $1.fat } }

    var body: some View {

        Form {

            // MARK: Save status

            if !saveStatus.isEmpty {
                Section {
                    Label(saveStatus, systemImage: "info.circle")
                        .font(.subheadline)
                }
            }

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
                Text("Estimated Total")
            } footer: {
                Text("AI estimates can be wrong. Check each food and fix the name or amount before saving.")
            }

            // MARK: Meal Details

            Section("Meal Details") {
                Picker("Meal", selection: $mealType) {
                    ForEach(mealTypes, id: \.self) { meal in
                        Text(AresL10n.tr(meal)).tag(meal)
                    }
                }

                DatePicker("Date", selection: $date, displayedComponents: .date)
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

            // MARK: Error

            if !errorMessage.isEmpty {
                Section {
                    Text(AresL10n.tr(errorMessage))
                        .foregroundStyle(AresPalette.destructive)
                }
            }

            // MARK: Save

            Section {
                Button {
                    save()
                } label: {
                    HStack {
                        Spacer()
                        Label("Save Meal", systemImage: "checkmark.circle.fill")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(items.isEmpty)
            }
        }
        .navigationTitle("Check Your Meal")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn't Save", isPresented: $showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(AresL10n.tr(errorMessage))
        }
        // Confirms the save; tapping Done closes the whole sheet.
        .alert("Meal Saved", isPresented: $showingSaved) {
            Button("Done") { didSave = true }
        } message: {
            Text(savedSummary)
        }
        .toolbar {
            // Always-visible Save at the top right, as well as the one in the form.
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .fontWeight(.semibold)
                    .disabled(items.isEmpty)
            }

            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { hideKeyboard() }
            }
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

    // MARK: - Save

    private func save() {
        hideKeyboard()
        print("AI FOOD SAVE tapped – \(items.count) item(s)")
        saveStatus = "Save tapped – saving \(items.count) food(s)…"

        guard let user = session.currentUser else {
            print("AI FOOD SAVE stopped: no current user")
            showError("No user is currently logged in.")
            return
        }

        // A food only needs a name; an amount of 0 g is kept as it is.
        let foods = items.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !foods.isEmpty else {
            print("AI FOOD SAVE stopped: every food has an empty name")
            showError("Add at least one food with a name.")
            return
        }

        var savedMeals: [MealEntry] = []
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
            modelContext.insert(meal)
            savedMeals.append(meal)
        }

        do {
            try modelContext.save()

            // Read the meals back from storage to prove they were really saved.
            let userID = user.id
            let check = FetchDescriptor<MealEntry>(predicate: #Predicate { $0.userID == userID })
            let stored = (try? modelContext.fetch(check)) ?? []
            let savedIDs = Set(savedMeals.map(\.id))
            let found = stored.filter { savedIDs.contains($0.id) }.count
            let today = stored.filter { Calendar.current.isDateInToday($0.date) }.count

            print("AI FOOD SAVE done – \(found)/\(savedMeals.count) stored for \(mealType) on \(date); \(today) food(s) logged today")
            saveStatus = "Saved \(found) of \(savedMeals.count) – you now have \(today) food(s) logged today."

            AresMealSync.upload(savedMeals)

            savedSummary = AresL10n.tr("Added to") + " " + AresL10n.tr(mealType) + ": "
                + savedMeals.map(\.foodName).joined(separator: ", ")
            showingSaved = true
        } catch {
            print("AI FOOD SAVE failed:", error)
            showError("Could not save the food: \(error.localizedDescription)")
        }
    }

    /// Shows the message at the top and as an alert, so it can't be missed.
    private func showError(_ message: String) {
        saveStatus = "Not saved: " + AresL10n.tr(message)
        errorMessage = message
        showingError = true
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil
        )
    }
}
