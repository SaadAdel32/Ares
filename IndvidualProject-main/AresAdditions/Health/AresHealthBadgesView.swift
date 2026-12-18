import SwiftUI

// MARK: - Step badges (Sprint 3 – Feature 11, with Humood's Achievements tab)
//
// Shown in the Achievements tab under the monthly challenge header. Badges are
// worked out from the member's Apple Health steps on this iPhone; nothing about
// them is stored in Firebase unless the member shares a badge to Community.

/// Formats an app string from the string catalog with arguments.
private func badgeFormat(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: AresL10n.tr(key), arguments: arguments)
}

private struct BadgeShareDraft: Identifiable {
    let id = UUID()
    let text: String
}

struct AresStepBadgesSection: View {
    @ObservedObject private var health = AresHealthManager.shared
    @State private var shareDraft: BadgeShareDraft?

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private var earnedCount: Int { health.badgeProgress.filter(\.isEarned).count }

    var body: some View {
        Group {
            switch health.state {
            case .unavailable:
                EmptyView()
            case .notConnected:
                connectCard
            case .connected:
                badgesSection
            }
        }
        // Reload when the tab opens, the goal changes or new Health data arrives.
        .task(id: "\(health.state == .connected)|\(health.stepGoal)|\(health.historyAccess?.rawValue ?? "-")") {
            if health.state == .connected {
                await health.refreshBadges()
            }
        }
        .sheet(item: $shareDraft) { draft in
            AresShareToCommunityView(draft: draft.text, category: "Achievement")
        }
    }

    // MARK: Not connected

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label("Step badges", systemImage: "figure.walk.motion")
                .font(.headline)
            Text("Connect Apple Health to earn step badges.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            NavigationLink {
                AresAppleHealthView()
            } label: {
                Text("Connect Apple Health")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(AresPalette.accent)
            .foregroundStyle(AresPalette.onAccent)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(AresPalette.label)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: Badges

    private var badgesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Step badges")
                    .font(.title3.bold())
                Spacer()
                if !health.badgeProgress.isEmpty {
                    Text(badgeFormat("%@ of %@ earned", earnedCount.formatted(), health.badgeProgress.count.formatted()))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
            }

            Text(badgeFormat("Streaks count days you reach %@ steps.", health.stepGoal.formatted()))
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)

            if health.badgeProgress.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Loading step badges…").font(.subheadline)
                }
                .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(health.badgeProgress) { progress in
                        badgeTile(progress)
                    }
                }
            }
        }
        .foregroundStyle(AresPalette.label)
    }

    private func badgeTile(_ progress: AresBadgeProgress) -> some View {
        let isNew = progress.earnedOn.map { Date().timeIntervalSince($0) < 86_400 } ?? false

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: progress.badge.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(progress.isEarned ? AresPalette.onAccent : AresPalette.label)
                    .frame(width: 44, height: 44)
                    .background(progress.isEarned ? AresPalette.accent : AresPalette.fill, in: Circle())
                    .accessibilityHidden(true)
                Spacer()
                if isNew {
                    Text("NEW")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(AresPalette.accent.opacity(0.2), in: Capsule())
                }
            }

            Text(AresL10n.tr(progress.badge.title))
                .font(.headline)
            Text(AresL10n.tr(progress.badge.detail))
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            if let earnedOn = progress.earnedOn {
                Label(badgeFormat("Earned %@", earnedOn.formatted(date: .abbreviated, time: .omitted)),
                      systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold))
                Button {
                    shareDraft = BadgeShareDraft(text: AresBadgeMath.shareDraft(for: progress))
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(AresPalette.accent)
                .foregroundStyle(AresPalette.label)
            } else {
                ProgressView(value: progress.fraction)
                    .tint(AresPalette.accent)
                Text(badgeFormat("%@ / %@ %@",
                                 progress.current.formatted(),
                                 progress.badge.target.formatted(),
                                 AresL10n.tr(progress.badge.unit)))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        // .contain keeps the Share button usable on its own with VoiceOver.
        .accessibilityElement(children: .contain)
    }
}
