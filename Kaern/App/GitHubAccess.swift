import Foundation
import KaernKit

/// How Kaern reaches GitHub's API: with the accounts signed in to (Settings › Accounts), each with the token git's
/// credential helper has for it.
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

    /// A client with the account's token. Without one in the Keychain the sign-in is as good as turned down.
    static func client(for account: HostingAccount) async throws -> GitHubClient {
        guard let runner = AppModel.shared.runner, let token = await runner.credential(host: account.host, username: account.login) else {
            throw HostingProblem.signInTurnedDown
        }
        return GitHubClient(baseURL: apiURL(for: account.host), token: token)
    }
}

/// The pull request lists on disk (`PullRequestCache`), written one after another off the main thread: a list that's being
/// written when its account signs out is gone after, not back.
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

    static func entry(for repository: GitHubRepositoryName, login: String) async -> PullRequestCache.Entry? {
        let cache = cache
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: cache.entry(for: repository, login: login)) }
        }
    }

    static func store(_ list: PullRequestList, readAt: Date, for repository: GitHubRepositoryName, login: String) {
        let cache = cache
        queue.async { cache.store(list, readAt: readAt, for: repository, login: login) }
    }

    static func remove(_ repository: GitHubRepositoryName, login: String) {
        let cache = cache
        queue.async { cache.remove(repository, login: login) }
    }

    /// Signing out takes the account's lists with it.
    static func keepOnlySignedIn() {
        let cache = cache
        let accounts = GitHubAccess.accounts.map { (host: $0.host, login: $0.login) }
        queue.async { cache.keep(only: accounts) }
    }
}
