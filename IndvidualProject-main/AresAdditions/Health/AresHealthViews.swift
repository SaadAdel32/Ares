import SwiftUI
import Charts
import UIKit

// MARK: - Apple Health screens (Sprint 2 – Feature 11)
//
// • AresAppleHealthView        – entry point used by Home and More. Shows the
//                                Connect screen or the Activity Summary.
// • ConnectAppleHealthView     – explains what Ares reads and asks permission.
// • HealthActivitySummaryView  – today, the last 7 days, workouts, step goal,
//                                sharing to Community and disconnecting.
// • AresHealthHomeCard         – compact card on Saad's Home dashboard.

/// Formats an app string from the string catalog with arguments.
private func aresFormat(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: AresL10n.tr(key), arguments: arguments)
}

private enum HealthStyle {
    static let heart = Color(uiColor: .systemPink)
    static let energy = Color(uiColor: .systemOrange)
    static let exercise = Color(uiColor: .systemGreen)
    static let distance = Color(uiColor: .systemTeal)

    static func color(for metric: AresHomeMetric) -> Color {
        switch metric {
        case .steps: return AresPalette.accent
        case .activeEnergy: return energy
        case .exercise, .latestWorkout: return exercise
        case .distance: return distance
        case .restingHeartRate: return heart
        case .netCalories: return AresPalette.warning
        }
    }
}

// MARK: - Entry point

struct AresAppleHealthView: View {
    @ObservedObject private var health = AresHealthManager.shared

    var body: some View {
        Group {
            switch health.state {
            case .unavailable:
                HealthUnavailableView()
            case .notConnected:
                ConnectAppleHealthView()
            case .connected:
                HealthActivitySummaryView()
            }
        }
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
        .navigationTitle(health.state == .connected
                         ? LocalizedStringKey("Activity")
                         : LocalizedStringKey("Apple Health"))
        .navigationBarTitleDisplayMode(.inline)
        .alert("Apple Health", isPresented: Binding(
            get: { health.errorMessage != nil },
            set: { if !$0 { health.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { health.errorMessage = nil }
        } message: {
            Text(health.errorMessage ?? "")
        }
    }
}

// MARK: - Shared pieces

private struct HealthCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Circular progress ring in the style of the Fitness app.
private struct ActivityRing: View {
    let progress: Double
    var color: Color = AresPalette.accent
    var lineWidth: CGFloat = 12

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(progress, 0.001))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.easeOut(duration: 0.6), value: progress)
        .accessibilityHidden(true)
    }
}

private struct MetricTile: View {
    let title: LocalizedStringKey
    let value: String
    let unit: LocalizedStringKey
    let symbol: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(color)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.title2.bold())
                    .monospacedDigit()
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(AresPalette.label)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct HealthInfoRow: View {
    let symbol: String
    let color: Color
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(AresPalette.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct HealthUnavailableView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Apple Health isn't available", systemImage: "heart.slash")
        } description: {
            Text("Health data is only available on iPhone.")
        }
    }
}

// MARK: - Connect Apple Health

struct ConnectAppleHealthView: View {
    @ObservedObject private var health = AresHealthManager.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 12) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 84, height: 84)
                        .background(AresPalette.accent.gradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Connect Apple Health")
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                    Text("See your activity on the Home dashboard.")
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.label)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 12)

                // Step 1 – how much history (Ares's own choice, required).
                HealthCard {
                    Text("Step 1: How much history can Ares read?")
                        .font(.headline)
                    Text("You can change this later.")
                        .font(.subheadline)
                    ForEach(AresHealthHistoryAccess.allCases) { option in
                        historyOption(option)
                    }
                }

                // Step 2 – which data (the iOS Health permission sheet).
                HealthCard {
                    Text("Step 2: Choose which data to share")
                        .font(.headline)
                    Text("iOS asks next. Turn on only what you want to share.")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Ares asks to read:")
                        .font(.subheadline.weight(.semibold))
                        .padding(.top, 4)
                    HealthInfoRow(symbol: "figure.walk", color: AresPalette.accent,
                                  title: "Steps", detail: "Daily count and 7-day trend.")
                    HealthInfoRow(symbol: "flame.fill", color: HealthStyle.energy,
                                  title: "Active energy", detail: "Compared with calories eaten.")
                    HealthInfoRow(symbol: "figure.run", color: HealthStyle.exercise,
                                  title: "Exercise minutes", detail: "From iPhone or Apple Watch.")
                    HealthInfoRow(symbol: "map", color: HealthStyle.distance,
                                  title: "Walking + running distance", detail: "Kilometres each day.")
                    HealthInfoRow(symbol: "figure.mixed.cardio", color: AresPalette.accent,
                                  title: "Workouts", detail: "From the last 7 days.")
                    HealthInfoRow(symbol: "heart.fill", color: HealthStyle.heart,
                                  title: "Resting heart rate", detail: "Latest reading.")
                }

                HealthCard {
                    Text("Your privacy")
                        .font(.headline)
                    HealthInfoRow(symbol: "eye", color: AresPalette.secondaryLabel,
                                  title: "Read only", detail: "Ares never changes your Health data.")
                    HealthInfoRow(symbol: "iphone", color: AresPalette.secondaryLabel,
                                  title: "Stays on this iPhone unless you share it", detail: "Only shared if you post it.")
                    HealthInfoRow(symbol: "checklist", color: AresPalette.secondaryLabel,
                                  title: "You choose", detail: "Change access any time.")
                }

                Button {
                    Task { await health.connect() }
                } label: {
                    HStack {
                        if health.isRequestingAccess {
                            ProgressView().tint(AresPalette.onAccent)
                        }
                        Text("Continue to Health Permissions").fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(AresPalette.accent)
                .foregroundStyle(AresPalette.onAccent)
                .disabled(health.isRequestingAccess || health.historyAccess == nil)

                if health.historyAccess == nil {
                    Text("Choose one to continue.")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                }
            }
            .padding()
        }
    }

    /// One selectable row (radio-button style, at least 44 pt tall).
    private func historyOption(_ option: AresHealthHistoryAccess) -> some View {
        let selected = health.historyAccess == option
        return Button {
            health.historyAccess = option
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: option.symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AresPalette.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(AresL10n.tr(option.title))
                        .font(.subheadline.weight(.semibold))
                    Text(AresL10n.tr(option.detail))
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? AresPalette.accent : AresPalette.label)
            }
            .foregroundStyle(AresPalette.label)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(selected ? AresPalette.accent.opacity(0.15) : AresPalette.cardInset,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

// MARK: - Health Activity Summary

struct HealthActivitySummaryView: View {
    @ObservedObject private var health = AresHealthManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    /// Set when the share button is tapped; presenting the sheet from the draft
    /// itself guarantees the sheet always opens with the right text.
    @State private var shareDraft: HealthShareDraft?
    /// What the member chose to share, and the loaded days for 7 / 30 days / all.
    @State private var sharePeriod: AresSharePeriod = .today
    @State private var periodActivity: [AresSharePeriod: AresPeriodActivity] = [:]
    @State private var confirmingDisconnect = false
    @State private var showingHomeCardEditor = false
    /// Sprint 4: the last 7 days compared with the 7 days before.
    @State private var weekly: AresWeeklySummary?
    @ObservedObject private var reminder = AresGoalReminder.shared

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let notice = health.permissionNotice {
                    permissionNoticeCard(notice)
                }
                if let summary = health.summary {
                    header(summary)
                    if !summary.hasAnyData {
                        noDataCard
                    }
                    todayCard(summary)
                    metricsGrid(summary.today, restingHeartRate: summary.restingHeartRate)
                    weekCard(summary)
                    workoutsCard(summary.workouts)
                    goalCard
                    reminderCard
                    homeCardSettings
                    historyCard
                    dataSourcesCard
                    shareCard(summary)
                } else if health.isLoading {
                    ProgressView("Loading activity…")
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    noDataCard
                }
                privacyFooter
            }
            .padding()
        }
        .refreshable { await health.refresh(force: true) }
        // History window changed: "All" may no longer be allowed, and cached days are stale.
        .onChange(of: health.historyAccess) { _, _ in
            periodActivity = [:]
            weekly = nil
            if !health.availableSharePeriods.contains(sharePeriod) { sharePeriod = .month }
        }
        // New Health data: reload the chosen sharing period so the preview stays current.
        .onChange(of: health.summary?.updatedAt) { _, _ in
            periodActivity = [:]
            Task {
                await loadSharePeriodIfNeeded()
                weekly = await health.loadWeeklySummary()
            }
        }
        .task {
            await reminder.refreshPermission()
            await health.refresh()
            if weekly == nil { weekly = await health.loadWeeklySummary() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await reminder.refreshPermission()
                    await health.refresh()
                }
            }
        }
        .sheet(item: $shareDraft) { draft in
            AresShareToCommunityView(draft: draft.text)
        }
        .sheet(isPresented: $showingHomeCardEditor) {
            AresHomeMetricsEditor()
        }
        .confirmationDialog("Disconnect Apple Health?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { health.disconnect() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your Health data isn't changed.")
        }
    }

    // MARK: Sections

    private func header(_ summary: AresHealthSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(summary.updatedAt, format: .dateTime.weekday(.wide).day().month(.wide))
                .font(.title2.bold())
            HStack(spacing: 6) {
                Image(systemName: "heart.fill").foregroundStyle(HealthStyle.heart)
                Text(aresFormat("From Apple Health · Updated %@", summary.updatedAt.formatted(date: .omitted, time: .shortened)))
                if health.isLive {
                    LiveBadge()
                }
            }
            .font(.caption)
            .foregroundStyle(AresPalette.label)
        }
    }

    /// Information after connecting (not an error), shown in place instead of a pop-up.
    private func permissionNoticeCard(_ notice: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(AresPalette.accent)
            Text(notice)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                health.permissionNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// Sprint 3: choose which metrics the Home dashboard card shows.
    private var homeCardSettings: some View {
        HealthCard {
            Text("Home card")
                .font(.headline)
            Text(health.homeMetrics.map { AresL10n.tr($0.title) }.joined(separator: " · "))
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showingHomeCardEditor = true
            } label: {
                Label("Choose Metrics", systemImage: "slider.horizontal.3")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(AresPalette.accent)
            .foregroundStyle(AresPalette.label)
        }
    }

    /// Sprint 3: which devices and apps recorded the data (iPhone, Apple Watch…).
    private var dataSourcesCard: some View {
        HealthCard {
            Text("Data sources")
                .font(.headline)
            if health.dataSources.isEmpty {
                Text("Nothing recorded this week.")
                    .font(.subheadline)
            } else {
                Text("Recorded this week by:")
                    .font(.caption)
                ForEach(health.dataSources, id: \.self) { name in
                    Label(name, systemImage: Self.sourceSymbol(for: name))
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    static func sourceSymbol(for name: String) -> String {
        let lowered = name.lowercased()
        if lowered.contains("watch") { return "applewatch" }
        if lowered.contains("iphone") { return "iphone" }
        return "apps.iphone"
    }

    private var noDataCard: some View {
        HealthCard {
            Label("No activity found yet", systemImage: "questionmark.circle")
                .font(.headline)
            Text("Ares can't see any Health data yet.")
                .font(.subheadline)
                .foregroundStyle(AresPalette.label)
            Text("Turn access on in Health › your profile › Apps › Ares.")
                .font(.subheadline)
                .foregroundStyle(AresPalette.label)
            Button {
                if let url = URL(string: "x-apple-health://") { openURL(url) }
            } label: {
                Label("Open Health App", systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(.bordered)
        }
    }

    private func todayCard(_ summary: AresHealthSummary) -> some View {
        let today = summary.today
        let progress = AresActivityMath.progress(Double(today.steps), goal: Double(health.stepGoal))
        let streak = AresActivityMath.streak(in: summary.week, goal: health.stepGoal)
        let remaining = max(health.stepGoal - today.steps, 0)

        return HealthCard {
            HStack(spacing: 20) {
                ZStack {
                    ActivityRing(progress: progress, lineWidth: 14)
                    VStack(spacing: 0) {
                        Text(today.steps.formatted())
                            .font(.title3.bold())
                            .monospacedDigit()
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                        Text("steps")
                            .font(.caption2)
                            .foregroundStyle(AresPalette.label)
                    }
                    .padding(.horizontal, 18)
                }
                .frame(width: 120, height: 120)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Today's steps").font(.headline)
                    Text(aresFormat("Goal: %@ steps", health.stepGoal.formatted()))
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.label)
                    if remaining == 0 {
                        Label("Goal reached", systemImage: "checkmark.seal.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AresPalette.success)
                    } else {
                        Text(aresFormat("%@ to go", remaining.formatted()))
                            .font(.subheadline.weight(.semibold))
                    }
                    if streak > 0 {
                        Label(aresFormat("%@-day streak", streak.formatted()), systemImage: "flame.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(HealthStyle.energy)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(aresFormat("%@ of %@ steps today", today.steps.formatted(), health.stepGoal.formatted()))
        }
    }

    private func metricsGrid(_ today: AresDailyActivity, restingHeartRate: Double?) -> some View {
        LazyVGrid(columns: columns, spacing: 12) {
            MetricTile(title: "Active energy",
                       value: Int(today.activeEnergy.rounded()).formatted(),
                       unit: "kcal", symbol: "flame.fill", color: HealthStyle.energy)
            MetricTile(title: "Exercise",
                       value: Int(today.exerciseMinutes.rounded()).formatted(),
                       unit: "min", symbol: "figure.run", color: HealthStyle.exercise)
            MetricTile(title: "Distance",
                       value: today.distanceKm.formatted(.number.precision(.fractionLength(1))),
                       unit: "km", symbol: "map", color: HealthStyle.distance)
            MetricTile(title: "Resting HR",
                       value: restingHeartRate.map { Int($0.rounded()).formatted() } ?? "–",
                       unit: "bpm", symbol: "heart.fill", color: HealthStyle.heart)
        }
    }

    private func weekCard(_ summary: AresHealthSummary) -> some View {
        let goal = health.stepGoal
        let average = AresActivityMath.averageSteps(summary.week)
        let best = AresActivityMath.bestDay(summary.week)

        return HealthCard {
            Text("Last 7 days").font(.headline)
            Chart {
                ForEach(summary.week) { day in
                    BarMark(
                        x: .value("Day", day.date, unit: .day),
                        y: .value("Steps", day.steps)
                    )
                    .foregroundStyle(day.steps >= goal ? AresPalette.accent : AresPalette.accent.opacity(0.35))
                    .cornerRadius(5)
                }
                RuleMark(y: .value("Goal", goal))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(AresPalette.label)
                    .annotation(position: .top, alignment: .leading) {
                        Text("Goal")
                            .font(.caption2)
                            .foregroundStyle(AresPalette.label)
                    }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
            .frame(height: 180)
            .accessibilityLabel("Steps for the last 7 days")

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daily average").font(.caption).foregroundStyle(AresPalette.label)
                    Text(average.formatted()).font(.headline).monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Best day").font(.caption).foregroundStyle(AresPalette.label)
                    if let best {
                        Text(aresFormat("%@ · %@", best.date.formatted(.dateTime.weekday(.abbreviated)), best.steps.formatted()))
                            .font(.headline)
                            .monospacedDigit()
                    } else {
                        Text("–").font(.headline)
                    }
                }
            }

            // Sprint 4: weekly summary. Shared with "7 Days" under Share to Community.
            if let weekly {
                Divider()
                if let change = weekly.stepChangePercent, let text = AresActivityMath.weeklyChangeText(weekly) {
                    Label(text, systemImage: change > 0 ? "arrow.up.right" : change < 0 ? "arrow.down.right" : "equal")
                        .font(.subheadline.weight(.semibold))
                }
                HStack(alignment: .top) {
                    weekTotal("Goal days", value: aresFormat("%@ / %@", weekly.goalDays(goal: goal).formatted(),
                                                             weekly.days.count.formatted()))
                    weekTotal("Exercise", value: aresFormat("%@ min", weekly.exerciseMinutes.formatted()))
                    weekTotal("Distance", value: aresFormat("%@ km", weekly.distanceKm.formatted(.number.precision(.fractionLength(1)))))
                }
            }
        }
    }

    private func weekTotal(_ title: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption)
            Text(value).font(.headline).monospacedDigit()
        }
        .foregroundStyle(AresPalette.label)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func workoutsCard(_ workouts: [AresWorkoutSummary]) -> some View {
        HealthCard {
            Text("Recent workouts").font(.headline)
            if workouts.isEmpty {
                Text("No workouts recorded in the last 7 days.")
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.label)
            } else {
                ForEach(workouts) { workout in
                    HStack(spacing: 12) {
                        Image(systemName: workout.symbolName)
                            .font(.title3)
                            .foregroundStyle(HealthStyle.exercise)
                            .frame(width: 36, height: 36)
                            .background(HealthStyle.exercise.opacity(0.15), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AresL10n.tr(workout.name)).font(.subheadline.weight(.semibold))
                            Text(workout.start.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                                .font(.caption)
                                .foregroundStyle(AresPalette.label)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(Duration.seconds(workout.duration)
                                .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                            if let energy = workout.activeEnergy, energy > 0 {
                                Text(aresFormat("%@ kcal", Int(energy.rounded()).formatted()))
                                    .font(.caption)
                                    .foregroundStyle(AresPalette.label)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    if workout.id != workouts.last?.id { Divider() }
                }
            }
        }
    }

    private var goalCard: some View {
        HealthCard {
            Stepper(value: $health.stepGoal,
                    in: AresActivityMath.stepGoalRange,
                    step: AresActivityMath.stepGoalStep) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daily step goal").font(.headline)
                    Text(aresFormat("%@ steps", health.stepGoal.formatted()))
                        .font(.subheadline)
                        .foregroundStyle(AresPalette.label)
                        .monospacedDigit()
                }
            }
        }
    }

    // MARK: Sprint 4 – step goal reminder

    private var reminderCard: some View {
        HealthCard {
            Toggle(isOn: Binding(
                get: { reminder.isEnabled },
                set: { newValue in Task { await reminder.setEnabled(newValue) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Step goal reminder").font(.headline)
                    Text(aresFormat("A notification when you reach %@%% of your goal, once a day between 8 AM and 10 PM.",
                                    AresGoalReminderMath.thresholdPercent.formatted()))
                        .font(.caption)
                        .foregroundStyle(AresPalette.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(AresPalette.accent)
            .disabled(reminder.isAskingPermission)

            if reminder.isBlockedInSettings {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Notifications for Ares are off in Settings.", systemImage: "bell.slash.fill")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    } label: {
                        Label("Open Settings", systemImage: "gear")
                    }
                    .buttonStyle(.bordered)
                }
                .foregroundStyle(AresPalette.label)
            }
        }
    }

    /// The history window chosen on the Connect screen, changeable here.
    private var historyCard: some View {
        HealthCard {
            Text("Health history Ares can read")
                .font(.headline)
            Text(AresL10n.tr((health.historyAccess ?? .last30Days).detail))
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Health history Ares can read", selection: Binding(
                get: { health.historyAccess ?? .last30Days },
                set: { health.historyAccess = $0 }
            )) {
                ForEach(AresHealthHistoryAccess.allCases) { option in
                    Text(AresL10n.tr(option.title)).tag(option)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    /// Share to Community: the member first picks today, 7 days, 30 days or all
    /// of their activity, sees exactly what will be posted, then shares it.
    private func shareCard(_ summary: AresHealthSummary) -> some View {
        let draft = currentShareDraft(summary)

        return HealthCard {
            Label("Share to Community", systemImage: "square.and.arrow.up")
                .font(.headline)
            Text("Pick a period. You can edit the post before publishing.")
                .font(.subheadline)
                .foregroundStyle(AresPalette.label)
                .fixedSize(horizontal: false, vertical: true)

            Picker("Activity to share", selection: $sharePeriod) {
                ForEach(health.availableSharePeriods) { period in
                    Text(AresL10n.tr(period.pickerTitle)).tag(period)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 6) {
                Text("Preview")
                    .font(.caption.weight(.semibold))
                if let draft {
                    Text(draft)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Loading activity…").font(.footnote)
                    }
                }
            }
            .foregroundStyle(AresPalette.label)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)

            Button {
                if let draft { shareDraft = HealthShareDraft(text: draft) }
            } label: {
                Label(AresL10n.tr(sharePeriod.buttonTitle), systemImage: "square.and.arrow.up")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(AresPalette.accent)
            .foregroundStyle(AresPalette.onAccent)
            .disabled(draft == nil)
        }
        .task(id: sharePeriod) { await loadSharePeriodIfNeeded() }
    }

    private func currentShareDraft(_ summary: AresHealthSummary) -> String? {
        let streak = AresActivityMath.streak(in: summary.week, goal: health.stepGoal)
        if sharePeriod == .today {
            return AresActivityMath.shareDraft(for: summary.today, goal: health.stepGoal, streak: streak)
        }
        // Sprint 4: 7 days shares the weekly summary, with the change from the week before.
        if sharePeriod == .week {
            return weekly.map { AresActivityMath.weeklyShareDraft($0, goal: health.stepGoal) }
        }
        guard let activity = periodActivity[sharePeriod] else { return nil }
        return AresActivityMath.periodShareDraft(activity, goal: health.stepGoal, streak: streak)
    }

    private func loadSharePeriodIfNeeded() async {
        let period = sharePeriod
        guard period != .today, period != .week, periodActivity[period] == nil else { return }
        if let activity = await health.loadActivity(for: period) {
            periodActivity[period] = activity
        }
    }

    private var privacyFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Health data stays on this iPhone unless you share it.")
                .font(.caption)
                .foregroundStyle(AresPalette.label)
            Button(role: .destructive) {
                confirmingDisconnect = true
            } label: {
                Label("Disconnect Apple Health", systemImage: "xmark.circle")
                    .font(.subheadline)
            }
        }
        .padding(.top, 4)
    }
}

private struct HealthShareDraft: Identifiable {
    let id = UUID()
    let text: String
}

// MARK: - Home dashboard card

/// Shown on the Home tab. Invites the member to connect, or shows today's activity
/// next to the calories they have eaten (from Meals).
struct AresHealthHomeCard: View {
    let caloriesEaten: Double

    @ObservedObject private var health = AresHealthManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("ares.health.homeInviteHidden") private var inviteHidden = false
    @State private var showingCustomise = false

    var body: some View {
        Group {
            switch health.state {
            case .unavailable:
                EmptyView()
            case .notConnected:
                if !inviteHidden { inviteCard }
            case .connected:
                activityCard
            }
        }
        .task { await health.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await health.refresh() } }
        }
    }

    private var inviteCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Label("Apple Health", systemImage: "heart.fill")
                    .font(.headline)
                    .foregroundStyle(HealthStyle.heart)
                Spacer()
                Button {
                    withAnimation { inviteHidden = true }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AresPalette.label)
                        .padding(6)
                        .background(AresPalette.fill, in: Circle())
                }
                .accessibilityLabel("Hide")
            }
            Text("See your steps and workouts here.")
                .font(.subheadline)
                .foregroundStyle(AresPalette.label)
            NavigationLink {
                AresAppleHealthView()
            } label: {
                Text("Connect").fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent)
            .tint(AresPalette.accent)
            .foregroundStyle(AresPalette.onAccent)
            Text("You can also connect later from More.")
                .font(.caption2)
                .foregroundStyle(AresPalette.label)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var activityCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Today's Activity").font(.headline)
                if health.isLive {
                    LiveBadge()
                }
                Spacer()
                Button {
                    showingCustomise = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 32)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(AresPalette.label)
                .accessibilityLabel("Customise Home card")
            }

            NavigationLink {
                AresAppleHealthView()
            } label: {
                VStack(alignment: .leading, spacing: 14) {
                    if let summary = health.summary {
                        connectedContent(summary)
                    } else {
                        HStack {
                            ProgressView()
                            Text("Loading activity…")
                                .font(.subheadline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 80)
                    }
                    HStack {
                        Label("Apple Health", systemImage: "heart.fill")
                            .font(.caption)
                            .foregroundStyle(HealthStyle.heart)
                        Spacer()
                        Text("View activity")
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .foregroundStyle(AresPalette.label)
        .sheet(isPresented: $showingCustomise) {
            AresHomeMetricsEditor()
        }
    }

    /// Shows only the metrics the member chose (Sprint 3), in a fixed order.
    @ViewBuilder
    private func connectedContent(_ summary: AresHealthSummary) -> some View {
        let today = summary.today
        let metrics = health.homeMetrics
        let tileMetrics: [AresHomeMetric] = [.activeEnergy, .exercise, .distance, .restingHeartRate]
        let tiles = metrics.filter { tileMetrics.contains($0) }

        if metrics.contains(.steps) {
            let progress = AresActivityMath.progress(Double(today.steps), goal: Double(health.stepGoal))
            HStack(spacing: 16) {
                ZStack {
                    ActivityRing(progress: progress, lineWidth: 9)
                    Image(systemName: "figure.walk")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AresPalette.accent)
                }
                .frame(width: 70, height: 70)

                VStack(alignment: .leading, spacing: 4) {
                    Text(aresFormat("%@ steps", today.steps.formatted()))
                        .font(.title3.bold())
                        .monospacedDigit()
                    Text(aresFormat("Goal: %@ steps", health.stepGoal.formatted()))
                        .font(.caption)
                }
            }
            .accessibilityElement(children: .combine)
        }

        if !tiles.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(tiles) { metric in
                    homeTile(metric, today: today, restingHeartRate: summary.restingHeartRate)
                }
            }
        }

        if metrics.contains(.latestWorkout) {
            latestWorkoutRow(summary.workouts.first)
        }

        if metrics.contains(.netCalories), summary.hasAnyData {
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Net calories").font(.subheadline)
                    Text(aresFormat("%@ eaten − %@ burned",
                                    Int(caloriesEaten.rounded()).formatted(),
                                    Int(today.activeEnergy.rounded()).formatted()))
                        .font(.caption2)
                }
                Spacer()
                Text(aresFormat("%@ kcal", AresActivityMath.netCalories(eaten: caloriesEaten, burned: today.activeEnergy).formatted()))
                    .font(.headline)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        }

        if !summary.hasAnyData {
            Text("No Health data yet.")
                .font(.caption)
        }
    }

    private func homeTile(_ metric: AresHomeMetric, today: AresDailyActivity, restingHeartRate: Double?) -> some View {
        let value: String
        let label: LocalizedStringKey
        switch metric {
        case .activeEnergy:
            value = aresFormat("%@ kcal", Int(today.activeEnergy.rounded()).formatted()); label = "Active energy"
        case .exercise:
            value = aresFormat("%@ min", Int(today.exerciseMinutes.rounded()).formatted()); label = "Exercise"
        case .distance:
            value = aresFormat("%@ km", today.distanceKm.formatted(.number.precision(.fractionLength(1)))); label = "Distance"
        default:
            value = restingHeartRate.map { aresFormat("%@ bpm", Int($0.rounded()).formatted()) } ?? "–"; label = "Resting HR"
        }
        return HStack(spacing: 8) {
            Image(systemName: metric.symbol)
                .foregroundStyle(HealthStyle.color(for: metric))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.subheadline.bold())
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(label)
                    .font(.caption2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func latestWorkoutRow(_ workout: AresWorkoutSummary?) -> some View {
        if let workout {
            HStack(spacing: 10) {
                Image(systemName: workout.symbolName)
                    .foregroundStyle(HealthStyle.exercise)
                    .frame(width: 30, height: 30)
                    .background(HealthStyle.exercise.opacity(0.15), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(AresL10n.tr(workout.name)).font(.subheadline.weight(.semibold))
                    Text(workout.start.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                        .font(.caption2)
                }
                Spacer()
                Text(Duration.seconds(workout.duration)
                    .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        } else {
            Label("No workouts this week", systemImage: "figure.mixed.cardio")
                .font(.caption)
        }
    }
}

// MARK: - Sprint 3 shared pieces

/// Small "Live" tag shown while HealthKit observers keep the data up to date.
struct LiveBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(AresPalette.success)
                .frame(width: 6, height: 6)
            Text("Live")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AresPalette.label)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(AresPalette.success.opacity(0.18), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live: updates automatically")
    }
}

/// Sprint 3: lets the member choose which metrics the Home card shows.
struct AresHomeMetricsEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var health = AresHealthManager.shared

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(AresHomeMetric.allCases) { metric in
                        Toggle(isOn: Binding(
                            get: { health.homeMetrics.contains(metric) },
                            set: { _ in health.homeMetrics = AresHomeMetric.toggled(metric, in: health.homeMetrics) }
                        )) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(AresL10n.tr(metric.title))
                                    Text(AresL10n.tr(metric.detail))
                                        .font(.caption)
                                }
                            } icon: {
                                Image(systemName: metric.symbol)
                                    .foregroundStyle(HealthStyle.color(for: metric))
                            }
                        }
                        // The card always shows at least one metric.
                        .disabled(health.homeMetrics == [metric])
                    }
                } header: {
                    Text("Show on the Home card")
                } footer: {
                    Text("Choose at least one.")
                }

                Section {
                    Button("Reset to Default") {
                        health.homeMetrics = AresHomeMetric.defaults
                    }
                }
            }
            .tint(AresPalette.accent)
            .foregroundStyle(AresPalette.label)
            .navigationTitle("Customise Home Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
