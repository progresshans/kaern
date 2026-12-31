import Foundation

/// Why GitHub didn't give what Kaern asked for, told apart by what a person can do about it.
public enum HostingProblem: Error, Sendable, Hashable {
    /// The server turned the token down (it expired, or was deleted on GitHub), or the Keychain has none for the account.
    case signInTurnedDown
    /// The token works and may not read this. `fineGrained`: one of the tokens with a permission per kind of thing
    /// (their page on GitHub is another one than the classic tokens').
    case noPermission(fineGrained: Bool)
    /// There is no such repository for this account: a private one of others, one renamed or deleted.
    case notFound
    /// An organization lets in only the apps its owners approved, and the token's app isn't one of them.
    case organizationApproval
    /// An organization wants the token signed in through its own sign-on; `page` is where that's done.
    case singleSignOn(page: URL?)
    /// The hour's requests are used up, or GitHub asks to wait. `until`: when it answers again.
    case limit(until: Date?)
    /// No answer: no network, a name that isn't found, a VPN, a time-out.
    case unreachable
    /// GitHub answered with a failure of its own (502 …), or with something Kaern doesn't know.
    case failed(String)

    /// The account may not open what was asked for. (Another one may.)
    public var isRefusal: Bool {
        switch self {
        case .noPermission, .notFound, .organizationApproval, .singleSignOn: true
        case .signInTurnedDown, .limit, .unreachable, .failed: false
        }
    }
}

/// One of the `errors` in a GraphQL answer. The answer may have data too: what one field failed at leaves only that
/// field empty.
struct GraphQLError: Decodable, Sendable {
    struct Extensions: Decodable, Sendable {
        var samlFailure: Bool?
        enum CodingKeys: String, CodingKey { case samlFailure = "saml_failure" }
    }

    /// NOT_FOUND, FORBIDDEN, RATE_LIMITED, INSUFFICIENT_SCOPES, RESOURCE_LIMITS_EXCEEDED…
    var type: String?
    var message: String
    /// `["repository", "open", "nodes", 0, "statusCheckRollup"]`, the numbers left out.
    var path: [String]
    var extensions: Extensions?

    enum CodingKeys: String, CodingKey { case type, message, path, extensions }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        message = try container.decodeIfPresent(String.self, forKey: .message) ?? ""
        path = (try? container.decodeIfPresent([PathPart].self, forKey: .path))?.compactMap(\.name) ?? []
        extensions = try? container.decodeIfPresent(Extensions.self, forKey: .extensions)
    }

    private struct PathPart: Decodable {
        var name: String?
        init(from decoder: any Decoder) throws { name = try? decoder.singleValueContainer().decode(String.self) }
    }
}

extension HostingProblem {
    /// What an answer that isn't data means. `headers`: with lowercase names.
    static func from(status: Int, headers: [String: String], errors: [GraphQLError], message: String, token: String,
                     now: Date = .now) -> HostingProblem {
        let text = ([message] + errors.map(\.message)).joined(separator: " ").lowercased()
        let types = errors.compactMap { $0.type?.uppercased() }
        if status == 401 { return .signInTurnedDown }
        // The hour's requests: 200 with an error, x-ratelimit-remaining 0 and the time they start again. Too many at once
        // (the "secondary" limit): 403 or 429, with how long to wait, or a minute when it doesn't say.
        if status == 429 || types.contains(where: { $0.hasPrefix("RATE_LIMIT") }) || text.contains("rate limit") {
            if let wait = headers["retry-after"].flatMap(TimeInterval.init) { return .limit(until: now + wait) }
            if headers["x-ratelimit-remaining"] == "0", let reset = headers["x-ratelimit-reset"].flatMap(TimeInterval.init) {
                return .limit(until: Date(timeIntervalSince1970: reset))
            }
            return .limit(until: text.contains("secondary") || status == 429 ? now + 60 : nil)
        }
        if let sso = headers["x-github-sso"], sso.hasPrefix("required") {
            return .singleSignOn(page: signOnPage(sso))
        }
        if errors.contains(where: { $0.extensions?.samlFailure == true }) || text.contains("saml enforcement") {
            return .singleSignOn(page: nil)
        }
        if text.contains("oauth app access restrictions") { return .organizationApproval }
        if types.contains("NOT_FOUND") || status == 404 { return .notFound }
        // (403 is also how GitHub says that something can't be done now, like running jobs again that still run: then its words count.)
        let isForbidden = status == 403 && (message.isEmpty || ["not accessible", "must have", "permission", "rights", "forbidden", "not allowed", "authorized"].contains { text.contains($0) })
        if isForbidden || types.contains("FORBIDDEN") || types.contains("INSUFFICIENT_SCOPES") || text.contains("not accessible by") {
            return .noPermission(fineGrained: token.hasPrefix("github_pat_"))
        }
        let said = errors.first?.message ?? message
        if !said.isEmpty { return .failed(said) }
        return (200 ..< 300).contains(status) ? unreadable : .failed(HTTPURLResponse.localizedString(forStatusCode: status))
    }

    static let unreadable = HostingProblem.failed("GitHub’s answer couldn’t be read.")

    /// `required; url=https://github.com/orgs/acme/sso?authorization_request=…`
    private static func signOnPage(_ header: String) -> URL? {
        guard let start = header.range(of: "url=") else { return nil }
        let address = header[start.upperBound...].prefix { $0 != ";" && $0 != "," }
        return URL(string: address.trimmingCharacters(in: .whitespaces))
    }
}

/// What came back: the data, and what couldn't be read of it.
struct GraphQLAnswer<T> {
    var data: T
    var errors: [GraphQLError]
    /// What the errors come to, for when the thing asked for is what's missing.
    var problem: HostingProblem
}

extension GitHubClient {
    /// `https://api.github.com/graphql`, or `https://<host>/api/graphql` for GitHub Enterprise.
    var graphQLURL: URL {
        let path = baseURL.path()
        if path.hasSuffix("/api/v3") || path.hasSuffix("/api/v3/") {
            return baseURL.deletingLastPathComponent().appending(path: "graphql")
        }
        return baseURL.appending(path: "graphql")
    }

    private struct Envelope<T: Decodable>: Decodable {
        var data: T?
        var errors: [GraphQLError]?
        /// Failures before the query runs (401, 403) have the REST API's shape.
        var message: String?
    }

    private static let graphQLDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// Asks GitHub's GraphQL API. An answer often has both data and errors, for the fields that couldn't be read. Throws a
    /// ``HostingProblem`` when there is no data at all, and `CancellationError` when the task was stopped.
    func graphQL<T: Decodable>(_ query: String, variables: [String: Any], as type: T.Type) async throws -> GraphQLAnswer<T> {
        var request = URLRequest(url: graphQLURL, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Kaern", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let data: Data, response: URLResponse
        do {
            (data, response) = try await self.data(for: request)
        } catch let error as URLError {
            throw error.code == .cancelled ? CancellationError() : HostingProblem.unreachable
        }
        try Task.checkCancellation()
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        var headers: [String: String] = [:]
        for (name, value) in http?.allHeaderFields ?? [:] {
            if let name = name as? String, let value = value as? String { headers[name.lowercased()] = value }
        }
        let isGood = (200 ..< 300).contains(status)
        let envelope: Envelope<T>
        do {
            envelope = try Self.graphQLDecoder.decode(Envelope<T>.self, from: data)
        } catch {
            // A page instead of an answer (a proxy's, GitHub's when it's down), or data in another shape than asked for.
            throw isGood ? HostingProblem.unreadable
                : HostingProblem.from(status: status, headers: headers, errors: [], message: "", token: token)
        }
        let errors = envelope.errors ?? []
        let problem = HostingProblem.from(status: status, headers: headers, errors: errors, message: envelope.message ?? "", token: token)
        guard isGood, let found = envelope.data else { throw problem }
        return GraphQLAnswer(data: found, errors: errors, problem: problem)
    }
}
