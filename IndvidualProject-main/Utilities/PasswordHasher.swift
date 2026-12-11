import Foundation
import CommonCrypto
import Security

/// Turns passwords into salted PBKDF2-SHA256 hashes so the real password is never
/// saved on the device. Stored format: "pbkdf2$<rounds>$<salt hex>$<hash hex>".
///
/// Accounts created before this change still hold the plain password. `verify`
/// accepts those once, and the login screen then replaces them with a hash.
enum PasswordHasher {

    static let minimumLength = 6

    private static let prefix = "pbkdf2"
    private static let rounds: UInt32 = 120_000
    private static let saltLength = 16
    private static let keyLength = 32

    static func hash(_ password: String) -> String {
        var salt = [UInt8](repeating: 0, count: saltLength)
        if SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt) != errSecSuccess {
            // Extremely unlikely; fall back to a UUID's random bytes.
            salt = withUnsafeBytes(of: UUID().uuid) { Array($0) }
        }
        let key = derive(password, salt: salt, rounds: rounds)
        return "\(prefix)$\(rounds)$\(hex(salt))$\(hex(key))"
    }

    /// True when the stored value is already a hash (not a legacy plain password).
    static func isHashed(_ stored: String) -> Bool {
        stored.hasPrefix(prefix + "$")
    }

    static func verify(_ password: String, against stored: String) -> Bool {
        guard isHashed(stored) else {
            // Legacy account saved before hashing existed.
            return constantTimeEqual(Array(stored.utf8), Array(password.utf8))
        }
        let parts = stored.split(separator: "$")
        guard parts.count == 4,
              let storedRounds = UInt32(parts[1]),
              let salt = bytes(fromHex: String(parts[2])),
              let expected = bytes(fromHex: String(parts[3])) else {
            return false
        }
        let key = derive(password, salt: salt, rounds: storedRounds)
        return constantTimeEqual(key, expected)
    }

    static func isValidEmail(_ email: String) -> Bool {
        email.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil
    }

    // MARK: - Helpers

    private static func derive(_ password: String, salt: [UInt8], rounds: UInt32) -> [UInt8] {
        let passwordChars = password.utf8.map { CChar(bitPattern: $0) }
        var derived = [UInt8](repeating: 0, count: keyLength)
        let derivedCount = derived.count
        _ = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            passwordChars, passwordChars.count,
            salt, salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            rounds,
            &derived, derivedCount
        )
        return derived
    }

    private static func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func bytes(fromHex hex: String) -> [UInt8]? {
        guard hex.count % 2 == 0 else { return nil }
        var result: [UInt8] = []
        result.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            result.append(byte)
            index = next
        }
        return result
    }
}
