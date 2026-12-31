import Foundation

/// Client-side checks that run before an email address is sent to Firebase.
///
/// These checks only filter out obviously invalid or throwaway addresses. The
/// real proof that an address belongs to the member is the verification link
/// Firebase emails to it: the app (and the Firestore rules) keep every account
/// locked until that link has been opened.
enum AresEmailPolicy {

    enum Problem: Equatable {
        case empty
        case malformed
        case disposable
        case likelyTypo(suggestion: String)

        var message: String {
            switch self {
            case .empty:
                return AresL10n.tr("Please enter your email.")
            case .malformed:
                return AresL10n.tr("Enter a valid email address, like name@example.com.")
            case .disposable:
                return AresL10n.tr("Temporary or disposable email addresses can't be used. Use an inbox you check.")
            case .likelyTypo(let suggestion):
                return String(format: AresL10n.tr("Did you mean %@?"), suggestion)
            }
        }
    }

    /// Lowercased, trimmed form used everywhere (Auth, Firestore, lookups).
    static func normalize(_ raw: String) -> String {
        raw.aresWithoutHiddenMarks.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Returns nil when the address is acceptable for registration.
    static func problem(with raw: String) -> Problem? {
        let email = normalize(raw)
        guard !email.isEmpty else { return .empty }
        guard email.count <= 254, isWellFormed(email) else { return .malformed }

        let domain = String(email.split(separator: "@").last ?? "")
        if isDisposable(domain) { return .disposable }
        if let fixed = commonTypos[domain] {
            let local = email.split(separator: "@").first.map(String.init) ?? ""
            return .likelyTypo(suggestion: "\(local)@\(fixed)")
        }
        return nil
    }

    /// RFC 5322-style practical check: one "@", a sensible local part, and a
    /// domain with at least one dot and an alphabetic top-level domain.
    static func isWellFormed(_ email: String) -> Bool {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let local = String(parts[0])
        let domain = String(parts[1])

        guard (1...64).contains(local.count),
              !local.hasPrefix("."), !local.hasSuffix("."), !local.contains("..") else { return false }
        let localAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789!#$%&'*+/=?^_`{|}~.-")
        guard local.unicodeScalars.allSatisfy({ localAllowed.contains($0) }) else { return false }

        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, domain.count <= 253 else { return false }
        let labelAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        for label in labels {
            guard (1...63).contains(label.count),
                  !label.hasPrefix("-"), !label.hasSuffix("-"),
                  label.unicodeScalars.allSatisfy({ labelAllowed.contains($0) }) else { return false }
        }
        let tld = labels.last.map(String.init) ?? ""
        return tld.count >= 2 && tld.allSatisfy(\.isLetter)
    }

    static func isDisposable(_ domain: String) -> Bool {
        let domain = domain.lowercased()
        // Match the domain itself and any parent domain (e.g. "x.mailinator.com").
        var labels = domain.split(separator: ".").map(String.init)
        while labels.count >= 2 {
            if disposableDomains.contains(labels.joined(separator: ".")) { return true }
            labels.removeFirst()
        }
        return false
    }

    /// Well-known throwaway inbox providers. Not exhaustive; email
    /// verification is the real gate.
    static let disposableDomains: Set<String> = [
        "10minutemail.com", "10minutemail.net", "20minutemail.com", "33mail.com",
        "anonaddy.me", "burnermail.io", "discard.email", "dispostable.com",
        "emailondeck.com", "fakeinbox.com", "fakemail.net", "getairmail.com",
        "getnada.com", "guerrillamail.biz", "guerrillamail.com", "guerrillamail.de",
        "guerrillamail.info", "guerrillamail.net", "guerrillamail.org", "guerrillamailblock.com",
        "harakirimail.com", "inboxbear.com", "inboxkitten.com", "jetable.org",
        "maildrop.cc", "mailcatch.com", "maildax.com", "mailinator.com",
        "mailinator.net", "mailinator2.com", "mailnesia.com", "mailpoof.com",
        "mailsac.com", "mintemail.com", "moakt.com", "mohmal.com",
        "mytemp.email", "nada.email", "sharklasers.com", "spam4.me",
        "spambox.us", "spamgourmet.com", "temp-mail.io", "temp-mail.org",
        "tempail.com", "tempmail.com", "tempmail.dev", "tempmail.net",
        "tempmailo.com", "tempr.email", "throwawaymail.com", "trashmail.com",
        "trashmail.de", "trashmail.net", "yopmail.com", "yopmail.fr",
        "yopmail.net", "mail.tm", "emailfake.com", "fakemailgenerator.com",
        "grr.la", "pokemail.net", "tmpmail.org", "tmpmail.net", "dropmail.me",
        "linshiyouxiang.net", "mailto.plus", "fexpost.com", "minuteinbox.com"
    ]

    /// Frequent misspellings of large providers.
    static let commonTypos: [String: String] = [
        "gmial.com": "gmail.com", "gmai.com": "gmail.com", "gmal.com": "gmail.com",
        "gmail.co": "gmail.com", "gmail.con": "gmail.com", "gamil.com": "gmail.com",
        "gnail.com": "gmail.com", "hotmial.com": "hotmail.com", "hotmail.co": "hotmail.com",
        "hotmail.con": "hotmail.com", "hotmal.com": "hotmail.com", "outlok.com": "outlook.com",
        "outlook.co": "outlook.com", "outlook.con": "outlook.com", "yaho.com": "yahoo.com",
        "yahoo.co": "yahoo.com", "yahoo.con": "yahoo.com", "icloud.co": "icloud.com",
        "icloud.con": "icloud.com", "iclod.com": "icloud.com"
    ]
}

/// Password rules applied at sign-up and when changing a password.
enum AresPasswordPolicy {
    static let minimumLength = 8

    /// Returns nil when the password is acceptable.
    static func problem(with password: String, email: String = "") -> String? {
        if password.count < minimumLength {
            return String(format: AresL10n.tr("Use at least %d characters."), minimumLength)
        }
        if password.count > 128 {
            return AresL10n.tr("Use 128 characters or fewer.")
        }
        let hasLetter = password.contains(where: \.isLetter)
        let hasNumber = password.contains(where: \.isNumber)
        guard hasLetter, hasNumber else {
            return AresL10n.tr("Use a mix of letters and numbers.")
        }
        let local = email.split(separator: "@").first.map(String.init)?.lowercased() ?? ""
        if local.count >= 4, password.lowercased().contains(local) {
            return AresL10n.tr("Your password shouldn't contain your email address.")
        }
        return nil
    }
}
