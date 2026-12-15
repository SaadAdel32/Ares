# Ares – Opening animation

## Behaviour
Plays on every cold launch, over the Welcome or Home screen, then fades away.

| | First launch | Returning user |
|---|---|---|
| Animation | Spartan video (4 s) | Spartan video (4 s) |
| Text (at 1.8 s) | **Welcome to Ares**: "Train smarter, eat better and grow with a community that has your back." | **Welcome back, {first name}** (or "Welcome back"): "Ready to pick up where you left off?" |
| Continue | **Get Started** → first-time setup (below) | Automatic, about 0.9 s after the video ends |
| Tap anywhere | Shows the text immediately | Skips straight into the app |

### First-time setup (first launch only)
After **Get Started**, two quick steps, each applied the moment it's chosen:
1. **Choose your language**: Same as iPhone, English or العربية. The screen switches language, and direction for Arabic, right away.
2. **Choose your look**: System, Light or Dark, each with a live mini preview drawn in real system colors.

Then tap **Start using Ares**. **Previous** goes back a step. Both choices can be changed later in Profile.
If the app is closed during setup, the opening and setup show again next launch, because the
opening only counts as seen once setup is finished.

- "First launch" means the opening has never been completed on this device (`ares.hasSeenOpening`).
- Text is in English or Arabic, following the Language setting.
- **Reduce Motion** on: the final frame is shown as a still image instead of the video.
- The video is muted and has no sound track, so it never interrupts the user's music.
- VoiceOver reads the message, and a "Skip" action is available.

## Files
- `Views/Launch/AresSplashView.swift`: the opening screen.
- `Views/Launch/AresAnimatedLogo.swift`: plays the animation with a **transparent background**. It decodes each frame with
  `AVPlayerItemVideoOutput` and recombines colour and mask with Core Image itself, because AVPlayerLayer drops the alpha
  channel on many devices (that caused a black box or a still image). In Dark mode it adds a thin light outline so the
  logo's black line work stays visible. The same view is the logo on the Welcome, Log In, Sign Up and Verify screens
  (plays once, then holds the final pose).
- `Views/Launch/AresFirstRunSetupView.swift`: language and theme setup.
- `Resources/AresSplash.mp4`: made from `me_no_nice.mp4`. Only the background is removed: all of the design's
  black shading and line work stays solid. (In the source, those lines are the same colour as the background, so the figure's
  outline was traced and everything inside it kept.) Re-centred on the resting pose, with room for the dumbbell swing, and
  the sound track removed. Frame 1 was corrupted (magenta block, 10% grey mask box that flashed on screen) and stray
  specks sat outside the figure; both were repaired, so the animation now fades in cleanly from transparent. The file stores the colour image in the top half and the transparency mask in the bottom half
  (720×1440, 4 s, about 670 KB); the app recombines them while playing. Opening the file directly shows both halves stacked; that is expected.
- `Assets.xcassets/AresSplashPoster`: final frame with transparency (used for Reduce Motion).
- `Assets.xcassets/LaunchBackground` + `Ares-Info.plist`: launch screen colour, white in Light mode and black in Dark mode.
- `IndvidualProject_mainApp.swift`: shows the splash above the root view.

## Theme on first launch
Nothing forces a theme. Until the member picks one, the app (including the opening animation and launch screen)
follows the iPhone's Light/Dark setting.

## Staying signed in
Firebase Authentication keeps the member signed in (Keychain). `Utilities/AppSession.swift` restores it at launch,
behind the opening animation, and "Welcome back, name" is only shown once that session is confirmed.

## Testing
- First launch: delete the app, or run `defaults delete` for `ares.hasSeenOpening`, then launch.
- Returning: launch again.
- Accessibility: Settings → Accessibility → Motion → Reduce Motion.

## Light mode fix (Sprint 3)

The mask half of the video was rebuilt from the coloured drawing: drawn pixels are joined, holes filled and the edge grown by the width of the black outline, then antialiased. The figure no longer shows uneven black bulges on a white background. The fade-in at the start is kept.
