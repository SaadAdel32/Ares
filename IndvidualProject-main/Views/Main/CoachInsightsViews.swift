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

private struct TrendBadge: View {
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

private struct StatTile: View {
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

struct ProgressiveOverloadView: View {
    @ObservedObject private var insights = CoachInsightsStore.shared
    @ObservedObject private var coach = CoachStore.shared
    @State private var editing: CoachOverloadRecommendation?

    private var actionable: [CoachOverloadRecommendation] { insights.pending.filter(\.isActionable) }
    private var baselines: [CoachOverloadRecommendation] { insights.pending.filter { !$0.isActionable } }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("SMART PROGRESSIVE OVERLOAD", systemImage: "chart.line.uptrend.xyaxis")
                        .font(.caption.bold())
                    Text("Next-session targets from your logged sets")
                        .font(.title3.bold())
                    Text("Ares looks at your recent sessions for each exercise, spots improvements, plateaus and drops, and suggests the weight and reps for next time. Nothing changes until you approve it.")
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
                .padding(.vertical, 6)
                Button {
                    insights.analyze()
                } label: {
                    Label(insights.lastAnalyzedAt == nil ? "Analyze my history" : "Re-analyze history",
                          systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .tint(AresPalette.accent)
                .foregroundStyle(AresPalette.onAccent)
                if let date = insights.lastAnalyzedAt {
                    Text("Last analyzed \(date.formatted(date: .abbreviated, time: .shortened)) · \(coach.sessions.count) logged workout(s)")
                        .font(.caption)
                        .foregroundStyle(AresPalette.secondaryLabel)
                }
            }

            if insights.lastAnalyzedAt != nil && insights.recommendations.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Nothing to analyze yet",
                        systemImage: "dumbbell",
                        description: Text("Save a workout plan or finish a workout with weights and reps logged, then analyze again."))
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
                        Text("Awaiting your approval")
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
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.exercise).font(.headline)
                                Spacer()
                                Button("Undo") { insights.revoke(item.id) }
                                    .font(.caption)
                                    .buttonStyle(.borderless)
                            }
                            Text(item.targetText)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AresPalette.accent)
                        }
                    }
                } header: {
                    Text("Approved for your next workout")
                } footer: {
                    Text("These targets are pre-filled when you start a workout with the exercise. After you log it, Ares records whether you hit the target.")
                }
            }

            if !baselines.isEmpty {
                Section {
                    ForEach(baselines) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.exercise).font(.headline)
                            Text(item.suggestion.rationale)
                                .font(.caption)
                                .foregroundStyle(AresPalette.secondaryLabel)
                        }
                    }
                } header: {
                    Text("Needs a first logged session")
                }
            }

            if !insights.completed.isEmpty {
                Section("Results") {
                    ForEach(insights.completed.prefix(12)) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: item.outcome?.achieved == true ? "checkmark.circle.fill" : "xmark.circle")
                                .foregroundStyle(item.outcome?.achieved == true ? AresPalette.success : AresPalette.warning)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(item.exercise) · target \(item.targetText)").font(.subheadline.weight(.semibold))
                                if let outcome = item.outcome {
                                    Text(outcome.summary).font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                                    Text(outcome.sessionDate.formatted(date: .abbreviated, time: .omitted))
                                        .font(.caption2).foregroundStyle(AresPalette.tertiaryLabel)
                                }
                            }
                        }
                    }
                }
            }

            Section {
                Text("Targets follow double progression: add reps within your plan's rep range, then add a small amount of weight once every set reaches the top of the range. Plateaus and drops trigger a ~10% reset. Stop any set that causes pain.")
                    .font(.footnote)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        }
        .navigationTitle("Progressive Overload")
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
                Text(item.exercise).font(.headline)
                Spacer()
                TrendBadge(trend: item.suggestion.analysis.trend)
            }
            Text(AresL10n.tr(item.suggestion.action.title))
                .font(.caption.weight(.bold))
                .foregroundStyle(AresPalette.secondaryLabel)
                .textCase(.uppercase)
            Text(item.targetText)
                .font(.title3.bold())
                .foregroundStyle(AresPalette.accent)
            Text(item.suggestion.rationale)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Text("Range \(item.suggestion.repRange.label) reps")
                Text("·")
                Text("Confidence: \(AresL10n.tr(item.suggestion.confidence.rawValue))")
                Text("·")
                Text("\(item.suggestion.analysis.sessionCount) session(s)")
            }
            .font(.caption)
            .foregroundStyle(AresPalette.secondaryLabel)
            HStack {
                Button("Approve", action: onApprove)
                    .buttonStyle(.borderedProminent)
                Button("Edit", action: onEdit)
                    .buttonStyle(.bordered)
                Spacer()
                Button("Dismiss", role: .destructive, action: onDismiss)
                    .buttonStyle(.borderless)
                    .font(.subheadline)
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
                    Text(item.suggestion.rationale).font(.subheadline)
                }
                Section("Your target") {
                    if hasWeight {
                        Stepper(value: $weight, in: 0...1000, step: step) {
                            LabeledContent("Weight", value: CoachFormat.kg(weight))
                        }
                    }
                    Stepper(value: $reps, in: 1...50) {
                        LabeledContent("Reps per set", value: "\(reps)")
                    }
                    LabeledContent("Sets", value: "\(item.suggestion.sets)")
                }
                if hasWeight, let suggested = item.suggestion.targetWeight, abs(weight - suggested) > 0.01 {
                    Section {
                        Text("Suggested: \(CoachFormat.kg(suggested)). Changing the load by more than a step or two can stall progress or raise injury risk.")
                            .font(.footnote)
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                }
            }
            .navigationTitle(item.exercise)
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
        return "\(start.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(.dateTime.day().month(.abbreviated).year()))"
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
                    Label(report == nil ? "Generate weekly review" : "Regenerate review",
                          systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .tint(AresPalette.accent)
                .foregroundStyle(AresPalette.onAccent)
                .disabled(generating)
                if generating {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Analyzing your week…").font(.footnote)
                    }
                }
            } footer: {
                Text("Numbers below are calculated from your logged workouts. The written review is generated with OpenRouter from those numbers only.")
            }

            if !facts.hasTrainingData && coach.sessions.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No workouts logged yet",
                        systemImage: "calendar.badge.clock",
                        description: Text("Finish a workout from your plan and log the weight and reps for each set. Your weekly review builds from those logs."))
                }
            } else {
                summarySection
                if !facts.exercises.isEmpty { progressionSection }
                if !facts.personalRecords.isEmpty || !facts.firstTimeExercises.isEmpty { recordsSection }
                if !facts.stalled.isEmpty { stalledSection }
            }

            if let report { reviewSection(report) }
        }
        .navigationTitle("Weekly Review")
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
        Section("This week") {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    StatTile(title: "Workouts",
                             value: facts.plannedWorkouts.map { "\(facts.workoutsCompleted)/\($0)" } ?? "\(facts.workoutsCompleted)",
                             detail: "Last week: \(facts.previousWeekWorkouts)")
                    StatTile(title: "Volume",
                             value: CoachFormat.kg(facts.totalVolumeKg),
                             detail: facts.volumeChangePercent.map { "\(CoachFormat.percent($0)) vs last week" })
                }
                GridRow {
                    StatTile(title: "Sets · reps", value: "\(facts.totalSets) · \(facts.totalReps)")
                    StatTile(title: "Training time", value: "\(facts.totalMinutes) min")
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            if facts.sessionsWithoutSetData > 0 {
                Label("\(facts.sessionsWithoutSetData) workout(s) had no weights or reps logged and aren't included in volume or progression.",
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        }
    }

    private var progressionSection: some View {
        Section {
            ForEach(facts.exercises, id: \.exercise) { exercise in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exercise.exercise).font(.subheadline.weight(.semibold))
                        Text(exercise.isBodyweight
                             ? "\(exercise.sets) sets · \(exercise.reps) reps"
                             : "\(exercise.sets) sets · top \(CoachFormat.kg(exercise.topWeightKg)) · e1RM \(CoachFormat.kg(exercise.bestEstimatedOneRepMaxKg))")
                            .font(.caption)
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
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
        } header: {
            Text("Strength progression")
        } footer: {
            Text("Change compares this week's best estimated 1RM (best set reps for bodyweight moves) with your best before this week.")
        }
    }

    private var recordsSection: some View {
        Section("Personal records") {
            ForEach(facts.personalRecords, id: \.description) { record in
                Label(record.description, systemImage: "trophy.fill")
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.label)
            }
            if !facts.firstTimeExercises.isEmpty {
                Text("First logged this week (baselines, not records): \(facts.firstTimeExercises.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
        }
    }

    private var stalledSection: some View {
        Section("Stalled exercises") {
            ForEach(facts.stalled, id: \.exercise) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.exercise).font(.subheadline.weight(.semibold))
                        Text(item.detail).font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                    }
                    Spacer()
                    TrendBadge(trend: item.trend)
                }
            }
            NavigationLink("Get next-session targets") { ProgressiveOverloadView() }
        }
    }

    @ViewBuilder
    private func reviewSection(_ report: CoachWeeklyReport) -> some View {
        Section {
            Text(report.review.summary).font(.body)
            if !report.review.wins.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Wins").font(.subheadline.bold())
                    ForEach(report.review.wins, id: \.self) { Label($0, systemImage: "star.fill").font(.subheadline) }
                }
            }
            if !report.review.focus.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Focus areas").font(.subheadline.bold())
                    ForEach(report.review.focus, id: \.self) { Label($0, systemImage: "scope").font(.subheadline) }
                }
            }
            ForEach(report.review.recommendations) { item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.subheadline.weight(.semibold))
                    Text(item.detail).font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                }
            }
        } header: {
            Text("Your review")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(report.source == .openRouter
                     ? "Written by AI (OpenRouter) from your logged data on \(report.generatedAt.formatted(date: .abbreviated, time: .shortened))."
                     : "Written on this device from your logged data on \(report.generatedAt.formatted(date: .abbreviated, time: .shortened)).")
                if let note = report.note { Text(note) }
                if report.facts != facts {
                    Text("Workouts have changed since this review was generated; regenerate to include them.")
                }
            }
        }
    }
}
