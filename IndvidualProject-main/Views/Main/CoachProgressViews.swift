import SwiftUI
import Charts

// Sprint 3 (Abdulaziz): progress charts inside the AI Coach tab.
// Built from the same logged sets as Progressive Overload and the Weekly
// Review (CoachInsightsStore.trainingSets), so all three always agree.

struct CoachProgressChartsView: View {
    @ObservedObject private var coach = CoachStore.shared
    @ObservedObject private var insights = CoachInsightsStore.shared

    var body: some View {
        let sets = insights.trainingSets
        let exercises = CoachProgressSeries.exercises(from: sets)
        let weeks = CoachProgressSeries.weeklyVolume(from: sets)
        let loggedSets = coach.sessions.flatMap(\.sets).filter { $0.reps > 0 }
        let cameraSets = loggedSets.filter { $0.cameraVerified == true }.count

        List {
            if exercises.isEmpty {
                ContentUnavailableView(
                    "No progress yet",
                    systemImage: "chart.xyaxis.line",
                    description: Text("Finish a workout with weights and reps logged, and your charts appear here.")
                )
                .listRowBackground(Color.clear)
            } else {
                Section {
                    CoachVolumeChart(weeks: weeks)
                } header: {
                    Text("Weekly training volume")
                } footer: {
                    Text("Weight × reps for each week, over the last 12 weeks. Weeks without workouts show as 0.")
                }

                Section {
                    ForEach(exercises) { progress in
                        NavigationLink {
                            CoachExerciseProgressView(progress: progress)
                        } label: {
                            CoachExerciseProgressRow(progress: progress)
                        }
                    }
                } header: {
                    Text("Strength by exercise")
                } footer: {
                    Text("Weighted exercises show estimated one-rep max (Epley: weight × (1 + reps ÷ 30)). Bodyweight exercises show your best set.")
                }

                if !loggedSets.isEmpty {
                    Section {
                        LabeledContent("Sets counted by the camera") {
                            Text("\(cameraSets) of \(loggedSets.count)").monospacedDigit()
                        }
                    } footer: {
                        Text("Open the Camera Coach from a workout to count and log sets automatically.")
                    }
                }
            }
        }
        .navigationTitle("Progress Charts")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
    }
}

// MARK: - Weekly volume

struct CoachVolumeChart: View {
    let weeks: [CoachWeeklyVolume]

    private var thisWeek: CoachWeeklyVolume? { weeks.last }
    private var lastWeek: CoachWeeklyVolume? { weeks.count >= 2 ? weeks[weeks.count - 2] : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("This week").font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                    Text(CoachFormat.kg(thisWeek?.volume ?? 0))
                        .font(.title2.bold()).monospacedDigit()
                }
                Spacer()
                if let change = changeText {
                    Text(change)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AresPalette.secondaryLabel)
                        .multilineTextAlignment(.trailing)
                }
            }

            Chart(weeks) { week in
                BarMark(
                    x: .value("Week", week.weekStart, unit: .weekOfYear),
                    y: .value("Volume (kg)", week.volume)
                )
                .foregroundStyle(week.weekStart == thisWeek?.weekStart
                                 ? AresPalette.accent : AresPalette.accent.opacity(0.45))
                .cornerRadius(3)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .weekOfYear, count: 3)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let kg = value.as(Double.self) { Text(Self.compact(kg)) }
                    }
                }
            }
            .frame(height: 190)
            .accessibilityLabel("Weekly training volume for the last \(weeks.count) weeks")
        }
        .padding(.vertical, 6)
    }

    private var changeText: String? {
        guard let thisWeek, let lastWeek, lastWeek.volume > 0 else { return nil }
        guard let change = CoachMath.percentChange(from: lastWeek.volume, to: thisWeek.volume) else { return nil }
        return "\(CoachFormat.percent(change)) vs last week"
    }

    static func compact(_ kg: Double) -> String {
        kg >= 1000 ? "\(CoachProgressFormat.number(kg / 1000))k" : CoachProgressFormat.number(kg)
    }
}

// MARK: - Exercise list row

struct CoachExerciseProgressRow: View {
    let progress: CoachExerciseProgress

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(progress.name).font(.subheadline.weight(.semibold))
                if let latest = progress.latest {
                    Text("\(CoachProgressFormat.number(latest)) \(progress.unit) · \(progress.points.count) session(s)")
                        .font(.caption).foregroundStyle(AresPalette.secondaryLabel).monospacedDigit()
                }
                TrendBadge(trend: progress.analysis.trend)
            }
            Spacer(minLength: 8)
            if progress.points.count >= 2 {
                Chart(progress.points) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Value", point.value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(progress.analysis.trend.color)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(width: 84, height: 36)
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Exercise detail

struct CoachExerciseProgressView: View {
    let progress: CoachExerciseProgress

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    TrendBadge(trend: progress.analysis.trend)
                    chart
                    legend
                }
                .padding(.vertical, 6)
            } header: {
                Text(progress.metricName)
            } footer: {
                Text(footerText)
            }

            Section {
                HStack(spacing: 10) {
                    StatTile(title: "Latest", value: value(progress.latest))
                    StatTile(title: "Best", value: value(progress.best))
                    StatTile(title: "Change", value: progress.changeSinceStart.map(CoachFormat.percent) ?? "—",
                             detail: "since first session")
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            }

            Section("Sessions") {
                ForEach(progress.points.reversed()) { point in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(point.date.formatted(date: .abbreviated, time: .omitted))
                                .font(.subheadline)
                            Text(point.summary)
                                .font(.caption).foregroundStyle(AresPalette.secondaryLabel)
                        }
                        Spacer()
                        Text(value(point.value)).font(.subheadline.weight(.semibold)).monospacedDigit()
                        if point.isPersonalBest {
                            Image(systemName: "star.fill")
                                .foregroundStyle(AresPalette.warning)
                                .accessibilityLabel("Personal best")
                        }
                    }
                }
            }
        }
        .navigationTitle(progress.name)
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(AresPalette.background.ignoresSafeArea())
        .foregroundStyle(AresPalette.label)
        .tint(AresPalette.accent)
    }

    private var chart: some View {
        Chart {
            if let start = progress.plateauStart, let end = progress.lastDate {
                RectangleMark(xStart: .value("Plateau start", start), xEnd: .value("Plateau end", end))
                    .foregroundStyle(AresPalette.warning.opacity(0.14))
            }
            if let best = progress.best, progress.points.count >= 2 {
                RuleMark(y: .value("Best", best))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(AresPalette.secondaryLabel)
            }
            ForEach(progress.points) { point in
                LineMark(x: .value("Date", point.date), y: .value("Value", point.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(AresPalette.accent)
                PointMark(x: .value("Date", point.date), y: .value("Value", point.value))
                    .symbol(point.isPersonalBest ? BasicChartSymbolShape.diamond : BasicChartSymbolShape.circle)
                    .symbolSize(point.isPersonalBest ? 80 : 36)
                    .foregroundStyle(point.isPersonalBest ? AresPalette.warning : AresPalette.accent)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            }
        }
        .frame(height: 220)
        .accessibilityLabel("\(progress.metricName) over \(progress.points.count) sessions")
    }

    private var legend: some View {
        HStack(spacing: 14) {
            Label("Personal best", systemImage: "diamond.fill")
                .foregroundStyle(AresPalette.warning)
            if progress.plateauStart != nil {
                Label("Plateau", systemImage: "rectangle.fill")
                    .foregroundStyle(AresPalette.warning.opacity(0.5))
            }
            Label("Best so far", systemImage: "line.horizontal.3")
                .foregroundStyle(AresPalette.secondaryLabel)
        }
        .font(.caption2)
    }

    private var footerText: String {
        switch progress.analysis.trend {
        case .plateau:
            return "The shaded sessions are flat. Progressive Overload suggests a lighter week to break the plateau."
        case .declining:
            return "The last sessions are below your best. Check sleep and recovery, or take a lighter week."
        case .improving:
            return "You set a new best in your latest session."
        default:
            return progress.isBodyweight
                ? "Best set in reps for each session."
                : "Estimated one-rep max from your heaviest sets in each session."
        }
    }

    private func value(_ number: Double?) -> String {
        guard let number else { return "—" }
        return "\(CoachProgressFormat.number(number)) \(progress.unit)"
    }
}

/// A number with at most one decimal and no unit ("79.2", "80").
enum CoachProgressFormat {
    static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }
}
