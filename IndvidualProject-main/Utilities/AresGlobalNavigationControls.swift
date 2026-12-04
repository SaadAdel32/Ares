import SwiftUI

/// Shared Ares palette built entirely from Apple's semantic system colors.
///
/// Every value resolves dynamically from the current trait collection, so the
/// whole app follows Light/Dark mode (and Increased Contrast) automatically and
/// updates live when the user changes the system appearance or the in-app
/// Appearance setting. Do not hard-code RGB values in views; add a role here.
enum AresPalette {
    // Accent — Xcode's default AccentColor asset resolves to systemBlue.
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

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        activeSheet = .more
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 21, weight: .regular))
                    }
                    .accessibilityLabel("More")

                    // Keep Profile as the final (rightmost) toolbar control on every tab.
                    Button {
                        activeSheet = .profile
                    } label: {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 27, weight: .regular))
                            .symbolRenderingMode(.hierarchical)
                    }
                    .accessibilityLabel("Open profile")
                    .accessibilityHint("Opens your Ares profile")
                }
            }
            .sheet(item: $activeSheet) { destination in
                switch destination {
                case .more:
                    AresMoreView()
                        .environmentObject(session)
                case .profile:
                    ProfileView()
                        .environmentObject(session)
                }
            }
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
