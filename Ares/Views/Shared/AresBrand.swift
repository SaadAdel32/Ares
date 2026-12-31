import SwiftUI
import UIKit

/// The Ares logo: the animated Spartan from the opening screen.
///
/// Plays once when it appears and then holds on the final pose (the still
/// image when Reduce Motion is on). It has a transparent background in Light
/// and Dark mode; in Dark mode a thin light outline keeps the black line
/// work visible. Use this view everywhere the logo appears.
struct AresLogo: View {
    var size: CGFloat = 96
    var animated: Bool = true

    var body: some View {
        AresAnimatedLogo(framing: .figure, playsAnimation: animated)
            .frame(width: size, height: size)
    }
}

/// Logo, app name and an optional tagline, used at the top of the account screens.
struct AresBrandHeader: View {
    var title: String = "Ares"
    var subtitle: String?
    var logoSize: CGFloat = 96

    var body: some View {
        VStack(spacing: 10) {
            AresLogo(size: logoSize)
            Text(verbatim: title)
                .font(.largeTitle.bold())
                .foregroundStyle(AresPalette.label)
            if let subtitle {
                Text(AresL10n.tr(subtitle))
                    .font(.subheadline)
                    .foregroundStyle(AresPalette.secondaryLabel)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Round profile picture with a fallback symbol.
struct AresAvatar: View {
    let imageData: Data?
    var size: CGFloat = 70

    var body: some View {
        Group {
            if let imageData, let image = AresPhotoThumbnails.image(imageData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(AresPalette.accent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityLabel("Profile picture")
    }
}
