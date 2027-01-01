import KaernKit

/// Pull requests on this Mac: checking one out, and what's done with its branch then.
extension RepositoryModel {
    /// The pull request the checked-out branch follows instead of a branch of a remote (one from a fork).
    var followedPullRequest: Int? { status.branch.flatMap { pullRequests.follows[$0] } }
    /// Pull has something to ask.
    var canPull: Bool { status.upstream != nil || followedPullRequest != nil }

    /// Checks a pull request out. A branch it's on already (`existing`) is switched to and moves forward to the pull request's
    /// last commit; else `name` is made: it tracks the pull request's branch, or follows the pull request itself when that's in a
    /// fork, so no remote is added for the fork. `stashing`: uncommitted changes go into the stash list first.
    /// `next` goes on from there.
    func checkOut(_ pull: PullRequest, as name: String, existing: Bool, stashing: Bool, remote: String, next: (() -> Void)? = nil) {
        guard let shown = headPosition else { return }
        let changes = status.entries.count, label = "Check Out #\(pull.number)", stashMessage = "Before checking out #\(pull.number)"
        let task = perform(.network("Checking out #\(pull.number)…"), trigger: label, { [weak self] repository in
            // Everything that needs the remote comes first: without a connection nothing is changed.
            if !pull.isFromFork {
                try await repository.fetchBranch(pull.headBranch, from: remote)
            } else if try await !repository.missingCommits([pull.headCommit]).isEmpty {
                try await repository.fetchCommits([pull.headCommit], from: remote, refs: ["refs/pull/\(pull.number)/head"])
            }
            // HEAD as git has it now, not as the status showed it (see `headNow`).
            let previous = await Self.headNow(in: repository).map { HeadPosition(branch: $0.branch, id: $0.id) } ?? shown
            let stash = stashing ? try await repository.stashAll(message: stashMessage, includeUntracked: true) : nil
            var pulled = 0, forward: ReversibleStep?
            do {
                if existing {
                    if previous != .branch(name) { try await ReversibleStep.go(to: .branch(name), in: repository) }
                    // Commits of your own on it stay as they are: then Pull is what brings the others.
                    if let tip = await repository.resolve("HEAD"), await repository.mergeBase(tip, pull.headCommit) == tip {
                        pulled = await repository.countCommits(from: tip, to: pull.headCommit)
                        if pulled > 0 {
                            try await repository.fastForward(to: pull.headCommit)
                            forward = .moveBranch(label: label, branch: name, from: tip, to: pull.headCommit)
                        }
                    }
                } else if pull.isFromFork {
                    try await ReversibleStep.making(name, in: repository) {
                        try await repository.createBranch(name, startPoint: pull.headCommit, checkout: true)
                    } rest: {
                        try await repository.follow(pullRequest: pull.number, of: remote, on: name)
                    }
                } else {
                    try await ReversibleStep.making(name, in: repository) {
                        try await repository.switchToRemoteBranch("\(remote)/\(pull.headBranch)", localName: name)
                    }
                }
            } catch {
                let failure = error
                // You're where you were then. (A change of yours may be in the way of its new commits, once it's switched to.)
                await ReversibleStep.putBack {
                    if existing { try? await ReversibleStep.go(to: previous, in: repository) }
                    if let stash { try? await repository.popStash(object: stash) }
                }
                throw failure
            }
            guard let self, let tip = await repository.resolve("HEAD") else { return }
            if case .branch(let old) = previous, old != name {
                switchedBranches.removeAll { $0 == old || $0 == name }
                switchedBranches.insert(old, at: 0)
            }
            var step: ReversibleStep? = !existing
                ? .createdBranch(label: label, name: name, at: tip, upstream: pull.isFromFork ? nil : "\(remote)/\(pull.headBranch)",
                                 follows: pull.isFromFork ? (pull.number, remote) : nil, previous: previous)
                : previous != .branch(name) ? .checkout(label: label, from: previous, to: .branch(name)) : nil
            if let forward { step = step.map { .both($0, then: forward, label: label) } ?? forward }
            if let stash {
                let returningTo: String? = if case .branch(let old) = previous, old != name { old } else { nil }
                step = step.map { .afterStashing($0, stash: stash, message: stashMessage, returningTo: returningTo) }
            }
            var said = existing ? "Switched to \(name)" + (pulled > 0 ? " and pulled \(Formatters.count(pulled, "commit", "commits"))" : "") : "Checked out #\(pull.number) as \(name)"
            if stash != nil {
                said += changes == 1 ? " · your change is in a stash" : " · your \(changes) changes are in a stash"
            } else if changes > 0 {
                said += " · your \(Formatters.count(changes, "change", "changes")) came along"
            }
            self.record(step, toast: said)
        }, onSuccess: { [weak self] in self?.pullRequests.goesOn = next != nil })
        goOn(after: task, next)
    }

    /// Brings the base branch into the pull request's, to resolve its conflicts here. The pull request's branch is checked out
    /// first when it isn't.
    func mergeBase(of pull: PullRequest, remote: String) {
        let branch = pullRequests.localBranch(of: pull)
        guard let branch, branch == currentBranch else {
            return checkOut(pull, as: branch ?? pull.headBranch, existing: branch != nil, stashing: !status.isClean, remote: remote) { [weak self] in
                self?.fetchAndMerge(pull, remote: remote)
            }
        }
        fetchAndMerge(pull, remote: remote)
    }

    private func fetchAndMerge(_ pull: PullRequest, remote: String) {
        let task = perform(.network("Fetching \(pull.baseBranch)…"), trigger: "Merge \(pull.baseBranch) into #\(pull.number)", { repository in
            try await repository.fetchBranch(pull.baseBranch, from: remote)
        }, onSuccess: { [weak self] in self?.pullRequests.goesOn = true })
        goOn(after: task) { [weak self] in self?.merge("\(remote)/\(pull.baseBranch)") }
    }

    /// Runs `next` once an action is done, if it went well (`goesOn`).
    private func goOn(after task: Task<Void, Never>?, _ next: (() -> Void)?) {
        guard let task, let next else { return }
        Task { [weak self] in
            await task.value
            guard let self, pullRequests.goesOn else { return }
            pullRequests.goesOn = false
            next()
        }
    }

    /// Shows a pull request in the graph: the commit it was merged with, or its last one. One of a fork is in there only once
    /// it's checked out.
    func showInGraph(_ pull: PullRequest, mergeCommit: String?) {
        let wanted = [mergeCommit, pull.headCommit].compactMap(\.self)
        if let id = wanted.first(where: { commit($0) != nil }) { return reveal(id) }
        Task { [weak self] in
            for id in wanted {
                guard let self, let repository else { return }
                if await repository.isInRefs(id) { return reveal(id) }
            }
            self?.showToast(pull.isOpen ? "#\(pull.number) isn’t in the graph yet · check it out to see it there" : "The commits of #\(pull.number) aren’t in your branches")
        }
    }
}
