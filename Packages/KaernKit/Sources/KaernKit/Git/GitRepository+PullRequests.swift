import Foundation

// MARK: - A pull request's commits

extension GitRepository {
    /// The ones of `ids` that aren't commits of this repository (yet).
    public func missingCommits(_ ids: [String]) async throws -> [String] {
        guard !ids.isEmpty else { return [] }
        let output = try await git(["cat-file", "--batch-check=%(objecttype)"], input: Data(ids.map { $0 + "^{commit}\n" }.joined().utf8))
        let found = output.text.split(separator: "\n", omittingEmptySubsequences: false)
        return ids.enumerated().filter { !($0.offset < found.count && found[$0.offset] == "commit") }.map(\.element)
    }

    /// Brings commits here from `remote` (its name or its address) by their ids, without a branch, a tag or anything else
    /// that shows: they're for reading a pull request. (Git throws them away in a clean-up some weeks later, and they're
    /// fetched again when they're wanted.)
    ///
    /// GitHub hands out any commit it has. For a server that doesn't, `refs` say where they are: `refs/pull/15/head`, the
    /// base branch.
    public func fetchCommits(_ ids: [String], from remote: String, refs: [String] = []) async throws {
        let arguments = ["fetch", "--no-write-fetch-head", "--no-tags", "--no-recurse-submodules", remote]
        do {
            try await git(arguments + ids)
        } catch let error as GitError {
            guard !refs.isEmpty, !Task.isCancelled else { throw error }
            // (Without a connection this fails for the same reason, and says it.)
            try await git(arguments + refs)
        }
    }

    /// Fetches a pull request's head (`refs/pull/<n>/head`, which works for forks too, without
    /// adding a remote) into `branch`.
    public func fetchPullRequest(_ number: Int, from remote: String, into branch: String) async throws {
        try await git(["fetch", remote, "+refs/pull/\(number)/head:refs/heads/\(branch)"])
    }
}
