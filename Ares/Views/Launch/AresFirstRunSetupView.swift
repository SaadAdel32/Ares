import SwiftUI

/// First-launch setup shown after the opening animation:
/// step 0 chooses the language, step 1 chooses the theme.
///
/// Each choice applies immediately, so people see the app change as they pick.
/// `step` is owned by the App: choosing a language rebuilds the whole view tree
/// (so every string is looked up again), and state kept here would be lost.
/// Both choices can be changed later in Profile.
struct AresFirstRunSetupView: View {
    @Binding var step: Int
    let onFinish: () -> Void

    @AppStorage(AresL10n.storageKey) private var languageCode = AppLanguage.system.rawValue
    @AppStorage("appearanceMode") private var appearanceMode = "system"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, 24)
                .padding(.horizontal, 24)

            ScrollView {
                Group {
                    if step == 0 { languageOptions } else { themeOptions }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 24)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }

            footer
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
        }
        .background(AresPalette.background.ignoresSafeArea())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: step)
    }

    // MARK: - Header and footer

    private var header: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? AresPalette.accent : AresPalette.fill)
                        .frame(width: index == step ? 26 : 8, height: 8)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(Text("Step \(step + 1) of 2"))

            Image(systemName: step == 0 ? "globe" : "circle.lefthalf.filled")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(AresPalette.accent)
                .padding(.top, 12)
                .accessibilityHidden(true)

            Text(step == 0 ? "Choose your language" : "Choose your look")
                .font(.title.bold())
                .multilineTextAlignment(.center)

            Text(step == 0
                 ? "You can change this any time in Profile."
                 : "Pick a theme. System matches your iPhone's Light or Dark setting.")
                .font(.subheadline)
                .foregroundStyle(AresPalette.secondaryLabel)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if step > 0 {
                Button {
                    step -= 1
                } label: {
                    Text("Previous")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 50)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }

            Button {
                if step == 0 { step = 1 } else { onFinish() }
            } label: {
                Text(step == 0 ? "Continue" : "Start using Ares")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .frame(maxWidth: 520)
    }

    // MARK: - Language

    private var languageOptions: some View {
        VStack(spacing: 12) {
            ForEach(AppLanguage.allCases) { language in
                SetupOptionRow(
                    title: languageTitle(language),
                    subtitle: languageSubtitle(language),
                    isSelected: languageCode == language.rawValue,
                    leading: {
                        Text(verbatim: languageBadge(language))
                            .font(.headline)
                            .foregroundStyle(AresPalette.accent)
                            .frame(width: 44, height: 44)
                            .background(AresPalette.accent.opacity(0.12), in: Circle())
                    }
                ) {
                    guard languageCode != language.rawValue else { return }
                    // Switch strings before the stored value changes, so the
                    // rebuilt screens already show the new language.
                    AresL10n.apply(language)
                    languageCode = language.rawValue
                }
            }
        }
    }

    private func languageTitle(_ language: AppLanguage) -> String {
        language == .system ? AresL10n.tr("Same as iPhone") : language.displayName
    }

    private func languageSubtitle(_ language: AppLanguage) -> String? {
        switch language {
        case .system:
            let resolved = AppLanguage(rawValue: AppLanguage.system.resolvedCode) ?? .english
            return resolved.displayName
        case .english, .arabic: return nil
        }
    }

    private func languageBadge(_ language: AppLanguage) -> String {
        switch language {
        case .system: return "⚙︎"
        case .english: return "En"
        case .arabic: return "ع"
        }
    }

    // MARK: - Theme

    private var themeOptions: some View {
        HStack(spacing: 12) {
            themeCard(mode: "system", title: "System", scheme: nil)
            themeCard(mode: "light", title: "Light", scheme: .light)
            themeCard(mode: "dark", title: "Dark", scheme: .dark)
        }
    }

    private func themeCard(mode: String, title: LocalizedStringKey, scheme: ColorScheme?) -> some View {
        let selected = appearanceMode == mode
        return Button {
            appearanceMode = mode
        } label: {
            VStack(spacing: 10) {
                ThemePreviewTile(scheme: scheme)
                    .frame(height: 150)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(selected ? AresPalette.accent : AresPalette.separator, lineWidth: selected ? 3 : 1)
                    )
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AresPalette.label)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? AresPalette.accent : AresPalette.tertiaryLabel)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Pieces

private struct SetupOptionRow<Leading: View>: View {
    let title: String
    let subtitle: String?
    let isSelected: Bool
    @ViewBuilder let leading: () -> Leading
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                leading()
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.headline)
                        .foregroundStyle(AresPalette.label)
                    if let subtitle {
                        Text(verbatim: subtitle)
                            .font(.subheadline)
                            .foregroundStyle(AresPalette.secondaryLabel)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? AresPalette.accent : AresPalette.tertiaryLabel)
            }
            .padding(14)
            .background(AresPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isSelected ? AresPalette.accent : .clear, lineWidth: 2)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A miniature app screen drawn with real system colors in the given scheme.
/// `nil` draws half light, half dark to represent "System".
private struct ThemePreviewTile: View {
    let scheme: ColorScheme?

    var body: some View {
        Group {
            if let scheme {
                MiniScreen().environment(\.colorScheme, scheme)
            } else {
                HStack(spacing: 0) {
                    MiniScreen().environment(\.colorScheme, .light)
                    MiniScreen().environment(\.colorScheme, .dark)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
    }

    private struct MiniScreen: View {
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(AresPalette.label).frame(width: 34, height: 6)
                RoundedRectangle(cornerRadius: 6)
                    .fill(AresPalette.card)
                    .frame(height: 34)
                    .overlay(alignment: .leading) {
                        Capsule().fill(AresPalette.secondaryLabel).frame(width: 24, height: 4).padding(.leading, 6)
                    }
                RoundedRectangle(cornerRadius: 6)
                    .fill(AresPalette.card)
                    .frame(height: 34)
                Spacer(minLength: 0)
                Capsule().fill(AresPalette.accent).frame(height: 10)
            }
            .padding(9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AresPalette.background)
        }
    }
}
