import SwiftUI
import Foundation
import ObjectiveC

/// Languages offered in Profile → Language.
/// To add a language: add a case here, add its translations to
/// Localizable.xcstrings, and add its code to the project's localizations.
nonisolated enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case english = "en"
    case arabic = "ar"

    var id: String { rawValue }

    /// Each language is shown in its own name (Apple's convention),
    /// except "System", which is translated.
    var displayName: String {
        switch self {
        case .system: return AresL10n.tr("System")
        case .english: return "English"
        case .arabic: return "العربية"
        }
    }

    /// The language actually used for text, resolving "system" to the
    /// best match among the app's localizations.
    var resolvedCode: String {
        switch self {
        case .system:
            let available = Bundle.main.localizations.filter { $0 != "Base" }
            return Bundle.preferredLocalizations(from: available, forPreferences: Locale.preferredLanguages).first ?? "en"
        default:
            return rawValue
        }
    }

    var locale: Locale {
        self == .system ? Locale.autoupdatingCurrent : Locale(identifier: rawValue)
    }

    var layoutDirection: LayoutDirection {
        Locale.Language(identifier: resolvedCode).characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
    }
}

/// Runtime language switching without restarting the app.
///
/// SwiftUI's `Text("…")`, `Button("…")`, `String(localized:)` and friends all look
/// strings up through `Bundle.main`. We swap `Bundle.main`'s class once for a
/// subclass that forwards lookups to the chosen language's `.lproj` bundle, so
/// every localized string follows the in-app choice immediately.
nonisolated enum AresL10n {
    static let storageKey = "appLanguage"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var languageBundle: Bundle?
    nonisolated(unsafe) private static var forceDevelopmentLanguage = false
    nonisolated(unsafe) private static var installed = false

    /// Applies a language choice. Call at launch and whenever the setting changes.
    static func apply(_ language: AppLanguage) {
        lock.lock()
        defer { lock.unlock() }

        if !installed {
            object_setClass(Bundle.main, AresLanguageBundle.self)
            installed = true
        }

        switch language {
        case .system:
            languageBundle = nil
            forceDevelopmentLanguage = false
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        default:
            let code = language.rawValue
            if let path = AresLanguageBundle.originalPath(forResource: code, ofType: "lproj"),
               let bundle = Bundle(path: path) {
                languageBundle = bundle
                forceDevelopmentLanguage = false
            } else {
                // English is the development language; if no en.lproj was
                // generated, show the source strings as written.
                languageBundle = nil
                forceDevelopmentLanguage = (code == "en")
            }
            // Keeps system-provided UI (alerts, pickers, permission prompts)
            // consistent with the choice from the next launch onwards.
            UserDefaults.standard.set([code], forKey: "AppleLanguages")
        }
    }

    static func lookup(_ key: String, value: String?, table: String?) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let languageBundle {
            return languageBundle.localizedString(forKey: key, value: value, table: table)
        }
        if forceDevelopmentLanguage {
            if let value, !value.isEmpty { return value }
            return key
        }
        return nil
    }

    /// Translates an app-generated runtime string (status messages, coaching
    /// cues, errors, picker values). Falls back to the original text when there
    /// is no translation, so it is safe for any string the app itself produces.
    /// Do not use it for user-written content such as posts or names.
    static func tr(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        return Bundle.main.localizedString(forKey: text, value: text, table: nil)
    }
}

private nonisolated final class AresLanguageBundle: Bundle, @unchecked Sendable {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        if let overridden = AresL10n.lookup(key, value: value, table: tableName) {
            return overridden
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }

    /// Path lookup that bypasses the override (the main bundle's own resources).
    static func originalPath(forResource name: String, ofType ext: String) -> String? {
        Bundle.main.path(forResource: name, ofType: ext)
    }
}

/// Applies the chosen language to the SwiftUI environment and refreshes the UI.
struct AresLanguageEnvironment: ViewModifier {
    @AppStorage(AresL10n.storageKey) private var languageCode = AppLanguage.system.rawValue

    private var language: AppLanguage { AppLanguage(rawValue: languageCode) ?? .system }

    func body(content: Content) -> some View {
        content
            .environment(\.locale, language.locale)
            .environment(\.layoutDirection, language.layoutDirection)
            // Rebuild the view tree so every string is looked up again.
            .id(languageCode)
    }
}

extension View {
    func aresLanguageEnvironment() -> some View {
        modifier(AresLanguageEnvironment())
    }
}

extension AppLanguage {
    /// The stored choice, for use at launch.
    static var stored: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: AresL10n.storageKey) ?? "") ?? .system
    }
}

/// Binding for a language picker: switches the bundle *before* the stored value
/// changes, so the redraw that follows already uses the new language.
@MainActor
func aresLanguageBinding(_ storage: Binding<String>) -> Binding<AppLanguage> {
    Binding(
        get: { AppLanguage(rawValue: storage.wrappedValue) ?? .system },
        set: { newValue in
            AresL10n.apply(newValue)
            storage.wrappedValue = newValue.rawValue
        }
    )
}

// MARK: - Typed text

extension String {
    /// The text without invisible direction marks. An Arabic keyboard or pasted
    /// text can add them in front of English letters, which makes a valid
    /// username, email or search look right but match nothing.
    nonisolated var aresWithoutHiddenMarks: String {
        String(String.UnicodeScalarView(unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x061C, 0x200B, 0x200E, 0x200F, 0x202A...0x202E, 0x2060, 0x2066...0x2069, 0xFEFF: return false
            default: return true
            }
        }))
    }
}

extension Binding where Value == String {
    /// For a text field: hidden direction marks are removed while typing.
    var aresClean: Binding<String> {
        Binding(
            get: { wrappedValue },
            set: { wrappedValue = $0.aresWithoutHiddenMarks }
        )
    }
}
