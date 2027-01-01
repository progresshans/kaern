import Foundation

/// Immutable contents of one stash. Its position in the stash list, the worktree and
/// the index can all change between checking an Undo and actually restoring the files.
public struct StashRestoration: Sendable {
    fileprivate let object: String
    public let base: String
    let paths: Set<String>
    fileprivate let hasStagedChanges: Bool
}

extension GitRepository {
    /// Use object IDs for the inspection. In particular, the worktree tree can be identical
    /// to the base even though the second parent has staged changes.
    func restoration(ofStash object: String) async throws -> StashRestoration {
        let parents = try await stashParents(object)
        func changes(to end: String) async throws -> Set<String> {
            let output = try await git(["diff", "--no-ext-diff", "--no-renames", "--name-only", "-z", parents.base, end, "--"])
            return Set(Records.splitNUL(output.stdout))
        }
        async let staged = changes(to: parents.index)
        async let tracked = changes(to: object)
        var paths = Set<String>()
        if let untracked = parents.untracked {
            let entries = try await git(["ls-tree", "-r", "-z", "--name-only", untracked, "--"])
            paths.formUnion(Records.splitNUL(entries.stdout))
        }
        let index = try await staged
        paths.formUnion(index)
        paths.formUnion(try await tracked)
        return StashRestoration(object: object, base: parents.base, paths: paths, hasStagedChanges: !index.isEmpty)
    }

    /// A failure to read any of these inputs must stop Undo, not look like a clean checkout.
    /// Called before switching away and again just before applying the stash.
    private func inspect(_ plan: StashRestoration) async throws -> (entry: Stash, changed: [String]) {
        let staged = Set(try await indexDifferences(from: "HEAD"))
        // With an index to restore, pop --index can disturb even unrelated staged paths.
        var changed = plan.hasStagedChanges ? staged : staged.intersection(plan.paths)
        let paths = plan.paths.sorted()
        for start in stride(from: 0, to: paths.count, by: 500) {
            let some = paths[start ..< min(start + 500, paths.count)].map { ":(literal)" + $0 }
            // Include ignored files as well: git can't safely restore over those, either.
            async let tracked = git(["diff", "--no-ext-diff", "--no-renames", "--ignore-submodules", "--name-only", "-z", "HEAD", "--"] + some)
            async let others = git(["ls-files", "--others", "-z", "--"] + some)
            changed.formUnion(Records.splitNUL(try await tracked.stdout))
            changed.formUnion(Records.splitNUL(try await others.stdout))
        }
        // A dropped entry can still be resolved by object ID. Only the live list gives a
        // reference that pop may use, and the number can have changed since the first check.
        guard let entry = try await stashes().first(where: { $0.id == plan.object }) else {
            throw GitError(arguments: ["stash", "pop"], status: -1, message: "The stash Kaern made isn't in the stash list anymore.")
        }
        return (entry, changed.sorted())
    }

    /// Check both the saved object and its destination before a checkout or reset changes HEAD.
    public func prepareStashRestoration(_ object: String) async throws -> StashRestoration {
        let plan = try await restoration(ofStash: object)
        _ = try await entryForRestore(plan)
        return plan
    }

    public func changedFiles(ofStash object: String) async throws -> [String] {
        try await inspect(restoration(ofStash: object)).changed
    }

    public func popStash(object: String) async throws {
        try await popStash(restoration(ofStash: object))
    }

    private func entryForRestore(_ plan: StashRestoration) async throws -> Stash {
        let (entry, changed) = try await inspect(plan)
        guard changed.isEmpty else {
            let names = changed.count == 1 ? (changed[0] as NSString).lastPathComponent : "\(changed.count) files"
            throw GitError(arguments: ["stash", "pop"], status: -1,
                           message: "\(names) changed since, so Kaern can’t put your changes from before back. They’re still in Stashes.")
        }
        return entry
    }

    /// A caller that bypasses the Undo stack gets the same protection. Check cancellation
    /// before the write. Once begun, let git finish updating both the index and the files.
    public func popStash(_ plan: StashRestoration) async throws {
        let entry = try await entryForRestore(plan)
        try Task.checkCancellation()
        try await Self.uncancelled {
            _ = try await self.git(["stash", "pop", "--index", "-q", entry.reference])
        }
    }
}
