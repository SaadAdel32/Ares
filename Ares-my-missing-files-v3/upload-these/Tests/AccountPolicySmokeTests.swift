// Compile outside Xcode on any Swift installation (macOS or Linux):
// cp Tests/AccountPolicySmokeTests.swift /tmp/main.swift
// swiftc IndvidualProject-main/Services/Auth/AresEmailPolicy.swift /tmp/main.swift -o /tmp/ares-policy-check && /tmp/ares-policy-check
import Foundation

// Stand-in for the app's localisation helper (AresLanguage.swift needs SwiftUI).
enum AresL10n { static func tr(_ text: String) -> String { text } }

var failures = 0
func check(_ condition: Bool, _ label: String) {
    if !condition { failures += 1; print("FAIL:", label) }
}

// Accepted
for email in ["name@example.com", "First.Last+ares@Gmail.com ", "a@b.co", "x_y-z@sub.domain.org"] {
    check(AresEmailPolicy.problem(with: email) == nil, "accept \(email)")
}
// Malformed
for email in ["", "plain", "a@b", "a@@b.com", "a@b.c", ".a@b.com", "a.@b.com", "a..b@c.com",
              "a@-b.com", "a@b-.com", "a@b..com", "a b@c.com", "a@b.c0m", "a@123.456"] {
    check(AresEmailPolicy.problem(with: email) != nil, "reject \(email.debugDescription)")
}
check(AresEmailPolicy.problem(with: "  ") == .empty, "blank is .empty")
// Disposable, including subdomains
for email in ["x@mailinator.com", "x@foo.mailinator.com", "x@YOPMAIL.com", "x@10minutemail.com"] {
    check(AresEmailPolicy.problem(with: email) == .disposable, "disposable \(email)")
}
// Typo suggestions
check(AresEmailPolicy.problem(with: "sam@gmial.com") == .likelyTypo(suggestion: "sam@gmail.com"), "typo gmial")
check(AresEmailPolicy.normalize("  A@B.COM \n") == "a@b.com", "normalize")

// Passwords
check(AresPasswordPolicy.problem(with: "short1") != nil, "too short")
check(AresPasswordPolicy.problem(with: "onlyletters") != nil, "needs number")
check(AresPasswordPolicy.problem(with: "12345678") != nil, "needs letter")
check(AresPasswordPolicy.problem(with: "maryjane2024", email: "maryjane@example.com") != nil, "contains email name")
check(AresPasswordPolicy.problem(with: "Spartan-lift-42") == nil, "good password")
check(AresPasswordPolicy.problem(with: String(repeating: "a1", count: 65)) != nil, "too long")

print(failures == 0 ? "All account policy checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
