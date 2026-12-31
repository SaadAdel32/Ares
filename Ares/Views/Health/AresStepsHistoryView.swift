import SwiftUI
import Combine
import Charts

/// Loads the days shown on the Steps History screen.
///
/// With Apple Health connected, steps are read from Health and never uploaded.
/// Without it, the member can type in a day's steps, which AresTrackingService
/// saves in Firestore.
@MainActor
final class AresStepsHistoryModel: ObservableObject {

    enum Range: Int, CaseIterable, Identifiable {
        case week = 7
        case month = 30
        var id: Int { rawValue }
        var title: String { self == .week ? "7 Days" : "30 Days" }
    }

    @Published private(set) var history: AresStepHistory?
    @Published private(set) var loadError: String?
    @Published var saveError: String?

    private let tracking = AresTrackingService.shared

    func load(_ range: Range, fromHealth: Bool) async {
        do {
            let loaded: AresStepHistory
            if fromHealth {
                guard let activity = await AresHealthManager.shared.loadActivity(for: range == .week ? .week : .month) else {
                    return
                }
                loaded = AresStepHistory(days: activity.days.map { (AresDayKey.make(for: $0.date), $0.steps) })
            } else {
                loaded = try await tracking.stepHistory(days: range.rawValue)
            }
            // The member may have switched range or source while this was loading.
            guard !Task.isCancelled else { return }
            history = loaded
            loadError = nil
        } catch {
            guard !Task.isCancelled else { return }
            history = nil
            loadError = error.localizedDescription
        }
    }

    /// Shows the new count at once and reports a problem if the server refuses it.
    func save(_ steps: Int, on dayKey: String, goal: Int) {
        let previous = history?.steps(on: dayKey)
        history = history?.replacing(dayKey, with: steps)
        Task {
            do {
                try await tracking.saveSteps(steps, for: dayKey, goal: goal)
            } catch {
                if let previous { history = history?.replacing(dayKey, with: previous) }
                saveError = error.localizedDescription
            }
        }
    }
}

/// Steps for the last 7 or 30 days: bar chart, total, average, best day and days at
/// goal. Opened from More > Fitness tools.
struct AresStepsHistoryView: View {
    @StateObject private var model = AresStepsHistoryModel()
    @ObservedObject private var health = AresHealthManager.shared
    @State private var range: AresStepsHistoryModel.Range = .week
    @State private var selectedDate: Date?
    @State private var isAddingSteps = false
    @State private var reloadCount = 0

    private var usesHealth: Bool { health.state == .connected }

    /// Any change here loads the days again.
    private struct LoadKey: Equatable {
        let range: AresStepsHistoryModel.Range
        let usesHealth: Bool
        let reloadCount: Int
    }

    var body: some View {
        List {
            Section {
                Picker(AresTrackingL10n.tr("Period"), selection: $range) {
                    ForEach(AresStepsHistoryModel.Range.allCases) { option in
                        Text(AresL10n.tr(option.title)).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            if let history = model.history {
                chartSection(history)
                totalsSection(history)
                sourceSection
                daysSection(history)
            } else if let loadError = model.loadError {
                Section {
                    Label(AresTrackingL10n.tr(loadError), systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.destructive)
                    Button("Try Again") { reloadCount += 1 }
                }
                .listRowBackground(AresPalette.card)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .listRowBackground(AresPalette.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(AresPalette.background)
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .navigationTitle(Text(AresTrackingL10n.tr("Steps History")))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: LoadKey(range: range, usesHealth: usesHealth, reloadCount: reloadCount)) {
            selectedDate = nil
            await model.load(range, fromHealth: usesHealth)
        }
        .refreshable { await model.load(range, fromHealth: usesHealth) }
        .sheet(isPresented: $isAddingSteps) {
            AresStepsEntrySheet(history: model.history) { steps, dayKey in
                model.save(steps, on: dayKey, goal: health.stepGoal)
            }
        }
        .alert(Text(AresTrackingL10n.tr("Steps History")), isPresented: Binding(
            get: { model.saveError != nil },
            set: { if !$0 { model.saveError = nil } }
        )) {
            Button("OK", role: .cancel) { model.saveError = nil }
        } message: {
            Text(AresTrackingL10n.tr(model.saveError ?? ""))
        }
    }

    // MARK: - Sections

    private func chartSection(_ history: AresStepHistory) -> some View {
        let goal = health.stepGoal
        let selectedKey = selectedDate.map { AresDayKey.make(for: $0) }

        return Section {
            VStack(alignment: .leading, spacing: 12) {
                headline(history, selectedKey: selectedKey)
                Chart {
                    ForEach(history.days, id: \.dayKey) { day in
                        BarMark(
                            x: .value("Day", AresDayKey.date(from: day.dayKey) ?? Date(), unit: .day),
                            y: .value("Steps", day.steps)
                        )
                        .foregroundStyle(day.steps >= goal ? AresPalette.accent : AresPalette.accent.opacity(0.4))
                        .opacity(selectedKey == nil || selectedKey == day.dayKey ? 1 : 0.4)
                        .cornerRadius(range == .week ? 5 : 2)
                    }
                    RuleMark(y: .value("Goal", goal))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                .chartXSelection(value: $selectedDate)
                .chartXAxis {
                    if range == .week {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                        }
                    } else {
                        AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        }
                    }
                }
                .frame(height: 220)
                .accessibilityLabel(AresTrackingL10n.tr("Steps chart"))

                Text(AresTrackingL10n.format("Dashed line: your goal of %@ steps. Touch a bar to see that day.", goal.formatted()))
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            .padding(.vertical, 6)
        }
        .listRowBackground(AresPalette.card)
    }

    /// The touched day's steps, or the total when no bar is touched.
    private func headline(_ history: AresStepHistory, selectedKey: String?) -> some View {
        let selected = selectedKey.flatMap { key in history.steps(on: key).map { (key: key, steps: $0) } }
        return VStack(alignment: .leading, spacing: 2) {
            Text(selected.map { dayName($0.key) } ?? AresTrackingL10n.tr("Total steps"))
                .font(.caption)
                .foregroundStyle(AresPalette.secondaryLabel)
            Text((selected?.steps ?? history.total).formatted())
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func totalsSection(_ history: AresStepHistory) -> some View {
        Section {
            LabeledContent(AresTrackingL10n.tr("Daily average"), value: history.roundedAverage.formatted())
            LabeledContent(AresTrackingL10n.tr("Best day"),
                           value: history.bestDay.map { "\($0.steps.formatted()) · \(dayName($0.dayKey))" } ?? "–")
            LabeledContent(AresTrackingL10n.tr("Days at goal"),
                           value: AresTrackingL10n.format("%@ of %@", history.daysAtGoal(health.stepGoal).formatted(),
                                                          history.days.count.formatted()))
        }
        .listRowBackground(AresPalette.card)
    }

    @ViewBuilder
    private var sourceSection: some View {
        if usesHealth {
            Section {
                Label(AresTrackingL10n.tr("Steps come from Apple Health and stay on this iPhone."), systemImage: "heart.fill")
                    .font(.subheadline)
                if model.history?.total == 0 {
                    Text(AresTrackingL10n.tr("No steps found. Check that Ares can read Steps in the Health app."))
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
            }
            .listRowBackground(AresPalette.card)
        } else {
            Section {
                Button {
                    isAddingSteps = true
                } label: {
                    Label(AresTrackingL10n.tr("Enter Steps"), systemImage: "plus.circle.fill")
                }
                if health.state == .notConnected {
                    NavigationLink {
                        AresAppleHealthView()
                    } label: {
                        Label("Connect Apple Health", systemImage: "heart.fill")
                    }
                }
            } footer: {
                Text(AresTrackingL10n.tr("Steps you enter are saved to your Ares account. Connect Apple Health to fill this in automatically."))
            }
            .listRowBackground(AresPalette.card)
        }
    }

    private func daysSection(_ history: AresStepHistory) -> some View {
        Section {
            ForEach(history.days.reversed(), id: \.dayKey) { day in
                HStack {
                    Text(dayName(day.dayKey))
                    Spacer()
                    Text(day.steps.formatted())
                        .monospacedDigit()
                        .foregroundStyle(day.steps == 0 ? AresPalette.secondaryLabel : AresPalette.label)
                    if day.steps >= health.stepGoal {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(AresPalette.success)
                            .accessibilityLabel("Goal reached")
                    }
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text(AresTrackingL10n.tr("Each day"))
        }
        .listRowBackground(AresPalette.card)
    }

    private func dayName(_ dayKey: String) -> String {
        guard let date = AresDayKey.date(from: dayKey) else { return dayKey }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

/// Sets the step count for one of the last 30 days.
private struct AresStepsEntrySheet: View {
    let history: AresStepHistory?
    let onSave: (Int, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var dayKey: String { AresDayKey.make(for: date) }

    private var steps: Int? {
        guard let value = AresNumberInput.wholeNumber(text),
              (try? AresStepEntry.validate(steps: value, dayKey: dayKey)) != nil else { return nil }
        return value
    }

    private var firstDate: Date {
        Calendar.current.date(byAdding: .day, value: -29, to: Date()) ?? Date()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(AresTrackingL10n.tr("Day"), selection: $date, in: firstDate...Date(), displayedComponents: .date)
                    TextField(AresTrackingL10n.tr("Steps"), text: $text)
                        .keyboardType(.numberPad)
                        .focused($isFocused)
                } footer: {
                    if let current = history?.steps(on: dayKey), current > 0 {
                        Text(AresTrackingL10n.format("This replaces the %@ steps saved for this day.", current.formatted()))
                    }
                }
            }
            .navigationTitle(Text(AresTrackingL10n.tr("Enter Steps")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let steps { onSave(steps, dayKey) }
                        dismiss()
                    }
                    .disabled(steps == nil)
                }
            }
        }
        .tint(AresPalette.accent)
        .presentationDetents([.medium])
        .onAppear { isFocused = true }
    }
}
