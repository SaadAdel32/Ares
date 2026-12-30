
import SwiftUI
import SwiftData

struct HomeView: View {

    @EnvironmentObject var session: AppSession

    // Sprint 4: weigh-in reminder, read straight from the database every
    // time Home appears (a live query didn't always notice changes made on
    // the Weight Progress screen).
    @Environment(\.modelContext) private var modelContext
    @State private var weighInReminderText: String?

    @Query(
        sort: \MealEntry.date,
        order: .reverse
    )
    private var allMeals: [MealEntry]

    // Sprint 3: real weigh-ins.
    @Query(
        sort: \WeightEntry.date,
        order: .forward
    )
    private var allWeights: [WeightEntry]

    /// Real change over the last 30 days from logged weigh-ins
    /// (nil until there are two weigh-ins in that period).
    private var loggedMonthlyChange: Double? {
        guard let userID = session.currentUser?.id,
              let start = Calendar.current.date(byAdding: .day, value: -30, to: Date())
        else { return nil }

        let recent = allWeights.filter { $0.userID == userID && $0.date >= start }
        guard recent.count >= 2,
              let first = recent.first,
              let last = recent.last
        else { return nil }
        return last.weight - first.weight
    }

    private var todayMeals: [MealEntry] {

        guard let user = session.currentUser else {
            return []
        }

        // Newest first, so it can stop at the first meal from before today.
        guard let today = Calendar.current.dateInterval(of: .day, for: Date()) else { return [] }
        return allMeals
            .prefix { $0.date >= today.start }
            .filter { $0.userID == user.id && $0.date < today.end }
    }

    private var calories: Double {
        todayMeals.reduce(0) {
            $0 + $1.calories
        }
    }

    private var protein: Double {
        todayMeals.reduce(0) {
            $0 + $1.protein
        }
    }

    private var carbs: Double {
        todayMeals.reduce(0) {
            $0 + $1.carbs
        }
    }

    private var fat: Double {
        todayMeals.reduce(0) {
            $0 + $1.fat
        }
    }

    // MARK: - WEIGHT ESTIMATION

    private var currentWeight: Double {
        session.currentUser?.weight ?? 0
    }

    private var userGoal: String {
        session.currentUser?.goal ?? ""
    }

    private var estimatedMonthlyWeightChange: Double {

        let goal = userGoal
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            .lowercased()

        if goal.contains("lose") ||
            goal.contains("loss") {

            let dailyDeficit = 500.0

            return -(dailyDeficit * 30 / 7700)
        }

        if goal.contains("gain") {

            let dailySurplus = 300.0

            return dailySurplus * 30 / 7700
        }

        return 0
    }

    private var estimatedWeightIn30Days: Double {
        currentWeight + estimatedMonthlyWeightChange
    }

    private var currentWeightText: String {
        String(
            format: "%.1f kg",
            currentWeight
        )
    }

    private var estimatedWeightText: String {
        String(
            format: "%.1f kg",
            estimatedWeightIn30Days
        )
    }

    private var weightChangeText: String {

        if estimatedMonthlyWeightChange < 0 {
            return String(
                format: "↓ %.1f kg",
                abs(estimatedMonthlyWeightChange)
            )
        }

        if estimatedMonthlyWeightChange > 0 {
            return String(
                format: "↑ %.1f kg",
                estimatedMonthlyWeightChange
            )
        }

        return "No estimated change"
    }

    // MARK: - BODY

    var body: some View {

        NavigationStack {

            ScrollView {

                VStack(
                    alignment: .leading,
                    spacing: 20
                ) {

                    welcomeSection

                    // Sprint 3: my profile, followers and following.
                    AresHomeProfileCard()

                    // Sprint 4: members to follow.
                    AresSuggestedPeopleRow()

                    caloriesCard

                    macrosSection

                    // Sprint 2 (Tariq): today's activity from Apple Health,
                    // next to the calories eaten from Meals.
                    AresHealthHomeCard(caloriesEaten: calories)

                    // Sprint 4: shown when the last weigh-in is a week old.
                    if let weighInReminderText {
                        weighInReminderCard(weighInReminderText)
                    }

                    weightProgressCard

                    coachHomeCard

                    mealsSection
                }
                .padding()
            }
            .navigationTitle("Home")
            .aresPeopleSearch()
            .aresGlobalNavigationControls()
            .onAppear { refreshWeighInReminder() }
            .onReceive(NotificationCenter.default.publisher(for: .aresWeightsChanged)) { _ in
                refreshWeighInReminder()
            }
        }
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
    }

    // MARK: - Sprint 4: weigh-in reminder

    /// Works out the reminder text (nil = no reminder needed).
    private func refreshWeighInReminder() {
        guard let userID = session.currentUser?.id else {
            weighInReminderText = nil
            return
        }

        let descriptor = FetchDescriptor<WeightEntry>(
            predicate: #Predicate { $0.userID == userID }
        )
        let mine = (try? modelContext.fetch(descriptor)) ?? []

        guard let days = AresWeighInReminder.daysSinceLastWeighIn(mine) else {
            weighInReminderText = AresL10n.tr("Log your first weigh-in to start tracking your progress.")
            return
        }
        weighInReminderText = days >= AresWeighInReminder.reminderAfterDays
            ? String(format: AresL10n.tr("Your last weigh-in was %d days ago."), days)
            : nil
    }

    private func weighInReminderCard(_ text: String) -> some View {
        HStack(spacing: 14) {

            Image(systemName: "scalemass.fill")
                .font(.title2)
                .foregroundStyle(AresPalette.accent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(AresPalette.accent.opacity(0.15)))

            VStack(alignment: .leading, spacing: 4) {
                Text("Time to weigh in")
                    .font(.headline)
                Text(text)
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }

            Spacer()

            NavigationLink {
                WeightProgressView(openLogSheetOnAppear: true)
                    .environmentObject(session)
            } label: {
                Text("Log")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(AresPalette.accent))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 20).fill(AresPalette.card))
    }

    private var coachHomeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Your AI Workout", systemImage: "figure.strengthtraining.traditional")
                .font(.headline)
            if let plan = CoachStore.shared.active {
                Text(plan.title).font(.title3.bold())
                Text("\(plan.days.count) training days").foregroundStyle(AresPalette.secondaryLabel)
                NavigationLink("View active plan") {
                    CoachPlanView(plan: plan)
                }
            } else {
                Text("Create a workout in the AI Coach tab.")
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AresPalette.card))
    }

    // MARK: - WELCOME

    private var welcomeSection: some View {

        VStack(
            alignment: .leading,
            spacing: 6
        ) {

            Text("Welcome back")
                .font(.subheadline)
                .foregroundStyle(AresPalette.secondaryLabel)

            Text(
                session.currentUser?.name ?? "User"
            )
            .font(.largeTitle)
            .fontWeight(.bold)
        }
    }

    // MARK: - CALORIES

    private var caloriesCard: some View {

        let target =
            session.currentUser?.dailyCalories ?? 0

        let progress =
            target > 0
            ? min(calories / target, 1)
            : 0

        let remaining =
            max(target - calories, 0)

        return VStack(
            alignment: .leading,
            spacing: 14
        ) {

            HStack {

                VStack(
                    alignment: .leading,
                    spacing: 4
                ) {

                    Text("Calories")
                        .font(.headline)

                    Text(
                        "\(Int(calories)) / \(Int(target)) kcal"
                    )
                    .font(.title)
                    .fontWeight(.bold)
                }

                Spacer()

                Image(
                    systemName: "flame.fill"
                )
                .font(.title)
            }

            ProgressView(
                value: progress
            )

            Text(
                "\(Int(remaining)) kcal remaining"
            )
            .font(.caption)
            .foregroundStyle(AresPalette.secondaryLabel)
        }
        .padding()
        .background(
            RoundedRectangle(
                cornerRadius: 20
            )
            .fill(
                Color(
                    .secondarySystemBackground
                )
            )
        )
    }

    // MARK: - MACROS

    private var macrosSection: some View {

        VStack(
            alignment: .leading,
            spacing: 12
        ) {

            Text("Today's Macros")
                .font(.headline)

            HStack(spacing: 12) {

                macroCard(
                    title: "Protein",
                    current: protein,
                    target:
                        session.currentUser?.proteinTarget ?? 0
                )

                macroCard(
                    title: "Carbs",
                    current: carbs,
                    target:
                        session.currentUser?.carbsTarget ?? 0
                )

                macroCard(
                    title: "Fat",
                    current: fat,
                    target:
                        session.currentUser?.fatTarget ?? 0
                )
            }
        }
    }

    private func macroCard(
        title: String,
        current: Double,
        target: Double
    ) -> some View {

        let progress =
            target > 0
            ? min(current / target, 1)
            : 0

        return VStack(
            alignment: .leading,
            spacing: 7
        ) {

            Text(AresL10n.tr(title))
                .font(.caption)
                .foregroundStyle(AresPalette.secondaryLabel)

            Text(
                "\(Int(current))g"
            )
            .font(.title3)
            .fontWeight(.bold)

            Text(
                "/ \(Int(target))g"
            )
            .font(.caption2)
            .foregroundStyle(AresPalette.secondaryLabel)

            ProgressView(
                value: progress
            )
        }
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
        .padding()
        .background(
            RoundedRectangle(
                cornerRadius: 14
            )
            .fill(
                Color(
                    .secondarySystemBackground
                )
            )
        )
    }

    // MARK: - WEIGHT PROGRESS

    private var weightProgressCard: some View {

        VStack(
            alignment: .leading,
            spacing: 16
        ) {

            HStack {

                VStack(
                    alignment: .leading,
                    spacing: 5
                ) {

                    Text("Weight Progress")
                        .font(.headline)

                    Text(
                        "Estimated weight over the next 30 days"
                    )
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
                }

                Spacer()

                Image(
                    systemName: "figure.stand"
                )
                .font(.title2)
            }

            HStack {

                VStack(
                    alignment: .leading,
                    spacing: 5
                ) {

                    Text("Current Weight")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)

                    Text(currentWeightText)
                        .font(.title3)
                        .fontWeight(.bold)
                }

                Spacer()

                Image(
                    systemName: "arrow.right"
                )
                .foregroundStyle(AresPalette.secondaryLabel)

                Spacer()

                VStack(
                    alignment: .trailing,
                    spacing: 5
                ) {

                    Text("In 30 Days")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)

                    Text(estimatedWeightText)
                        .font(.title3)
                        .fontWeight(.bold)
                }
            }

            Divider()

            HStack {

                Text("30-Day Change")
                    .font(.subheadline)

                Spacer()

                Text(weightChangeText)
                    .fontWeight(.bold)
                    .foregroundStyle(
                        estimatedMonthlyWeightChange < 0
                        ? AresPalette.accent
                        : estimatedMonthlyWeightChange > 0
                        ? AresPalette.success
                        : AresPalette.secondaryLabel
                    )
            }

            HStack {

                Text(
                    userGoal.isEmpty
                    ? "Goal: Maintain"
                    : "Goal: \(userGoal)"
                )
                .font(.caption2)
                .foregroundStyle(AresPalette.secondaryLabel)

                Spacer()

                Text("30 days")
                    .font(.caption2)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }

            Text(
                "This is an estimate based on your nutrition goal. Actual weight changes can vary."
            )
            .font(.caption2)
            .foregroundStyle(AresPalette.secondaryLabel)

            // MARK: Sprint 3 – real logged progress

            if let loggedMonthlyChange {

                Divider()

                HStack {

                    Text("Logged (last 30 days)")
                        .font(.subheadline)

                    Spacer()

                    Text(String(format: "%+.1f kg", loggedMonthlyChange))
                        .fontWeight(.bold)
                }
            }

            NavigationLink {
                WeightProgressView()
                    .environmentObject(session)
            } label: {
                HStack {
                    Label("Log Weight & See Progress", systemImage: "chart.xyaxis.line")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                .padding(.top, 4)
            }
            .buttonStyle(.plain)
            .foregroundStyle(AresPalette.accent)
        }
        .padding()
        .background(
            RoundedRectangle(
                cornerRadius: 20
            )
            .fill(
                Color(
                    .secondarySystemBackground
                )
            )
        )
    }

    // MARK: - TODAY'S MEALS

    private var mealsSection: some View {

        VStack(
            alignment: .leading,
            spacing: 12
        ) {

            HStack {

                Text("Today's Meals")
                    .font(.headline)

                Spacer()

                // Sprint 2: browse past days.
                NavigationLink {
                    ActivityHistoryView()
                        .environmentObject(session)
                } label: {
                    Label("History", systemImage: "calendar")
                        .font(.subheadline)
                }
            }

            if todayMeals.isEmpty {

                Text("No food added yet.")
                    .foregroundStyle(AresPalette.secondaryLabel)

            } else {

                ForEach(todayMeals) { meal in

                    HStack {

                        VStack(
                            alignment: .leading,
                            spacing: 4
                        ) {

                            Text(meal.foodName)
                                .fontWeight(.medium)

                            Text(AresL10n.tr(meal.mealType))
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
                        .fontWeight(.semibold)
                    }
                    .padding()
                    .background(
                        RoundedRectangle(
                            cornerRadius: 12
                        )
                        .fill(
                            Color(
                                .secondarySystemBackground
                            )
                        )
                    )
                }
            }
        }
    }
}
