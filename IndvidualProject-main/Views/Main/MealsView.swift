import SwiftUI
import SwiftData

struct MealsView: View {

    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject var session: AppSession

    @Query private var meals: [MealEntry]

    @State private var showingManualFood = false
    @State private var showingCalorieFinder = false

    // Sprint 2 – AI food entry
    @State private var showingAIText = false
    @State private var showingAIPhoto = false

    // Sprint 3 – today's meals read straight from the database, reloaded
    // whenever a food screen closes, so a newly saved meal always shows.
    @State private var loadedMeals: [MealEntry] = []
    @State private var savedBanner = ""

    private let mealTypes = [
        "Breakfast",
        "Lunch",
        "Dinner",
        "Snack"
    ]

    // MARK: - Current User Meals

    private var currentUserMeals: [MealEntry] {

        guard let userID = session.currentUser?.id else {
            return []
        }

        return loadedMeals
            .filter { $0.userID == userID }
            .filter {
                Calendar.current.isDateInToday($0.date)
            }
            .sorted {
                $0.date < $1.date
            }
    }

    /// Sprint 3: fetches today's meals of the signed-in member from SwiftData.
    private func reloadMeals() {

        guard let userID = session.currentUser?.id else {
            loadedMeals = []
            return
        }

        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? Date()

        let descriptor = FetchDescriptor<MealEntry>(
            predicate: #Predicate {
                $0.userID == userID && $0.date >= start && $0.date < end
            },
            sortBy: [SortDescriptor(\.date)]
        )

        loadedMeals = (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Nutrition Totals

    private var totalCalories: Double {
        currentUserMeals.reduce(0) {
            $0 + $1.calories
        }
    }

    private var totalProtein: Double {
        currentUserMeals.reduce(0) {
            $0 + $1.protein
        }
    }

    private var totalCarbs: Double {
        currentUserMeals.reduce(0) {
            $0 + $1.carbs
        }
    }

    private var totalFat: Double {
        currentUserMeals.reduce(0) {
            $0 + $1.fat
        }
    }

    // MARK: - Body

    var body: some View {

        NavigationStack {

            ScrollView {

                VStack(spacing: 20) {

                    summaryCard

                    addFoodSection

                    ForEach(
                        mealTypes,
                        id: \.self
                    ) { mealType in

                        mealSection(
                            title: mealType,
                            icon: mealIcon(
                                for: mealType
                            )
                        )
                    }

                    if currentUserMeals.isEmpty {
                        emptyState
                    }
                }
                .padding()
            }
            .navigationTitle("Meals")
            .navigationBarTitleDisplayMode(.large)

            // MARK: - Add Food

            .sheet(
                isPresented: $showingManualFood,
                onDismiss: reloadMeals
            ) {

                ManualFoodView()
                    .environmentObject(session)
            }

            // MARK: - Calorie Finder

            .sheet(
                isPresented: $showingCalorieFinder,
                onDismiss: reloadMeals
            ) {

                CalorieFoodRecommendationView()
                    .environmentObject(session)
            }

            // MARK: - AI Food Entry (Sprint 2)

            .sheet(
                isPresented: $showingAIText,
                onDismiss: reloadMeals
            ) {

                AIFoodEntryView()
                    .environmentObject(session)
            }

            .sheet(
                isPresented: $showingAIPhoto,
                onDismiss: reloadMeals
            ) {

                AIPhotoFoodView()
                    .environmentObject(session)
            }

            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        ActivityHistoryView()
                            .environmentObject(session)
                    } label: {
                        Label("History", systemImage: "calendar")
                    }
                }
            }
            .aresGlobalNavigationControls()

            // MARK: - Sprint 3: keep the list in step with the database

            .onAppear { reloadMeals() }
            .onChange(of: meals.count) { _, _ in reloadMeals() }
            .onReceive(NotificationCenter.default.publisher(for: .aresMealsSaved)) { note in
                reloadMeals()
                let count = note.userInfo?["count"] as? Int ?? 0
                let type = note.userInfo?["mealType"] as? String ?? ""
                savedBanner = String(
                    format: AresL10n.tr("Saved %d food(s) to %@ · %d logged today"),
                    count, AresL10n.tr(type), currentUserMeals.count
                )
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    savedBanner = ""
                }
            }
            .overlay(alignment: .top) {
                if !savedBanner.isEmpty {
                    Label(savedBanner, systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(AresPalette.card))
                        .shadow(radius: 6)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.default, value: savedBanner)
        }
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
    }

    // MARK: - Daily Summary

    private var summaryCard: some View {

        VStack(spacing: 18) {

            HStack {

                VStack(
                    alignment: .leading,
                    spacing: 5
                ) {

                    Text("Today's Nutrition")
                        .font(.headline)

                    Text("Your meals for today")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }

                Spacer()

                Image(
                    systemName: "chart.bar.fill"
                )
                .font(.title2)
                .foregroundStyle(AresPalette.accent)
            }

            HStack(spacing: 10) {

                nutritionCard(
                    title: "Calories",
                    value: "\(Int(totalCalories))",
                    unit: "kcal",
                    icon: "flame.fill"
                )

                nutritionCard(
                    title: "Protein",
                    value: "\(Int(totalProtein))",
                    unit: "g",
                    icon: "figure.strengthtraining.traditional"
                )
            }

            HStack(spacing: 10) {

                nutritionCard(
                    title: "Carbs",
                    value: "\(Int(totalCarbs))",
                    unit: "g",
                    icon: "leaf.fill"
                )

                nutritionCard(
                    title: "Fat",
                    value: "\(Int(totalFat))",
                    unit: "g",
                    icon: "drop.fill"
                )
            }
        }
        .padding()
        .background(
            RoundedRectangle(
                cornerRadius: 22
            )
            .fill(
                Color(
                    .secondarySystemBackground
                )
            )
        )
    }

    // MARK: - Nutrition Card

    private func nutritionCard(
        title: String,
        value: String,
        unit: String,
        icon: String
    ) -> some View {

        VStack(spacing: 8) {

            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(AresPalette.accent)

            Text(AresL10n.tr(title))
                .font(.caption)
                .foregroundStyle(AresPalette.secondaryLabel)

            HStack(
                alignment: .firstTextBaseline,
                spacing: 3
            ) {

                Text(value)
                    .font(.title3)
                    .fontWeight(.bold)

                Text(AresL10n.tr(unit))
                    .font(.caption2)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(
                cornerRadius: 16
            )
            .fill(
                Color(
                    .systemBackground
                )
            )
        )
    }

    // MARK: - Add Food Section

    private var addFoodSection: some View {

        VStack(
            alignment: .leading,
            spacing: 14
        ) {

            Text("Add Food")
                .font(.title3)
                .fontWeight(.bold)

            Text(
                "Choose how you want to add your food."
            )
            .font(.caption)
            .foregroundStyle(AresPalette.secondaryLabel)

            // MARK: Choose Food

            Button {

                showingManualFood = true

            } label: {

                HStack(spacing: 12) {

                    Image(
                        systemName: "fork.knife"
                    )
                    .font(.title3)
                    .frame(width: 30)

                    VStack(
                        alignment: .leading,
                        spacing: 3
                    ) {

                        Text("Choose Food")
                            .fontWeight(.semibold)

                        Text(
                            "Search foods online (USDA FoodData Central)"
                        )
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                    }

                    Spacer()

                    Image(
                        systemName: "chevron.right"
                    )
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
                }
                .padding()
                .frame(
                    maxWidth: .infinity
                )
                .background(
                    RoundedRectangle(
                        cornerRadius: 16
                    )
                    .fill(
                        Color(
                            .secondarySystemBackground
                        )
                    )
                )
            }
            .buttonStyle(.plain)

            // MARK: Calorie Finder

            Button {

                showingCalorieFinder = true

            } label: {

                HStack {

                    Image(
                        systemName: "target"
                    )
                    .font(.title3)

                    VStack(
                        alignment: .leading,
                        spacing: 3
                    ) {

                        Text(
                            "Find Food by Calories"
                        )
                        .fontWeight(.semibold)

                        Text(
                            "Enter a calorie budget and get suggestions"
                        )
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                    }

                    Spacer()

                    Image(
                        systemName: "chevron.right"
                    )
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
                }
                .padding()
                .frame(
                    maxWidth: .infinity
                )
                .background(
                    RoundedRectangle(
                        cornerRadius: 16
                    )
                    .fill(
                        Color(
                            .secondarySystemBackground
                        )
                    )
                )
            }
            .buttonStyle(.plain)

            // MARK: AI Text Entry (Sprint 2)

            aiOptionButton(
                title: "Describe Your Meal",
                subtitle: "Type what you ate and AI estimates the calories and macros",
                icon: "text.bubble.fill"
            ) {
                showingAIText = true
            }

            // MARK: AI Photo Recognition (Sprint 2)

            aiOptionButton(
                title: "Scan a Food Photo",
                subtitle: "Take a photo and AI recognises the food",
                icon: "camera.viewfinder"
            ) {
                showingAIPhoto = true
            }
        }
    }

    // MARK: - AI Option Button

    private func aiOptionButton(
        title: String,
        subtitle: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {

        Button(action: action) {

            HStack(spacing: 12) {

                Image(systemName: icon)
                    .font(.title3)
                    .frame(width: 30)

                VStack(
                    alignment: .leading,
                    spacing: 3
                ) {

                    HStack(spacing: 6) {

                        Text(AresL10n.tr(title))
                            .fontWeight(.semibold)

                        Text("AI")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(AresPalette.accent.opacity(0.15)))
                            .foregroundStyle(AresPalette.accent)
                    }

                    Text(AresL10n.tr(subtitle))
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            .padding()
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color(.secondarySystemBackground))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Meal Section

    private func mealSection(
        title: String,
        icon: String
    ) -> some View {

        let mealItems =
            currentUserMeals.filter {
                $0.mealType == title
            }

        return VStack(
            alignment: .leading,
            spacing: 12
        ) {

            HStack {

                Image(systemName: icon)
                    .foregroundStyle(AresPalette.accent)

                Text(AresL10n.tr(title))
                    .font(.title3)
                    .fontWeight(.bold)

                Spacer()

                let calories = mealItems.reduce(0) {
                    $0 + $1.calories
                }

                Text(
                    "\(Int(calories)) kcal"
                )
                .font(.caption)
                .foregroundStyle(AresPalette.secondaryLabel)
            }

            if mealItems.isEmpty {

                HStack {

                    Text("No food added")
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.secondaryLabel)

                    Spacer()
                }
                .padding()
                .background(
                    RoundedRectangle(
                        cornerRadius: 16
                    )
                    .fill(
                        Color(
                            .secondarySystemBackground
                        )
                    )
                )

            } else {

                VStack(spacing: 8) {

                    ForEach(mealItems) { meal in

                        mealRow(meal)
                    }
                }
            }
        }
    }

    // MARK: - Meal Row

    private func mealRow(
        _ meal: MealEntry
    ) -> some View {

        HStack(spacing: 12) {

            Image(
                systemName:
                    "fork.knife.circle.fill"
            )
            .font(.title2)
            .foregroundStyle(AresPalette.accent)

            VStack(
                alignment: .leading,
                spacing: 4
            ) {

                Text(meal.foodName)
                    .fontWeight(.semibold)

                Text(
                    "\(Int(meal.quantity)) g"
                )
                .font(.caption)
                .foregroundStyle(AresPalette.secondaryLabel)

                HStack(spacing: 10) {

                    Text(
                        "P \(Int(meal.protein))g"
                    )

                    Text(
                        "C \(Int(meal.carbs))g"
                    )

                    Text(
                        "F \(Int(meal.fat))g"
                    )
                }
                .font(.caption2)
                .foregroundStyle(AresPalette.secondaryLabel)
            }

            Spacer()

            VStack(
                alignment: .trailing,
                spacing: 3
            ) {

                Text(
                    "\(Int(meal.calories))"
                )
                .fontWeight(.bold)

                Text("kcal")
                    .font(.caption2)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        }
        .padding()
        .background(
            RoundedRectangle(
                cornerRadius: 16
            )
            .fill(
                Color(
                    .secondarySystemBackground
                )
            )
        )
        .contextMenu {

            Button(
                role: .destructive
            ) {

                deleteMeal(meal)

            } label: {

                Label(
                    "Delete",
                    systemImage: "trash"
                )
            }
        }
        .swipeActions {

            Button(
                role: .destructive
            ) {

                deleteMeal(meal)

            } label: {

                Label(
                    "Delete",
                    systemImage: "trash"
                )
            }
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {

        VStack(spacing: 12) {

            Image(
                systemName:
                    "fork.knife.circle"
            )
            .font(
                .system(size: 50)
            )
            .foregroundStyle(AresPalette.secondaryLabel)

            Text("No meals yet")
                .font(.headline)

            Text(
                "Add your first meal to start tracking today's nutrition."
            )
            .font(.subheadline)
            .foregroundStyle(AresPalette.secondaryLabel)
            .multilineTextAlignment(.center)
        }
        .frame(
            maxWidth: .infinity
        )
        .padding(.vertical, 30)
    }

    // MARK: - Delete Meal

    private func deleteMeal(
        _ meal: MealEntry
    ) {

        // Sprint 2: remove it from Firestore too (before the local delete).
        AresMealSync.delete(meal)

        modelContext.delete(meal)

        do {

            try modelContext.save()
            reloadMeals()

        } catch {

            print(
                "Failed to delete meal: \(error)"
            )
        }
    }

    // MARK: - Meal Icons

    private func mealIcon(
        for mealType: String
    ) -> String {

        switch mealType {

        case "Breakfast":
            return "sunrise.fill"

        case "Lunch":
            return "sun.max.fill"

        case "Dinner":
            return "moon.stars.fill"

        case "Snack":
            return "takeoutbag.and.cup.and.straw.fill"

        default:
            return "fork.knife"
        }
    }
}
