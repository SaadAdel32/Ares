import SwiftUI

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

    /// One look for every main tab: the same grouped background, a large title,
    /// the brand-red tint, and the same More and Profile buttons at the top right.
    /// The toolbar symbols use the system size and the tint colour (Apple's
    /// Human Interface Guidelines), whatever text colour the screen itself uses.
    func body(content: Content) -> some View {
        content
            .background(AresPalette.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // Sprint 4: Activity (new followers and votes), with an unread badge.
                    AresActivityBell()

                    Button {
                        activeSheet = .more
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(AresPalette.accent)
                    }
                    .accessibilityLabel("More")

                    // Profile stays the last (rightmost) control on every tab.
                    Button {
                        activeSheet = .profile
                    } label: {
                        Image(systemName: "person.crop.circle")
                            .foregroundStyle(AresPalette.accent)
                    }
                    .accessibilityLabel("Open profile")
                    .accessibilityHint("Opens your Ares profile")
                }
            }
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
