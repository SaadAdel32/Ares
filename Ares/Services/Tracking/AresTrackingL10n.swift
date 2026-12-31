import Foundation

/// Text for the Steps History screen. Their translations are in
/// AresTracking.xcstrings, so the shared Localizable.xcstrings stays unchanged.
nonisolated enum AresTrackingL10n {
    static func tr(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: key, table: "AresTracking")
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: tr(key), arguments: arguments)
    }
}
