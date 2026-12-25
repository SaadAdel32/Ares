// Tests for the Google sign-in addresses and answers (AresGoogleOAuth.swift).
// They need no Firebase, so they run outside Xcode on any Swift installation:
//
//   cp Tests/AresGoogleOAuthTests.swift /tmp/main.swift
//   swiftc IndvidualProject-main/Services/Auth/AresGoogleOAuth.swift /tmp/main.swift -o /tmp/ares-google-check && /tmp/ares-google-check
import Foundation

var failures = 0
var passed = 0

func check(_ condition: Bool, _ name: String, line: Int = #line) {
    if condition {
        passed += 1
    } else {
        failures += 1
        print("FAIL line \(line): \(name)")
    }
}

func failure(_ callback: String, state: String = "s1") -> AresGoogleOAuth.Failure? {
    do {
        _ = try AresGoogleOAuth.code(from: URL(string: callback)!, state: state)
        return nil
    } catch { return error as? AresGoogleOAuth.Failure }
}

// MARK: Client ID

check(AresGoogleOAuth(clientID: nil) == nil, "no client ID means not set up")
check(AresGoogleOAuth(clientID: "abc") == nil, "other text is refused")
check(AresGoogleOAuth(clientID: ".apps.googleusercontent.com") == nil, "an empty ID is refused")
let google = AresGoogleOAuth(clientID: "123-abc.apps.googleusercontent.com")!
check(google.callbackScheme == "com.googleusercontent.apps.123-abc", "reversed client ID")
check(google.redirectURI == "com.googleusercontent.apps.123-abc:/oauth2callback", "redirect address")

// MARK: Sign-in page

func items(_ hint: String?) -> [String: String] {
    let url = google.signInURL(state: "s1", challenge: "c1", emailHint: hint)!
    let list = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
    return Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0.value ?? "") })
}
let page = items(nil)
check(page["state"] == "s1" && page["code_challenge"] == "c1" && page["code_challenge_method"] == "S256", "state and PKCE are sent")
check(page["response_type"] == "code" && page["scope"] == "openid email profile", "code flow with email and name")
check(page["prompt"] == "select_account" && page["login_hint"] == nil, "new sign-ins choose an account")
check(items("a+b@gmail.com")["login_hint"] == "a+b@gmail.com" && items("a@b.c")["prompt"] == nil, "confirming uses the member's account")
check(google.signInURL(state: "s", challenge: "c", emailHint: "a+b@gmail.com")!.absoluteString.contains("a%2Bb"), "a plus sign is escaped")

// MARK: Google's answer

let base = google.redirectURI
check((try? AresGoogleOAuth.code(from: URL(string: base + "?state=s1&code=4%2F0Ab")!, state: "s1")) == "4/0Ab", "the code is read")
check(failure(base + "?state=other&code=4") == .invalidResponse, "an answer with another state is refused")
check(failure(base + "?code=4") == .invalidResponse, "an answer without a state is refused")
check(failure(base + "?state=s1") == .invalidResponse, "an answer without a code is refused")
check(failure(base + "?state=s1&error=access_denied") == .cancelled, "access denied counts as cancelled")
check(failure(base + "?state=s1&error=server_error") == .invalidResponse, "other errors are reported")

// MARK: Tokens

let body = String(data: google.tokenRequestBody(code: "4/0A+b", verifier: "v-_1"), encoding: .utf8)!
check(body.contains("code=4%2F0A%2Bb&") && body.contains("code_verifier=v-_1&"), "form values are escaped")
check(body.contains("grant_type=authorization_code") && !body.contains("client_secret"), "no secret is sent")
let json = Data(#"{"id_token":"i","access_token":"a","expires_in":3599,"token_type":"Bearer"}"#.utf8)
check((try? JSONDecoder().decode(AresGoogleOAuth.Tokens.self, from: json)) == .init(idToken: "i", accessToken: "a"), "tokens are read")
check(AresGoogleOAuth.base64URL(Data([0xfb, 0xff, 0xfe, 0x01])) == "-__-AQ", "web-safe Base64")
let random = AresGoogleOAuth.randomText()
check(random.count == 43 && random != AresGoogleOAuth.randomText(), "verifier has 43 characters and changes")

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
