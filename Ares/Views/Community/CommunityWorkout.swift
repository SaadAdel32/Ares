import SwiftUI

/// A workout plan attached to a post, so other members can save it and train with it.
nonisolated struct CommunityWorkout: Codable, Equatable, Sendable {
    var title: String
    var days: Int
    var exercises: Int
    /// The plan as JSON, the same way AI Coach saves it.
    var data: String
}

@MainActor
extension CommunityWorkout {
    init?(plan: CoachPlan) {
        guard !plan.days.isEmpty, let json = try? JSONEncoder().encode(plan),
              json.count <= 20_000, let text = String(data: json, encoding: .utf8) else { return nil }
        let name = plan.title.trimmingCharacters(in: .whitespacesAndNewlines)
        title = String((name.isEmpty ? AresL10n.tr("Workout") : name).prefix(CoachPlanRules.maxTitleLength))
        days = min(plan.days.count, CoachPlanRules.maxDays)
        exercises = max(1, plan.days.reduce(0) { $0 + min($1.exercises.count, CoachPlanRules.maxExercisesPerDay) })
        data = text
    }

    /// A new copy of the plan. Another member wrote it, so the limits of the plan
    /// builder are applied again.
    func makePlan() -> CoachPlan? {
        guard var plan = try? JSONDecoder().decode(CoachPlan.self, from: Data(data.utf8)) else { return nil }
        plan.id = UUID()
        plan.title = title
        plan.isCustom = true
        plan.days = plan.days.prefix(CoachPlanRules.maxDays).map { day in
            CoachDay(name: String(day.name.prefix(60)), focus: String(day.focus.prefix(60)),
                     exercises: day.exercises.prefix(CoachPlanRules.maxExercisesPerDay).map {
                CoachExercise(name: String($0.name.prefix(80)), sets: $0.sets,
                              reps: String($0.reps.prefix(20)), restSeconds: $0.restSeconds)
            })
        }
        return plan.days.isEmpty ? nil : plan
    }

    var summary: String {
        String(format: AresL10n.tr("%@ days"), days.formatted()) + " · "
            + String(format: AresL10n.tr("%@ exercises"), exercises.formatted())
    }
}

/// The plan's name and size. The button opens the whole plan.
struct CommunityWorkoutCard: View {
    let workout: CommunityWorkout
    var showsButton = true

    @State private var opened: CoachPlan?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "dumbbell.fill")
                    .font(.title3)
                    .foregroundStyle(AresPalette.accent)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: workout.title).font(.subheadline.weight(.semibold))
                    Text(verbatim: workout.summary).font(.caption)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if showsButton {
                Button {
                    opened = workout.makePlan()
                    failed = opened == nil
                } label: {
                    Text("Do This Workout")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(AresPalette.accent)
                if failed {
                    Text("This workout can't be opened.").font(.caption)
                }
            }
        }
        .foregroundStyle(AresPalette.label)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .sheet(item: $opened) { CommunityWorkoutView(plan: $0) }
    }
}

/// The shared plan. Start a day straight away, or save the plan to AI Coach.
private struct CommunityWorkoutView: View {
    let plan: CoachPlan

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var coach = CoachStore.shared

    private var isSaved: Bool { coach.plans.contains { $0.id == plan.id } }

    var body: some View {
        NavigationStack {
            CoachPlanView(plan: plan)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    Button {
                        coach.saveCustom(plan, activate: false)
                    } label: {
                        Label(isSaved ? LocalizedStringKey("Saved to My Plans") : LocalizedStringKey("Save to My Plans"),
                              systemImage: isSaved ? "checkmark" : "plus")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isSaved)
                    .padding()
                    .background(.bar)
                }
        }
        .tint(AresPalette.accent)
    }
}

// MARK: - Posting streak

/// Days in a row on which a member posted.
nonisolated enum CommunityStreak {
    /// Counts back from today, or from yesterday when there is no post yet today,
    /// so a streak isn't lost until a whole day is missed.
    static func days(of dates: [Date], now: Date = Date(), calendar: Calendar = .current) -> Int {
        let posted = Set(dates.map { calendar.startOfDay(for: $0) })
        var day = calendar.startOfDay(for: now)
        if !posted.contains(day) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var count = 0
        while posted.contains(day) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }
}

/// A small flame with the number of days.
struct CommunityStreakBadge: View {
    let days: Int

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "flame.fill").foregroundStyle(Color(uiColor: .systemOrange))
            Text(verbatim: days.formatted()).monospacedDigit()
        }
        .font(.caption.weight(.semibold))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: String(format: AresL10n.tr("%@-day posting streak"), days.formatted())))
    }
}
