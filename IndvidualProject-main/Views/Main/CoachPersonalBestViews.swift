import SwiftUI
import Charts
import UIKit

// Sprint 4 (Abdulaziz): share a personal best as proof. From an exercise's
// progress chart, a personal best can be submitted as a "Set a personal record"
// achievement (Humood's Achievements) or posted to Community (Tariq's), with a
// card of the chart and the camera-checked reps attached. Both go through the
// existing submission and posting screens, so their rules, AI proof check and
// moderation stay exactly the same.

/// The image attached as proof: exercise, result, improvement, chart and how
/// the reps were counted.
struct CoachPersonalBestCard: View {
    let proof: CoachPersonalBestProof
    let points: [CoachProgressPoint]
    let dateText: String

    private let ink = Color.white
    private let soft = Color.white.opacity(0.68)
    private let accent = Color(red: 0.98, green: 0.45, blue: 0.24)
    private let gold = Color(red: 1.0, green: 0.76, blue: 0.27)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("PERSONAL BEST", systemImage: "trophy.fill")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(gold)
                Spacer()
                Text(dateText).font(.caption).foregroundStyle(soft)
            }
            Text(CoachText.t(proof.exercise))
                .font(.title2.bold())
                .foregroundStyle(ink)
                .lineLimit(2)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(CoachPersonalBestShare.valueText(proof))
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .foregroundStyle(ink)
                    .monospacedDigit()
                if let change = proof.improvementPercent {
                    Text(CoachFormat.percent(change))
                        .font(.headline)
                        .foregroundStyle(accent)
                }
            }
            Text(CoachText.t(proof.isBodyweight ? "Best set" : "Estimated one-rep max"))
                .font(.subheadline)
                .foregroundStyle(soft)

            Chart {
                if let previous = proof.previousBest {
                    RuleMark(y: .value("Previous best", previous))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(soft)
                }
                ForEach(points) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Value", point.value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(accent)
                    PointMark(x: .value("Date", point.date), y: .value("Value", point.value))
                        .symbolSize(point.sessionID == proof.sessionID ? 120 : 30)
                        .foregroundStyle(point.sessionID == proof.sessionID ? gold : accent)
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.12))
                    AxisValueLabel().foregroundStyle(soft)
                }
            }
            .frame(height: 140)

            VStack(alignment: .leading, spacing: 6) {
                Label(CoachText.summary(proof.summary), systemImage: "dumbbell.fill")
                if let previous = proof.previousBest {
                    Label(CoachText.t("Previous best %@", proof.isBodyweight
                                      ? CoachText.t("%@ reps", CoachPersonalBestShare.number(previous))
                                      : CoachText.kg(previous)),
                          systemImage: "arrow.up.right")
                }
                Label(CoachPersonalBestShare.cameraLine(proof),
                      systemImage: proof.cameraCheckedSets > 0 ? "camera.viewfinder" : "square.and.pencil")
            }
            .font(.footnote)
            .foregroundStyle(ink)

            Text("Logged with the Ares AI Coach")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(soft)
        }
        .padding(20)
        .frame(width: 360, alignment: .leading)
        .background(
            LinearGradient(colors: [Color(red: 0.11, green: 0.11, blue: 0.13), Color(red: 0.19, green: 0.12, blue: 0.10)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .environment(\.colorScheme, .dark)
        .environment(\.layoutDirection, CoachText.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}

/// Renders the card to an image for the proof and the post.
@MainActor
enum CoachPersonalBestImage {
    static func render(_ card: CoachPersonalBestCard) -> UIImage? {
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        return renderer.uiImage
    }

    /// JPEG under the Community post limit (430 KB).
    static func jpeg(_ image: UIImage, limit: Int = 420_000) -> Data? {
        var quality: CGFloat = 0.85
        while quality > 0.2 {
            if let data = image.jpegData(compressionQuality: quality), data.count <= limit { return data }
            quality -= 0.1
        }
        return nil
    }
}

/// The sheet opened from a progress chart: shows the card, then hands it to
/// the achievement submission or the Community post screen.
struct CoachPersonalBestShareView: View {
    let proof: CoachPersonalBestProof
    let points: [CoachProgressPoint]
    @Environment(\.dismiss) private var dismiss
    @StateObject private var achievements = MonthlyAchievementStore()
    @State private var image: UIImage?
    @State private var submitting = false
    @State private var posting = false

    private var dateText: String { CoachText.date(proof.date) }
    private var card: CoachPersonalBestCard { CoachPersonalBestCard(proof: proof, points: points, dateText: dateText) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    card
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)

                    VStack(spacing: 10) {
                        Button {
                            submitting = true
                        } label: {
                            Label("Submit as achievement proof", systemImage: "trophy")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            posting = true
                        } label: {
                            Label("Post to Community", systemImage: "person.3")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(.bordered)
                    }
                    .disabled(image == nil)

                    Text("You can edit before sending.")
                        .font(.footnote)
                        .foregroundStyle(AresPalette.secondaryLabel)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
            }
            .background(AresPalette.background.ignoresSafeArea())
            .navigationTitle("Share personal best")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .task { image = CoachPersonalBestImage.render(card) }
            .sheet(isPresented: $submitting) {
                AchievementSubmissionView(
                    store: achievements,
                    initialChallenge: .personalRecord,
                    initialResult: 1,
                    initialDescription: CoachPersonalBestShare.achievementDescription(proof, dateText: dateText),
                    initialProofImage: image)
            }
            .sheet(isPresented: $posting) {
                AresShareToCommunityView(
                    draft: CoachPersonalBestShare.postText(proof, dateText: dateText),
                    category: "Personal Record",
                    imageData: image.flatMap { CoachPersonalBestImage.jpeg($0) })
            }
        }
        .tint(AresPalette.accent)
    }
}
