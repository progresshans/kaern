import CryptoKit
import Foundation

/// Why a sign-in in the browser came to nothing, or why it's over.
public enum GitHubSignInProblem: Error, Sendable, Hashable {
    /// Cancel, on GitHub's page.
    case denied
    /// Something was sent to Kaern that isn't the answer to this sign-in.
    case unexpected
    /// GitHub gives no more tokens for this sign-in: it was taken back on GitHub, or not used for six months.
    case over
    /// No answer: no network, a VPN, a time-out.
    case unreachable
    /// What GitHub said.
    case refused(String)
}

/// The OAuth App Kaern signs in to github.com as (Sign In with Browser). Its ID and secret are built in
/// (`Packaging/README.md`). An app on your Mac can't keep a secret from whoever has the app, so what protects a sign-in is
/// PKCE: the code GitHub sends back is worth nothing without the `verifier`, which only goes from this Mac to GitHub.
public struct GitHubOAuthApp: Sendable {
    public var clientID: String
    public var clientSecret: String
    /// Where people sign in, and where a code becomes a token.
    public var webURL = URL(string: "https://github.com")!
    public var apiURL = GitHubClient.apiURL(for: "github.com")
    /// The session requests go through (tests pass one that answers without the network).
    public var session: URLSession = .shared

    /// Where GitHub sends the browser afterwards, as it's registered with the app.
    public static let callback = URL(string: "kaern://sign-in/github")!
    /// Repositories with their pull requests and reviews, pushing workflows, and who you are, with your addresses.
    public static let scopes = ["repo", "workflow", "read:user", "user:email"]

    /// `nil` for a build without an app of its own: there's nothing to sign in to in the browser then.
    public init?(clientID: String, clientSecret: String) {
        let clientID = clientID.trimmingCharacters(in: .whitespaces)
        guard !clientID.isEmpty, !clientID.hasPrefix("$(") else { return nil }
        self.clientID = clientID
        self.clientSecret = clientSecret.trimmingCharacters(in: .whitespaces)
    }

    /// The app's page in your GitHub settings: what it may open, and asking an organization's owners to approve it.
    public var settingsPage: URL { webURL.appending(path: "settings/connections/applications/\(clientID)") }

    /// The token for the code a sign-in came back with.
    public func token(for code: String, of authorization: GitHubAuthorization) async throws -> GitHubSignInToken {
        try await token(["code": code, "code_verifier": authorization.verifier, "redirect_uri": Self.callback.absoluteString])
    }

    /// The next token of a sign-in whose tokens end. GitHub ends the one before, and its refresh token, at the same time.
    public func renewed(_ token: GitHubSignInToken) async throws -> GitHubSignInToken {
        guard let refresh = token.refresh else { throw GitHubSignInProblem.over }
        var next = try await self.token(["grant_type": "refresh_token", "refresh_token": refresh])
        if next.scopes.isEmpty { next.scopes = token.scopes }
        return next
    }

    /// Ends a token on GitHub (signing out). Kaern on another Mac keeps its own.
    public func revoke(_ token: GitHubSignInToken) async throws {
        var request = URLRequest(url: apiURL.appending(path: "applications/\(clientID)/token"), timeoutInterval: 20)
        request.httpMethod = "DELETE"
        request.setValue("Basic " + Data("\(clientID):\(clientSecret)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Kaern", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["access_token": token.access])
        _ = try await session.data(for: request)
    }

    private struct Answer: Decodable {
        var access: String?
        var refresh: String?
        var expiresIn: Double?
        var refreshExpiresIn: Double?
        var scope: String?
        /// GitHub says what went wrong with status 200.
        var error: String?
        var description: String?

        enum CodingKeys: String, CodingKey {
            case scope, error
            case access = "access_token"
            case refresh = "refresh_token"
            case expiresIn = "expires_in"
            case refreshExpiresIn = "refresh_token_expires_in"
            case description = "error_description"
        }
    }

    private func token(_ fields: [String: String]) async throws -> GitHubSignInToken {
        var request = URLRequest(url: webURL.appending(path: "login/oauth/access_token"), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Kaern", forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form = fields.merging(["client_id": clientID, "client_secret": clientSecret]) { field, _ in field }
        request.httpBody = Data(form.sorted { $0.key < $1.key }.map { "\($0.key)=\(Self.escaped($0.value))" }.joined(separator: "&").utf8)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw error.code == .cancelled ? CancellationError() : GitHubSignInProblem.unreachable
        }
        let now = Date.now
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw GitHubSignInProblem.refused("GitHub’s answer couldn’t be read (\(status)).")
        }
        if answer.error == "bad_refresh_token" { throw GitHubSignInProblem.over }
        guard let access = answer.access, !access.isEmpty else {
            throw GitHubSignInProblem.refused(answer.description ?? answer.error ?? "GitHub gave no token.")
        }
        return GitHubSignInToken(access: access, refresh: answer.refresh, expires: answer.expiresIn.map { now + $0 },
                                 refreshExpires: answer.refreshExpiresIn.map { now + $0 },
                                 scopes: (answer.scope ?? "").split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init))
    }

    private static func escaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlUnreserved) ?? value
    }
}

/// One sign-in in the browser: the page to open, and what tells its answer from anything else sent to Kaern.
public struct GitHubAuthorization: Sendable, Hashable {
    /// Comes back with the answer.
    let state: String
    /// Goes to GitHub with the code; the page only has its digest.
    let verifier: String
    public let page: URL

    public init(app: GitHubOAuthApp) {
        self.init(app: app, state: Self.random(), verifier: Self.random())
    }

    init(app: GitHubOAuthApp, state: String, verifier: String) {
        self.state = state
        self.verifier = verifier
        let digest = Data(SHA256.hash(data: Data(verifier.utf8)))
        let fields = [
            ("client_id", app.clientID),
            ("redirect_uri", GitHubOAuthApp.callback.absoluteString),
            ("scope", GitHubOAuthApp.scopes.joined(separator: " ")),
            ("state", state),
            ("code_challenge", Self.base64URL(digest)),
            ("code_challenge_method", "S256"),
        ]
        page = app.webURL.appending(path: "login/oauth/authorize").appending(queryItems: fields.map { URLQueryItem(name: $0.0, value: $0.1) })
    }

    /// The code in what came back.
    public func code(from callback: URL) throws(GitHubSignInProblem) -> String {
        let expected = GitHubOAuthApp.callback
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard callback.scheme?.lowercased() == expected.scheme, callback.host() == expected.host(), callback.path() == expected.path(),
              value("state") == state else { throw .unexpected }
        if let error = value("error") {
            guard error != "access_denied" else { throw .denied }
            // "The+redirect_uri+MUST+match…": the query is written as a form.
            throw .refused((value("error_description") ?? error).replacing("+", with: " "))
        }
        guard let code = value("code"), !code.isEmpty else { throw .unexpected }
        return code
    }

    /// 32 random bytes, as the 43 characters PKCE asks for.
    private static func random() -> String {
        base64URL(Data((0 ..< 32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}

/// What a sign-in in the browser gave Kaern. (GitHub's tokens of an OAuth App don't end by themselves, unless the app is
/// set so, as every one registered from January 2027 on: then they last eight hours, and the refresh token gets the next.)
public struct GitHubSignInToken: Codable, Sendable, Hashable {
    public var access: String
    public var refresh: String?
    /// `nil`: it doesn't end by itself.
    public var expires: Date?
    public var refreshExpires: Date?
    public var scopes: [String]

    public init(access: String, refresh: String? = nil, expires: Date? = nil, refreshExpires: Date? = nil, scopes: [String] = []) {
        self.access = access
        self.refresh = refresh
        self.expires = expires
        self.refreshExpires = refreshExpires
        self.scopes = scopes
    }

    /// It ends in the next minutes: time for the next one, before something long is begun with it.
    public func isEnding(at now: Date = .now) -> Bool {
        expires.map { $0.timeIntervalSince(now) < 10 * 60 } ?? false
    }

    /// It's still good for a request now.
    public func isGood(at now: Date = .now) -> Bool {
        expires.map { $0 > now } ?? true
    }
}

private extension CharacterSet {
    static let urlUnreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}
