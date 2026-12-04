# Ares – Apple system colors and live Light/Dark mode

## Summary
The custom five-colour brand palette (navy, ivory, slate, sand, crimson) has been replaced
everywhere with Apple's semantic system colors. Every screen now uses the same palette,
follows Light and Dark mode, and updates immediately when the appearance changes.

## Shared palette (`Utilities/AresGlobalNavigationControls.swift` → `AresPalette`)

| Role | Apple color | Replaces |
|---|---|---|
| `accent` | `Color.accentColor` (AccentColor asset reset to Xcode default = systemBlue) | crimson, navy tints |
| `onAccent` / `onProminent` | white | ivory text on crimson/navy |
| `label` | `.label` | navy text |
| `secondaryLabel` | `.secondaryLabel` | 78 % navy, `CoachTheme.muted` |
| `background` | `.systemGroupedBackground` | ivory page background |
| `card` | `.secondarySystemGroupedBackground` | sand cards / list rows |
| `cardInset` | `.tertiarySystemGroupedBackground` | ivory boxes inside sand cards |
| `fill`, `separator`, `neutral` | `.systemFill`, `.separator`, `.systemGray` | ad-hoc black opacity, slate |
| `prominent` | accent fill (white text) | navy hero panels |
| `success` / `warning` / `destructive` | systemGreen / systemOrange / systemRed | ad-hoc `.red`, `.green`, crimson errors |
| `cameraBackground`, `cameraOverlay`, `onCamera` | black, black 55 %, white | navy viewfinder chrome |

## Behaviour changes
- Removed the three `.preferredColorScheme(.light)` overrides (AI Coach, Camera Coach, Community)
  that forced those tabs into light mode.
- The in-app Appearance setting (System / Light / Dark in Profile) now sets
  `overrideUserInterfaceStyle` on every window, so the change applies instantly, including to
  open sheets, and "System" correctly returns to following the device setting.
- The tab bar uses the default iOS bar material instead of a fixed ivory fill.
- `CoachTheme` was removed; Camera Coach uses `AresPalette` directly.
- Camera viewfinder stays dark in both modes (like the Camera app); skeleton lines are white with
  blue active joints so they stay visible over the camera feed.
- Tracking quality now reads green (good), orange (fair), red (poor).
- Monthly Challenge header and rep-counter panel use the accent colour with white text; the AI
  exercise check panel is now a standard card.
- Profile setup, Home and auth screens use the shared palette instead of raw `.blue`, `.red`, etc.

## Rule going forward
Don't hard-code RGB values in views. If a new colour role is needed, add it to `AresPalette`
using a `UIColor` system colour so it stays dynamic.

## Validation
No Swift compiler is available in this environment, so the project was not built here. All old
palette names were checked to be gone, every `AresPalette` member used is defined, and brace
balance was checked across all Swift files. Build in Xcode (Cmd+B) and check each tab in both
appearances.
