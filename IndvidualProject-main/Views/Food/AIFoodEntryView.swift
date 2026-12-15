import SwiftUI

/// Sprint 2 – Saad: AI text food entry. The member describes a meal in their
/// own words, the AI estimates the calories and macros of each food, and the
/// member checks the result on the review screen before it is saved.
struct AIFoodEntryView: View {

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var session: AppSession

    @State private var mealType = AIFoodEntryView.suggestedMealType()
    @State private var date = Date()
    @State private var mealDescription = ""

    @State private var isEstimating = false
    @State private var errorMessage = ""

    @State private var items: [AIFoodItem] = []
    @State private var showingReview = false
    @State private var didSave = false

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
                            .frame(minHeight: 130)
                            .scrollContentBackground(.hidden)
                    }
                } header: {
                    Text("Describe Your Meal")
                } footer: {
                    Text("Add amounts when you know them (grams, cups, pieces). The more detail you give, the better the estimate.")
                }

                if !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(AresPalette.destructive)
                    }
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
                                Label("Estimate with AI", systemImage: "sparkles")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(!canEstimate)
                    .aresProLocked("AI food scan")
                }
            }
            .navigationTitle("Describe Your Meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: didSave) { _, saved in
                if saved { dismiss() }
            }
            .navigationDestination(isPresented: $showingReview) {
                AIFoodReviewView(
                    items: $items,
                    mealType: $mealType,
                    date: $date,
                    didSave: $didSave
                )
                .environmentObject(session)
            }
        }
        .tint(AresPalette.accent)
    }

    private func estimate() {
        let text = mealDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            errorMessage = AresL10n.tr("Describe what you ate first.")
            return
        }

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
                showingReview = true
            } catch {
                isEstimating = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
