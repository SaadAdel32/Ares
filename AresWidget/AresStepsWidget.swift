import WidgetKit
import SwiftUI
import UIKit

// MARK: - Ares Steps widget (Sprint 4 – Feature 11, Tariq)
//
// A widget with today's steps and the daily step goal: small and medium on the
// Home Screen, and circular, rectangular and inline on the Lock Screen. Tapping
// it opens Activity in Ares. The widget can't read Apple Health, so Ares saves the
// numbers in the shared App Group after every Health refresh
// (IndvidualProject-main/AresAdditions/Health/AresHealthManager.swift, AresWidgetBridge).
// The keys below must match that file.

private enum AresWidgetShared {
    static let appGroup = "group.polytechnic.IndvidualProject-main"
    static let kind = "AresStepsWidget"
    static let defaultGoal = 8_000

    enum Keys {
        static let connected = "widget.connected"
        static let steps = "widget.steps"
        static let goal = "widget.goal"
        static let streak = "widget.streak"
        static let day = "widget.day"
        static let language = "widget.language"
    }
}

// MARK: Timeline

struct AresStepsEntry: TimelineEntry {
    let date: Date
    let isConnected: Bool
    let steps: Int
    let goal: Int
    let streak: Int
    /// "en" or "ar": the language chosen in Ares (Profile › Language).
    let language: String

    var progress: Double { goal > 0 ? min(Double(steps) / Double(goal), 1) : 0 }
    var remaining: Int { max(goal - steps, 0) }
    var goalReached: Bool { goal > 0 && steps >= goal }

    static let sample = AresStepsEntry(date: Date(), isConnected: true, steps: 6_480, goal: 8_000, streak: 4,
                                       language: Bundle.main.preferredLocalizations.first ?? "en")
}

struct AresStepsProvider: TimelineProvider {
    func placeholder(in context: Context) -> AresStepsEntry {
        .sample
    }

    func getSnapshot(in context: Context, completion: @escaping (AresStepsEntry) -> Void) {
        let entry = Self.entry(at: Date())
        // The widget gallery shows sample numbers until Ares has saved real ones.
        completion(context.isPreview && !entry.isConnected ? .sample : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AresStepsEntry>) -> Void) {
        let now = Date()
        let calendar = Calendar.current
        var entries = [Self.entry(at: now)]
        // Start again at zero steps at midnight, even if Ares hasn't run yet.
        if let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            entries.append(Self.entry(at: midnight))
        }
        // Read the saved numbers again in 30 minutes. Ares also asks for a
        // reload when new steps arrive.
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }

    /// Reads the snapshot Ares saved. Steps belong to the day they were read.
    static func entry(at date: Date) -> AresStepsEntry {
        let defaults = UserDefaults(suiteName: AresWidgetShared.appGroup)
        let connected = defaults?.bool(forKey: AresWidgetShared.Keys.connected) ?? false
        let savedGoal = defaults?.integer(forKey: AresWidgetShared.Keys.goal) ?? 0
        let savedDay = defaults?.object(forKey: AresWidgetShared.Keys.day) as? Date
        let isSameDay = savedDay.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false
        let language = defaults?.string(forKey: AresWidgetShared.Keys.language)
            ?? Bundle.main.preferredLocalizations.first
            ?? "en"

        return AresStepsEntry(
            date: date,
            isConnected: connected,
            steps: isSameDay ? (defaults?.integer(forKey: AresWidgetShared.Keys.steps) ?? 0) : 0,
            goal: savedGoal > 0 ? savedGoal : AresWidgetShared.defaultGoal,
            streak: isSameDay ? (defaults?.integer(forKey: AresWidgetShared.Keys.streak) ?? 0) : 0,
            language: language
        )
    }
}

// MARK: Text in the language chosen in Ares

private enum WidgetText {
    /// Looks a string up in the widget's own catalog (AresWidget/Localizable.xcstrings).
    static func tr(_ key: String, _ language: String) -> String {
        if let path = Bundle.main.path(forResource: language, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle.localizedString(forKey: key, value: key, table: nil)
        }
        return key
    }

    static func format(_ key: String, _ language: String, _ arguments: CVarArg...) -> String {
        String(format: tr(key, language), arguments: arguments)
    }
}

private enum AresWidgetStyle {
    /// Ares brand red, the same as the app's accent colour.
    static let accent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xD6 / 255, green: 0x4E / 255, blue: 0x2E / 255, alpha: 1)
            : UIColor(red: 0xB0 / 255, green: 0x34 / 255, blue: 0x1E / 255, alpha: 1)
    })
    static let background = Color(UIColor.systemBackground)
    static let streak = Color(UIColor.systemOrange)
    static let success = Color(UIColor.systemGreen)
    static let heart = Color(UIColor.systemPink)
}

// MARK: Views

struct AresStepsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AresStepsEntry

    private var isRightToLeft: Bool {
        Locale.Language(identifier: entry.language).characterDirection == .rightToLeft
    }

    var body: some View {
        Group {
            if isLockScreen {
                lockScreen
            } else if !entry.isConnected {
                notConnected
            } else if family == .systemMedium {
                medium
            } else {
                small
            }
        }
        .environment(\.layoutDirection, isRightToLeft ? .rightToLeft : .leftToRight)
        .containerBackground(for: .widget) {
            AresWidgetStyle.background
        }
        .widgetURL(URL(string: "ares://steps"))
    }

    private var isLockScreen: Bool {
        [.accessoryCircular, .accessoryRectangular, .accessoryInline].contains(family)
    }

    @ViewBuilder
    private var lockScreen: some View {
        if !entry.isConnected {
            Label {
                Text(verbatim: tr("Open Ares"))
            } icon: {
                Image(systemName: "figure.walk")
            }
        } else if family == .accessoryInline {
            Label {
                Text(verbatim: format("%@ steps", entry.steps.formatted()))
            } icon: {
                Image(systemName: "figure.walk")
            }
        } else if family == .accessoryCircular {
            Gauge(value: entry.progress) {
                Image(systemName: "figure.walk")
            } currentValueLabel: {
                Text(verbatim: entry.steps.formatted(.number.notation(.compactName)))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel(Text(verbatim: accessibilitySummary))
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: format("%@ steps", entry.steps.formatted()))
                    .font(.headline)
                    .widgetAccentable()
                Text(verbatim: entry.goalReached ? tr("Goal reached") : format("Goal: %@ steps", entry.goal.formatted()))
                    .font(.caption)
                ProgressView(value: entry.progress)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: accessibilitySummary))
        }
    }

    private func tr(_ key: String) -> String {
        WidgetText.tr(key, entry.language)
    }

    private func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: tr(key), arguments: arguments)
    }

    private var accessibilitySummary: String {
        format("%@ of %@ steps today", entry.steps.formatted(), entry.goal.formatted())
    }

    // Small: the ring with today's steps, and the goal underneath.
    private var small: some View {
        VStack(spacing: 8) {
            ZStack {
                WidgetRing(progress: entry.progress, lineWidth: 10)
                VStack(spacing: 0) {
                    Text(verbatim: entry.steps.formatted())
                        .font(.title3.bold())
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    Text(verbatim: tr("steps"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
            }
            .frame(width: 96, height: 96)

            if entry.goalReached {
                Label {
                    Text(verbatim: tr("Goal reached"))
                } icon: {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(AresWidgetStyle.success)
                }
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            } else {
                Text(verbatim: format("Goal: %@ steps", entry.goal.formatted()))
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilitySummary))
    }

    // Medium: the ring on one side; goal, steps to go and streak on the other.
    private var medium: some View {
        HStack(spacing: 18) {
            ZStack {
                WidgetRing(progress: entry.progress, lineWidth: 12)
                VStack(spacing: 0) {
                    Text(verbatim: entry.steps.formatted())
                        .font(.title3.bold())
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    Text(verbatim: tr("steps"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
            }
            .frame(width: 112, height: 112)

            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: tr("Today's steps"))
                    .font(.headline)
                Text(verbatim: format("Goal: %@ steps", entry.goal.formatted()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if entry.goalReached {
                    Label {
                        Text(verbatim: tr("Goal reached"))
                    } icon: {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(AresWidgetStyle.success)
                    }
                    .font(.subheadline.weight(.semibold))
                } else {
                    Text(verbatim: format("%@ to go", entry.remaining.formatted()))
                        .font(.subheadline.weight(.semibold))
                }
                if entry.streak > 0 {
                    Label {
                        Text(verbatim: format("%@-day streak", entry.streak.formatted()))
                    } icon: {
                        Image(systemName: "flame.fill")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AresWidgetStyle.streak)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilitySummary))
    }

    private var notConnected: some View {
        VStack(spacing: 8) {
            Image(systemName: "heart.text.square.fill")
                .font(.title)
                .foregroundStyle(AresWidgetStyle.heart)
            Text(verbatim: tr("Connect Apple Health in Ares to see your steps."))
                .font(.caption)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Progress ring in the style of the Fitness app (and the Ares Activity screen).
private struct WidgetRing: View {
    let progress: Double
    let lineWidth: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .stroke(AresWidgetStyle.accent.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(progress, 0.001))
                .stroke(AresWidgetStyle.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
        }
    }
}

// MARK: Widget

struct AresStepsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AresWidgetShared.kind, provider: AresStepsProvider()) { entry in
            AresStepsWidgetView(entry: entry)
        }
        .configurationDisplayName("Ares Steps")
        .description("Today's steps and your daily step goal.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct AresWidgetBundle: WidgetBundle {
    var body: some Widget {
        AresStepsWidget()
    }
}

#Preview(as: .systemSmall) {
    AresStepsWidget()
} timeline: {
    AresStepsEntry.sample
}

#Preview(as: .systemMedium) {
    AresStepsWidget()
} timeline: {
    AresStepsEntry.sample
    AresStepsEntry(date: Date(), isConnected: true, steps: 9_120, goal: 8_000, streak: 5, language: "en")
    AresStepsEntry(date: Date(), isConnected: false, steps: 0, goal: 8_000, streak: 0, language: "en")
}
