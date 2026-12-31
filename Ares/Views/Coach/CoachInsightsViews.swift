import SwiftUI

// Screens for Smart Progressive Overload and the Weekly AI Performance Review,
// reached from the AI Coach tab. Data and logic: CoachInsightsStore and
// CoachProgressionEngine.

// MARK: - Shared bits

extension CoachTrend {
    var color: Color {
        switch self {
        case .improving: return AresPalette.success
        case .plateau: return AresPalette.warning
        case .declining: return AresPalette.destructive
        default: return AresPalette.secondaryLabel
        }
    }

    var symbol: String {
        switch self {
        case .improving: return "arrow.up.right"
        case .plateau: return "arrow.right"
        case .declining: return "arrow.down.right"
        case .steady: return "equal"
        case .newExercise: return "flag"
        case .noData: return "questionmark"
        }
    }
}

struct TrendBadge: View {
    let trend: CoachTrend
    var body: some View {
        Label(AresL10n.tr(trend.title), systemImage: trend.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(trend.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(trend.color.opacity(0.14), in: Capsule())
    }
}

struct StatTile: View {
    let title: String
    let value: String
    var detail: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(AresL10n.tr(title)).font(.caption).foregroundStyle(AresPalette.secondaryLabel)
            Text(value).font(.title3.bold()).monospacedDigit()
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(AresPalette.secondaryLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Smart Progressive Overload

/// One short reason per suggestion, built from its numbers so it is always
/// short and in the app's language.
extension CoachOverloadSuggestion {
    var shortReason: String {
        switch action {
        case .increaseWeight: return CoachText.t("All sets hit %@ → add weight", String(repRange.max))
        case .addReps: return CoachText.t("Add a rep to each set")
        case .repeatTarget: return CoachText.t("Repeat until every set hits %@", String(targetReps ?? repRange.min))
        case .deload:
            return analysis.trend == .plateau ? CoachText.t("Stuck for 3 sessions → lighter reset")
                                              : CoachText.t("Dropping → lighter reset")
        case .progressVariation: return CoachText.t("Too easy → harder version")
        case .establishBaseline: return CoachText.t("Log one session first")
        }
    }
}

struct ProgressiveOverloadView: View {
    @ObservedObject private var insights = CoachInsightsStore.shared
    @ObservedObject private var coach = CoachStore.shared
    @State private var editing: CoachOverloadRecommendation?

    private var actionable: [CoachOverloadRecommendation] { insights.pending.filter(\.isActionable) }
    private var baselines: [CoachOverloadRecommendation] { insights.pending.filter { !$0.isActionable } }

    var body: some View {
        Form {
            Section {
                Button {
                    insights.analyze()
                } label: {
                    Label("Update targets", systemImage: "arrow.clockwise")
                }
            } footer: {
                if let date = insights.lastAnalyzedAt {
                    Text(CoachText.t("Updated %@", CoachText.date(date, time: .shortened)))
                } else {
                    Text("Targets come from the weights and reps you log.")
                }
            }

            if insights.lastAnalyzedAt != nil && insights.recommendations.isEmpty {
                Section {
                    ContentUnavailableView("No targets yet", systemImage: "dumbbell",
                                           description: Text("Finish a workout with weights and reps."))
                }
            }

            if !actionable.isEmpty {
                Section {
                    ForEach(actionable) { item in
                        RecommendationCard(item: item,
                                           onApprove: { insights.approve(item.id) },
                                           onEdit: { editing = item },
                                           onDismiss: { insights.dismiss(item.id) })
                    }
                } header: {
                    HStack {
                        Text("Next session")
                        Spacer()
                        if actionable.count > 1 {
                            Button("Approve all") { insights.approveAllPending() }
                                .font(.caption.weight(.semibold))
                                .textCase(nil)
                        }
                    }
                }
            }

            if !insights.approved.isEmpty {
                Section {
                    ForEach(insights.approved) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(CoachText.t(item.exercise)).font(.subheadline.weight(.semibold))
                                Text(item.targetText)
                                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                                    .foregroundStyle(AresPalette.accent)
                            }
                            Spacer()
                            Button("Undo") { insights.revoke(item.id) }
                                .font(.caption)
                                .buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Approved")
                } footer: {
                    Text("Filled in when you start the workout.")
                }
            }

            if !baselines.isEmpty {
                Section {
                    Text(baselines.map { CoachText.t($0.exercise) }.joined(separator: " · "))
                        .font(.subheadline)
                } header: {
                    Text("Log these once to get targets")
                }
            }

            if !insights.completed.isEmpty {
                Section("Results") {
                    ForEach(insights.completed.prefix(12)) { item in
                        let hit = item.outcome?.achieved == true
                        HStack(spacing: 10) {
                            Image(systemName: hit ? "checkmark.circle.fill" : "xmark.circle")
                                .foregroundStyle(hit ? AresPalette.success : AresPalette.warning)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(CoachText.t(item.exercise)).font(.subheadline.weight(.semibold))
                                Text(item.targetText).font(.caption).monospacedDigit()
                                    .foregroundStyle(AresPalette.secondaryLabel)
                            }
                            Spacer()
                            Text(CoachText.t(hit ? "Hit" : "Missed"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(hit ? AresPalette.success : AresPalette.warning)
                        }
                    }
                }
            }
        }
        .navigationTitle("Targets")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .onAppear {
            insights.reconcileApprovedTargets()
            if insights.lastAnalyzedAt == nil, insights.hasHistory || !insights.prescriptions.isEmpty {
                insights.analyze()
            }
        }
        .sheet(item: $editing) { item in
            RecommendationEditor(item: item) { weight, reps in
                insights.approve(item.id, weight: weight, reps: reps)
            }
        }
    }
}

private struct RecommendationCard: View {
    let item: CoachOverloadRecommendation
    let onApprove: () -> Void
    let onEdit: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(CoachText.t(item.exercise)).font(.headline)
                Spacer()
                TrendBadge(trend: item.suggestion.analysis.trend)
            }
            Text(item.targetText)
                .font(.title2.bold()).monospacedDigit()
                .foregroundStyle(AresPalette.accent)
            Text(item.suggestion.shortReason)
                .font(.subheadline)
            if let last = item.suggestion.lastSessionSummary {
                Text(CoachText.t("Last: %@", CoachText.summary(last)))
                    .font(.caption).monospacedDigit()
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            HStack(spacing: 8) {
                Button("Approve", action: onApprove)
                    .buttonStyle(.borderedProminent)
                Button("Edit", action: onEdit)
                    .buttonStyle(.bordered)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .padding(8)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(AresPalette.secondaryLabel)
                .accessibilityLabel(CoachText.t("Dismiss"))
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 6)
    }
}

private struct RecommendationEditor: View {
    let item: CoachOverloadRecommendation
    let onApprove: (Double?, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var weight: Double = 0
    @State private var reps: Int = 8

    private var step: Double { CoachMath.loadStep(for: item.exercise) }
    private var hasWeight: Bool { item.suggestion.targetWeight != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if hasWeight {
                        Stepper(value: $weight, in: 0...1000, step: step) {
                            LabeledContent("Weight", value: CoachText.kg(weight))
                        }
                    }
                    Stepper(value: $reps, in: 1...50) {
                        LabeledContent("Reps", value: CoachText.number(reps))
                    }
                    LabeledContent("Sets", value: CoachText.number(item.suggestion.sets))
                } footer: {
                    if hasWeight, let suggested = item.suggestion.targetWeight, abs(weight - suggested) > 0.01 {
                        Text(CoachText.t("Suggested: %@. Small steps are safer.", CoachText.kg(suggested)))
                    }
                }
            }
            .navigationTitle(CoachText.t(item.exercise))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Approve") {
                        onApprove(hasWeight ? weight : nil, reps)
                        dismiss()
                    }
                }
            }
            .onAppear {
                weight = item.targetWeight ?? 0
                reps = item.targetReps ?? item.suggestion.repRange.min
            }
        }
    }
}

// MARK: - Weekly AI Performance Review

struct WeeklyPerformanceReviewView: View {
    @ObservedObject private var insights = CoachInsightsStore.shared
    @ObservedObject private var coach = CoachStore.shared
    @State private var selectedWeek = CoachWeeklyReportBuilder.week(containing: Date(), calendar: .current).start

    private var facts: CoachWeeklyFacts { insights.facts(forWeekContaining: selectedWeek) }
    private var report: CoachWeeklyReport? { insights.report(forWeekContaining: selectedWeek) }
    private var generating: Bool { insights.generatingWeek == facts.weekStart }

    private func weekLabel(_ start: Date) -> String {
        let end = start.addingTimeInterval(6 * 86_400)
        return "\(CoachText.dayMonth(start)) – \(CoachText.dayMonth(end))"
    }

    var body: some View {
        Form {
            Section {
                Picker("Week", selection: $selectedWeek) {
                    ForEach(insights.reviewableWeeks(), id: \.self) { start in
                        Text(weekLabel(start) + (insights.report(forWeekContaining: start) != nil ? " ✓" : ""))
                            .tag(start)
                    }
                }
                Button {
                    Task { await insights.generateReport(forWeekContaining: selectedWeek) }
                } label: {
                    HStack {
                        Label(CoachText.t(report == nil ? "Write my review" : "Write it again"), systemImage: "sparkles")
                        Spacer()
                        if generating { ProgressView() }
                    }
                }
                .disabled(generating)
            }

            if !facts.hasTrainingData && coach.sessions.isEmpty {
                Section {
                    ContentUnavailableView("No workouts yet", systemImage: "calendar.badge.clock",
                                           description: Text("Finish a workout to get your review."))
                }
            } else {
                summarySection
                if let report { reviewSection(report) }
                if !facts.exercises.isEmpty { progressionSection }
                if !facts.personalRecords.isEmpty { recordsSection }
                if !facts.stalled.isEmpty { stalledSection }
            }
        }
        .navigationTitle("Weekly review")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .onAppear {
            // Open on the most recent week that has workouts.
            if let latest = coach.sessions.map(\.date).max(),
               insights.facts(forWeekContaining: selectedWeek).workoutsCompleted == 0 {
                selectedWeek = CoachWeeklyReportBuilder.week(containing: latest, calendar: .current).start
            }
        }
    }

    private var summarySection: some View {
        Section {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    StatTile(title: "Workouts",
                             value: facts.plannedWorkouts.map { "\(facts.workoutsCompleted)/\($0)" } ?? "\(facts.workoutsCompleted)",
                             detail: CoachText.t("Last week: %@", String(facts.previousWeekWorkouts)))
                    StatTile(title: "Volume",
                             value: CoachText.kg(facts.totalVolumeKg),
                             detail: facts.volumeChangePercent.map { CoachText.t("%@ vs last week", CoachFormat.percent($0)) })
                }
                GridRow {
                    StatTile(title: "Sets", value: CoachText.number(facts.totalSets),
                             detail: CoachText.t("%@ reps", CoachText.number(facts.totalReps)))
                    StatTile(title: "Time", value: CoachText.t("%@ min", CoachText.number(facts.totalMinutes)))
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        } header: {
            Text("This week")
        } footer: {
            if facts.sessionsWithoutSetData > 0 {
                Text(CoachText.t("%@ workouts had no weights or reps logged.", String(facts.sessionsWithoutSetData)))
            }
        }
    }

    private var progressionSection: some View {
        Section("Strength") {
            ForEach(facts.exercises, id: \.exercise) { exercise in
                HStack {
                    Text(CoachText.t(exercise.exercise)).font(.subheadline.weight(.semibold))
                    Spacer()
                    if let change = exercise.changePercent {
                        Text(CoachFormat.percent(change))
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(change > 0.5 ? AresPalette.success : change < -0.5 ? AresPalette.destructive : AresPalette.secondaryLabel)
                    } else {
                        Text("New").font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                    }
                }
            }
        }
    }

    private func recordText(_ record: CoachPersonalRecord) -> String {
        switch record.kind {
        case .heaviestWeight: return CoachText.t("Heaviest: %@", CoachText.kg(record.value))
        case .estimatedOneRepMax: return CoachText.t("Best 1RM: %@", CoachText.kg(record.value))
        case .mostReps: return CoachText.t("Most reps: %@", CoachText.number(Int(record.value)))
        }
    }

    private var recordsSection: some View {
        Section("New bests") {
            ForEach(facts.personalRecords, id: \.description) { record in
                HStack {
                    Label(CoachText.t(record.exercise), systemImage: "trophy.fill")
                        .font(.subheadline)
                    Spacer()
                    Text(recordText(record))
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                }
            }
        }
    }

    private var stalledSection: some View {
        Section("Needs attention") {
            ForEach(facts.stalled, id: \.exercise) { item in
                HStack {
                    Text(CoachText.t(item.exercise)).font(.subheadline.weight(.semibold))
                    Spacer()
                    TrendBadge(trend: item.trend)
                }
            }
        }
    }

    @ViewBuilder
    private func reviewSection(_ report: CoachWeeklyReport) -> some View {
        Section {
            Text(report.review.summary).font(.body.weight(.medium))
            ForEach(report.review.wins, id: \.self) {
                Label($0, systemImage: "star.fill").font(.subheadline)
            }
            ForEach(report.review.focus, id: \.self) {
                Label($0, systemImage: "scope").font(.subheadline)
            }
            ForEach(report.review.recommendations) { item in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.subheadline.weight(.semibold))
                        Text(item.detail).font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                    }
                } icon: {
                    Image(systemName: "arrow.right.circle.fill").foregroundStyle(AresPalette.accent)
                }
            }
        } header: {
            Text("Your review")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(CoachText.t(report.source == .ai ? "By AI · %@" : "Made on this phone · %@",
                                 CoachText.date(report.generatedAt, time: .shortened)))
                if let note = report.note { Text(note) }
                if report.facts != facts {
                    Text("New workouts since then. Write it again to include them.")
                }
            }
        }
    }
}
