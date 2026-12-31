import Foundation

/// The pull request lists read last, and the pull requests that were opened, on disk: they show at once, and without a
/// connection. One file per account and repository (`<host>/<login>/<owner>/<name>.json`) and one per opened pull request
/// (`…/<name>/<number>.json`), so signing out can take everything that account could see.
public struct PullRequestCache: Sendable {
    /// Something read from GitHub, and when.
    public struct Entry<Value: Codable & Sendable>: Codable, Sendable {
        var version: Int
        /// When GitHub gave it.
        public var readAt: Date
        public var value: Value
    }

    /// Files another version wrote in another shape are left alone, and replaced by the next read.
    static let currentVersion = 2
    /// How many opened pull requests are kept of a repository.
    static let mostOpened = 100

    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    // MARK: Lists

    public func list(for repository: GitHubRepositoryName, login: String) -> Entry<PullRequestList>? {
        read(file(for: repository, login: login))
    }

    public func store(_ list: PullRequestList, readAt: Date, for repository: GitHubRepositoryName, login: String) {
        write(list, readAt: readAt, to: file(for: repository, login: login))
    }

    // MARK: Opened ones

    public func details(_ number: Int, of repository: GitHubRepositoryName, login: String) -> Entry<PullRequestDetails>? {
        read(openedFolder(for: repository, login: login).appending(path: "\(number).json", directoryHint: .notDirectory))
    }

    public func store(_ details: PullRequestDetails, readAt: Date, for repository: GitHubRepositoryName, login: String) {
        let folder = openedFolder(for: repository, login: login)
        write(details, readAt: readAt, to: folder.appending(path: "\(details.number).json", directoryHint: .notDirectory))
        updateCachedRow(details.pull, readAt: readAt, for: repository, login: login)
        // The ones opened longest ago go.
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        guard files.count > Self.mostOpened else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(Self.mostOpened) { try? FileManager.default.removeItem(at: file) }
    }

    /// A newly reviewed PR should still look reviewed after reopening offline. Update just the saved first page
    /// (including search hits), preserving the list's original age and the viewer's team membership.
    private func updateCachedRow(_ pull: PullRequest, readAt: Date, for repository: GitHubRepositoryName, login: String) {
        guard let saved = list(for: repository, login: login), saved.readAt <= readAt else { return }
        var pages = PullRequestLists()
        pages.replace(with: saved.value)
        guard pages.notice(pull) == .updated, let updated = pages.list else { return }
        store(updated, readAt: saved.readAt, for: repository, login: login)
    }

    /// The numbers of the ones that are kept.
    public func opened(of repository: GitHubRepositoryName, login: String) -> Set<Int> {
        Set(contents(of: openedFolder(for: repository, login: login)).compactMap { Int($0.deletingPathExtension().lastPathComponent) })
    }

    // MARK: Taking them away

    /// Removes the list and every opened one of a repository.
    public func remove(_ repository: GitHubRepositoryName, login: String) {
        try? FileManager.default.removeItem(at: file(for: repository, login: login))
        try? FileManager.default.removeItem(at: openedFolder(for: repository, login: login))
    }

    public func remove(_ number: Int, of repository: GitHubRepositoryName, login: String) {
        try? FileManager.default.removeItem(at: openedFolder(for: repository, login: login).appending(path: "\(number).json", directoryHint: .notDirectory))
    }

    /// Removes everything of every account but these (`host` and `login`): the others were signed out.
    public func keep(only accounts: [(host: String, login: String)]) {
        let kept = Set(accounts.map { Self.part($0.host) + "/" + Self.part($0.login) })
        for host in contents(of: folder) {
            for login in contents(of: host) where !kept.contains(host.lastPathComponent + "/" + login.lastPathComponent) {
                try? FileManager.default.removeItem(at: login)
            }
        }
    }

    // MARK: Files

    private func read<Value>(_ file: URL) -> Entry<Value>? {
        guard let data = try? Data(contentsOf: file), let entry = try? Self.decoder.decode(Entry<Value>.self, from: data),
              entry.version == Self.currentVersion else { return nil }
        return entry
    }

    private func write<Value>(_ value: Value, readAt: Date, to file: URL) where Value: Codable & Sendable {
        guard let data = try? Self.encoder.encode(Entry(version: Self.currentVersion, readAt: readAt, value: value)) else { return }
        // Private repositories are in there: for this user only.
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? data.write(to: file, options: .atomic)
    }

    private func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }

    private func ownerFolder(for repository: GitHubRepositoryName, login: String) -> URL {
        [repository.host, login, repository.owner].reduce(folder) { $0.appending(path: Self.part($1), directoryHint: .isDirectory) }
    }

    func file(for repository: GitHubRepositoryName, login: String) -> URL {
        ownerFolder(for: repository, login: login).appending(path: Self.part(repository.name) + ".json", directoryHint: .notDirectory)
    }

    /// ("name.opened": a repository may be called "name.json".)
    func openedFolder(for repository: GitHubRepositoryName, login: String) -> URL {
        ownerFolder(for: repository, login: login).appending(path: Self.part(repository.name) + ".opened", directoryHint: .isDirectory)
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
