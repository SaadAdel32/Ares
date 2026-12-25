import SwiftUI
import SwiftData
import Charts

/// Sprint 3 – Saad: Weight Progress (Feature 3 – Progress Tracking).
/// The member logs their weight, sees it on a chart with their goal weight,
/// and sees how much they changed over the chosen period.
/// Logging a newer weight also updates the profile weight and daily targets.
/// Sprint 4: target weight can be set here, with a progress bar to the goal,
/// and a weekly weigh-in reminder can be turned on.
struct WeightProgressView: View {

    @EnvironmentObject var session: AppSession
    @Environment(\.modelContext) private var modelContext

    /// Sprint 4: opens Log Weight straight away (used by the Home reminder).
    var openLogSheetOnAppear = false

    @Query(sort: \WeightEntry.date, order: .forward)
    private var allEntries: [WeightEntry]

    @State private var range: WeightRange = .month
    @State private var showingLogSheet = false

    // Sprint 4
    @State private var showingTargetSheet = false
    @State private var didAutoOpen = false
    @AppStorage(AresWeighInReminder.enabledKey) private var reminderOn = false
    @State private var reminderMessage = ""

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

    /// Sprint 4: how far along the way from the first weigh-in to the target
    /// the member is (0 = at the start, 1 = target reached).
    private var goalProgress: Double? {
        guard targetWeight > 0 else { return nil }
        let start = entries.first?.weight ?? currentWeight
        let total = start - targetWeight
        guard abs(total) >= 0.05 else {
            return abs(currentWeight - targetWeight) < 0.05 ? 1 : 0
        }
        return min(max((start - currentWeight) / total, 0), 1)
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

            // MARK: Sprint 4 – target weight

            Section {
                if let goalProgress {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Progress to Goal")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("\(Int((goalProgress * 100).rounded()))%")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AresPalette.success)
                        }
                        ProgressView(value: goalProgress)
                            .tint(AresPalette.success)
                        Text(goalProgress >= 1
                             ? AresL10n.tr("You reached your target weight.")
                             : weightText(abs(currentWeight - targetWeight)) + " " + AresL10n.tr("to go"))
                            .font(.caption)
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                    .padding(.vertical, 4)
                }

                Button {
                    showingTargetSheet = true
                } label: {
                    Label(targetWeight > 0 ? "Change Target Weight" : "Set Target Weight",
                          systemImage: "target")
                }
            } header: {
                Text("Target Weight")
            } footer: {
                if targetWeight <= 0 {
                    Text("Set a target to see it on the chart and track your progress to it.")
                }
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

            // MARK: Sprint 4 – weekly reminder

            Section {
                Toggle(isOn: Binding(
                    get: { reminderOn },
                    set: { setReminder($0) }
                )) {
                    Label("Weekly Weigh-in Reminder", systemImage: "bell.badge")
                }
            } header: {
                Text("Reminder")
            } footer: {
                Text(reminderMessage.isEmpty
                     ? AresL10n.tr("Sends a notification once a week, on this day of the week at 8:00 AM.")
                     : reminderMessage)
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
        .sheet(isPresented: $showingTargetSheet) {
            SetTargetWeightSheet(
                currentTarget: targetWeight,
                currentWeight: currentWeight
            ) { newTarget in
                saveTarget(newTarget)
            }
        }
        .onAppear {
            if openLogSheetOnAppear && !didAutoOpen {
                didAutoOpen = true
                showingLogSheet = true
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
            NotificationCenter.default.post(name: .aresWeightsChanged, object: nil)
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
        NotificationCenter.default.post(name: .aresWeightsChanged, object: nil)
        applyLatestWeightToProfile()
    }

    // MARK: - Sprint 4 actions

    /// Saves the target weight on the profile (0 removes it) and syncs it.
    private func saveTarget(_ target: Double) {
        guard let user = session.currentUser else { return }
        user.targetWeight = target
        try? modelContext.save()

        Task {
            do {
                try await session.saveProfile()
            } catch {
                print("Target weight sync failed:", error.localizedDescription)
            }
        }
    }

    private func setReminder(_ on: Bool) {
        Task {
            if on {
                let allowed = await AresWeighInReminder.enable()
                reminderOn = allowed
                reminderMessage = allowed
                    ? AresL10n.tr("Reminder on: every week on this day at 8:00 AM.")
                    : AresL10n.tr("Notifications are off for Ares. Turn them on in the iPhone Settings app.")
            } else {
                AresWeighInReminder.disable()
                reminderOn = false
                reminderMessage = ""
            }
        }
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


// MARK: - Set Target Weight Sheet (Sprint 4)

/// Small form for setting or removing the target weight.
struct SetTargetWeightSheet: View {

    @Environment(\.dismiss) private var dismiss

    let currentTarget: Double
    let currentWeight: Double
    let onSave: (Double) -> Void

    @State private var target: Double = 0
    @State private var errorMessage = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Target", value: $target, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                            .font(.title2.weight(.semibold))
                        Text("kg")
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }

                    Stepper("Adjust by 0.5 kg", value: $target, in: 30...300, step: 0.5)
                } header: {
                    Text("Target Weight")
                } footer: {
                    Text(AresL10n.tr("Your current weight is") + " " + String(format: "%.1f kg", currentWeight) + ".")
                }

                if currentTarget > 0 {
                    Section {
                        Button("Remove Target", role: .destructive) {
                            onSave(0)
                            dismiss()
                        }
                    }
                }

                if !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(AresPalette.destructive)
                    }
                }
            }
            .navigationTitle("Target Weight")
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
                if target == 0 {
                    let start = currentTarget > 0 ? currentTarget : currentWeight
                    target = (start * 2).rounded() / 2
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
            guard (30...300).contains(target) else {
                errorMessage = AresL10n.tr("Enter a target between 30 and 300 kg.")
                return
            }
            onSave(target)
            dismiss()
        }
    }
}
