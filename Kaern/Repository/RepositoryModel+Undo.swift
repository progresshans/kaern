import Foundation
import KaernKit

/// Where HEAD is: on a branch, or detached at a commit.
nonisolated enum HeadPosition: Equatable, Sendable {
    case branch(String)
    case detached(String)

    var name: String {
        switch self {
        case .branch(let name): name
        case .detached(let id): String(id.prefix(7))
        }
    }

    /// On `branch`, or detached at `id` when there's none.
    init(branch: String?, id: String) {
        self = branch.map { .branch($0) } ?? .detached(id)
    }
}

/// The toast at the bottom of the window (`.toast`), with Undo when the action can be taken back.
struct Toast: Equatable, Identifiable {
    let id = UUID()
    var message: String
    var canUndo: Bool
    /// Undo for something ⌘Z doesn't know of: a comment's draft that was thrown away.
    var bringBack: (() -> Void)?

    static func == (one: Toast, other: Toast) -> Bool { one.id == other.id }
}

/// One step ⌘Z (or ⇧⌘Z) can take: running it reverses an action and returns the step that
/// reverses it again. Each step first checks that the repository is still where the action
/// left it, and refuses with a message instead of guessing.
nonisolated struct ReversibleStep: Sendable {
    /// "Checkout develop": the toolbar says "Undo Checkout develop".
    let label: String
    let run: @Sendable (GitRepository) async throws -> ReversibleStep
}

/// Why ⌘Z couldn't take an action back.
nonisolated struct UndoRefusal: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

nonisolated extension ReversibleStep {
    // MARK: Checks

    static func requireHead(_ repository: GitRepository, branch: String?, at commit: String, _ label: String) async throws {
        let current = await repository.currentBranchName()
        let head = await repository.resolve("HEAD")
        guard current == branch, head == commit else {
            throw UndoRefusal(message: branch.map { "\($0) moved since “\(label)”, so Kaern can’t take it back." }
                ?? "HEAD moved since “\(label)”, so Kaern can’t take it back.")
        }
    }

    static func requirePosition(_ repository: GitRepository, _ position: HeadPosition, _ label: String) async throws {
        let current = await repository.currentBranchName()
        switch position {
        case .branch(let name):
            guard current == name else {
                throw UndoRefusal(message: "You’re not on \(name) anymore, so Kaern can’t take back “\(label)”.")
            }
        case .detached(let id):
            let head = await repository.resolve("HEAD")
            guard current == nil, head == id else {
                throw UndoRefusal(message: "HEAD moved since “\(label)”, so Kaern can’t take it back.")
            }
        }
    }

    /// Before a step that ends with taking `stash` out again. When something is in its way git stops in the middle: nothing is
    /// taken back then, and what's there now stays as it is.
    static func requireRoom(for stash: String, in repository: GitRepository) async throws {
        let changed = await repository.changedFiles(ofStash: stash)
        guard !changed.isEmpty else { return }
        let names = changed.count == 1 ? (changed[0] as NSString).lastPathComponent : "\(changed.count) files"
        throw UndoRefusal(message: "\(names) changed since, so Kaern can’t put your changes from before back. They’re still in Stashes.")
    }

    /// Puts back what was done already when the rest failed or was stopped. (In a task of its own: after a stop no git command
    /// starts in the one it was in.)
    static func putBack(_ work: @escaping @Sendable () async -> Void) async { await Task { await work() }.value }

    static func go(to position: HeadPosition, in repository: GitRepository) async throws {
        try await switching(to: position, in: repository) { try await switchHead(to: position, in: repository) }
    }

    private static func switchHead(to position: HeadPosition, in repository: GitRepository) async throws {
        switch position {
        case .branch(let name): try await repository.switchBranch(name)
        case .detached(let id): try await repository.detach(at: id)
        }
    }

    /// Where HEAD is now.
    private static func position(in repository: GitRepository) async -> HeadPosition? {
        if let branch = await repository.currentBranchName() { return .branch(branch) }
        return await repository.resolve("HEAD").map { .detached($0) }
    }

    /// Runs a command that goes to `position`, all the way or not at all. The repository's post-checkout hook runs once git has
    /// switched, and git ends with its status: one that fails (git-lfs isn't there, for one), or that's stopped, has no say in
    /// where HEAD is by then. When the whole of it is given up HEAD goes back to where it was.
    private static func switching(to position: HeadPosition, in repository: GitRepository, _ command: @Sendable () async throws -> Void) async throws {
        let start = await self.position(in: repository)
        do { try await command() } catch {
            let failure = error, isGivenUp = Task.isCancelled
            // (In a task of its own, as `putBack` has it.)
            let isThere = await Task { (try? await requirePosition(repository, position, "")) != nil }.value
            guard isThere else { throw failure }
            guard isGivenUp else { return }
            await putBack { if let start { try? await switchHead(to: start, in: repository) } }
            throw failure
        }
    }

    /// Makes the branch `name` and switches to it, with `make`, and does the `rest` for it (what it follows). When that fails or is
    /// stopped it's gone again, and HEAD is where it was.
    static func making(_ name: String, in repository: GitRepository, _ make: @Sendable () async throws -> Void, rest: @Sendable () async throws -> Void = {}) async throws {
        let start = await position(in: repository), isThere = await repository.resolve("refs/heads/\(name)") != nil
        do {
            try await switching(to: .branch(name), in: repository, make)
            try await rest()
        } catch {
            let failure = error
            await putBack {
                guard !isThere else { return }
                if let start, await position(in: repository) != start { try? await switchHead(to: start, in: repository) }
                try? await repository.deleteBranch(name, force: true)
            }
            throw failure
        }
    }

    // MARK: Steps

    /// A branch (or a detached HEAD) moved from `from` to `to`: commits were added on top
    /// (cherry-pick, revert, merge, pull) or replayed (rebase). Undo moves it back with
    /// `git reset --keep`, which keeps uncommitted changes.
    static func moveBranch(label: String, branch: String?, from: String, to: String) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            try await requireHead(repository, branch: branch, at: to, label)
            try await repository.resetKeepingStaged(to: from)
            return ReversibleStep(label: label) { repository in
                try await requireHead(repository, branch: branch, at: from, label)
                try await repository.resetKeepingStaged(to: to)
                return moveBranch(label: label, branch: branch, from: from, to: to)
            }
        }
    }

    /// Like `moveBranch`, when the uncommitted changes had to stay in the stash list (they touch
    /// files the action changed): ⌘Z moves the branch back and pops them; ⇧⌘Z puts them aside
    /// again and moves the branch forward.
    static func moveBranchKeepingStash(label: String, branch: String?, from: String, to: String, stash: String) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            try await requireHead(repository, branch: branch, at: to, label)
            try await requireRoom(for: stash, in: repository)
            try await repository.resetKeepingStaged(to: from)
            try await repository.popStash(object: stash)
            return ReversibleStep(label: label) { repository in
                try await requireHead(repository, branch: branch, at: from, label)
                guard let again = try await repository.stashAll(message: "Before \(label)", includeUntracked: false) else {
                    try await repository.resetKeepingStaged(to: to)
                    return moveBranch(label: label, branch: branch, from: from, to: to)
                }
                try await repository.resetKeepingStaged(to: to)
                return moveBranchKeepingStash(label: label, branch: branch, from: from, to: to, stash: again)
            }
        }
    }

    /// HEAD went from one branch (or commit) to another.
    static func checkout(label: String, from: HeadPosition, to: HeadPosition) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            try await requirePosition(repository, to, label)
            try await go(to: from, in: repository)
            return ReversibleStep(label: label) { repository in
                try await requirePosition(repository, from, label)
                try await go(to: to, in: repository)
                return checkout(label: label, from: from, to: to)
            }
        }
    }

    /// Update to Recorded moved the submodule at `path` from `from` to `commit` (detached).
    /// Undo checks out what it had before, which also brings back commits no branch held.
    static func submoduleCheckout(label: String, path: String, from: HeadPosition, to commit: String) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            let submodule = try await repository.submodule(at: path)
            try await requirePosition(submodule, .detached(commit), label)
            try await go(to: from, in: submodule)
            return ReversibleStep(label: label) { repository in
                let submodule = try await repository.submodule(at: path)
                try await requirePosition(submodule, from, label)
                try await go(to: .detached(commit), in: submodule)
                return submoduleCheckout(label: label, path: path, from: from, to: commit)
            }
        }
    }

    /// A branch was made at `tip` and checked out. Undo goes back and deletes it. `follows`: the pull request of a remote that
    /// it follows, when it's not a branch of one (`upstream`).
    static func createdBranch(label: String, name: String, at tip: String, upstream: String?, follows: (number: Int, remote: String)? = nil,
                              previous: HeadPosition) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            try await requireHead(repository, branch: name, at: tip, label)
            try await go(to: previous, in: repository)
            try await repository.deleteBranch(name, force: true)
            return ReversibleStep(label: label) { repository in
                try await requirePosition(repository, previous, label)
                try await making(name, in: repository) {
                    try await repository.createBranch(name, startPoint: tip, checkout: true)
                } rest: {
                    if let upstream { try await repository.setUpstream(of: name, to: upstream) }
                    if let follows { try await repository.follow(pullRequest: follows.number, of: follows.remote, on: name) }
                }
                return createdBranch(label: label, name: name, at: tip, upstream: upstream, follows: follows, previous: previous)
            }
        }
    }

    /// The changes went into the stash list as `stash` before what `step` takes back. Undo pops them after it, and redo puts
    /// them aside again before. When they can't come out, since there are new changes in the same files, nothing is taken back.
    static func afterStashing(_ step: ReversibleStep, stash: String, message: String) -> ReversibleStep {
        ReversibleStep(label: step.label) { repository in
            try await requireRoom(for: stash, in: repository)
            let redo = try await step.run(repository)
            do {
                // (Where they were made they come out as they went in. On other commits they might conflict.)
                guard await repository.resolve("HEAD") == (await repository.resolve(stash + "^1")) else {
                    let branch = await repository.currentBranchName() ?? "HEAD"
                    throw UndoRefusal(message: "\(branch) moved since, so Kaern can’t put your changes from before back. They’re still in Stashes.")
                }
                try await repository.popStash(object: stash)
            } catch {
                let failure = error
                await putBack { _ = try? await redo.run(repository) }
                throw failure
            }
            return ReversibleStep(label: step.label) { repository in
                guard let again = try await repository.stashAll(message: message, includeUntracked: true) else { return try await redo.run(repository) }
                do {
                    return afterStashing(try await redo.run(repository), stash: again, message: message)
                } catch {
                    let failure = error
                    await putBack { try? await repository.popStash(object: again) }
                    throw failure
                }
            }
        }
    }

    /// Create Branch from Stash made `name` where `stash` was made, applied the stash and dropped
    /// it. Undo puts what the working tree holds back into the stash list under the stash's name
    /// (its changes, and anything edited since), goes back and deletes the branch: the list and
    /// the folder are as they were, instead of the stash's changes lying loose on the branch
    /// before. Redo makes the branch from that entry again.
    static func createdBranchFromStash(label: String, name: String, at tip: String, previous: HeadPosition, stash: Stash) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            try await requireHead(repository, branch: name, at: tip, label)
            let restored = try await putBack(stash, label: label, in: repository)
            try await go(to: previous, in: repository)
            try await repository.deleteBranch(name, force: true)
            return ReversibleStep(label: label) { repository in
                try await requirePosition(repository, previous, label)
                guard let restored, let entry = await repository.stash(withObject: restored) else {
                    throw UndoRefusal(message: "The stash isn’t in the list anymore, so Kaern can’t make \(name) from it again.")
                }
                try await repository.createBranch(name, from: entry)
                guard let tip = await repository.resolve("HEAD") else {
                    throw UndoRefusal(message: "Kaern couldn’t read where \(name) is.")
                }
                return createdBranchFromStash(label: label, name: name, at: tip, previous: previous, stash: entry)
            }
        }
    }

    /// The working tree's changes as a stash entry named like `stash`; when there are none (they
    /// were discarded since), the dropped entry itself, if git still has it. Returns its commit.
    private static func putBack(_ stash: Stash, label: String, in repository: GitRepository) async throws -> String? {
        if let kept = try await repository.stashAll(message: label, includeUntracked: true) {
            // `git stash push` names it after the branch it was made on now; it gets the name it had.
            if let entry = await repository.stash(withObject: kept), entry.message != stash.message {
                try? await repository.renameStash(entry, to: stash.message)
            }
            return kept
        }
        guard await repository.resolve(stash.id) != nil else { return nil }
        try await repository.storeStash(stash.id, message: stash.message)
        return stash.id
    }

    /// A branch that wasn't checked out was deleted. Undo makes it again at the same commit, with what the configuration had
    /// about it (`settings`): the branch or the pull request it follows, also when that's gone from the remote.
    static func deletedBranch(name: String, tip: String, settings: [BranchSetting]) -> ReversibleStep {
        let label = "Delete \(name)"
        return ReversibleStep(label: label) { repository in
            try await repository.createBranch(name, startPoint: tip, checkout: false)
            try? await repository.restore(settings, ofBranch: name)
            return ReversibleStep(label: label) { repository in
                guard await repository.resolve("refs/heads/\(name)") == tip else {
                    throw UndoRefusal(message: "\(name) moved since, so Kaern won’t delete it again.")
                }
                let settings = await repository.settings(ofBranch: name)
                try await repository.deleteBranch(name, force: true)
                return deletedBranch(name: name, tip: tip, settings: settings)
            }
        }
    }

    static func renamedBranch(from old: String, to new: String) -> ReversibleStep {
        let label = "Rename \(old)"
        return ReversibleStep(label: label) { repository in
            try await repository.renameBranch(new, to: old)
            return ReversibleStep(label: label) { repository in
                try await repository.renameBranch(old, to: new)
                return renamedBranch(from: old, to: new)
            }
        }
    }

    static func createdTag(name: String, object: String) -> ReversibleStep {
        let label = "Create Tag \(name)"
        return ReversibleStep(label: label) { repository in
            guard await repository.resolve("refs/tags/\(name)") == object else {
                throw UndoRefusal(message: "The tag \(name) changed since, so Kaern won’t delete it.")
            }
            try await repository.deleteTag(name)
            return ReversibleStep(label: label) { repository in
                try await repository.restoreTag(name, object: object)
                return createdTag(name: name, object: object)
            }
        }
    }

    /// Delete (a tag): ⌘Z makes it again with the object it had; ⌘⇧Z deletes it again while it's still that one.
    static func deletedTag(name: String, object: String) -> ReversibleStep {
        let label = "Delete Tag \(name)"
        return ReversibleStep(label: label) { repository in
            try await repository.restoreTag(name, object: object)
            return ReversibleStep(label: label) { repository in
                guard await repository.resolve("refs/tags/\(name)") == object else {
                    throw UndoRefusal(message: "The tag \(name) changed since, so Kaern won’t delete it again.")
                }
                try await repository.deleteTag(name)
                return deletedTag(name: name, object: object)
            }
        }
    }

    /// Reset Branch to Here. Soft and Mixed keep the changes; Hard stashed them first, and Undo
    /// puts them back after moving the branch back.
    static func reset(label: String, branch: String?, from: String, to: String, mode: GitRepository.ResetMode,
                      indexBefore: String?, stash: String?) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            try await requireHead(repository, branch: branch, at: to, label)
            switch mode {
            case .soft:
                try await repository.reset(to: from, mode: .soft)
            case .mixed:
                try await repository.reset(to: from, mode: .soft)
                if let indexBefore {
                    let paths = try await repository.indexDifferences(from: indexBefore)
                    try await repository.restoreIndex(paths: paths, from: indexBefore)
                }
            case .hard, .keep:
                if let stash { try await requireRoom(for: stash, in: repository) }
                try await repository.resetKeepingStaged(to: from)
                if let stash { try await repository.popStash(object: stash) }
            }
            return ReversibleStep(label: label) { repository in
                try await requireHead(repository, branch: branch, at: from, label)
                var newStash: String?
                let index = mode == .mixed ? await repository.writeIndexTree() : nil
                if mode == .hard {
                    newStash = try await repository.resetHard(to: to, message: "Before reset to \(to.prefix(7))")
                } else {
                    try await repository.reset(to: to, mode: mode)
                }
                return reset(label: label, branch: branch, from: from, to: to, mode: mode, indexBefore: index ?? indexBefore,
                             stash: newStash)
            }
        }
    }

    /// A commit (or an amend) moved the branch from `from` to `to`. Undo is a soft reset: the
    /// changes are staged again, as they were before committing.
    static func committed(label: String, branch: String?, from: String, to: String) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            try await requireHead(repository, branch: branch, at: to, label)
            try await repository.reset(to: from, mode: .soft)
            return ReversibleStep(label: label) { repository in
                try await requireHead(repository, branch: branch, at: from, label)
                guard let tree = await repository.treeID(of: to), await repository.writeIndexTree() == tree else {
                    throw UndoRefusal(message: "The staged changes changed since, so Kaern can’t make “\(label)” again.")
                }
                try await repository.reset(to: to, mode: .soft)
                return committed(label: label, branch: branch, from: from, to: to)
            }
        }
    }

    /// Staging or unstaging changed the index entries of `paths` from `before` to `after`.
    static func index(label: String, paths: [String], before: String, after: String) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            guard await repository.indexMatches(after, paths: paths) else {
                throw UndoRefusal(message: "What’s staged changed since “\(label)”, so Kaern can’t take it back.")
            }
            try await repository.restoreIndex(paths: paths, from: before)
            return ReversibleStep(label: label) { repository in
                guard await repository.indexMatches(before, paths: paths) else {
                    throw UndoRefusal(message: "What’s staged changed since, so Kaern can’t do “\(label)” again.")
                }
                try await repository.restoreIndex(paths: paths, from: after)
                return index(label: label, paths: paths, before: before, after: after)
            }
        }
    }

    static func discarded(label: String, record: DiscardRecord, message: String) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            try await repository.restore(record)
            return ReversibleStep(label: label) { repository in
                let again = try await repository.discardAgain(record, message: message)
                return discarded(label: label, record: again, message: message)
            }
        }
    }

    /// Restore Version at…: ⌘Z takes the version back while the file is still it, then puts its own changes back;
    /// ⇧⌘Z restores the version again (keeping whatever the file has by then).
    static func restoredVersion(label: String, restore: VersionRestore, message: String) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            try await repository.undoRestore(restore)
            return ReversibleStep(label: label) { repository in
                let again = try await repository.restoreVersion(of: restore.path, at: restore.commit, message: message)
                return restoredVersion(label: label, restore: again, message: message)
            }
        }
    }

    static func discardedLines(label: String, path: String, patch: String, stash: String?, message: String) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            try await repository.restoreDiscardedLines(patch)
            if let stash { try? await repository.dropStash(object: stash) }
            return ReversibleStep(label: label) { repository in
                let copy = try await repository.snapshotStash(paths: [path], message: message, includeUntracked: false)
                try await repository.apply(patch: patch, cached: false, reverse: true)
                return discardedLines(label: label, path: path, patch: patch, stash: copy, message: message)
            }
        }
    }

    static func ignored(edit: IgnoreEdit) -> ReversibleStep {
        let label = "Ignore \(edit.pattern)"
        return ReversibleStep(label: label) { repository in
            guard repository.ignoreFileContents() == edit.written else {
                throw UndoRefusal(message: ".gitignore changed since “\(label)”, so Kaern can’t take it back.")
            }
            try repository.restoreIgnoreFile(edit)
            return ReversibleStep(label: label) { repository in
                let again = try repository.addIgnorePattern(edit.pattern)
                return ignored(edit: again)
            }
        }
    }

    /// Stash Changes made `object`. Undo pops it.
    static func stashed(object: String) -> ReversibleStep {
        let label = "Stash Changes"
        return ReversibleStep(label: label) { repository in
            try await requireRoom(for: object, in: repository)
            try await repository.popStash(object: object)
            return ReversibleStep(label: label) { repository in
                guard let again = try await repository.stashAll(message: "", includeUntracked: true) else {
                    throw UndoRefusal(message: "There’s nothing to stash anymore.")
                }
                return stashed(object: again)
            }
        }
    }

    /// A stash was applied or popped.
    static func applied(_ applied: AppliedStash) -> ReversibleStep {
        let label = (applied.popped ? "Pop " : "Apply ") + applied.stash.reference
        return ReversibleStep(label: label) { repository in
            try await repository.unapply(applied)
            return ReversibleStep(label: label) { repository in
                guard let stash = await repository.stash(withObject: applied.stash.id),
                      let again = try await repository.applyStashUndoably(stash, pop: applied.popped) else {
                    throw UndoRefusal(message: "Kaern can’t apply \(applied.stash.reference) again.")
                }
                return ReversibleStep.applied(again)
            }
        }
    }

    static func droppedStash(_ stash: Stash) -> ReversibleStep {
        let label = "Drop \(stash.reference)"
        return ReversibleStep(label: label) { repository in
            try await repository.storeStash(stash.id, message: stash.message)
            return ReversibleStep(label: label) { repository in
                try await repository.dropStash(object: stash.id)
                return droppedStash(stash)
            }
        }
    }

    /// A branch was made without switching to it; ⌘Z deletes it, ⇧⌘Z makes it again.
    static func createdBranchOnly(label: String, name: String, at tip: String) -> ReversibleStep {
        ReversibleStep(label: label) { repository in
            guard await repository.resolve("refs/heads/\(name)") == tip else {
                throw UndoRefusal(message: "\(name) moved since it was created, so Kaern can’t take it back.")
            }
            try await repository.deleteBranch(name, force: true)
            return ReversibleStep(label: label) { repository in
                try await repository.createBranch(name, startPoint: tip, checkout: false)
                return createdBranchOnly(label: label, name: name, at: tip)
            }
        }
    }

    /// A stash got a new message; ⌘Z gives it the old one back (it keeps its place).
    static func renamedStash(object: String, from: String, to: String) -> ReversibleStep {
        let label = "Rename Stash"
        return ReversibleStep(label: label) { repository in
            guard let stash = await repository.stash(withObject: object), stash.message == to else {
                throw UndoRefusal(message: "That stash changed since it was renamed, so Kaern can’t take it back.")
            }
            try await repository.renameStash(stash, to: from)
            return ReversibleStep(label: label) { repository in
                guard let stash = await repository.stash(withObject: object) else {
                    throw UndoRefusal(message: "That stash isn’t in the list anymore.")
                }
                try await repository.renameStash(stash, to: to)
                return renamedStash(object: object, from: from, to: to)
            }
        }
    }
}

// MARK: - ⌘Z on the repository

extension RepositoryModel {
    var canUndo: Bool { !undoSteps.isEmpty && activity == nil && isReady }
    var canRedo: Bool { !redoSteps.isEmpty && activity == nil && isReady }

    /// "Undo Checkout develop" / "Nothing to Undo" (toolbar tooltip, Edit menu).
    var undoTitle: String { undoSteps.last.map { "Undo \($0.label)" } ?? "Nothing to Undo" }
    var redoTitle: String { redoSteps.last.map { "Redo \($0.label)" } ?? "Nothing to Redo" }

    /// HEAD when an action runs, read from git: its branch (`nil` when detached) and its commit
    /// (`nil` on an unborn branch). The status an action was asked from can be older than the
    /// repository (a refresh still reading, the file watcher off, something done in Terminal a
    /// moment ago), so what an action records for ⌘Z comes from here.
    static func headNow(in repository: GitRepository) async -> (branch: String?, id: String)? {
        guard let id = await repository.resolve("HEAD") else { return nil }
        return (await repository.currentBranchName(), id)
    }

    /// Where HEAD is now, as the status shows it.
    var headPosition: HeadPosition? {
        switch status.head {
        case .branch(let name): .branch(name)
        case .detached(let id): id.isEmpty ? nil : .detached(id)
        case .unborn: nil
        }
    }

    /// Adds a step ⌘Z can take back and shows the toast (with Undo when there's a step).
    func record(_ step: ReversibleStep?, toast message: String?) {
        if let step {
            undoSteps.append(step)
            if undoSteps.count > 30 { undoSteps.removeFirst(undoSteps.count - 30) }
            redoSteps.removeAll()
        }
        if let message { showToast(message, undo: step != nil) }
    }

    /// Records a quiet step (staging): ⌘Z takes it back, no toast.
    func recordQuietly(_ step: ReversibleStep) {
        undoSteps.append(step)
        if undoSteps.count > 30 { undoSteps.removeFirst(undoSteps.count - 30) }
        redoSteps.removeAll()
    }

    func showToast(_ message: String, undo: Bool = false, bringBack: (() -> Void)? = nil) {
        toast = Toast(message: message, canUndo: undo, bringBack: bringBack)
        toastTask?.cancel()
        let id = toast?.id
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(undo || bringBack != nil ? 5.2 : 3.2))
            guard !Task.isCancelled else { return }
            #if DEBUG
            await self?.debugHold(.toast)
            #endif
            guard !Task.isCancelled, self?.toast?.id == id else { return }
            self?.toast = nil
        }
    }

    func undo() {
        guard canUndo, let step = undoSteps.popLast() else { return }
        toast = nil
        perform(.working("Undoing \(step.label)…"), trigger: "Undo \(step.label)") { [weak self] repository in
            let redo = try await step.run(repository)
            self?.redoSteps.append(redo)
            self?.showToast("Undid " + Self.lowercasedFirst(step.label))
        } onFailure: { [weak self] error in
            self?.alert = RepositoryAlert(title: "Couldn’t undo “\(step.label)”", message: error.localizedDescription)
            return true
        }
    }

    func redo() {
        guard canRedo, let step = redoSteps.popLast() else { return }
        toast = nil
        perform(.working("Redoing \(step.label)…"), trigger: "Redo \(step.label)") { [weak self] repository in
            let undo = try await step.run(repository)
            self?.undoSteps.append(undo)
            self?.showToast("Redid " + Self.lowercasedFirst(step.label))
        } onFailure: { [weak self] error in
            self?.alert = RepositoryAlert(title: "Couldn’t redo “\(step.label)”", message: error.localizedDescription)
            return true
        }
    }

    static func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        // Keep names that start with a capital in the middle of a label ("Undid checkout develop").
        return first.lowercased() + text.dropFirst()
    }
}
