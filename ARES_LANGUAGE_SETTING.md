# Ares – Language setting (English / Arabic)

## Where it is
Profile → **Language**, directly under Appearance. Options:
- **System**: follows the iPhone's language (Arabic if the phone is set to Arabic, English otherwise)
- **English**
- **العربية**: Arabic, with right-to-left layout

The change applies immediately, with no restart. The app redraws in the new language and returns to the Home tab, so the Profile sheet closes. The choice is saved and used on every launch.

## How it works
- `Utilities/AresLanguage.swift`
  - `AppLanguage`: the list of languages, each shown in its own name.
  - `AresL10n.apply(_:)`: points `Bundle.main` string lookups at the chosen `.lproj` folder, so `Text("…")`, `Button("…")`, `String(localized:)` and so on switch live. It also sets `AppleLanguages` so system-provided UI (alerts, permission prompts) matches from the next launch.
  - `AresL10n.tr(_:)`: translates app-generated runtime strings, such as coaching cues, tracking status, error messages, meal types, categories and picker values. If a string has no translation, it falls back to the original text.
  - `.aresLanguageEnvironment()`: applied at the app root. It sets the SwiftUI locale (numbers, dates) and layout direction, and rebuilds the view tree when the language changes.
- `Localizable.xcstrings`: String Catalog with Arabic for 664 strings.
- `InfoPlist.xcstrings`: Arabic camera-permission text.
- The project's localizations now include `ar`.

## Not translated (by design)
- User content: posts, comments, names, group names and descriptions.
- AI-generated workout plans and the names of exercises and foods. These are data, and exercise names are used to match personal records.
- Online USDA search results.
- A few messages that are built by joining text at runtime show in English.

## Adding another language
1. Add a case to `AppLanguage`, for example `case french = "fr"`, with its own name in `displayName`.
2. In Xcode, Project → Info → Localizations → **+** → the language.
3. Fill in its column in `Localizable.xcstrings` and `InfoPlist.xcstrings`.

## Notes for building
- Xcode's compiler extraction (`SWIFT_EMIT_LOC_STRINGS = YES`) syncs the catalog at build time. Any new English strings appear as untranslated in the catalog editor.
- The project was not built here because Xcode is unavailable. Build, then test switching languages in Profile, with the phone set to both English and Arabic.
