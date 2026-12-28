import Foundation

/// The pull request lists read last, on disk: a repository shows its pull requests at once when it opens, and without a
/// connection. One file per account and repository (`<host>/<login>/<owner>/<name>.json`), so signing out can take
/// everything that account could see.
public struct PullRequestCache: Sendable {
    public struct Entry: Codable, Sendable {
        /// Files another version wrote in another shape are left alone, and replaced by the next read.
        static let currentVersion = 1

        var version = Entry.currentVersion
        /// When GitHub gave the list.
        public var readAt: Date
        public var list: PullRequestList
    }

    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public func entry(for repository: GitHubRepositoryName, login: String) -> Entry? {
        guard let data = try? Data(contentsOf: file(for: repository, login: login)),
              let entry = try? Self.decoder.decode(Entry.self, from: data), entry.version == Entry.currentVersion else { return nil }
        return entry
    }

    public func store(_ list: PullRequestList, readAt: Date, for repository: GitHubRepositoryName, login: String) {
        let file = file(for: repository, login: login)
        guard let data = try? Self.encoder.encode(Entry(readAt: readAt, list: list)) else { return }
        // Titles of private repositories: for this user only.
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? data.write(to: file, options: .atomic)
    }

    public func remove(_ repository: GitHubRepositoryName, login: String) {
        try? FileManager.default.removeItem(at: file(for: repository, login: login))
    }

    /// Removes the lists of every account but these (`host` and `login`): the others were signed out.
    public func keep(only accounts: [(host: String, login: String)]) {
        let kept = Set(accounts.map { Self.part($0.host) + "/" + Self.part($0.login) })
        for host in contents(of: folder) {
            for login in contents(of: host) where !kept.contains(host.lastPathComponent + "/" + login.lastPathComponent) {
                try? FileManager.default.removeItem(at: login)
            }
        }
    }

    private func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }

    func file(for repository: GitHubRepositoryName, login: String) -> URL {
        [repository.host, login, repository.owner].reduce(folder) { $0.appending(path: Self.part($1), directoryHint: .isDirectory) }
            .appending(path: Self.part(repository.name) + ".json", directoryHint: .notDirectory)
    }

    /// A name as one part of a path: GitHub's names don't tell upper case from lower, and nothing in them may lead elsewhere.
    private static func part(_ name: String) -> String {
        let kept = name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) ? $0 : "_" }
        let text = String(kept)
        return text.isEmpty || text.allSatisfy { $0 == "." } ? "_" + text : text
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
