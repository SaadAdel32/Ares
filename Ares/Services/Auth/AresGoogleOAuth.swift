import Foundation

/// The web addresses and messages of Google's sign-in (OAuth 2.0 with PKCE).
///
/// This file only uses Foundation, so it can be tested outside Xcode. See
/// Tests/AresGoogleOAuthTests.swift. AresGoogleAuth.swift shows the Google page and
/// signs in to Firebase.
nonisolated struct AresGoogleOAuth {

    enum Failure: Error, Equatable {
        case cancelled
        case invalidResponse
    }

    /// The CLIENT_ID value from GoogleService-Info.plist.
    let clientID: String

    private static let idSuffix = ".apps.googleusercontent.com"

    /// Nil when the text isn't a Google client ID.
    init?(clientID: String?) {
        guard let clientID, clientID.hasSuffix(Self.idSuffix), clientID.count > Self.idSuffix.count else { return nil }
        self.clientID = clientID
    }

    /// The client ID with its parts reversed. Google sends the member back to this scheme.
    var callbackScheme: String {
        "com.googleusercontent.apps." + clientID.dropLast(Self.idSuffix.count)
    }

    var redirectURI: String { callbackScheme + ":/oauth2callback" }

    /// Google's sign-in page. With `emailHint` it goes straight to that account,
    /// otherwise the member picks one.
    func signInURL(state: String, challenge: String, emailHint: String?) -> URL? {
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            emailHint.map { URLQueryItem(name: "login_hint", value: $0) }
                ?? URLQueryItem(name: "prompt", value: "select_account")
        ]
        // URLComponents leaves "+" as it is, but servers read it as a space.
        let query = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = query
        return components?.url
    }

    /// The one-time code in the address Google sends back. `state` must match the one
    /// sent, so an answer to a different request is refused.
    static func code(from callback: URL, state: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { throw Failure.invalidResponse }
        if value("error") == "access_denied" { throw Failure.cancelled }
        guard let code = value("code"), !code.isEmpty else { throw Failure.invalidResponse }
        return code
    }

    /// The form that exchanges the code for tokens.
    func tokenRequestBody(code: String, verifier: String) -> Data {
        let fields = [
            ("client_id", clientID), ("code", code), ("code_verifier", verifier),
            ("grant_type", "authorization_code"), ("redirect_uri", redirectURI)
        ]
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let form = fields.map { name, value in
            name + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }
        return Data(form.joined(separator: "&").utf8)
    }

    struct Tokens: Decodable, Equatable {
        let idToken: String
        let accessToken: String

        enum CodingKeys: String, CodingKey {
            case idToken = "id_token"
            case accessToken = "access_token"
        }
    }

    /// Base64 in the form used in web addresses, without padding.
    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// 32 random bytes, for the state and the PKCE verifier.
    static func randomText() -> String {
        base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }
}
