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

    /// Brings one commit here. A shallow clone gets it without the history before it, which it doesn't have of its others either.
    /// (No other repository does: git would take it for a shallow one from then on.)
    public func fetchCommitAlone(_ id: String, from remote: String) async throws {
        guard isShallow else { return try await fetchCommits([id], from: remote) }
        try await git(["fetch", "--no-write-fetch-head", "--no-tags", "--no-recurse-submodules", "--depth=1", remote, id])
    }

    /// The first parent of a commit, as the commit itself has it: in a shallow clone it may not be here. `nil`: it has none.
    public func parent(of commit: String) async throws -> String? {
        let text = try await git(["cat-file", "commit", commit]).text
        return text.split(separator: "\n", omittingEmptySubsequences: false).prefix { !$0.isEmpty }.first { $0.hasPrefix("parent ") }.map { String($0.dropFirst("parent ".count)) }
    }

    /// Where the lines of files went from one commit to another. A file that isn't in the answer is the same in both.
    public func lineMoves(in paths: [String], from old: String, to new: String) async throws -> [String: LineMoves] {
        guard !paths.isEmpty, old != new else { return [:] }
        // (Without looking for renamed files: a line in one of those counts as gone.)
        let output = try await git(["diff", "--no-ext-diff", "--no-renames", "-U0", old, new, "--"] + paths.map { ":(literal)" + $0 })
        return Dictionary(DiffParser.parse(output.stdout).map { ($0.path, LineMoves($0)) }, uniquingKeysWith: { first, _ in first })
    }
}

// MARK: - Branches of pull requests

/// What a local branch follows, as its configuration has it.
public struct BranchFollowing: Sendable, Hashable {
    /// A remote's name, or an address (a fork that isn't among the remotes).
    public var remote: String
    /// `refs/heads/feature/x`, or `refs/pull/15/head`.
    public var ref: String

    public init(remote: String, ref: String) {
        self.remote = remote
        self.ref = ref
    }

    /// The branch's name there.
    public var branch: String? { ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : nil }

    /// It follows a pull request: `refs/pull/15/head`.
    public var pullRequest: Int? {
        let parts = ref.split(separator: "/")
        return parts.count == 4 && parts[0] == "refs" && parts[1] == "pull" && parts[3] == "head" ? Int(parts[2]) : nil
    }
}

extension GitRepository {
    /// What each local branch follows. (The list of refs says it only for a branch that has a remote-tracking one: not for one
    /// that follows a pull request from a fork.)
    public func branchFollowings() async -> [String: BranchFollowing] {
        guard let output = try? await git(["config", "-z", "--get-regexp", #"^branch\..*\.(remote|merge)$"#]) else { return [:] }
        var remotes: [String: String] = [:], refs: [String: String] = [:]
        for entry in output.text.split(separator: "\0") {
            guard let end = entry.firstIndex(of: "\n") else { continue }
            let key = entry[..<end].dropFirst("branch.".count), value = String(entry[entry.index(after: end)...])
            if key.hasSuffix(".remote") { remotes[String(key.dropLast(".remote".count))] = value }
            if key.hasSuffix(".merge") { refs[String(key.dropLast(".merge".count))] = value }
        }
        return refs.reduce(into: [:]) { result, entry in
            if let remote = remotes[entry.key] { result[entry.key] = BranchFollowing(remote: remote, ref: entry.value) }
        }
    }

    /// When the repository's configuration was written last: what its branches follow may be something else since.
    public var configurationDate: Date? {
        let file = commonGitDirectory.appending(path: "config").path(percentEncoded: false)
        return (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
    }

    /// `branch` follows a pull request of `remote` from now on: `git pull` on it brings the pull request's new commits. (As for a
    /// fork's: there's no branch of the remote to follow.)
    public func follow(pullRequest number: Int, of remote: String, on branch: String) async throws {
        try await git(["config", "branch.\(branch).remote", remote])
        try await git(["config", "branch.\(branch).merge", "refs/pull/\(number)/head"])
    }

    /// Brings one branch of a remote up to date here (`refs/remotes/<remote>/<branch>`), and no other.
    public func fetchBranch(_ branch: String, from remote: String, onProgress: (@Sendable (String) -> Void)? = nil) async throws {
        try await git(["fetch", "--progress", "--no-tags", remote, "+refs/heads/\(branch):refs/remotes/\(remote)/\(branch)"], onProgress: onProgress)
    }

    /// A branch or a tag has `commit`, here or on a remote as it was fetched last.
    public func isInRefs(_ commit: String) async -> Bool {
        let output = try? await git(["for-each-ref", "--contains", commit, "--count=1", "--format=%(refname)", "refs/heads", "refs/remotes", "refs/tags"])
        return output?.text.isEmpty == false
    }

    /// The files that conflict when one commit is merged into another, tried out without touching the working tree. `nil`: git
    /// can't say (a commit that isn't here).
    public func conflictingFiles(merging theirs: String, into ours: String) async -> [String]? {
        guard let output = try? await git(["merge-tree", "--write-tree", "--name-only", "--no-messages", "-z", ours, theirs], accepted: [0, 1]),
              // (A commit that isn't here ends with 1 too, as conflicts do, and nothing on standard output.)
              !output.text.isEmpty else { return nil }
        // The tree it would make, then the files.
        return output.text.split(separator: "\0").dropFirst().map(String.init)
    }

    /// Moves the checked-out branch forward to `commit`, which has all of its commits. Uncommitted changes stay, unless
    /// they're in files that change.
    public func fastForward(to commit: String) async throws {
        try await git(["merge", "--ff-only", commit])
    }
}
