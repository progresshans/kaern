import KaernKit

/// Both ways of ending a review act on a snapshot taken before any asynchronous work or confirmation.
extension OpenPullRequest {
    /// The comments that go out with your review: conversations it begins, and answers in others'.
    var pendingComments: [(thread: ReviewThread, comment: HostingComment)] {
        (details?.threads ?? []).flatMap { thread in thread.comments.filter(\.isPending).map { (thread, $0) } }
    }

    var reviewDecision: ReviewDecision { pull?.isYours == true ? .comment : decision }

    /// GitHub wants words with everything but an approval, or comments on lines.
    var canSubmitReview: Bool { canEndReview && (reviewDecision == .approve || !reviewWords.isBlank || !pendingComments.isEmpty) }

    /// The review can be sent, or thrown away: all that's in it goes the same way, so all of it has to be here to be seen. And
    /// what's on its way into it or out of it comes first: a comment that was just taken out would go out with it all the same.
    var canEndReview: Bool { canSend && details?.isReviewComplete == true && drafts.canEndReview }
    var isReviewEnding: Bool { drafts.isEndingReview }

    /// Its box opens with the words GitHub keeps with a review that was begun, when there are none here. Once: when you take them
    /// out they don't come back.
    func bringReviewWords() {
        guard !isReviewEnding, let begun = details?.pendingReview, !begun.text.isBlank, drafts.hasWordsOf != begun.id else { return }
        drafts.hasWordsOf = begun.id
        if reviewWords.isBlank { reviewWords.text = begun.text }
    }

    func submitReview() {
        guard canSubmitReview, let details, let displayed = details.reviewSnapshot else { return }
        let decision = reviewDecision, text = reviewWords.text.asSent, count = pendingComments.count
        let author = details.pull.author.displayName
        let wasAsked = pull?.waitsOnYou == true
        send(.text(.review), "submit the review") {
            try await $0.submitReview(displayed, decision, text: text)
        } done: { [self] event in
            isReviewing = false
            change {
                $0.submitted(event, decision)
                // (GitHub takes a request to a team back once one of them has reviewed.)
                if wasAsked { $0.pull.asksTeam = false }
            }
            if filter == .unresolved { filter = .all }
            side = .conversation
            endRequest += 1
            let said = switch decision {
            case .approve: "Approved #\(number) · \(author) gets a notification"
            case .requestChanges: "Requested changes on #\(number)"
            case .comment: "Review sent to #\(number)" + (count == 0 ? "" : " with " + Formatters.count(count, "comment", "comments"))
            }
            toast(said)
        }
    }

    /// Takes a comment out of the review. It can be brought back for a moment, as a draft where it was.
    func takeOut(_ comment: HostingComment, of thread: ReviewThread) {
        guard !isReviewEnding, let commit = details?.pull.headCommit else { return }
        // The changes its lines are counted in: there may be others by the time it comes back.
        let base = changesBase
        send(.delete(comment.id), "remove the comment from your review") {
            try await $0.delete(.thread, comment.id)
        } done: { [self] in
            change { $0.remove(comment.id) }
            pulls?.repository?.showToast("Removed the comment from your review") { [weak self] in
                guard let self else { return }
                if thread.isPending, thread.comments.first?.id == comment.id {
                    let line = thread.isOnFile ? nil : thread.line
                    bringBack(.init(path: thread.path, side: thread.side, line: line, firstLine: thread.firstLine, begunAt: line, commit: commit, base: base),
                              text: comment.markdown)
                } else {
                    add(comment.markdown, to: thread)
                }
            }
        }
    }

    func askToDiscardReview() {
        guard canEndReview, let displayed = details?.reviewSnapshot, details?.pendingReview != nil else { return }
        let count = pendingComments.count
        let before = reviewWords.submission, kind = decision
        pulls?.repository?.confirmation = Confirmation(
            title: "Discard your review of #\(number)?",
            message: count == 0 ? "Nobody else has seen it yet." : (count == 1 ? "Its comment hasn’t" : "Its \(count) comments haven’t") + " been sent, and can’t be brought back.",
            confirmTitle: "Discard Review") { [weak self] in
                guard let self, canEndReview, details?.reviewSnapshot == displayed,
                      reviewWords.matches(before), decision == kind else { return }
                send(.discard, "discard the review") {
                    try await $0.discardReview(displayed)
                } done: { [self] in
                    change {
                        $0.pendingReview = nil
                        for thread in $0.threads { for comment in thread.comments where comment.isPending { $0.remove(comment.id) } }
                    }
                    toast("Review discarded")
                }
            }
        isReviewing = false
    }
}
