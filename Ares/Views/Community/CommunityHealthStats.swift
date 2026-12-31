import SwiftUI
import Charts

/// Apple Health numbers attached to a post. They are saved with the post and
/// can't be edited, unlike the description next to them.
nonisolated struct CommunityHealthStats: Codable, Equatable, Sendable {
    /// An `AresSharePeriod`.
    var period: String
    var steps: Int
    /// Steps a day.
    var average: Int
    var goal: Int
    /// Days on which the step goal was reached, out of `days`.
    var goalDays: Int
    var days: Int
    var energy: Int
    var exercise: Int
    var distance: Double
    var workouts: Int
    var streak: Int
    /// Change in steps from the 7 days before, in percent.
    var change: Int?
    /// Steps a day for each bar, oldest first. Long periods share a bar between
    /// several days. Empty for a single day.
    var bars: [Int]
    var start: Date
    var end: Date

    static let maxBars = 30

    init(period: AresSharePeriod, days allDays: [AresDailyActivity], workouts: Int, goal: Int, streak: Int, change: Int? = nil) {
        // "All" starts from the first day that has any Health data.
        let shown = period == .allTime ? Array(allDays.drop(while: { !$0.hasData })) : allDays
        self.period = period.rawValue
        steps = shown.reduce(0) { $0 + $1.steps }
        average = AresActivityMath.averageSteps(shown)
        self.goal = goal
        goalDays = goal > 0 ? shown.filter { $0.steps >= goal }.count : 0
        days = shown.count
        energy = Int(shown.reduce(0) { $0 + $1.activeEnergy }.rounded())
        exercise = Int(shown.reduce(0) { $0 + $1.exerciseMinutes }.rounded())
        distance = shown.reduce(0) { $0 + $1.distanceKm }
        self.workouts = workouts
        self.streak = streak
        self.change = change
        if shown.count > 1 {
            let size = (shown.count + Self.maxBars - 1) / Self.maxBars
            bars = stride(from: 0, to: shown.count, by: size).map { index in
                AresActivityMath.averageSteps(Array(shown[index..<min(index + size, shown.count)]))
            }
        } else {
            bars = []
        }
        // Midday, so members in other time zones see the same dates.
        start = (shown.first?.date ?? Date()).addingTimeInterval(12 * 3_600)
        end = (shown.last?.date ?? Date()).addingTimeInterval(12 * 3_600)
    }

    var title: String {
        switch AresSharePeriod(rawValue: period) {
        case .week: return "Last 7 days"
        case .month: return "Last 30 days"
        case .allTime: return "All activity"
        default: return "Today"
        }
    }
}

/// The stats as a card with a graph. Nothing in it can be tapped or changed.
struct CommunityHealthStatsCard: View {
    let stats: CommunityHealthStats

    private struct Tile: Identifiable {
        let id: String
        let value: String
    }

    private var tiles: [Tile] {
        var tiles: [Tile] = []
        if stats.energy > 0 {
            tiles.append(Tile(id: "Active energy", value: String(format: AresL10n.tr("%@ kcal"), stats.energy.formatted())))
        }
        if stats.exercise > 0 {
            tiles.append(Tile(id: "Exercise", value: String(format: AresL10n.tr("%@ min"), stats.exercise.formatted())))
        }
        if stats.distance >= 0.1 {
            let distance = stats.distance.formatted(.number.precision(.fractionLength(1)))
            tiles.append(Tile(id: "Distance", value: String(format: AresL10n.tr("%@ km"), distance)))
        }
        if stats.workouts > 0 { tiles.append(Tile(id: "Workouts", value: stats.workouts.formatted())) }
        if stats.goalDays > 0, stats.days > 1 {
            tiles.append(Tile(id: "Goal days", value: "\(stats.goalDays.formatted()) / \(stats.days.formatted())"))
        }
        if stats.streak > 1 { tiles.append(Tile(id: "Day streak", value: stats.streak.formatted())) }
        return tiles
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "heart.fill").foregroundStyle(Color(uiColor: .systemPink))
                Text("Apple Health")
                Spacer()
                Text(AresL10n.tr(stats.title))
            }
            .font(.caption.weight(.semibold))

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(verbatim: stats.steps.formatted())
                        .font(.title.bold())
                        .monospacedDigit()
                    Text("steps").font(.subheadline)
                    Spacer()
                    if let change = stats.change, change != 0 {
                        Label {
                            Text(verbatim: (Double(abs(change)) / 100).formatted(.percent))
                        } icon: {
                            Image(systemName: change > 0 ? "arrow.up.right" : "arrow.down.right")
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                if stats.days > 1 {
                    Text(verbatim: String(format: AresL10n.tr("%@ steps a day on average"), stats.average.formatted()))
                        .font(.caption)
                }
            }

            if stats.bars.isEmpty {
                goalProgress
            } else {
                graph
            }

            if !tiles.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .leading), count: 3),
                          alignment: .leading, spacing: 10) {
                    ForEach(tiles) { tile in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: tile.value)
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                            Text(AresL10n.tr(tile.id)).font(.caption2)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    }
                }
            }
        }
        .foregroundStyle(AresPalette.label)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AresPalette.cardInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// A single day has no graph: it shows how close the day came to the goal.
    @ViewBuilder
    private var goalProgress: some View {
        if stats.goal > 0 {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: AresActivityMath.progress(Double(stats.steps), goal: Double(stats.goal)))
                    .tint(AresPalette.accent)
                HStack {
                    Text("Step goal")
                    Spacer()
                    Text(verbatim: stats.goal.formatted())
                }
                .font(.caption2)
            }
        }
    }

    private var graph: some View {
        VStack(spacing: 4) {
            Chart {
                ForEach(stats.bars.indices, id: \.self) { index in
                    BarMark(x: .value("Day", String(index)), y: .value("Steps", stats.bars[index]), width: .ratio(0.7))
                        .foregroundStyle(AresPalette.accent.opacity(stats.bars[index] >= stats.goal ? 1 : 0.5))
                        .cornerRadius(2)
                }
                if stats.goal > 0 {
                    RuleMark(y: .value("Step goal", stats.goal))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(AresPalette.label.opacity(0.6))
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
            .frame(height: 120)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            HStack {
                Text(stats.start, format: .dateTime.day().month(.abbreviated))
                Spacer()
                Text(stats.end, format: .dateTime.day().month(.abbreviated))
            }
            .font(.caption2)
        }
    }
}
