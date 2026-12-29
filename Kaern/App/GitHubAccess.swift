import Foundation
import KaernKit

/// How Kaern reaches GitHub's API: with the accounts signed in to (Settings › Accounts), each with its token: from the
/// browser (`GitHubSignIns`), or the one git's credential helper has for it.
@MainActor
enum GitHubAccess {
    /// GitHub's API on `host`. A test instance never reaches the real one: `-KaernGitHubAPI <address>` names the
    /// stand-in its check runs, and without that nothing answers.
    static func apiURL(for host: String) -> URL {
        #if DEBUG
        if TestSession.stem != nil {
            return UserDefaults.standard.string(forKey: "KaernGitHubAPI").flatMap(URL.init(string:)) ?? URL(string: "https://github.invalid/api/v3")!
        }
        #endif
        return GitHubClient.apiURL(for: host)
    }

    static var accounts: [HostingAccount] { HostingAccount.all.filter { $0.kind == .github } }

    /// The accounts on a repository's server. `owner` first: your own repository is read with your own account when you
    /// signed in with more than one.
    static func accounts(for repository: GitHubRepositoryName) -> [HostingAccount] {
        let there = accounts.filter { $0.host.caseInsensitiveCompare(repository.host) == .orderedSame }
        let owners = there.filter { $0.login.caseInsensitiveCompare(repository.owner) == .orderedSame }
        return owners + there.filter { !owners.contains($0) }
    }

    /// The account's token (GitLab's too). Without one in the Keychain the sign-in is as good as turned down.
    static func token(for account: HostingAccount) async throws(HostingProblem) -> String {
        if account.usesBrowser { return try await GitHubSignIns.shared.token(for: account) }
        guard let runner = AppModel.shared.runner, let token = await runner.credential(host: account.host, username: account.login) else {
            throw .signInTurnedDown
        }
        return token
    }

    static func client(for account: HostingAccount) async throws -> GitHubClient {
        var client = GitHubClient(baseURL: apiURL(for: account.host), token: try await token(for: account))
        if account.usesBrowser {
            client.renewal = { turnedDown in try? await GitHubSignIns.shared.token(for: account, instead: turnedDown) }
        }
        return client
    }
}

/// The pull request lists and the opened pull requests on disk (`PullRequestCache`), written one after another off the main
/// thread: what's being written when its account signs out is gone after, not back.
enum PullRequestStore {
    private static let cache = PullRequestCache(folder: folder)
    nonisolated private static let queue = DispatchQueue(label: "com.progresshans.kaern.pull-requests", qos: .utility)

    private static var folder: URL {
        #if DEBUG
        if let stem = TestSession.stem { return URL(filePath: stem + ".pull-requests", directoryHint: .isDirectory) }
        #endif
        return URL.cachesDirectory.appending(path: Bundle.main.bundleIdentifier ?? "com.progresshans.kaern", directoryHint: .isDirectory)
            .appending(path: "Pull Requests", directoryHint: .isDirectory)
    }

    static func list(for repository: GitHubRepositoryName, login: String) async -> PullRequestCache.Entry<PullRequestList>? {
        let cache = cache
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: cache.list(for: repository, login: login)) }
        }
    }

    static func details(_ number: Int, of repository: GitHubRepositoryName, login: String) async -> PullRequestCache.Entry<PullRequestDetails>? {
        let cache = cache
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: cache.details(number, of: repository, login: login)) }
        }
    }

    static func store(_ list: PullRequestList, readAt: Date, for repository: GitHubRepositoryName, login: String) {
        let cache = cache
        queue.async { cache.store(list, readAt: readAt, for: repository, login: login) }
    }

    static func store(_ details: PullRequestDetails, readAt: Date, for repository: GitHubRepositoryName, login: String) {
        let cache = cache
        queue.async { cache.store(details, readAt: readAt, for: repository, login: login) }
    }

    static func remove(_ repository: GitHubRepositoryName, login: String) {
        let cache = cache
        queue.async { cache.remove(repository, login: login) }
    }

    static func remove(_ number: Int, of repository: GitHubRepositoryName, login: String) {
        let cache = cache
        queue.async { cache.remove(number, of: repository, login: login) }
    }

    /// Signing out takes the account's lists and pull requests with it.
    static func keepOnlySignedIn() {
        let cache = cache
        let accounts = GitHubAccess.accounts.map { (host: $0.host, login: $0.login) }
        queue.async { cache.keep(only: accounts) }
    }
}
