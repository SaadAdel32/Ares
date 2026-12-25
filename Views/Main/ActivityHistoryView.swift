import SwiftUI
import SwiftData
import Charts

/// Sprint 2 – Saad: Activity History. Lets the member move back through past
/// days and see what they ate, and how the day compared with their calorie
/// and macro targets.
struct ActivityHistoryView: View {

    @EnvironmentObject var session: AppSession

    @Query(sort: \MealEntry.date, order: .reverse)
    private var allMeals: [MealEntry]

    @State private var selectedDay = Calendar.current.startOfDay(for: Date())
    @State private var chartSelection: Date?

    private let mealTypes = ["Breakfast", "Lunch", "Dinner", "Snack"]
    private var calendar: Calendar { Calendar.current }

    // MARK: - Data

    private var userMeals: [MealEntry] {
        guard let userID = session.currentUser?.id else { return [] }
        return allMeals.filter { $0.userID == userID }
    }

    private var dayMeals: [MealEntry] {
        userMeals
            .filter { calendar.isDate($0.date, inSameDayAs: selectedDay) }
            .sorted { $0.date < $1.date }
    }

    private var dayCalories: Double { dayMeals.reduce(0) { $0 + $1.calories } }
    private var dayProtein: Double { dayMeals.reduce(0) { $0 + $1.protein } }
    private var dayCarbs: Double { dayMeals.reduce(0) { $0 + $1.carbs } }
    private var dayFat: Double { dayMeals.reduce(0) { $0 + $1.fat } }

    private var calorieTarget: Double { session.currentUser?.dailyCalories ?? 0 }

    private var isToday: Bool { calendar.isDateInToday(selectedDay) }

    /// Calories per day for the 7 days ending on the selected day.
    private var week: [DayTotal] {
        (0..<7).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: selectedDay) else { return nil }
            let calories = userMeals
                .filter { calendar.isDate($0.date, inSameDayAs: day) }
                .reduce(0) { $0 + $1.calories }
            return DayTotal(day: calendar.startOfDay(for: day), calories: calories, foods: 0)
        }
    }

    /// Every day that has food logged, newest first (last 60 days shown).
    private var loggedDays: [DayTotal] {
        let grouped = Dictionary(grouping: userMeals) { calendar.startOfDay(for: $0.date) }
        return grouped
            .map { day, meals in
                DayTotal(day: day, calories: meals.reduce(0) { $0 + $1.calories }, foods: meals.count)
            }
            .sorted { $0.day > $1.day }
            .prefix(60)
            .map { $0 }
    }

    // MARK: - Body

    var body: some View {

        ScrollView {

            VStack(alignment: .leading, spacing: 20) {

                dayPicker

                summaryCard

                weeklyAveragesCard

                weekChart

                mealsCard

                loggedDaysCard
            }
            .padding()
        }
        .background(AresPalette.background.ignoresSafeArea())
        .navigationTitle("Nutrition History")
        .navigationBarTitleDisplayMode(.inline)
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .onChange(of: chartSelection) { _, newValue in
            if let newValue {
                selectedDay = calendar.startOfDay(for: newValue)
            }
        }
    }

    // MARK: - Day Picker

    private var dayPicker: some View {

        HStack {

            Button {
                moveDay(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(AresPalette.card))
            }

            Spacer()

            VStack(spacing: 4) {
                Text(dayTitle)
                    .font(.headline)

                DatePicker(
                    "Day",
                    selection: Binding(
                        get: { selectedDay },
                        set: { selectedDay = calendar.startOfDay(for: $0) }
                    ),
                    in: ...Date(),
                    displayedComponents: .date
                )
                .labelsHidden()
            }

            Spacer()

            Button {
                moveDay(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.headline)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(AresPalette.card))
            }
            .disabled(isToday)
            .opacity(isToday ? 0.4 : 1)
        }
    }

    private var dayTitle: String {
        if calendar.isDateInToday(selectedDay) { return AresL10n.tr("Today") }
        if calendar.isDateInYesterday(selectedDay) { return AresL10n.tr("Yesterday") }
        return selectedDay.formatted(.dateTime.weekday(.wide))
    }

    private func moveDay(by days: Int) {
        guard let next = calendar.date(byAdding: .day, value: days, to: selectedDay) else { return }
        let day = calendar.startOfDay(for: next)
        guard day <= calendar.startOfDay(for: Date()) else { return }
        selectedDay = day
    }

    // MARK: - Summary

    private var summaryCard: some View {

        let progress = calorieTarget > 0 ? min(dayCalories / calorieTarget, 1) : 0
        let difference = calorieTarget - dayCalories
        let isOver = calorieTarget > 0 && difference < 0

        return VStack(alignment: .leading, spacing: 14) {

            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Calories")
                        .font(.headline)
                    Text("\(Int(dayCalories)) / \(Int(calorieTarget)) kcal")
                        .font(.title2)
                        .fontWeight(.bold)
                }
                Spacer()
                Image(systemName: "flame.fill")
                    .font(.title2)
                    .foregroundStyle(isOver ? AresPalette.warning : AresPalette.accent)
            }

            ProgressView(value: progress)
                .tint(isOver ? AresPalette.warning : AresPalette.accent)

            Text(
                calorieTarget <= 0
                    ? AresL10n.tr("Set up your profile to see your daily target.")
                    : isOver
                        ? "\(Int(-difference)) " + AresL10n.tr("kcal over target")
                        : "\(Int(difference)) " + AresL10n.tr("kcal under target")
            )
            .font(.caption)
            .foregroundStyle(isOver ? AresPalette.warning : AresPalette.secondaryLabel)

            Divider()

            macroRow("Protein", value: dayProtein, target: session.currentUser?.proteinTarget ?? 0)
            macroRow("Carbs", value: dayCarbs, target: session.currentUser?.carbsTarget ?? 0)
            macroRow("Fat", value: dayFat, target: session.currentUser?.fatTarget ?? 0)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 20).fill(AresPalette.card))
    }

    private func macroRow(_ title: String, value: Double, target: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(AresL10n.tr(title))
                    .font(.subheadline)
                Spacer()
                Text("\(Int(value)) / \(Int(target)) g")
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            ProgressView(value: target > 0 ? min(value / target, 1) : 0)
        }
    }

    // MARK: - Sprint 4: weekly averages

    /// Meals of the 7 days ending on the selected day.
    private var weekMeals: [MealEntry] {
        guard let start = calendar.date(byAdding: .day, value: -6, to: selectedDay),
              let end = calendar.date(byAdding: .day, value: 1, to: selectedDay)
        else { return [] }
        return userMeals.filter { $0.date >= start && $0.date < end }
    }

    /// Days in that week with at least one food logged.
    private var weekLoggedDays: [Date: [MealEntry]] {
        Dictionary(grouping: weekMeals) { calendar.startOfDay(for: $0.date) }
    }

    /// Average per logged day (days with nothing logged are left out, so a
    /// missed day doesn't pull the average down).
    private func weekAverage(_ value: (MealEntry) -> Double) -> Double {
        let days = weekLoggedDays.count
        guard days > 0 else { return 0 }
        return weekMeals.reduce(0) { $0 + value($1) } / Double(days)
    }

    /// Logged days whose calories were within 10% of the target.
    private var weekDaysOnTarget: Int {
        guard calorieTarget > 0 else { return 0 }
        return weekLoggedDays.values.filter { meals in
            let total = meals.reduce(0) { $0 + $1.calories }
            return abs(total - calorieTarget) / calorieTarget <= 0.10
        }.count
    }

    private var weeklyAveragesCard: some View {

        VStack(alignment: .leading, spacing: 14) {

            HStack {
                Text("Weekly Averages")
                    .font(.headline)
                Spacer()
                Text(weekRangeText)
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }

            if weekLoggedDays.isEmpty {
                Text("No food logged in these 7 days.")
                    .foregroundStyle(AresPalette.secondaryLabel)
            } else {
                HStack(spacing: 8) {
                    averageTile("Calories", value: weekAverage { $0.calories },
                                target: calorieTarget, unit: "kcal")
                    averageTile("Protein", value: weekAverage { $0.protein },
                                target: session.currentUser?.proteinTarget ?? 0, unit: "g")
                    averageTile("Carbs", value: weekAverage { $0.carbs },
                                target: session.currentUser?.carbsTarget ?? 0, unit: "g")
                    averageTile("Fat", value: weekAverage { $0.fat },
                                target: session.currentUser?.fatTarget ?? 0, unit: "g")
                }

                Divider()

                HStack {
                    Label("\(weekLoggedDays.count) / 7 " + AresL10n.tr("days logged"),
                          systemImage: "calendar")
                    Spacer()
                    Label("\(weekDaysOnTarget) " + AresL10n.tr("on target"),
                          systemImage: "checkmark.seal")
                        .foregroundStyle(weekDaysOnTarget > 0 ? AresPalette.success : AresPalette.secondaryLabel)
                }
                .font(.subheadline)

                Text("Averages are per logged day. On target means within 10% of your calorie target.")
                    .font(.caption2)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 20).fill(AresPalette.card))
    }

    private var weekRangeText: String {
        guard let start = calendar.date(byAdding: .day, value: -6, to: selectedDay) else { return "" }
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return start.formatted(style) + " – " + selectedDay.formatted(style)
    }

    private func averageTile(_ title: String, value: Double, target: Double, unit: String) -> some View {
        VStack(spacing: 4) {
            Text(AresL10n.tr(title))
                .font(.caption2)
                .foregroundStyle(AresPalette.secondaryLabel)
            Text("\(Int(value.rounded()))")
                .font(.headline)
            Text(target > 0 ? "/ \(Int(target)) \(unit)" : unit)
                .font(.caption2)
                .foregroundStyle(AresPalette.secondaryLabel)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(AresPalette.cardInset))
    }

    // MARK: - Week Chart

    private var weekChart: some View {

        VStack(alignment: .leading, spacing: 12) {

            Text("7-Day Calories")
                .font(.headline)

            Chart {
                ForEach(week) { total in
                    BarMark(
                        x: .value("Day", total.day, unit: .day),
                        y: .value("Calories", total.calories)
                    )
                    .foregroundStyle(
                        calendar.isDate(total.day, inSameDayAs: selectedDay)
                            ? AresPalette.accent
                            : AresPalette.accent.opacity(0.35)
                    )
                    .cornerRadius(5)
                }

                if calorieTarget > 0 {
                    RuleMark(y: .value("Target", calorieTarget))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(AresPalette.secondaryLabel)
                        .annotation(position: .top, alignment: .leading) {
                            Text("Target \(Int(calorieTarget))")
                                .font(.caption2)
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
                }
            }
            .chartXSelection(value: $chartSelection)
            .frame(height: 190)

            Text("Tap a bar to open that day.")
                .font(.caption2)
                .foregroundStyle(AresPalette.secondaryLabel)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 20).fill(AresPalette.card))
    }

    // MARK: - Meals of the Day

    private var mealsCard: some View {

        VStack(alignment: .leading, spacing: 14) {

            Text("Meals")
                .font(.headline)

            if dayMeals.isEmpty {
                HStack {
                    Image(systemName: "fork.knife.circle")
                        .font(.title2)
                        .foregroundStyle(AresPalette.secondaryLabel)
                    Text("Nothing logged on this day.")
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
            } else {
                ForEach(mealTypes, id: \.self) { type in
                    let items = dayMeals.filter { $0.mealType == type }
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(AresL10n.tr(type))
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                Spacer()
                                Text("\(Int(items.reduce(0) { $0 + $1.calories })) kcal")
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }

                            ForEach(items) { meal in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(meal.foodName)
                                            .font(.subheadline)
                                        Text("\(Int(meal.quantity)) g · P \(Int(meal.protein)) · C \(Int(meal.carbs)) · F \(Int(meal.fat))")
                                            .font(.caption2)
                                            .foregroundStyle(AresPalette.secondaryLabel)
                                    }
                                    Spacer()
                                    Text("\(Int(meal.calories)) kcal")
                                        .font(.caption)
                                        .fontWeight(.semibold)
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 12).fill(AresPalette.cardInset))
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(RoundedRectangle(cornerRadius: 20).fill(AresPalette.card))
    }

    // MARK: - Logged Days

    private var loggedDaysCard: some View {

        VStack(alignment: .leading, spacing: 12) {

            Text("Logged Days")
                .font(.headline)

            if loggedDays.isEmpty {
                Text("Your logged days will appear here.")
                    .foregroundStyle(AresPalette.secondaryLabel)
            } else {
                ForEach(loggedDays) { total in
                    Button {
                        selectedDay = total.day
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(total.day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                                Text("\(total.foods) " + AresL10n.tr(total.foods == 1 ? "food" : "foods"))
                                    .font(.caption2)
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                            Spacer()
                            Text("\(Int(total.calories)) kcal")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                            Circle()
                                .fill(statusColor(for: total.calories))
                                .frame(width: 10, height: 10)
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(
                                    calendar.isDate(total.day, inSameDayAs: selectedDay)
                                        ? AresPalette.accent.opacity(0.15)
                                        : AresPalette.cardInset
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }

                Text("Green: within 10% of your target · Orange: further from it")
                    .font(.caption2)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(RoundedRectangle(cornerRadius: 20).fill(AresPalette.card))
    }

    private func statusColor(for calories: Double) -> Color {
        guard calorieTarget > 0 else { return AresPalette.neutral }
        return abs(calories - calorieTarget) / calorieTarget <= 0.10
            ? AresPalette.success
            : AresPalette.warning
    }
}

/// Calories and number of foods logged on one day.
private struct DayTotal: Identifiable {
    let day: Date
    let calories: Double
    let foods: Int
    var id: Date { day }
}
