import Foundation
import KaernKit

/// A line belongs to a particular comparison. The head identifies the right-hand file. On the
/// left we need the merge base, or the base branch tip *at the time* from which to find it.
struct PullRequestLineAnchor: Hashable {
    let head: String
    let base: String?
    let baseTip: String?

    init(head: String, base: String?, baseTip: String? = nil) {
        self.head = head
        self.base = base
        self.baseTip = base == nil ? baseTip : nil
    }

    /// With an incomplete history a right-side line is still numbered in its own commit.
    /// Never infer an old-side line's origin from a coincidentally identical head.
    func matches(_ other: Self, side: ReviewThread.Side) -> Bool {
        guard head == other.head else { return false }
        guard let current = other.base else { return side == .new }
        // Once the diff is available, a surviving line has been moved to that comparison.
        // Even a right-hand line can disappear when the base takes in its commit.
        return base == current
    }
}

extension PullRequestChanges {
    var anchor: PullRequestLineAnchor { PullRequestLineAnchor(head: head, base: base) }
}

extension OpenPullRequest {
    /// The editor is attached to the visible diff, even while a newer one is loading.
    var displayedAnchor: PullRequestLineAnchor? {
        if commit == nil, let changes { return changes.anchor }
        return reviewAnchor
    }

    /// A comment taken from the review belongs to the page that supplied the thread. Its
    /// comparison may not have been shown, or the visible one may still be an earlier one.
    var reviewAnchor: PullRequestLineAnchor? {
        guard let details else { return nil }
        return anchor(head: details.pull.headCommit, tip: details.baseCommit)
    }

    private func anchor(head: String, tip: String) -> PullRequestLineAnchor {
        if commit == nil, let changes, changes.head == head, changes.baseTip == tip { return changes.anchor }
        return PullRequestLineAnchor(head: head, base: nil, baseTip: tip)
    }

    func isBehind(_ draft: PullRequestDraft.OnLines) -> Bool {
        guard draft.line != nil else { return false }
        guard let displayedAnchor else { return true }
        return !draft.anchor.matches(displayedAnchor, side: draft.side)
    }

    /// A single comment may be sent against its original commit. A review always uses the
    /// latest head. Unverifiable lines use the existing file-comment path in either case.
    func canSendLines(_ draft: PullRequestDraft.OnLines, inReview: Bool) async -> Bool {
        guard draft.line != nil, let details else { return false }
        if inReview && draft.commit != details.pull.headCommit { return false }
        var target = anchor(head: draft.commit, tip: details.baseCommit)
        if let tip = target.baseTip, let git = pulls?.git {
            let base = try? await beginning(of: target.head, from: tip, in: git)
            target = PullRequestLineAnchor(head: target.head, base: base)
        }
        return draft.anchor.matches(target, side: draft.side)
    }

    /// A legacy draft without either a merge base or the original tip cannot safely be
    /// mapped on the left. Context at the same line number proves nothing.
    private func originalBase(_ origin: PullRequestLineAnchor, in git: GitRepository, comparedTo changes: PullRequestChanges) async -> String? {
        if let base = origin.base { return base }
        guard let tip = origin.baseTip else { return nil }
        if tip == changes.baseTip, origin.head == changes.head { return changes.base }
        return try? await beginning(of: origin.head, from: tip, in: git)
    }

    /// Resolve each original comparison once. Only lines wholly preserved in a single hunk
    /// move. The other drafts keep their text and original coordinates.
    func moved(_ drafts: [PullRequestDraft.OnLines], to changes: PullRequestChanges, in git: GitRepository) async -> [UUID: PullRequestDraft.OnLines] {
        let groups = Dictionary(grouping: drafts.filter { $0.line != nil && $0.anchor != changes.anchor }, by: \.anchor)
        guard !groups.isEmpty else { return [:] }
        let files = Dictionary(changes.files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var moved: [UUID: PullRequestDraft.OnLines] = [:]
        for (origin, lines) in groups {
            for (side, drafts) in Dictionary(grouping: lines, by: \.side) {
                guard !Task.isCancelled else { return [:] }
                let from: String, to: String
                if side == .old {
                    guard let base = await originalBase(origin, in: git, comparedTo: changes) else { continue }
                    (from, to) = (base, changes.base)
                } else {
                    (from, to) = (origin.head, changes.head)
                }
                func name(_ draft: PullRequestDraft.OnLines) -> String {
                    side == .old ? files[draft.path]?.sides.oldPath ?? draft.path : draft.path
                }
                let paths = Array(Set(drafts.map(name)))
                guard let moves = try? await git.lineMoves(in: paths, from: from, to: to) else { continue }
                for var draft in drafts {
                    guard let last = draft.line, let file = files[draft.path],
                          let range = (moves[name(draft)] ?? LineMoves()).lines(min(draft.firstLine ?? last, last) ... last),
                          file.takes(range, side) else { continue }
                    draft.line = range.upperBound
                    draft.firstLine = draft.firstLine.map { _ in range.lowerBound }
                    draft.begunAt = draft.begunAt.map { $0 == last ? range.upperBound : range.lowerBound }
                    draft.anchor = changes.anchor
                    moved[draft.id] = draft
                }
            }
        }
        return moved
    }
}
