import SwiftUI
import SwiftData

/// Sprint 2/3 – Saad: AI text food entry. The member describes a meal in their
/// own words, the AI estimates the calories and macros of each food, and the
/// member checks the result on this same screen before saving it.
struct AIFoodEntryView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var session: AppSession

    @State private var mealType = AIFoodEntryView.suggestedMealType()
    @State private var date = Date()
    @State private var mealDescription = ""

    @State private var isEstimating = false
    @State private var isSaving = false
    @State private var errorMessage = ""

    @State private var items: [AIFoodItem] = []

    static let mealTypes = ["Breakfast", "Lunch", "Dinner", "Snack"]

    /// Picks the meal that fits the time of day, so it's usually right already.
    static func suggestedMealType(at date: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 4..<11: return "Breakfast"
        case 11..<16: return "Lunch"
        case 16..<22: return "Dinner"
        default: return "Snack"
        }
    }

    private var canEstimate: Bool {
        !mealDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isEstimating
    }

    var body: some View {

        NavigationStack {

            Form {

                Section("Meal Details") {
                    Picker("Meal", selection: $mealType) {
                        ForEach(Self.mealTypes, id: \.self) { meal in
                            Text(AresL10n.tr(meal)).tag(meal)
                        }
                    }

                    DatePicker("Date", selection: $date, displayedComponents: .date)
                }

                Section {
                    ZStack(alignment: .topLeading) {
                        if mealDescription.isEmpty {
                            Text("e.g. 2 boiled eggs, 1 slice of brown toast with butter and a glass of orange juice")
                                .foregroundStyle(AresPalette.tertiaryLabel)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }

                        TextEditor(text: $mealDescription)
                            .frame(minHeight: 110)
                            .scrollContentBackground(.hidden)
                    }
                } header: {
                    Text("Describe Your Meal")
                } footer: {
                    Text("Add amounts when you know them (grams, cups, pieces). The more detail you give, the better the estimate.")
                }

                Section {
                    Button {
                        estimate()
                    } label: {
                        HStack {
                            Spacer()
                            if isEstimating {
                                ProgressView()
                                Text("Estimating…")
                                    .padding(.leading, 6)
                            } else {
                                Label(items.isEmpty ? "Estimate with AI" : "Estimate Again",
                                      systemImage: "sparkles")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(!canEstimate)
                    .aresProLocked("AI food scan")
                }

                // MARK: Review (appears after the estimate)

                if !items.isEmpty {
                    AIFoodItemsEditor(items: $items)
                }

                if !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(AresPalette.destructive)
                    }
                }

                if !items.isEmpty {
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
                        .disabled(isSaving)
                    }
                }
            }
            .navigationTitle("Describe Your Meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }

                if !items.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save() }
                            .fontWeight(.semibold)
                            .disabled(isSaving)
                    }
                }

                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { aresHideKeyboard() }
                }
            }
        }
        .tint(AresPalette.accent)
    }

    // MARK: - AI

    private func estimate() {
        let text = mealDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            errorMessage = AresL10n.tr("Describe what you ate first.")
            return
        }

        aresHideKeyboard()
        errorMessage = ""
        isEstimating = true

        Task {
            do {
                let result = try await AIFoodService.estimate(description: text)
                isEstimating = false

                guard !result.isEmpty else {
                    errorMessage = AresL10n.tr("The AI couldn't find any food in that description. Try naming the foods and amounts.")
                    return
                }
                items = result
            } catch {
                isEstimating = false
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Save

    private func save() {
        aresHideKeyboard()
        isSaving = true
        errorMessage = ""

        Task {
            // Give the number fields a moment to commit the last edit.
            try? await Task.sleep(for: .milliseconds(200))

            do {
                try AIFoodSaver.save(
                    items,
                    mealType: mealType,
                    date: date,
                    user: session.currentUser,
                    in: modelContext
                )
                isSaving = false
                dismiss()
            } catch {
                isSaving = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
