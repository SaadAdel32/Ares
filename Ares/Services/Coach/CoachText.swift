import Foundation

/// Translated text for the AI Coach.
///
/// Keys are English phrases in Localizable.xcstrings. `%@` marks a value the
/// caller fills in (already formatted as text); `%1$@`, `%2$@` let a
/// translation change the order. Lookups go through `Bundle.main`, so they follow
/// the in-app language setting (see AresL10n). Without a translation the
/// English key is shown, so a missing entry never breaks the screen.
nonisolated enum CoachText {
    static func t(_ key: String, _ args: String...) -> String {
        let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
        return fill(format, args)
    }

    /// Replaces `%@` (in order), `%N$@` (by position) and `%%` in `format`.
    static func fill(_ format: String, _ args: [String]) -> String {
        guard format.contains("%") else { return format }
        var result = ""
        var next = 0
        var index = format.startIndex
        while index < format.endIndex {
            let character = format[index]
            guard character == "%" else {
                result.append(character)
                index = format.index(after: index)
                continue
            }
            let after = format.index(after: index)
            guard after < format.endIndex else { result.append("%"); break }
            if format[after] == "%" {
                result.append("%")
                index = format.index(after: after)
            } else if format[after] == "@" {
                result += next < args.count ? args[next] : ""
                next += 1
                index = format.index(after: after)
            } else {
                // Positional: %2$@
                var cursor = after
                var digits = ""
                while cursor < format.endIndex, let digit = format[cursor].wholeNumberValue {
                    digits.append(String(digit))
                    cursor = format.index(after: cursor)
                }
                if !digits.isEmpty, cursor < format.endIndex, format[cursor] == "$" {
                    let at = format.index(after: cursor)
                    if at < format.endIndex, format[at] == "@", let position = Int(digits) {
                        result += position >= 1 && position <= args.count ? args[position - 1] : ""
                        index = format.index(after: at)
                        continue
                    }
                }
                result.append("%")
                index = after
            }
        }
        return result
    }

    /// Whole numbers without decimals, others with one ("62.5"). ASCII digits.
    static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }

    static func number(_ value: Int) -> String { String(value) }

    /// "62.5 kg" in the current language.
    static func kg(_ value: Double) -> String { t("%@ kg", number(value)) }

    /// Shows a stored set summary ("60 kg × 10, 9", "Bodyweight × 15") in the
    /// current language. The stored text stays English for the data checks.
    static func summary(_ text: String) -> String {
        text.replacingOccurrences(of: " kg", with: " " + t("kg"))
            .replacingOccurrences(of: "Bodyweight", with: t("Bodyweight"))
    }
}
