import SwiftUI
import UIKit

/// Shared Ares palette built entirely from Apple's semantic system colors.
///
/// Every value resolves dynamically from the current trait collection, so the
/// whole app follows Light/Dark mode (and Increased Contrast) automatically and
/// updates live when the user changes the system appearance or the in-app
/// Appearance setting. Do not hard-code RGB values in views; add a role here.
enum AresPalette {
    // Accent — the Ares brand red from the logo (AccentColor asset, with a lighter dark-mode variant).
    static let accent = Color.accentColor
    static let onAccent = Color.white

    // Text
    static let label = Color(uiColor: .label)
    static let secondaryLabel = Color(uiColor: .secondaryLabel)
    static let tertiaryLabel = Color(uiColor: .tertiaryLabel)

    // Surfaces (grouped style, as used by Settings, Health and Fitness)
    static let background = Color(uiColor: .systemGroupedBackground)
    static let systemBackground = Color(uiColor: .systemBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let cardInset = Color(uiColor: .tertiarySystemGroupedBackground)
    static let fill = Color(uiColor: .systemFill)
    static let separator = Color(uiColor: .separator)
    static let neutral = Color(uiColor: .systemGray)

    // Highlighted panels (hero cards, rep counter): accent fill with white text.
    static let prominent = accent
    static let onProminent = Color.white
    static let onProminentSecondary = Color.white.opacity(0.85)

    // Status
    static let success = Color(uiColor: .systemGreen)
    static let warning = Color(uiColor: .systemOrange)
    static let destructive = Color(uiColor: .systemRed)

    // Camera viewfinder chrome stays dark in both modes, like the Camera app.
    static let cameraBackground = Color.black
    static let cameraOverlay = Color.black.opacity(0.55)
    static let onCamera = Color.white
}

/// Shared Profile and More controls attached to each primary navigation stack.
/// Both controls remain available as users move between the app's main sections
/// and push detail screens.
struct AresGlobalNavigationControls: ViewModifier {
    @EnvironmentObject private var session: AppSession
    @State private var activeSheet: AresGlobalSheet?

    /// Keep the iPhone's native toolbar unchanged. On iPad, the adaptive tab
    /// bar can consume navigation-bar space and collapse a ToolbarItemGroup
    /// into the system overflow menu. Pin the three actual controls below that
    /// bar instead, so each remains directly tappable even in Split View.
    func body(content: Content) -> some View {
        navigationControls(
            for: content
                .background(AresPalette.background.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.large)
        )
        .tint(AresPalette.accent)
        .sheet(item: $activeSheet) { destination in
            switch destination {
            case .more:
                AresMoreView()
                    .environmentObject(session)
                    .tint(AresPalette.accent)
            case .profile:
                ProfileView()
                    .environmentObject(session)
                    .tint(AresPalette.accent)
            }
        }
    }

    @ViewBuilder
    private func navigationControls<Screen: View>(for screen: Screen) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            screen.safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 8) {
                    AresActivityBell(expandedHitTarget: true)
                    moreButton
                    profileButton
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .background(AresPalette.background)
            }
        } else {
            screen.toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    AresActivityBell()
                    moreButton
                    profileButton
                }
            }
        }
    }

    private var moreButton: some View {
        Button {
            activeSheet = .more
        } label: {
            controlIcon("ellipsis.circle")
        }
        .accessibilityLabel("More")
    }

    private var profileButton: some View {
        Button {
            activeSheet = .profile
        } label: {
            controlIcon("person.crop.circle")
        }
        .accessibilityLabel("Open profile")
        .accessibilityHint("Opens your Ares profile")
    }

    @ViewBuilder
    private func controlIcon(_ systemName: String) -> some View {
        let icon = Image(systemName: systemName)
            .foregroundStyle(AresPalette.accent)
        if UIDevice.current.userInterfaceIdiom == .pad {
            icon.aresIPadToolbarHitTarget()
        } else {
            icon
        }
    }
}

/// Expand only the button label, not the presented sheet's environment.
extension View {
    func aresIPadToolbarHitTarget() -> some View {
        font(.system(size: 22))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

/// The style for any other toolbar button on a main tab (such as Add), so it
/// matches More and Profile.
struct AresToolbarIcon: View {
    let systemName: String
    var body: some View {
        Image(systemName: systemName)
            .foregroundStyle(AresPalette.accent)
    }
}

private enum AresGlobalSheet: String, Identifiable {
    case more
    case profile

    var id: String { rawValue }
}

extension View {
    func aresGlobalNavigationControls() -> some View {
        modifier(AresGlobalNavigationControls())
    }
}
