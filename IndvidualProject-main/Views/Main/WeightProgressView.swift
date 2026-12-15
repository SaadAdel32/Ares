import SwiftUI
import SwiftData
import Charts

/// Sprint 3 – Saad: Weight Progress (Feature 3 – Progress Tracking).
/// The member logs their weight, sees it on a chart with their goal weight,
/// and sees how much they changed over the chosen period.
/// Logging a newer weight also updates the profile weight and daily targets.
struct WeightProgressView: View {

    @EnvironmentObject var session: AppSession
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \WeightEntry.date, order: .forward)
    private var allEntries: [WeightEntry]

    @State private var range: WeightRange = .month
    @State private var showingLogSheet = false

    enum WeightRange: String, CaseIterable, Identifiable {
        case month = "1M"
        case threeMonths = "3M"
        case year = "1Y"
        case all = "All"

        var id: String { rawValue }

        var days: Int? {
            switch self {
            case .month: return 30
            case .threeMonths: return 90
            case .year: return 365
            case .all: return nil
            }
        }
    }

    // MARK: - Data

    private var entries: [WeightEntry] {
        guard let userID = session.currentUser?.id else { return [] }
        return allEntries.filter { $0.userID == userID }
    }

    private var entriesInRange: [WeightEntry] {
        guard let days = range.days,
              let start = Calendar.current.date(byAdding: .day, value: -days, to: Date())
        else { return entries }
        return entries.filter { $0.date >= start }
    }

    private var currentWeight: Double {
        entries.last?.weight ?? session.currentUser?.weight ?? 0
    }

    private var targetWeight: Double {
        session.currentUser?.targetWeight ?? 0
    }

    /// Change from the first to the last weigh-in of the chosen period.
    private var rangeChange: Double? {
        guard let first = entriesInRange.first,
              let last = entriesInRange.last,
              entriesInRange.count >= 2 else { return nil }
        return last.weight - first.weight
    }

    // MARK: - Body

    var body: some View {

        List {

            Section {
                summaryCard
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section {
                Picker("Period", selection: $range) {
                    ForEach(WeightRange.allCases) { range in
                        Text(range.rawValue).tag(range)
                    }
                }
                .pickerStyle(.segmented)

                chart
                    .frame(height: 220)
                    .padding(.vertical, 6)
            } header: {
                Text("Weight Over Time")
            } footer: {
                if targetWeight > 0 {
                    Text("The dashed line is your target weight.")
                }
            }

            Section {
                if entries.isEmpty {
                    Text("No weigh-ins yet. Tap Log Weight to add your first one.")
                        .foregroundStyle(AresPalette.secondaryLabel)
                } else {
                    ForEach(entries.reversed()) { entry in
                        historyRow(entry)
                    }
                    .onDelete(perform: deleteEntries)
                }
            } header: {
                Text("History")
            } footer: {
                if !entries.isEmpty {
                    Text("Swipe left on a weigh-in to delete it.")
                }
            }
        }
        .navigationTitle("Weight Progress")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingLogSheet = true
                } label: {
                    Label("Log Weight", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingLogSheet) {
            LogWeightSheet(startWeight: currentWeight) { weight, date in
                logWeight(weight, on: date)
            }
        }
        .tint(AresPalette.accent)
    }

    // MARK: - Summary

    private var summaryCard: some View {

        VStack(alignment: .leading, spacing: 16) {

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Current Weight")
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.secondaryLabel)
                    Text(weightText(currentWeight))
                        .font(.system(size: 34, weight: .bold))
                    if let last = entries.last {
                        Text(AresL10n.tr("Last logged") + " " + last.date.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption)
                            .foregroundStyle(AresPalette.secondaryLabel)
                    } else {
                        Text("From your profile")
                            .font(.caption)
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                }

                Spacer()

                Button {
                    showingLogSheet = true
                } label: {
                    Label("Log Weight", systemImage: "scalemass.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(AresPalette.accent))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                statTile(
                    title: AresL10n.tr("Change") + " (\(range.rawValue))",
                    value: rangeChange.map { signedWeightText($0) } ?? "–",
                    color: changeColor(rangeChange)
                )
                statTile(
                    title: AresL10n.tr("Target"),
                    value: targetWeight > 0 ? weightText(targetWeight) : "–",
                    color: AresPalette.label
                )
                statTile(
                    title: AresL10n.tr("To Goal"),
                    value: targetWeight > 0 ? weightText(abs(currentWeight - targetWeight)) : "–",
                    color: AresPalette.label
                )
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 20).fill(AresPalette.card))
    }

    private func statTile(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(AresPalette.secondaryLabel)
            Text(value)
                .font(.headline)
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(AresPalette.cardInset))
    }

    // MARK: - Chart

    @ViewBuilder
    private var chart: some View {
        if entriesInRange.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.largeTitle)
                    .foregroundStyle(AresPalette.secondaryLabel)
                Text("Log your weight to see it here.")
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Chart {
                ForEach(entriesInRange) { entry in
                    LineMark(
                        x: .value("Date", entry.date),
                        y: .value("Weight", entry.weight)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(AresPalette.accent)

                    PointMark(
                        x: .value("Date", entry.date),
                        y: .value("Weight", entry.weight)
                    )
                    .foregroundStyle(AresPalette.accent)
                }

                if targetWeight > 0 {
                    RuleMark(y: .value("Target", targetWeight))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .foregroundStyle(AresPalette.success)
                        .annotation(position: .top, alignment: .leading) {
                            Text(AresL10n.tr("Target") + " " + weightText(targetWeight))
                                .font(.caption2)
                                .foregroundStyle(AresPalette.success)
                        }
                }
            }
            .chartYScale(domain: yDomain)
            .chartYAxisLabel("kg")
        }
    }

    /// Keeps the line readable: a few kg of room above and below, and the
    /// target line always in view.
    private var yDomain: ClosedRange<Double> {
        var values = entriesInRange.map(\.weight)
        if targetWeight > 0 { values.append(targetWeight) }
        let low = (values.min() ?? 0) - 2
        let high = (values.max() ?? 0) + 2
        return max(low, 0)...max(high, low + 4)
    }

    // MARK: - History

    private func historyRow(_ entry: WeightEntry) -> some View {
        let previous = entries.last(where: { $0.date < entry.date })
        let difference = previous.map { entry.weight - $0.weight }

        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.subheadline)
                Text(entry.date.formatted(.dateTime.weekday(.wide)))
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            Spacer()
            if let difference {
                Text(signedWeightText(difference))
                    .font(.caption)
                    .foregroundStyle(changeColor(difference))
                    .padding(.trailing, 8)
            }
            Text(weightText(entry.weight))
                .font(.headline)
        }
    }

    // MARK: - Actions

    private func logWeight(_ weight: Double, on date: Date) {
        guard let user = session.currentUser else { return }

        let entry = WeightEntry(userID: user.id, date: date, weight: weight)
        modelContext.insert(entry)

        do {
            try modelContext.save()
            AresWeightSync.upload(entry)
            applyLatestWeightToProfile()
        } catch {
            print("Weight save failed:", error.localizedDescription)
        }
    }

    private func deleteEntries(at offsets: IndexSet) {
        let shown = Array(entries.reversed())
        for index in offsets {
            let entry = shown[index]
            AresWeightSync.delete(entry)
            modelContext.delete(entry)
        }
        try? modelContext.save()
        applyLatestWeightToProfile()
    }

    /// The newest weigh-in becomes the profile weight, so BMI and the daily
    /// calorie and macro targets follow the member's real weight.
    private func applyLatestWeightToProfile() {
        guard let user = session.currentUser else { return }

        let userID = user.id
        var descriptor = FetchDescriptor<WeightEntry>(
            predicate: #Predicate { $0.userID == userID },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1

        guard let latest = (try? modelContext.fetch(descriptor))?.first,
              abs(latest.weight - user.weight) > 0.01
        else { return }

        let result = NutritionCalculator.calculate(
            age: user.age,
            height: user.height,
            weight: latest.weight,
            goal: user.goal
        )
        user.weight = latest.weight
        user.bmi = result.bmi
        user.dailyCalories = result.calories
        user.proteinTarget = result.protein
        user.carbsTarget = result.carbs
        user.fatTarget = result.fat

        Task {
            do {
                try await session.saveProfile()
            } catch {
                print("Profile update after weigh-in failed:", error.localizedDescription)
            }
        }
    }

    // MARK: - Formatting

    private func weightText(_ kg: Double) -> String {
        String(format: "%.1f kg", kg)
    }

    private func signedWeightText(_ kg: Double) -> String {
        String(format: "%+.1f kg", kg)
    }

    /// Green when the change moves toward the target weight, orange when away.
    private func changeColor(_ change: Double?) -> Color {
        guard let change, abs(change) >= 0.05 else { return AresPalette.secondaryLabel }
        guard targetWeight > 0 else { return AresPalette.label }
        let wantsToLose = targetWeight < currentWeight - change
        return (change < 0) == wantsToLose ? AresPalette.success : AresPalette.warning
    }
}

// MARK: - Log Weight Sheet

/// Small form for entering one weigh-in.
struct LogWeightSheet: View {

    @Environment(\.dismiss) private var dismiss

    let startWeight: Double
    let onSave: (Double, Date) -> Void

    @State private var weight: Double = 0
    @State private var date = Date()
    @State private var errorMessage = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Weight", value: $weight, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                            .font(.title2.weight(.semibold))
                        Text("kg")
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }

                    Stepper("Adjust by 0.1 kg", value: $weight, in: 20...400, step: 0.1)
                } header: {
                    Text("Weight")
                } footer: {
                    Text("Weigh yourself at the same time of day (for example in the morning) for the most accurate trend.")
                }

                Section("Date") {
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                }

                if !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(AresPalette.destructive)
                    }
                }
            }
            .navigationTitle("Log Weight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { aresHideKeyboard() }
                }
            }
            .onAppear {
                if weight == 0 {
                    weight = (startWeight * 10).rounded() / 10
                }
            }
        }
        .tint(AresPalette.accent)
        .presentationDetents([.medium, .large])
    }

    private func save() {
        aresHideKeyboard()
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard (20...400).contains(weight) else {
                errorMessage = AresL10n.tr("Enter a weight between 20 and 400 kg.")
                return
            }
            onSave(weight, date)
            dismiss()
        }
    }
}
