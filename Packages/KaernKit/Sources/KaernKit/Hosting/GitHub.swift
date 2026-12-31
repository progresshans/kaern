import Foundation

// MARK: - Models

/// The signed-in user.
public struct HostingUser: Sendable, Hashable, Decodable {
    public var login: String
    public var name: String?
    public var id: Int?
    public var email: String?

    public init(login: String, name: String? = nil, id: Int? = nil, email: String? = nil) {
        self.login = login
        self.name = name
        self.id = id
        self.email = email
    }

    /// `12345+login@users.noreply.github.com`: commits that keep your address private.
    public var noreplyEmail: String? {
        id.map { "\($0)+\(login)@users.noreply.github.com" }
    }
}

/// The part of GitHub's commit object that says which accounts made it.
struct CommitAuthors: Decodable {
    struct Person: Decodable { var email: String? }
    struct GitCommit: Decodable {
        var author: Person?
        var committer: Person?
    }
    struct Account: Decodable {
        var avatarURL: URL?
        enum CodingKeys: String, CodingKey { case avatarURL = "avatar_url" }
    }

    var commit: GitCommit
    /// `null` when the email isn't tied to a GitHub account.
    var author: Account?
    var committer: Account?

    var avatars: [String: URL] {
        var result: [String: URL] = [:]
        if let email = commit.author?.email?.lowercased(), let url = author?.avatarURL { result[email] = url }
        if let email = commit.committer?.email?.lowercased(), let url = committer?.avatarURL, result[email] == nil { result[email] = url }
        return result
    }
}

/// A repository on GitHub or GitLab (Clone's lists, Publish to GitHub).
public struct HostedRepository: Sendable, Hashable, Identifiable {
    public var id: Int
    /// "owner/name"
    public var fullName: String
    public var name: String
    public var isPrivate: Bool
    public var summary: String?
    public var httpsURL: String
    public var sshURL: String
    public var webURL: String?
    public var updated: Date?

    public init(id: Int, fullName: String, name: String, isPrivate: Bool, summary: String? = nil, httpsURL: String, sshURL: String,
                webURL: String? = nil, updated: Date? = nil) {
        self.id = id
        self.fullName = fullName
        self.name = name
        self.isPrivate = isPrivate
        self.summary = summary
        self.httpsURL = httpsURL
        self.sshURL = sshURL
        self.webURL = webURL
        self.updated = updated
    }
}

/// GitHub's repository object.
struct GitHubRepository: Decodable {
    var id: Int
    var name: String
    var fullName: String
    var isPrivate: Bool
    var description: String?
    var cloneURL: String
    var sshURL: String
    var htmlURL: String?
    var pushedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, name, description
        case fullName = "full_name"
        case isPrivate = "private"
        case cloneURL = "clone_url"
        case sshURL = "ssh_url"
        case htmlURL = "html_url"
        case pushedAt = "pushed_at"
    }

    var hosted: HostedRepository {
        HostedRepository(id: id, fullName: fullName, name: name, isPrivate: isPrivate, summary: description, httpsURL: cloneURL,
                         sshURL: sshURL, webURL: htmlURL, updated: pushedAt)
    }
}

// MARK: - Client

/// GitHub's error body: `{"message": "Bad credentials"}`.
private struct APIMessage: Decodable {
    struct Detail: Decodable {
        var message: String?
    }
    var message: String?
    var errors: [Detail]?
}

public struct HostingError: Error, LocalizedError, Sendable {
    public var status: Int
    public var message: String

    public init(status: Int, message: String) {
        self.status = status
        self.message = message
    }

    public var errorDescription: String? { message }
    public var isUnauthorized: Bool { status == 401 }
}

/// GitHub's API with a token: a personal access token, which git's credential helper keeps (the Keychain), or one from
/// signing in with the browser.
public struct GitHubClient: Sendable {
    public var baseURL: URL
    public var token: String
    /// For a sign-in whose tokens end: GitHub turned `token` down, and this gets the one that's good now (`nil`: none is).
    /// A request that was turned down did nothing, so it's sent once more with that one.
    public var renewal: (@Sendable (_ turnedDown: String) async -> String?)?
    /// The session requests go through (tests pass one that answers without the network).
    public var session: URLSession = .shared

    /// `https://api.github.com`, or `https://<host>/api/v3` for GitHub Enterprise.
    /// The host is typed in Sign In: one that can't be an address ("my host") gives a URL that
    /// answers nothing (the reserved `.invalid`), so signing in fails with a message.
    public static func apiURL(for host: String) -> URL {
        if host.lowercased() == "github.com" { return URL(string: "https://api.github.com")! }
        return URL(string: "https://\(host)/api/v3") ?? URL(string: "https://host.invalid/api/v3")!
    }

    public init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// Sends `request` with the token. Throws a `URLError` without an answer, and `CancellationError` when the task was stopped.
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        var request = request
        // Without a token: public repositories only, 60 requests an hour.
        if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        do {
            let answer = try await session.data(for: request)
            guard let renewal, (answer.1 as? HTTPURLResponse)?.statusCode == 401, let next = await renewal(token), next != token else { return answer }
            request.setValue("Bearer \(next)", forHTTPHeaderField: "Authorization")
            return try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as type: T.Type) async throws -> T {
        try await send("GET", path, query: query, as: type)
    }

    func send<T: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil,
                            as type: T.Type) async throws -> T {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Kaern", forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200 ..< 300).contains(status) else {
            let decoded = try? JSONDecoder().decode(APIMessage.self, from: data)
            // 422: "Repository creation failed." with the reason in `errors`.
            let detail = decoded?.errors?.compactMap(\.message).first
            let message = [decoded?.message, detail].compactMap { $0 }.joined(separator: " ")
            throw HostingError(status: status, message: message.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: status) : message)
        }
        return try Self.decoder.decode(T.self, from: data)
    }

    public func user() async throws -> HostingUser {
        try await get("user", as: HostingUser.self)
    }

    /// The repositories the signed-in user can push to, most recently pushed first (Clone ›
    /// GitHub). One page of 100.
    public func repositories() async throws -> [HostedRepository] {
        try await get("user/repos", query: [
            URLQueryItem(name: "sort", value: "pushed"),
            URLQueryItem(name: "per_page", value: "100"),
            URLQueryItem(name: "affiliation", value: "owner,collaborator,organization_member"),
        ], as: [GitHubRepository].self).map(\.hosted)
    }

    /// Creates a repository under the signed-in user (Publish to GitHub). It starts empty, so
    /// the first push fills it.
    /// The name GitHub gives a repository asked for as `name`: ASCII letters, digits, `-`, `_` and
    /// `.` stay, and every other character (a space, 한글) becomes a dash. Publish shows this name
    /// and asks for it, so what is made is what was shown.
    public static func repositoryName(for name: String) -> String {
        var result = ""
        for scalar in name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars {
            let kept = scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" || scalar == ".")
            result.unicodeScalars.append(kept ? scalar : "-")
        }
        return result
    }

    public func createRepository(name: String, isPrivate: Bool, description: String? = nil) async throws -> HostedRepository {
        var body: [String: Any] = ["name": name, "private": isPrivate, "auto_init": false]
        if let description, !description.isEmpty { body["description"] = description }
        return try await send("POST", "user/repos", body: body, as: GitHubRepository.self).hosted
    }

    /// Who made the latest commits of `repository`: each commit email GitHub ties to an
    /// account, with that account's avatar. One request covers the last `count` commits.
    public func commitAvatars(_ repository: String, count: Int = 100) async throws -> [String: URL] {
        let commits = try await get("repos/\(repository)/commits", query: [URLQueryItem(name: "per_page", value: "\(count)")],
                                    as: [CommitAuthors].self)
        var avatars: [String: URL] = [:]
        for commit in commits {
            avatars.merge(commit.avatars) { first, _ in first }
        }
        return avatars
    }

    /// The avatars of one commit's author and committer, by email.
    public func commitAvatars(_ repository: String, sha: String) async throws -> [String: URL] {
        try await get("repos/\(repository)/commits/\(sha)", as: CommitAuthors.self).avatars
    }
}
