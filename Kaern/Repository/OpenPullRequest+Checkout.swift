import KaernKit

/// A pull request's branch on this Mac.
extension OpenPullRequest {
    /// The local branch it's on, if there's one.
    var localBranch: String? { pull.flatMap { pulls?.localBranch(of: $0) } }
    var isCheckedOut: Bool { localBranch != nil && localBranch == pulls?.repository?.currentBranch }
    /// That one, once it was merged and you're somewhere else: it can go.
    var mergedBranch: String? { pull?.state == .merged && !isCheckedOut && localBranch != pulls?.list?.defaultBranch ? localBranch : nil }

    /// What a branch made for it is called: its own name, or for one from a fork "pr/15-shortfall-markers", which can't be taken
    /// for a branch of the repository.
    var branchName: String {
        guard let pull else { return "" }
        if let localBranch { return localBranch }
        return pull.isFromFork ? "pr/\(number)-" + (pull.headBranch.split(separator: "/").last ?? "") : pull.headBranch
    }

    /// Its branch can take commits from here: it's yours, or in the repository and you may write there.
    var canPushTo: Bool { pull.map { !$0.isFromFork && ($0.isYours || details?.access == .write) } ?? false }

    /// Merge develop…: brings the base branch in, here. That may take you to another branch, so it's said first.
    func askToMergeBase() {
        guard let pull, let pulls, let repository = pulls.repository, let remote = pulls.remote?.address else { return }
        let base = pull.baseBranch, branch = branchName
        let go = { [weak repository] in repository?.from("Pull request") { repository?.mergeBase(of: pull, remote: remote) } ?? () }
        guard !isCheckedOut else { return go() }
        repository.confirmation = Confirmation(
            title: "Merge \(base) into \(branch) here?",
            message: "Kaern switches to \(branch), merges \(remote)/\(base) into it and opens the files that conflict. Once they’re resolved you commit and push."
                + (repository.status.isClean ? "" : " Your uncommitted changes go into a stash first."),
            confirmTitle: "Switch and Merge", isHarmless: true, confirm: go)
    }

    /// Says which files conflict, once their commits are here (the changes bring them, or a fetch).
    func findConflicts() {
        guard let details, details.merging == .conflicts, let git = pulls?.git else {
            conflicts = nil
            conflictsOf = ""
            return
        }
        let base = details.baseCommit, head = details.pull.headCommit, key = base + head
        guard conflictsOf != key else { return }
        conflictsOf = key
        conflicts = nil
        Task { [weak self] in
            let files = await GitCommandTrigger.$current.withValue(.background("Pull requests")) { () async -> [String]? in
                guard (try? await git.missingCommits([base, head]))?.isEmpty == true else { return nil }
                return await git.conflictingFiles(merging: base, into: head)
            }
            guard let self, conflictsOf == key else { return }
            if let files, !files.isEmpty { conflicts = files } else { conflictsOf = "" }
        }
    }
}
